#!/usr/bin/env bash
# Acceptance tests for partially-owned files (see AGENTS.md, "Config ownership").
# Never touches the real $HOME: every case runs on temp files, and the
# end-to-end apply uses a throwaway HOME with npx stubbed and externals skipped.
# Usage: tests/acceptance.sh        (from anywhere inside the repo)
set -uo pipefail
REPO=$(git -C "$(dirname "$0")" rev-parse --show-toplevel)
SRC="$REPO/$(cat "$REPO/.chezmoiroot")"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fails=0
ok()   { printf '  ok   %s\n' "$1"; }
bad()  { printf '  FAIL %s\n' "$1"; fails=$((fails + 1)); }
check(){ if eval "$2" >/dev/null 2>&1; then ok "$1"; else bad "$1"; fi; }
render(){ chezmoi --source "$REPO" execute-template < "$1" > "$2"; }

# Four cases per modifier: conforming input passes byte for byte; peripheral
# change is silent; owned drift is repaired with peripheral kept; repair is
# idempotent.
modifier_cases() { # $1=name $2=runner $3=conforming file $4=peripheral-edit cmd $5=drift-edit cmd $6=owned-restored test $7=peripheral-kept test
  local name=$1 run=$2 base=$3
  echo "$name"
  check "conforming input is byte-identical" "$run < $base | cmp -s - $base"
  eval "$4" < "$base" > "$T/p"
  check "peripheral change is silent" "$run < $T/p | cmp -s - $T/p"
  eval "$4" < "$base" | eval "$5" > "$T/d"; $run < "$T/d" > "$T/o"
  check "owned drift is repaired" "$6 $T/o"
  check "peripheral part is kept" "$7 $T/o"
  check "repair is idempotent" "$run < $T/o | cmp -s - $T/o"
}

# --- ~/.claude/settings.json ------------------------------------------------
sh "$SRC/dot_claude/modify_settings.json" < /dev/null > "$T/claude.json"
modifier_cases "claude settings.json" "sh $SRC/dot_claude/modify_settings.json" "$T/claude.json" \
  "jq '.advisorModel=\"opus\" | .allowedMcpServers += [{\"serverName\":\"local\"}] | .hooks.PreToolUse += [{\"matcher\":\"Bash\",\"hooks\":[{\"type\":\"command\",\"command\":\"~/.claude/hooks/mine.sh\"}]}]'" \
  "jq '.statusLine.command=\"x\" | .enabledPlugins[\"github@claude-plugins-official\"]=false'" \
  "jq -e '.statusLine.command==\"~/.claude/statusline.sh\" and .enabledPlugins[\"github@claude-plugins-official\"]==true'" \
  "jq -e '.advisorModel==\"opus\" and (.allowedMcpServers|length)==8 and (.hooks.PreToolUse|length)==4'"

# --- ~/.config/zed/settings.json (JSONC) --------------------------------------
python3 "$SRC/dot_config/zed/modify_settings.json" < /dev/null > "$T/zed.json"
printf '// comment\n' | cat - "$T/zed.json" | sed 's/^}$/,}/' > "$T/zedc.json"   # comment + trailing comma
python3 "$SRC/dot_config/zed/modify_settings.json" < "$T/zedc.json" > "$T/zedc2.json"
modifier_cases "zed settings.json" "python3 $SRC/dot_config/zed/modify_settings.json" "$T/zedc2.json" \
  "sed 's|^{|{\n  \"vim_mode\": true, // mine|'" \
  "sed 's/\"ui_font_size\": 16/\"ui_font_size\": 20/'" \
  "jq -e '.ui_font_size==16'" "jq -e '.vim_mode==true'"

# --- ~/.agents/.skill-lock.json ---------------------------------------------
render "$SRC/dot_agents/modify_dot_skill-lock.json.tmpl" "$T/lock.sh"
sh "$T/lock.sh" < /dev/null > "$T/lock.json"
modifier_cases "skill lock" "sh $T/lock.sh" "$T/lock.json" \
  "jq '.skills.mine={\"source\":\"x/y\"}'" "jq 'del(.skills.archify)'" \
  "jq -e '.skills.archify.source==\"archify.si\"'" "jq -e '.skills.mine.source==\"x/y\"'"

# --- owned regions: ~/.zshenv, ~/.zshrc, ~/.config/git/ignore -----------------
for m in modify_dot_zshenv.tmpl modify_dot_zshrc.tmpl dot_config/git/modify_ignore.tmpl; do
  render "$SRC/$m" "$T/r.py"
  printf 'export MINE=1\n' | python3 "$T/r.py" > "$T/r.txt"
  modifier_cases "region: $m" "python3 $T/r.py" "$T/r.txt" \
    "cat - <(echo 'export MORE=2')" \
    "awk 'f==0 && /chezmoi:portable/ {print; print \"# drift\"; f=1; next} {print}'" \
    "! grep -q '^# drift' " "grep -q '^export MORE=2'"
  check "unpaired begin marker fails loudly" "! printf '# >>> chezmoi:portable\nx\n' | python3 $T/r.py"
done

# --- ~/.gitconfig -------------------------------------------------------------
render "$SRC/modify_dot_gitconfig.tmpl" "$T/git.sh"
printf '[user]\n\tname = me\n' | sh "$T/git.sh" > "$T/gc"
modifier_cases "gitconfig" "sh $T/git.sh" "$T/gc" \
  "cat - <(printf '[alias]\n\tco = checkout\n')" \
  "cat - <(printf '[filter \"lfs\"]\n\trequired = false\n[core]\n\texcludesfile = ~/x\n')" \
  "test \"\$(git config -f $T/o filter.lfs.required)\" = true && ! git config -f $T/o core.excludesfile && true" \
  "git config -f $T/o alias.co >/dev/null && true"

# --- one-time release (synthetic old-machine fixture) ------------------------
echo "release (run_once_before_20261211)"
H="$T/home"; mkdir -p "$H/.claude/hooks" "$H/.agents/skills/grill-me" "$H/.agents/skills/code-review-mp" "$H/.codex"
git -C "$REPO" show 3f8f7b8:dot_agents/skills/grill-me/SKILL.md > "$H/.agents/skills/grill-me/SKILL.md"
{ git -C "$REPO" show 3f8f7b8:dot_agents/skills/code-review-mp/SKILL.md; echo edited; } > "$H/.agents/skills/code-review-mp/SKILL.md"
git -C "$REPO" show 1aab978^:dot_claude/hooks/executable_dispatch-model-choice.sh > "$H/.claude/hooks/dispatch-model-choice.sh"
printf '{"alwaysThinkingEnabled": true, "permissionMode": "plan"}\n' > "$H/.claude/settings.json"
printf '# chezmoi-managed: portable Codex defaults\napprovals_reviewer = "user"\n\n[features]\nhooks = true\nmemories = true\n\n[tui]\nstatus_line_use_colors = true\n' > "$H/.codex/config.toml"
HOME="$H" python3 "$SRC/run_once_before_20261211-release-retired-ownership.py" >/dev/null
check "unchanged chezmoi file is removed" "test ! -e $H/.agents/skills/grill-me"
check "user-edited file is kept" "test -f $H/.agents/skills/code-review-mp/SKILL.md"
check "retired hook is removed" "test ! -e $H/.claude/hooks/dispatch-model-choice.sh"
check "settings: chezmoi value released, user value kept" "jq -e '(has(\"alwaysThinkingEnabled\")|not) and .permissionMode==\"plan\"' $H/.claude/settings.json"
check "codex: owned lines released, user value + hooks + memory kept" "! grep -q 'chezmoi-managed\|status_line_use_colors\|^\[tui\]' $H/.codex/config.toml && grep -q 'approvals_reviewer = \"user\"' $H/.codex/config.toml && grep -q 'hooks = true' $H/.codex/config.toml && grep -q 'memories = true' $H/.codex/config.toml"
cp -R "$H" "$T/home2"; HOME="$H" python3 "$SRC/run_once_before_20261211-release-retired-ownership.py" >/dev/null
check "second run is a no-op" "diff -r $H $T/home2"

# --- end-to-end chezmoi apply in a throwaway HOME ----------------------------
echo "end-to-end apply"
E="$T/e2e"; mkdir -p "$E/bin"; printf '#!/bin/sh\nexit 0\n' > "$E/bin/npx"; chmod +x "$E/bin/npx"
printf 'export MINE=1\n' > "$E/.zshrc"
cz(){ HOME="$E" PATH="$E/bin:$PATH" chezmoi --source "$REPO" --exclude=externals --no-tty "$@" < /dev/null; }
check "first apply succeeds without prompting" "cz apply"
jq '.statusLine.command="x" | .advisorModel="opus"' "$E/.claude/settings.json" > "$T/s" && mv "$T/s" "$E/.claude/settings.json"
echo 'export MORE=2' >> "$E/.zshrc"
check "re-apply after owned + peripheral edits succeeds" "cz apply"
check "owned value restored" "jq -e '.statusLine.command==\"~/.claude/statusline.sh\" and .advisorModel==\"opus\"' $E/.claude/settings.json"
check "peripheral shell lines kept" "grep -q '^export MINE=1' $E/.zshrc && grep -q '^export MORE=2' $E/.zshrc"
check "status is clean apart from run scripts" "test -z \"\$(cz status | grep -v '^ R ')\""

echo; [ "$fails" -eq 0 ] && echo "all passed" || { echo "$fails failed"; exit 1; }
