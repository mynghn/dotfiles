[ -x /opt/homebrew/bin/brew ] && eval "$(/opt/homebrew/bin/brew shellenv)"
# Token for the official Claude GitHub plugin (owned in ~/.claude/settings.json):
# the active gh account's token from the keyring, never a plaintext PAT.
command -v gh >/dev/null && export GITHUB_PERSONAL_ACCESS_TOKEN="$(gh auth token 2>/dev/null)"
