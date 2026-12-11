#!/bin/sh
# PreToolUse (Claude Edit|Write, Codex apply_patch): when a target is
# chezmoi-managed, name its source so the edit lands where `chezmoi apply`
# won't overwrite it. Never blocks.
input=$(cat)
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

while IFS= read -r file; do
  [ -n "$file" ] || continue
  case "$file" in
    /*) ;;
    *) file="$PWD/$file" ;;
  esac
  src=$(chezmoi source-path -- "$file" 2>/dev/null) || continue
  message="$file is chezmoi-managed. Edit its source $src instead (then chezmoi apply), or the next apply may overwrite the change."
  jq -cn --arg m "$message" '{hookSpecificOutput:{hookEventName:"PreToolUse",additionalContext:$m}}'
  exit 0
done <<EOF_FILES
$files
EOF_FILES
