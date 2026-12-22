#!/usr/bin/env bash
# PreToolUse hook: require the calling client’s attribution footer on GitHub
# comment-posting calls, across BOTH channels:
#
#   1. Bash `gh` commands  (matcher: Bash)
#      - gh pr/issue comment, gh pr review --body, gh api .../comments,
#        graphql add*Comment. Marker is sought in the command text AND any
#        referenced --body-file / -F / body=@file.
#
#   2. GitHub MCP tools     (matcher: the comment/review-write tool names)
#      - add_issue_comment, add_comment_to_pending_review,
#        add_reply_to_pull_request_comment, pull_request_review_write.
#        Marker is sought in the structured `.tool_input.body` field.
#
# On a marker-less comment it denies the call and tells the model to append the
# footer. Fails open: anything it can't positively classify as a marker-less
# comment post is allowed (a missed enforcement beats blocking unrelated work).
#
# One exemption: comments whose body *begins* with an Atlantis command. Atlantis
# only parses a comment that is the command and nothing else, so the footer and
# the command are mutually exclusive -- enforcing here would not add attribution,
# it would make Atlantis undrivable. See the block below for the measurement.
set -uo pipefail

# Temporary kill switch: `touch ~/.claude/hooks/gh-comment-attribution.off`
# disables enforcement; remove the file to re-enable.
[ -f "$HOME/.claude/hooks/gh-comment-attribution.off" ] && exit 0

case "${1:-claude}" in
  codex) CLIENT='Codex'; MARKER='developers.openai.com/codex' ;;
  antigravity) CLIENT='Antigravity'; MARKER='antigravity.google' ;;
  *) CLIENT='Claude Code'; MARKER='claude.com/claude-code' ;;
esac

REASON="이 GitHub 코멘트에 $CLIENT 작성 표시가 없습니다. 코멘트 본문 끝에 아래 footer를 추가한 뒤 다시 실행하세요:

🤖 *Generated with [$CLIENT](https://$MARKER)*

(hook은 $MARKER 마커가 본문에 있는지 확인합니다. Bash 경로는 --body-file/-F 대상 파일도 검사합니다.)"

allow() {
  [ "$CLIENT" = Antigravity ] && printf '{}\n'
  exit 0
}

deny() {
  if [ "$CLIENT" = Antigravity ]; then
    jq -n --arg r "$REASON" '{decision:"deny",reason:$r}'
  else
    jq -n --arg r "$REASON" '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"deny",permissionDecisionReason:$r}}'
  fi
  exit 0
}

input=$(cat)
if [ "$CLIENT" = Antigravity ]; then
  tool=$(printf '%s' "$input" | jq -r '.toolCall.name // ""' 2>/dev/null)
  body_input=$(printf '%s' "$input" | jq -r '.toolCall.args.body // ""' 2>/dev/null)
  cmd=$(printf '%s' "$input" | jq -r '.toolCall.args.CommandLine // ""' 2>/dev/null)
else
  tool=$(printf '%s' "$input" | jq -r '.tool_name // ""' 2>/dev/null)
  body_input=$(printf '%s' "$input" | jq -r '.tool_input.body // ""' 2>/dev/null)
  cmd=$(printf '%s' "$input" | jq -r '.tool_input.command // ""' 2>/dev/null)
fi
# Match case-insensitively: the server segment of an MCP tool name is the user's
# own server label, so the same tool arrives as both `plugin_github_github` and
# `claude_ai_GitHub_MCP`. A case-sensitive glob silently misses the latter.
tool_lc=$(printf '%s' "$tool" | tr '[:upper:]' '[:lower:]')

# ---------------------------------------------------------------------------
# Channel 2: GitHub MCP comment/review-write tools. Body lives in .tool_input.body.
# ---------------------------------------------------------------------------
case "$tool_lc" in
  mcp__*github*__add_issue_comment \
  | mcp__*github*__add_comment_to_pending_review \
  | mcp__*github*__add_reply_to_pull_request_comment \
  | mcp__*github*__pull_request_review_write)
    body="$body_input"
    # No body (review approve/request-changes without text, resolve_thread,
    # delete_pending, etc.) -> nothing to attribute.
    [ -n "$body" ] || allow
    printf '%s' "$body" | grep -qF "$MARKER" && allow
    deny
    ;;
esac

# ---------------------------------------------------------------------------
# Channel 1: Bash `gh` commands.
# ---------------------------------------------------------------------------

# Fast path: not a gh invocation -> nothing to enforce.
case "$cmd" in
  *gh*) ;;
  *) allow ;;
esac

# Don't block help output.
case "$cmd" in
  *--help*|*" -h "*|*" -h") allow ;;
esac

is_post=0

# gh pr comment / gh issue comment  (the `comment` subcommand, NOT the
# read-only `--comments` flag of `gh pr view`).
if printf '%s' "$cmd" | grep -Eq 'gh[[:space:]]+(pr|issue)[[:space:]]+comment([[:space:]]|$)'; then
  is_post=1
fi

# gh pr review WITH a body (bare --approve / --request-changes carry no text).
if printf '%s' "$cmd" | grep -Eq 'gh[[:space:]]+pr[[:space:]]+review' \
   && printf '%s' "$cmd" | grep -Eq '(--body([[:space:]]|=)|--body-file|[[:space:]]-F[[:space:]]|[[:space:]]-b[[:space:]])'; then
  is_post=1
fi

# gh api: graphql add*Comment mutations, or a REST /comments endpoint with a body field.
if printf '%s' "$cmd" | grep -Eq 'gh[[:space:]]+api'; then
  if printf '%s' "$cmd" | grep -Eq '(addComment|addPullRequestReviewComment|addDiscussionComment)'; then
    is_post=1
  elif printf '%s' "$cmd" | grep -Eq '/comments' \
       && printf '%s' "$cmd" | grep -Eq '(body=|body@|(-f|-F|--field|--raw-field)[[:space:]]+body)'; then
    is_post=1
  fi
fi

[ "$is_post" -eq 1 ] || allow

# ---------------------------------------------------------------------------
# Exemption: Atlantis command comments.
#
# Atlantis parses a PR comment as a command only when the body is the command
# and nothing else; appending the attribution footer makes the server ignore
# the comment outright -- no error, no reply, just silence. So the marker and
# an Atlantis command cannot coexist, and requiring the marker here does not
# add attribution, it removes the ability to drive Atlantis at all.
#
# Measured 2026-09-09 on socar-terraform#1652: `atlantis plan` + footer drew no
# response for ~15 min; the same command alone, in the same PR, planned four
# projects within five minutes.
#
# Scope is deliberately narrow -- the body must *begin* with `atlantis <verb>`,
# so prose that merely mentions Atlantis still needs the footer.
# ---------------------------------------------------------------------------
atlantis_verbs='(plan|apply|unlock|approve_policies|import|state|version|help)'

# Inline body:  --body 'atlantis plan' | --body="atlantis plan" | -b atlantis\ plan
if printf '%s' "$cmd" |
   grep -Eq -- "(--body|-b)[[:space:]=]+[\"']?atlantis[[:space:]]+$atlantis_verbs\b"; then
  allow
fi

# Body file whose first non-blank line is an Atlantis command.
atlantis_body_files=$(
  {
    printf '%s' "$cmd" | grep -oE '\-\-body-file[ =][^ ]+' | sed -E 's/^--body-file[ =]//'
    printf '%s' "$cmd" | grep -oE '([[:space:]]|^)-F[[:space:]]+[^ ]+' | sed -E 's/.*-F[[:space:]]+//'
  } 2>/dev/null | sort -u
)
while IFS= read -r f; do
  [ -n "$f" ] || continue
  f=${f%\"}; f=${f#\"}; f=${f%\'}; f=${f#\'}
  [ -f "$f" ] || continue
  if awk 'NF { print; exit }' "$f" 2>/dev/null |
     grep -Eq "^atlantis[[:space:]]+$atlantis_verbs\b"; then
    allow
  fi
done <<EOF
$atlantis_body_files
EOF

# Marker inline? (covers --body "..." and heredoc bodies, which live in cmd)
if printf '%s' "$cmd" | grep -qF "$MARKER"; then
  allow
fi

# Marker in a referenced body file?  Collect candidate paths from
# --body-file PATH|=PATH, -F PATH, and body=@PATH / body@PATH (gh api).
candidates=$(
  {
    printf '%s' "$cmd" | grep -oE '\-\-body-file[ =][^ ]+' | sed -E 's/^--body-file[ =]//'
    printf '%s' "$cmd" | grep -oE '([[:space:]]|^)-F[[:space:]]+[^ ]+' | sed -E 's/.*-F[[:space:]]+//'
    printf '%s' "$cmd" | grep -oE 'body=?@[^ ]+' | sed -E 's/^body=?@//'
  } 2>/dev/null | sort -u
)

while IFS= read -r f; do
  [ -n "$f" ] || continue
  f=${f%\"}; f=${f#\"}; f=${f%\'}; f=${f#\'}   # strip surrounding quotes
  if [ -f "$f" ] && grep -qF "$MARKER" "$f" 2>/dev/null; then
    allow
  fi
done <<EOF
$candidates
EOF

deny
