#!/bin/sh
# PreToolUse(Edit|Write): when the target is chezmoi-managed, name its source
# so the edit lands where `chezmoi apply` won't overwrite it. Never blocks.
file=$(jq -r '.tool_input.file_path // empty')
[ -z "$file" ] && exit 0

src=$(chezmoi source-path "$file" 2>/dev/null) || exit 0

jq -cn --arg m "$file is chezmoi-managed. Edit its source $src instead (then chezmoi apply), or the next apply may overwrite the change." \
  '{hookSpecificOutput:{hookEventName:"PreToolUse",additionalContext:$m}}'
