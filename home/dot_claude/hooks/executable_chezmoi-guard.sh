#!/bin/sh
# PreToolUse (Claude Edit|Write, Codex apply_patch, Antigravity write_file|edit_file):
# when a target is chezmoi-managed, name its source so the edit lands where
# `chezmoi apply` won't overwrite it. Never blocks.
client=${1:-}
input=$(cat)
if [ "$client" = antigravity ]; then
  files=$(printf '%s' "$input" | jq -r '.toolCall.args.Path // empty')
else
  tool=$(printf '%s' "$input" | jq -r '.tool_name // empty')
  if [ "$tool" = apply_patch ]; then
    files=$(printf '%s' "$input" | jq -r '
      .tool_input.command // "" | split("\n")[]
      | capture("^\\*\\*\\* (?:Add File|Delete File|Update File|Move to): (?<path>.+)$")
      | .path | sub("[[:space:]]+$"; "")
    ')
  else
    files=$(printf '%s' "$input" | jq -r '.tool_input.file_path // empty')
  fi
fi

while IFS= read -r file; do
  [ -n "$file" ] || continue
  case "$file" in
    /*) ;;
    *) file="$PWD/$file" ;;
  esac
  src=$(chezmoi source-path -- "$file" 2>/dev/null) || continue
  message="$file is chezmoi-managed. Edit its source $src instead (then chezmoi apply), or the next apply may overwrite the change."
  if [ "$client" = antigravity ]; then
    jq -cn --arg m "$message" '{decision:"allow",reason:$m}'
  else
    jq -cn --arg m "$message" '{hookSpecificOutput:{hookEventName:"PreToolUse",additionalContext:$m}}'
  fi
  exit 0
done <<EOF_FILES
$files
EOF_FILES
if [ "$client" = antigravity ]; then
  printf '{}\n'
fi
