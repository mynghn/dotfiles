#!/bin/sh
# Redirect edits to the chezmoi source. Claude receives advice; Codex patches
# are denied before they can change any of the managed targets in the patch.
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
  if [ "$tool" = apply_patch ]; then
    jq -cn --arg m "$message" '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"deny",permissionDecisionReason:$m}}'
  else
    jq -cn --arg m "$message" '{hookSpecificOutput:{hookEventName:"PreToolUse",additionalContext:$m}}'
  fi
  exit 0
done <<EOF_FILES
$files
EOF_FILES
