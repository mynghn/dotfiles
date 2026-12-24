#!/bin/bash
# Wire chezmoi-managed Antigravity config into each T3 Code Antigravity instance
# without hardcoding T3's per-instance ID (see docs/features/0005-*/design.md).
# - Symlinks plugins, AGENTS.md, and hooks.json from ~/.gemini/config/ when missing.
# - Symlinks mcp_oauth_tokens.json from ~/.gemini/antigravity/ into antigravity-acp/
#   when the desktop token file exists and the destination is missing.
# - Merges "command(gh)" into config.json when it is a regular file, keeping all
#   peripheral state and existing permissions.
set -euo pipefail

shopt -s nullglob
global="$HOME/.gemini/config"
oauth_src="$HOME/.gemini/antigravity/mcp_oauth_tokens.json"
own='
def owned_allow: ["command(gh)"];
def own:
  (.userSettings.globalPermissionGrants.allow // []) as $have
  | .userSettings.globalPermissionGrants.allow =
      $have + [owned_allow[] | select(IN($have[]) | not)];
'

for inst in "$HOME/.t3/userdata/providers/antigravity/"*; do
  [ -d "$inst" ] || continue

  dir="$inst/config"
  if [ -d "$dir" ]; then
    for name in plugins AGENTS.md hooks.json; do
      dest="$dir/$name"
      if [ ! -e "$dest" ] && [ ! -L "$dest" ]; then
        ln -s "$global/$name" "$dest"
      fi
    done

    cfg="$dir/config.json"
    if [ -f "$cfg" ] && [ ! -L "$cfg" ] && grep -q '[^[:space:]]' "$cfg"; then
      if ! jq -e "$own . == own" "$cfg" >/dev/null; then
        out=$(jq "$own own" "$cfg")
        tmp=$(mktemp "$dir/.config.json.XXXXXX")
        cp -p "$cfg" "$tmp"
        if [ "$(tail -c 1 "$cfg" | wc -l | tr -d ' ')" = 1 ]; then
          printf '%s\n' "$out" > "$tmp" || { rm -f "$tmp"; exit 1; }
        else
          printf '%s' "$out" > "$tmp" || { rm -f "$tmp"; exit 1; }
        fi
        mv "$tmp" "$cfg"
      fi
    fi
  fi

  acp="$inst/antigravity-acp"
  if [ -d "$acp" ] && [ -e "$oauth_src" ]; then
    oauth_dest="$acp/mcp_oauth_tokens.json"
    if [ ! -e "$oauth_dest" ] && [ ! -L "$oauth_dest" ]; then
      ln -s "$oauth_src" "$oauth_dest"
    fi
  fi
done
