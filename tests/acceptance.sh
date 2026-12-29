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
render "$SRC/dot_claude/modify_settings.json.tmpl" "$T/claude.sh"
sh "$T/claude.sh" < /dev/null > "$T/claude.json"
modifier_cases "claude settings.json" "sh $T/claude.sh" "$T/claude.json" \
  "jq '.spinnerTipsEnabled=false | .enabledPlugins[\"mine@local\"]=true | .extraKnownMarketplaces[\"mine\"].source={\"source\":\"github\",\"repo\":\"me/mine\"} | .allowedMcpServers += [{\"serverName\":\"local\"}] | .hooks.PreToolUse += [{\"matcher\":\"Bash\",\"hooks\":[{\"type\":\"command\",\"command\":\"~/.claude/hooks/mine.sh\"}]}]'" \
  "jq '.statusLine.command=\"x\" | .advisorModel=\"opus\" | .enabledPlugins[\"typescript-lsp@claude-plugins-official\"]=false | .enabledPlugins[\"gopls-lsp@claude-plugins-official\"]=false | .enabledPlugins[\"atlassian@claude-plugins-official\"]=false | .enabledPlugins[\"php-lsp@claude-plugins-official\"]=true'" \
  "jq -e '.statusLine.command==\"~/.claude/statusline.sh\" and .advisorModel==\"fable\" and .enabledPlugins[\"typescript-lsp@claude-plugins-official\"]==true and .enabledPlugins[\"gopls-lsp@claude-plugins-official\"]==true and .enabledPlugins[\"atlassian@claude-plugins-official\"]==true and .enabledPlugins[\"php-lsp@claude-plugins-official\"]==false'" \
  "jq -e '.spinnerTipsEnabled==false and .enabledPlugins[\"mine@local\"]==true and .extraKnownMarketplaces[\"mine\"].source.repo==\"me/mine\" and (.allowedMcpServers|map(select(.serverName==\"local\"))|length)==1 and (.hooks.PreToolUse|length)==4'"

check "connector allowlist entries are not owned: a removed Slack entry stays removed" \
  "jq '.allowedMcpServers=[{\"serverUrl\":\"https://mcp.slack.com/mcp\"}]' $T/claude.json | sh $T/claude.sh | jq -e '(.allowedMcpServers|map(.serverUrl // .serverName)|sort)==[\"dbhub\",\"https://api.githubcopilot.com/mcp/\",\"https://mcp.atlassian.com/v2/mcp\",\"https://mcp.datadoghq.com/v1/mcp\",\"https://mcp.slack.com/mcp\"]' >/dev/null && jq '.allowedMcpServers=[]' $T/claude.json | sh $T/claude.sh | jq -e '.allowedMcpServers|map(.serverUrl)|index(\"https://mcp.slack.com/mcp\")==null' >/dev/null"

check "Datadog: connector denied, plugin site set, plugin off at user level; other denies and env kept" \
  "jq '.deniedMcpServers=[{\"serverName\":\"x\"}] | .env={\"A\":\"1\",\"DD_MCP_DOMAIN\":\"other\"} | .enabledPlugins[\"datadog@claude-plugins-official\"]=true' $T/claude.json | sh $T/claude.sh | jq -e '.deniedMcpServers==[{\"serverName\":\"x\"},{\"serverName\":\"claude.ai Datadog\"}] and .env==({\"A\":\"1\",\"DD_MCP_DOMAIN\":\"mcp.datadoghq.com\"}) and .enabledPlugins[\"datadog@claude-plugins-official\"]==false' >/dev/null"

# --- ~/.codex/hooks.json ----------------------------------------------------
codex_hooks="sh $SRC/dot_codex/modify_hooks.json"
zeroops='{"hooks":{"SessionStart":[{"matcher":"startup","hooks":[{"type":"command","command":"~/.zeroops/session-start"}]}]}}'
printf '%s
' "$zeroops" | $codex_hooks > "$T/codex.json"
modifier_cases "codex hooks.json" "$codex_hooks" "$T/codex.json" \
  "jq '.hooks.PreToolUse[0].hooks += [{\"type\":\"command\",\"command\":\"my-hook\"}] | .description=\"local\"'" \
  "jq '.hooks.PreToolUse[0].matcher=\"Bash\" | del(.hooks.PreToolUse[1])'" \
  "jq -e 'any(.hooks.PreToolUse[]; .matcher==\"^apply_patch$\" and any(.hooks[]; .command==\"~/.claude/hooks/chezmoi-guard.sh\")) and any(.hooks.PreToolUse[].hooks[]; .command==\"~/.claude/hooks/gh-comment-attribution.sh codex\")'" \
  "jq -e --argjson zeroops '$zeroops' '.hooks.SessionStart==\$zeroops.hooks.SessionStart and .description==\"local\" and any(.hooks.PreToolUse[]; .matcher==\"Bash\" and any(.hooks[]; .command==\"my-hook\"))'"
check "missing hooks file gets both handlers" "$codex_hooks < /dev/null | jq -e '.hooks.PreToolUse | length == 2'"
check "blank hooks file gets both handlers" "printf ' \\n' | $codex_hooks | jq -e '.hooks.PreToolUse | length == 2'"

# --- ~/.codex/config.toml (TOML with ZeroOps's marker block) ------------------
render "$SRC/dot_codex/modify_private_config.toml.tmpl" "$T/cfg.py"
cfg="python3 $T/cfg.py"
toml(){ python3 -c 'import sys,tomllib; d=tomllib.load(open(sys.argv[2],"rb")); sys.exit(0 if eval(sys.argv[1]) else 1)' "$1" "$2"; }
fake_zeroops=$'# ZEROOPS-BEGIN - managed by zeroops install. Do not edit by hand.\n[otel]\nexporter = { token = "FAKE" }\n'
printf '[features]\nhooks = true\n\n[marketplaces.mine]\nsource_type = "git"\nsource = "git@example.com:me/mine.git"\n\n%s[plugins."github@openai-curated-remote"]\nenabled = true\n# ZEROOPS-END' "$fake_zeroops" > "$T/cfg-in"
$cfg < "$T/cfg-in" > "$T/cfg.toml"
check "owned table inside the ZeroOps markers is moved out" \
  "awk '/ZEROOPS-BEGIN/{z=1} /github@openai-curated-remote/{print z+0}' $T/cfg.toml | grep -qx 0 && test \$(grep -c github@openai-curated-remote $T/cfg.toml) -eq 1"
check "ZeroOps block and its missing final newline are kept" "tail -c 13 $T/cfg.toml | grep -qx '# ZEROOPS-END' && grep -q 'token = \"FAKE\"' $T/cfg.toml"
modifier_cases "codex config.toml" "$cfg" "$T/cfg.toml" \
  "awk 'NR==1{print \"model = \\\"gpt\\\"\"} {print} /^\\[plugins._default\\]/{print \"note = \\\"mine\\\"\"}'" \
  "sed -e 's/^enabled = false/enabled = true/'" \
  "toml 'd[\"plugins\"][\"_default\"][\"enabled\"] is False and d[\"apps\"][\"_default\"][\"enabled\"] is False'" \
  "toml 'd[\"model\"]==\"gpt\" and d[\"plugins\"][\"_default\"][\"note\"]==\"mine\" and d[\"otel\"][\"exporter\"][\"token\"]==\"FAKE\" and d[\"marketplaces\"][\"mine\"][\"source\"]==\"git@example.com:me/mine.git\"'"
check "missing config gets the owned tables" "$cfg < /dev/null > $T/cfg-new && toml 'd[\"plugins\"][\"github@openai-curated-remote\"][\"enabled\"] is True and d[\"apps\"][\"_default\"][\"enabled\"] is False and d[\"apps\"][\"connector_76869538009648d5b282a4bb21c3d157\"][\"enabled\"] is True' $T/cfg-new"
python3 - "$T/cfg.toml" > "$T/cfg-app" <<'PY'
import sys
lines = open(sys.argv[1]).read().split("\n")
at = next(i for i, l in enumerate(lines) if l.replace('"', '').startswith('[apps.connector_76869538009648d5b282a4bb21c3d157]'))
lines[at + 1] = "enabled = false"
print("\n".join(lines) + '\n[apps."asdk_app_datadog"]\nenabled = true')
PY
$cfg < "$T/cfg-app" > "$T/cfg-app2"
check "an owned app switched off is turned back on" "toml 'd[\"apps\"][\"connector_76869538009648d5b282a4bb21c3d157\"][\"enabled\"] is True' $T/cfg-app2 && ! toml 'd[\"apps\"][\"connector_76869538009648d5b282a4bb21c3d157\"][\"enabled\"] is True' $T/cfg-app"
check "an app turned on outside the allowlist is kept" "toml 'd[\"apps\"][\"asdk_app_datadog\"][\"enabled\"] is True' $T/cfg-app2"
check "missing config gets the owned MCP server" "toml 'd[\"mcp_servers\"][\"dbhub\"][\"args\"]==[] and d[\"mcp_servers\"][\"dbhub\"][\"command\"].endswith(\"/.local/bin/dbhub\")' $T/cfg-new"
# Codex's own `codex mcp add` writes the table inside the ZeroOps markers, with an env subtable.
printf '%s[mcp_servers.dbhub]\ncommand = "x"\nargs = ["prod"]\n\n[mcp_servers.dbhub.env]\nA = "1"\n# ZEROOPS-END\n' "$fake_zeroops" > "$T/cfg-mcp"
$cfg < "$T/cfg-mcp" > "$T/cfg-mcp2"
check "an MCP server written inside the ZeroOps markers is moved out and repaired" \
  "toml 'd[\"mcp_servers\"][\"dbhub\"][\"args\"]==[] and d[\"mcp_servers\"][\"dbhub\"][\"command\"].endswith(\"/.local/bin/dbhub\")' $T/cfg-mcp2 && awk '/ZEROOPS-BEGIN/{z=1} /^\[mcp_servers.dbhub\]/{print z+0}' $T/cfg-mcp2 | grep -qx 0"
check "an MCP server's env subtable is kept" "toml 'd[\"mcp_servers\"][\"dbhub\"][\"env\"]=={\"A\":\"1\"}' $T/cfg-mcp2 && $cfg < $T/cfg-mcp2 | cmp -s - $T/cfg-mcp2"
check "an owned value spread over several lines fails loudly, without a traceback" \
  "printf '[mcp_servers.dbhub]\ncommand = \"x\"\nargs = [\n  \"prod\",\n]\n' | $cfg 2> $T/err; test \$? -ne 0 && grep -q 'fix ~/.codex/config.toml by hand' $T/err && ! grep -q Traceback $T/err"
check "unparseable config fails loudly" "! printf '[a]\nx = 1\n[a]\n' | $cfg"
check "unpaired ZeroOps marker fails loudly" "! printf '# ZEROOPS-BEGIN\n[otel]\n' | $cfg"

# --- Claude user-scope MCP servers (claude CLI stubbed on a throwaway HOME) ---
echo "claude MCP servers script"
render "$SRC/run_after_mcp-servers.sh.tmpl" "$T/mcp.sh"
M="$T/mcp"; mkdir -p "$M/bin"
# Stub `claude mcp add-json|remove --scope user`: edit ~/.claude.json the way the CLI does, and log the call.
cat > "$M/bin/claude" <<'SH'
#!/bin/sh
echo "$2 $5" >> "$HOME/claude.log"
f="$HOME/.claude.json"; [ -f "$f" ] || echo '{}' > "$f"
case "$2" in
  add-json)
    if [ "$6" = - ]; then value=$(cat); else value=$6; fi
    if [ -f "$HOME/fail-once" ]; then rm "$HOME/fail-once"; exit 1; fi
    jq --arg n "$5" --argjson v "$value" '.mcpServers[$n]=$v' "$f" > "$f.t" ;;
  remove)   jq --arg n "$5" 'del(.mcpServers[$n])' "$f" > "$f.t" ;;
esac && mv "$f.t" "$f"
SH
chmod +x "$M/bin/claude"
mc(){ rm -f "$M/claude.log"; HOME="$M" PATH="$M/bin:$PATH" bash "$T/mcp.sh"; }
printf '{"numStartups": 3, "mcpServers": {"mine": {"type": "stdio", "command": "x"}}}' > "$M/.claude.json"
mc; check "missing servers are added through the CLI" "jq -e '.mcpServers.dbhub | .type==\"stdio\" and .args==[] and (.command|endswith(\"/.local/bin/dbhub\"))' $M/.claude.json"
check "other servers and app state are kept" "jq -e '.numStartups==3 and .mcpServers.mine.command==\"x\"' $M/.claude.json"
jq '.mcpServers.dbhub.env={"A":"1"} | .numStartups=4' "$M/.claude.json" > "$M/c" && mv "$M/c" "$M/.claude.json"
cp "$M/.claude.json" "$M/before"; mc
check "conforming entries (extra env, app changes) cause no CLI call" "test ! -e $M/claude.log && cmp -s $M/before $M/.claude.json"
jq '.mcpServers.dbhub.args=["x"]' "$M/.claude.json" > "$M/c" && mv "$M/c" "$M/.claude.json"; mc
check "a drifted entry alone is replaced, keeping its other keys (env)" "test \"\$(cat $M/claude.log | tr '\n' ' ')\" = 'remove dbhub add-json dbhub ' && jq -e '.mcpServers.dbhub.args==[] and .mcpServers.dbhub.env=={\"A\":\"1\"}' $M/.claude.json"
mc; check "the repair is idempotent" "test ! -e $M/claude.log"
rm "$M/.claude.json"; mc
check "no ~/.claude.json yet: the CLI creates it" "jq -e '.mcpServers|keys==[\"dbhub\",\"github\"]' $M/.claude.json"
check "GitHub uses the official HTTP server and a helper without a static credential" \
  "jq -e '.mcpServers.github | .type==\"http\" and .url==\"https://api.githubcopilot.com/mcp/\" and (.headersHelper|length)>0 and (has(\"headers\")|not)' $M/.claude.json"
jq '.mcpServers.github |= (.headersHelper="old" | .headers={"X-Mine":"yes"})' "$M/.claude.json" > "$M/c" && mv "$M/c" "$M/.claude.json"
cp "$M/.claude.json" "$M/before"; touch "$M/fail-once"
check "a failed replacement restores the previous server and reports failure" \
  "! mc && jq -e --slurpfile before $M/before '.==\$before[0]' $M/.claude.json"
mc
check "repair keeps extra GitHub headers and leaves dbhub alone" \
  "jq -e '.mcpServers.github | .headersHelper!=\"old\" and .headers=={\"X-Mine\":\"yes\"}' $M/.claude.json && test \"\$(cat $M/claude.log | tr '\\n' ' ')\" = 'remove github add-json github '"
mc; check "repaired GitHub server makes no further CLI calls" "test ! -e $M/claude.log"

# Run the configured helper with fake credentials, including a rotation between calls.
mkdir -p "$M/.local/bin"
render "$SRC/dot_local/bin/executable_github-mcp-headers.tmpl" "$M/.local/bin/github-mcp-headers"
cat > "$M/bin/gh" <<'SH'
#!/bin/sh
[ "$*" = "auth token --hostname github.com" ] || exit 1
cat "$HOME/token"
SH
chmod +x "$M/bin/gh" "$M/.local/bin/github-mcp-headers"
helper=$(jq -r '.mcpServers.github.headersHelper' "$M/.claude.json")
url=$(jq -r '.mcpServers.github.url' "$M/.claude.json")
headers() { HOME="$M" PATH="$M/bin:$PATH" CLAUDE_CODE_MCP_SERVER_URL="${1:-$url}" sh -c "$helper"; }
echo first > "$M/token"
check "GitHub header uses gh" "headers | jq -e '.=={Authorization:\"Bearer first\"}'"
echo second > "$M/token"
check "the same helper picks up a new credential" "headers | jq -e '.=={Authorization:\"Bearer second\"}'"
check "a different destination receives no header" "! headers https://example.org/ > $M/out && test ! -s $M/out"
: > "$M/token"
check "empty token fails closed" "! headers > $M/out && test ! -s $M/out"
rm "$M/token"
check "signed-out gh emits no header" "! headers > $M/out && test ! -s $M/out"

# --- dbhub command (security, node and npx stubbed on a throwaway HOME) -------
echo "dbhub command"
W="$T/w"; mkdir -p "$W/bin" "$W/old" "$W/project"
# Stub `security`: one file per (service, account); `-i` reads one command from stdin.
# Every invocation's arguments are logged, to prove no value is ever passed as one.
cat > "$W/bin/security" <<'PY'
#!/usr/bin/env python3
import os, shlex, sys
from pathlib import Path
home = Path(os.environ["HOME"]); store = home / "kc"; store.mkdir(exist_ok=True)
args = sys.argv[1:]
with open(home / "security.log", "a") as log:
    log.write(" ".join(args) + "\n")
if args == ["-i"]:
    args = shlex.split(sys.stdin.readline())
opts, i = {}, 1
while i < len(args):
    if args[i] in ("-s", "-a", "-l", "-w") and i + 1 < len(args):
        opts[args[i]] = args[i + 1]; i += 2
    else:
        i += 1
item = store / f"{opts.get('-s')}@{opts.get('-a')}"
if args[0] == "add-generic-password":
    item.write_text(opts["-w"])
elif not item.exists():
    sys.exit(44)
elif args[0] == "find-generic-password":
    print(item.read_text())
elif args[0] == "delete-generic-password":
    item.unlink()
PY
printf '#!/bin/sh\necho v22.11.0\n' > "$W/bin/node"
printf '#!/bin/sh\npwd -P > "$HOME/npx.pwd"; echo "$@" > "$HOME/npx.args"; env | grep "^DBHUB_" | sort > "$HOME/npx.env"\n' > "$W/bin/npx"
printf '#!/bin/sh\necho v20.18.0\n' > "$W/old/node"
printf '#!/bin/sh\ntouch "$HOME/old-npx-used"\n' > "$W/old/npx"
chmod +x "$W/bin/"* "$W/old/"*
printf 'READONLY=true\n' > "$W/project/.env"
dbh(){ HOME="$W" PATH="$W/bin:$PATH" /usr/bin/python3 "$SRC/dot_local/bin/executable_dbhub" "$@"; }
gen="$W/.config/dbhub/dbhub.toml"
gentoml(){ python3 -c 'import sys,tomllib; d=tomllib.load(open(sys.argv[2],"rb")); sys.exit(0 if eval(sys.argv[1]) else 1)' "$1" "$gen"; }
check "an unknown command shows the usage" "! dbh frob 2> $T/err && grep -q 'usage: dbhub' $T/err"
check "serving with no database fails and names the setup command" "! dbh 2> $T/err && grep -q 'dbhub setup NAME' $T/err"
check "a name outside lowercase letters, digits and _ is refused" "! printf 'mysql\n' | dbh setup Bad-Name 2>/dev/null && test -z \"\$(ls $W/kc)\""
pw='p@ss "q" \x $(touch '"$W"'/pwned) 한글'
printf 'mysql\ndb.internal\n\nshop\nme\n%s\n\nDev MySQL "quoted", needs WARP\nread-write\n' "$pw" | dbh setup mysql_dev 2>/dev/null
printf 'mysql\nprod.internal\n3307\nshop\nreader\nprodpw\nrequire\n\n\n' | dbh setup mysql_prod 2> $T/setup-err
check "setup explains what a description should and should not hold" "grep -q 'what the data is' $T/setup-err && grep -q 'Leave out' $T/setup-err"
check "setup writes only to the Keychain" "test -s $W/kc/dbhub-mysql_dev@dbhub && test -s $W/kc/dbhub@databases && test ! -e $W/.config/dbhub"
check "no value ever appears in a process's arguments" "! grep -q -e db.internal -e prod.internal -e shop -e reader -e prodpw -e p@ss -e WARP $W/security.log"
check "list shows names, types, modes and descriptions, never connection values" \
  "dbh list > $T/out && grep -qxF \"\$(printf 'mysql_dev\tmysql\tread-write\tDev MySQL \"quoted\", needs WARP')\" $T/out && grep -qxF \"\$(printf 'mysql_prod\tmysql\tread-only\t')\" $T/out && ! grep -q -e db.internal -e shop $T/out"
(cd "$W/project" && dbh)
check "serve generates a private config with placeholders only" \
  "test \"\$(stat -f %Lp $gen)\" = 600 && ! grep -q -e db.internal -e prod.internal -e shop -e reader -e prodpw -e p@ss $gen && grep -qx 'host = \"\${DBHUB_MYSQL_DEV_HOST}\"' $gen"
check "every database states read-only explicitly: dev writable by choice, prod read-only by default" \
  "gentoml '[s[\"id\"] for s in d[\"sources\"]]==[\"mysql_dev\",\"mysql_prod\"] and {(t[\"source\"],t[\"name\"]):t.get(\"readonly\") for t in d[\"tools\"]}=={(\"mysql_dev\",\"execute_sql\"):False,(\"mysql_dev\",\"search_objects\"):None,(\"mysql_prod\",\"execute_sql\"):True,(\"mysql_prod\",\"search_objects\"):None}'"
check "descriptions are escaped, optional, and sslmode is set only where chosen" \
  "gentoml 'd[\"sources\"][0][\"description\"]==\"Dev MySQL \\\"quoted\\\", needs WARP\" and \"description\" not in d[\"sources\"][1] and \"sslmode\" not in d[\"sources\"][0] and d[\"sources\"][1][\"sslmode\"]==\"require\" and all(s[\"lazy\"] for s in d[\"sources\"])'"
check "serve passes every value exactly, never executing one" \
  "test ! -e $W/pwned && grep -qx 'DBHUB_MYSQL_DEV_HOST=db.internal' $W/npx.env && grep -qx 'DBHUB_MYSQL_DEV_PORT=3306' $W/npx.env && grep -qx 'DBHUB_MYSQL_DEV_DATABASE=shop' $W/npx.env && grep -qx 'DBHUB_MYSQL_DEV_USER=me' $W/npx.env && grep -qxF \"DBHUB_MYSQL_DEV_PASSWORD=\$pw\" $W/npx.env && grep -qx 'DBHUB_MYSQL_PROD_PORT=3307' $W/npx.env"
check "serve starts the latest DBHub from the config folder, away from a project's .env" \
  "test \"\$(cat $W/npx.args)\" = '-y @bytebase/dbhub@latest --transport stdio --config $gen' && test \"\$(cat $W/npx.pwd)\" = \"\$(cd $W/.config/dbhub && pwd -P)\""
rm "$W/npx.args"; HOME="$W" PATH="$W/old:$W/bin:$PATH" /usr/bin/python3 "$SRC/dot_local/bin/executable_dbhub"
check "a Node.js older than 22.5 on PATH is skipped" "test -e $W/npx.args && test ! -e $W/old-npx-used"
check "runs on macOS's own Python, which the command names directly" "head -1 $SRC/dot_local/bin/executable_dbhub | grep -qx '#!/usr/bin/python3'"
printf '\n\n\n\n\n\n\n\n\n' | dbh setup mysql_dev 2>/dev/null; dbh
check "re-running setup keeps every earlier answer, including the password and read-write" \
  "grep -qxF \"DBHUB_MYSQL_DEV_PASSWORD=\$pw\" $W/npx.env && grep -qx 'DBHUB_MYSQL_DEV_HOST=db.internal' $W/npx.env && gentoml '[t.get(\"readonly\") for t in d[\"tools\"] if t[\"source\"]==\"mysql_dev\" and t[\"name\"]==\"execute_sql\"]==[False]'"
# A real terminal under a Korean locale: Backspace after Korean characters must erase
# whole characters, both in what is stored and on screen (each takes two columns),
# in the answers and in the hidden password alike.
cat > "$W/pty-setup.py" <<'PY'
import json, os, pty, select, sys, time
import unicodedata

def screen(data):
    """Rows of a terminal after `data`: wide (Korean) characters take two cells, and
    overwriting either half of one blanks the other half, as real terminals do."""
    rows, row, col = [[]], 0, 0

    def put(ch, width):
        nonlocal col
        line = rows[row]
        line.extend([" "] * (col + width + 1 - len(line)))
        for k in range(col, col + width):
            if line[k] == "" and k > 0:
                line[k - 1] = " "
            if line[k + 1] == "":
                line[k + 1] = " "
        line[col] = ch
        for k in range(col + 1, col + width):
            line[k] = ""
        col += width

    text, i = data.decode("utf-8", "replace"), 0
    while i < len(text):
        c = text[i]
        if c == "\x1b" and text[i + 1:i + 2] == "[":
            j = i + 2
            while j < len(text) and not "@" <= text[j] <= "~":
                j += 1
            n = int(text[i + 2:j]) if text[i + 2:j].isdigit() else 1
            if text[j:j + 1] == "K":
                del rows[row][col:]
            elif text[j:j + 1] == "D":
                col = max(0, col - n)
            elif text[j:j + 1] == "C":
                col += n
            i = j + 1
            continue
        if c == "\b":
            col = max(0, col - 1)
        elif c == "\r":
            col = 0
        elif c == "\n":
            row += 1
            if row == len(rows):
                rows.append([])
        elif c >= " ":
            put(c, 2 if unicodedata.east_asian_width(c) in "WF" else 1)
        i += 1
    return ["".join(line).rstrip() for line in rows]


dbhub, home = sys.argv[1], sys.argv[2]
answers = ["mysql", "ko.internal", "", "shop", "me", "비밀\x7f번", "",
           "한글데이터\x7f\x7f\x7f\x7f국 데이터", ""]
pid, fd = pty.fork()
if pid == 0:
    os.execv("/usr/bin/python3", ["/usr/bin/python3", dbhub, "setup", "ko_db"])
log, deadline = b"", time.time() + 20

def read_some():
    global log
    if select.select([fd], [], [], 0.2)[0]:
        try:
            chunk = os.read(fd, 4096)
        except OSError:
            return False
        log += chunk
        return bool(chunk)
    return True

for answer in answers:
    start = len(log)
    while not log[start:].rstrip(b" ").endswith(b":") and time.time() < deadline:
        read_some()
    os.write(fd, answer.encode() + b"\r")
while time.time() < deadline and read_some():
    if os.waitpid(pid, os.WNOHANG)[0]:
        break
item = open(os.path.join(home, "kc", "dbhub-ko_db@dbhub")).read().strip()
db = json.loads(bytes.fromhex(item).decode())
stored = (db["description"], db["password"]) == ("한국 데이터", "비번")
shown = "description: 한국 데이터" in screen(log)
print("stored:", stored, "shown:", shown)
sys.exit(0 if stored and shown else 1)
PY
check "without gum, on a terminal, Backspace erases whole Korean characters, on screen and in the password" \
  "HOME=$W PATH=$W/bin:/usr/bin:/bin LANG=ko_KR.UTF-8 python3 $W/pty-setup.py $SRC/dot_local/bin/executable_dbhub $W"
dbh remove ko_db 2>/dev/null
check "an answer that is not valid UTF-8 is refused, without a traceback" \
  "! printf 'mysql\n\377\376\n' | LANG=ko_KR.UTF-8 dbh setup bad_db 2> $T/err && grep -q 'not valid UTF-8' $T/err && ! grep -q Traceback $T/err && test ! -e $W/kc/dbhub-bad_db@dbhub"
# With gum on PATH and a terminal, setup asks through gum. A stand-in gum replays
# answers from $HOME/gum-answers and logs its arguments and stdin.
mkdir -p "$W/gumbin"
cat > "$W/gumbin/gum" <<'PY'
#!/usr/bin/python3
import json, os, sys
home = os.environ["HOME"]
prefill = "" if sys.stdin.isatty() else sys.stdin.read()
with open(os.path.join(home, "gum.log"), "a") as log:
    log.write(json.dumps({"args": sys.argv[1:], "stdin": prefill}, ensure_ascii=False) + "\n")
with open(os.path.join(home, "gum-answers")) as f:
    answers = json.load(f)
answer = answers.pop(0)
with open(os.path.join(home, "gum-answers"), "w") as f:
    json.dump(answers, f)
if isinstance(answer, int):
    sys.exit(answer)
print(prefill if answer == "=" else answer)
PY
cat > "$W/in-pty.py" <<'PY'
import os, pty, sys
pid, fd = pty.fork()
if pid == 0:
    os.execvp(sys.argv[1], sys.argv[1:])
while True:
    try:
        if not os.read(fd, 4096):
            break
    except OSError:
        break
sys.exit(os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1]) if hasattr(os, "waitstatus_to_exitcode") else os.waitpid(pid, 0)[1] >> 8)
PY
chmod +x "$W/gumbin/gum"
gumsetup(){ printf '%s' "$1" > "$W/gum-answers"; rm -f "$W/gum.log"; HOME="$W" PATH="$W/gumbin:$W/bin:/usr/bin:/bin" /usr/bin/python3 "$W/in-pty.py" /usr/bin/python3 "$SRC/dot_local/bin/executable_dbhub" setup "$2"; }
item(){ /usr/bin/python3 -c 'import json,sys; print(json.dumps(json.loads(bytes.fromhex(open(sys.argv[1]).read().strip()).decode()), ensure_ascii=False, sort_keys=True))' "$W/kc/dbhub-$1@dbhub"; }
gumsetup '["postgres","pg.internal","=","an","u","비번","require","한국 데이터","read-only"]' pg_gum
check "with gum, setup stores every answer, Korean included" \
  "item pg_gum | jq -e '.type==\"postgres\" and .host==\"pg.internal\" and .port==5432 and .database==\"an\" and .user==\"u\" and .password==\"비번\" and .sslmode==\"require\" and .description==\"한국 데이터\" and .readonly==true'"
check "with gum, the default port is prefilled on stdin and no value is ever an argument" \
  "grep -F '\"stdin\": \"5432\"' $W/gum.log >/dev/null && ! jq -r '.args[]' $W/gum.log | grep -q -e pg.internal -e '^an$' -e '^u$' -e 비번 -e 한국"
gumsetup '["postgres","=","=","=","=","","require","=","read-write"]' pg_gum
check "with gum, rerunning prefills the current values, keeps a blank password and selects the current choices" \
  "item pg_gum | jq -e '.host==\"pg.internal\" and .password==\"비번\" and .description==\"한국 데이터\" and .readonly==false' >/dev/null && grep -F '\"stdin\": \"pg.internal\"' $W/gum.log >/dev/null && jq -e -s '.[0].args | index(\"--selected\") as \$i | .[\$i+1]==\"postgres\"' $W/gum.log >/dev/null && ! jq -r .stdin $W/gum.log | grep -q 비번"
check "with gum, Ctrl-C or Esc cancels setup and stores nothing; Esc never means read-write" \
  "! gumsetup '[130]' gum_new && ! gumsetup '[\"mysql\",\"h\",\"=\",\"d\",\"u\",\"p\",\"\",\"\",1]' gum_new && test ! -e $W/kc/dbhub-gum_new@dbhub"
dbh remove pg_gum 2>/dev/null

check "a missing password with nothing stored is refused" \
  "! printf 'postgres\nh\n\nd\nu\n\n\n\n\n' | dbh setup pg_x 2>/dev/null && test ! -e $W/kc/dbhub-pg_x@dbhub"
printf 'postgres\npg.internal\n\nanalytics\nana\npgpw\n\n\n\n' | dbh setup pg_analytics 2>/dev/null; dbh
check "the port defaults by type and a new database joins the list" \
  "grep -qx 'DBHUB_PG_ANALYTICS_PORT=5432' $W/npx.env && dbh list | cut -f1 | tr '\n' ' ' | grep -qx 'mysql_dev mysql_prod pg_analytics '"
dbh remove pg_analytics 2>/dev/null; dbh
check "remove forgets a database and its Keychain item" \
  "test ! -e $W/kc/dbhub-pg_analytics@dbhub && ! dbh list | grep -q pg_analytics && ! grep -q pg_analytics $gen"
rm "$W/kc/dbhub-mysql_prod@dbhub"
check "a listed database without its Keychain item stops the server and names the fix" "! dbh 2> $T/err && grep -q 'dbhub setup mysql_prod' $T/err"

# --- ~/.config/zed/settings.json (JSONC) --------------------------------------
python3 "$SRC/dot_config/zed/modify_settings.json" < /dev/null > "$T/zed.json"
printf '// comment\n' | cat - "$T/zed.json" | sed 's/^}$/,}/' > "$T/zedc.json"   # comment + trailing comma
python3 "$SRC/dot_config/zed/modify_settings.json" < "$T/zedc.json" > "$T/zedc2.json"
modifier_cases "zed settings.json" "python3 $SRC/dot_config/zed/modify_settings.json" "$T/zedc2.json" \
  "sed 's|^{|{\n  \"vim_mode\": true, // mine|'" \
  "sed 's/\"ui_font_size\": 16/\"ui_font_size\": 20/'" \
  "jq -e '.ui_font_size==16'" "jq -e '.vim_mode==true'"

# --- ~/.gemini/config/skills.json -------------------------------------------
gemini_skills="sh $SRC/dot_gemini/config/modify_skills.json"
$gemini_skills < /dev/null > "$T/gemini-skills.json"
modifier_cases "gemini skills.json" "$gemini_skills" "$T/gemini-skills.json" \
  "jq '.inherits=[{\"path\":\"~/shared/skills.json\"}] | .entries += [{\"path\":\"~/local-skills\"}]'" \
  "jq '.entries = [.entries[] | select(.path != \"~/.agents/skills\")]'" \
  "jq -e 'any(.entries[]; .path==\"~/.agents/skills\")'" \
  "jq -e '.inherits==[{\"path\":\"~/shared/skills.json\"}] and any(.entries[]; .path==\"~/local-skills\")'"
check "gemini skills.json: blank file gets the shared skills entry" \
  "printf ' \n' | $gemini_skills | jq -e '.entries==[{\"path\":\"~/.agents/skills\"}]'"

# --- ~/.gemini/config/mcp_config.json ---------------------------------------
HOME="$T/gm" render "$SRC/dot_gemini/config/modify_private_mcp_config.json.tmpl" "$T/gemini-mcp.sh"
gemini_mcp="sh $T/gemini-mcp.sh"
$gemini_mcp < /dev/null > "$T/gemini-mcp.json"
modifier_cases "gemini mcp_config.json" "$gemini_mcp" "$T/gemini-mcp.json" \
  "jq '.mcpServers.mine={\"serverUrl\":\"https://example.com/mcp\"} | .mcpServers.dbhub.env={\"A\":\"1\"} | .mcpServers.dbhub.disabled=false | .mcpServers.atlassian.disabled=true | .note=\"local\"'" \
  "jq '.mcpServers.dbhub.command=\"x\" | .mcpServers.atlassian.serverUrl=\"https://wrong\"'" \
  "jq -e '.mcpServers.dbhub.command==\"$T/gm/.local/bin/dbhub\" and .mcpServers.atlassian.serverUrl==\"https://mcp.atlassian.com/v2/mcp\"'" \
  "jq -e '.mcpServers.mine.serverUrl==\"https://example.com/mcp\" and .mcpServers.dbhub.env=={\"A\":\"1\"} and .mcpServers.dbhub.disabled==false and .mcpServers.atlassian.disabled==true and .note==\"local\"'"
check "gemini mcp_config.json: empty file gets the two owned servers" \
  "printf '' | $gemini_mcp | jq -e '(.mcpServers | keys) == [\"atlassian\",\"dbhub\"] and (.mcpServers.dbhub | has(\"args\") | not)'"

# --- ~/.gemini/config/config.json -------------------------------------------
gemini_cfg="sh $SRC/dot_gemini/config/modify_private_config.json"
printf '{"userSettings":{"globalPermissionGrants":{"allow":["read_file(/a)"]}}}\n' | $gemini_cfg > "$T/gemini-cfg.json"
modifier_cases "gemini config.json" "$gemini_cfg" "$T/gemini-cfg.json" \
  "jq '.plugins={\"socar-aicc\":{}} | .userSettings.globalPermissionGrants.allow += [\"read_file(/b)\"]'" \
  "jq '.userSettings.globalPermissionGrants.allow = [.userSettings.globalPermissionGrants.allow[] | select(. != \"command(gh)\")]'" \
  "jq -e '.userSettings.globalPermissionGrants.allow | index(\"command(gh)\") != null'" \
  "jq -e '.plugins=={\"socar-aicc\":{}} and (.userSettings.globalPermissionGrants.allow | index(\"read_file(/b)\") != null)'"
check "gemini config.json: empty file stays empty" \
  "test -z \"\$($gemini_cfg < /dev/null)\""

# --- ~/.gemini/config/hooks.json --------------------------------------------
gemini_hooks="sh $SRC/dot_gemini/config/modify_hooks.json"
$gemini_hooks < /dev/null > "$T/gemini-hooks.json"
modifier_cases "gemini hooks.json" "$gemini_hooks" "$T/gemini-hooks.json" \
  "jq '.local={\"PreToolUse\":[{\"matcher\":\"run_command\",\"hooks\":[{\"type\":\"command\",\"command\":\"my-hook\"}]}]}'" \
  "jq 'del(.[\"gh-comment-attribution\"]) | .[\"chezmoi-guard\"].PreToolUse[0].matcher=\"wrong\"'" \
  "jq -e '.\"chezmoi-guard\".PreToolUse[0].matcher==\"write_file|edit_file\" and .\"gh-comment-attribution\".PreToolUse[0].hooks[0].command==\"~/.claude/hooks/gh-comment-attribution.sh antigravity\"'" \
  "jq -e '.local.PreToolUse[0].hooks[0].command==\"my-hook\"'"
check "gemini hooks.json: blank file gets both owned hooks" \
  "printf ' \n' | $gemini_hooks | jq -e 'keys==[\"chezmoi-guard\",\"gh-comment-attribution\"]'"

# --- ~/.t3/userdata/providers/antigravity/*/config/ -------------------------
echo "t3 antigravity script"
TA="$T/t3-agy"; mkdir -p "$TA"
t3_agy() { HOME="$TA" bash "$SRC/run_after_t3-antigravity.sh"; }
check "t3 antigravity: no instances yet is a no-op" "t3_agy && test ! -e $TA/.t3"
mkdir -p "$TA/.t3/userdata/providers/antigravity/inst-a/config" "$TA/.t3/userdata/providers/antigravity/inst-b/config" "$TA/.t3/userdata/providers/antigravity/inst-c/config"
printf '{"plugins":{"swarm":{"enabled":true}}}\n' > "$TA/.t3/userdata/providers/antigravity/inst-a/config/config.json"
chmod 600 "$TA/.t3/userdata/providers/antigravity/inst-a/config/config.json"
printf '{"userSettings":{"globalPermissionGrants":{"allow":["read_file(/a)"]}}}' > "$TA/.t3/userdata/providers/antigravity/inst-b/config/config.json"
chmod 600 "$TA/.t3/userdata/providers/antigravity/inst-b/config/config.json"
printf 'custom\n' > "$TA/.t3/userdata/providers/antigravity/inst-b/config/AGENTS.md"
ln -s /custom/plugins "$TA/.t3/userdata/providers/antigravity/inst-b/config/plugins"
t3_agy
check "t3 antigravity: missing symlinks point to ~/.gemini/config/" \
  "test \"\$(readlink $TA/.t3/userdata/providers/antigravity/inst-a/config/plugins)\" = $TA/.gemini/config/plugins && test \"\$(readlink $TA/.t3/userdata/providers/antigravity/inst-a/config/AGENTS.md)\" = $TA/.gemini/config/AGENTS.md && test \"\$(readlink $TA/.t3/userdata/providers/antigravity/inst-a/config/hooks.json)\" = $TA/.gemini/config/hooks.json && test \"\$(readlink $TA/.t3/userdata/providers/antigravity/inst-b/config/hooks.json)\" = $TA/.gemini/config/hooks.json"
check "t3 antigravity: existing file and symlink are left untouched" \
  "test ! -L $TA/.t3/userdata/providers/antigravity/inst-b/config/AGENTS.md && grep -qx custom $TA/.t3/userdata/providers/antigravity/inst-b/config/AGENTS.md && test \"\$(readlink $TA/.t3/userdata/providers/antigravity/inst-b/config/plugins)\" = /custom/plugins"
check "t3 antigravity: config.json merges command(gh), keeps peripheral keys, mode 0600 and newline style" \
  "jq -e '.plugins.swarm.enabled==true and .userSettings.globalPermissionGrants.allow==[\"command(gh)\"]' $TA/.t3/userdata/providers/antigravity/inst-a/config/config.json && test \"\$(stat -f %Lp $TA/.t3/userdata/providers/antigravity/inst-a/config/config.json)\" = 600 && test \"\$(tail -c 1 $TA/.t3/userdata/providers/antigravity/inst-a/config/config.json | wc -l | tr -d ' ')\" = 1 && jq -e '.userSettings.globalPermissionGrants.allow==[\"read_file(/a)\",\"command(gh)\"]' $TA/.t3/userdata/providers/antigravity/inst-b/config/config.json && test \"\$(stat -f %Lp $TA/.t3/userdata/providers/antigravity/inst-b/config/config.json)\" = 600 && test \"\$(tail -c 1 $TA/.t3/userdata/providers/antigravity/inst-b/config/config.json | wc -l | tr -d ' ')\" = 0"
check "t3 antigravity: missing config.json is not created" \
  "test ! -e $TA/.t3/userdata/providers/antigravity/inst-c/config/config.json"
ino_a=$(stat -f %i "$TA/.t3/userdata/providers/antigravity/inst-a/config/config.json")
cp "$TA/.t3/userdata/providers/antigravity/inst-a/config/config.json" "$TA/a-before.json"
t3_agy
check "t3 antigravity: conforming config.json is untouched on re-run" \
  "test \"\$(stat -f %i $TA/.t3/userdata/providers/antigravity/inst-a/config/config.json)\" = $ino_a && cmp -s $TA/a-before.json $TA/.t3/userdata/providers/antigravity/inst-a/config/config.json"
printf '{invalid\n' > "$TA/.t3/userdata/providers/antigravity/inst-c/config/config.json"
check "t3 antigravity: invalid config.json fails loudly without overwriting" \
  "! t3_agy 2>/dev/null && grep -qx '{invalid' $TA/.t3/userdata/providers/antigravity/inst-c/config/config.json"
rm "$TA/.t3/userdata/providers/antigravity/inst-c/config/config.json"
mkdir -p "$TA/.t3/userdata/providers/antigravity/inst-a/antigravity-acp" "$TA/.t3/userdata/providers/antigravity/inst-b/antigravity-acp"
printf 'existing\n' > "$TA/.t3/userdata/providers/antigravity/inst-b/antigravity-acp/mcp_oauth_tokens.json"
t3_agy
check "t3 antigravity: missing desktop mcp_oauth_tokens.json creates no dangling symlink" \
  "test ! -e $TA/.t3/userdata/providers/antigravity/inst-a/antigravity-acp/mcp_oauth_tokens.json && test ! -L $TA/.t3/userdata/providers/antigravity/inst-a/antigravity-acp/mcp_oauth_tokens.json"
mkdir -p "$TA/.gemini/antigravity"
printf '{}\n' > "$TA/.gemini/antigravity/mcp_oauth_tokens.json"
t3_agy
check "t3 antigravity: mcp_oauth_tokens.json symlinked even when config.json already conforms; existing file untouched" \
  "test \"\$(readlink $TA/.t3/userdata/providers/antigravity/inst-a/antigravity-acp/mcp_oauth_tokens.json)\" = $TA/.gemini/antigravity/mcp_oauth_tokens.json && test ! -L $TA/.t3/userdata/providers/antigravity/inst-b/antigravity-acp/mcp_oauth_tokens.json && grep -qx existing $TA/.t3/userdata/providers/antigravity/inst-b/antigravity-acp/mcp_oauth_tokens.json"

# --- ~/.agents/.skill-lock.json ---------------------------------------------
render "$SRC/dot_agents/modify_dot_skill-lock.json.tmpl" "$T/lock.sh"
sh "$T/lock.sh" < /dev/null > "$T/lock.json"
modifier_cases "skill lock" "sh $T/lock.sh" "$T/lock.json" \
  "jq '.skills.mine={\"source\":\"x/y\"}'" "jq 'del(.skills.archify)'" \
  "jq -e '.skills.archify.source==\"archify.si\"'" "jq -e '.skills.mine.source==\"x/y\"'"

# --- skills install script: reinstall when a pin changes ----------------------
echo "skills install script"
render "$SRC/run_after_npx-skills.sh.tmpl" "$T/skills.sh"
K="$T/skills"; mkdir -p "$K/bin" "$K/.agents/skills" "$K/.claude/skills"
for s in archify archify-pr find-skills obsidian-cli obsidian-markdown; do mkdir -p "$K/.agents/skills/$s"; echo x > "$K/.agents/skills/$s/SKILL.md"; ln -s "../../.agents/skills/$s" "$K/.claude/skills/$s"; done
cp "$T/lock.json" "$K/.agents/.skill-lock.json"
# Stub npx: log the skill; if $NPX_DIGEST is set, record it as the installed archify digest.
cat > "$K/bin/npx" <<'SH'
#!/bin/sh
for a; do case "$prev" in --skill) echo "$a" >> "$HOME/npx.log";; esac; prev=$a; done
if [ -n "${NPX_DIGEST:-}" ]; then jq --arg d "$NPX_DIGEST" '.skills.archify.wellKnownDigest=$d' "$HOME/.agents/.skill-lock.json" > "$HOME/l" && mv "$HOME/l" "$HOME/.agents/.skill-lock.json"; fi
SH
chmod +x "$K/bin/npx"
sk(){ rm -f "$K/npx.log"; HOME="$K" XDG_STATE_HOME="$K/state" PATH="$K/bin:$PATH" bash "$T/skills.sh" 2> "$K/err"; }
sk; check "first run installs every owned skill once (no pin recorded yet)" "LC_ALL=C sort $K/npx.log | tr '\n' ' ' | grep -qx 'archify archify-pr find-skills obsidian-cli obsidian-markdown '"
sk; check "unchanged pins install nothing" "test ! -e $K/npx.log"
jq '.skills.archify.wellKnownDigest="sha256:new"' "$K/.agents/.skill-lock.json" > "$K/l" && mv "$K/l" "$K/.agents/.skill-lock.json"
cp "$K/.agents/.skill-lock.json" "$K/lock-before"
NPX_DIGEST="sha256:newer" sk
check "a changed pin reinstalls only that skill" "test \"\$(cat $K/npx.log)\" = archify"
check "a source past its pin gets a warning naming the new pin" "grep -q 'archify.*differs from its pin.*sha256:newer' $K/err"
check "the lock is restored to chezmoi's pins after installing" "cmp -s $K/lock-before $K/.agents/.skill-lock.json"
sk; check "after the reinstall the new pin is recorded" "test ! -e $K/npx.log"
rm -rf "$K/.agents/skills/find-skills"; sk
check "a missing skill is reinstalled even with its pin recorded" "test \"\$(cat $K/npx.log)\" = find-skills"

# --- owned regions: ~/.zshenv, ~/.zprofile, ~/.zshrc, ~/.config/git/ignore ----
for m in modify_dot_zshenv.tmpl modify_dot_zprofile.tmpl modify_dot_zshrc.tmpl dot_config/git/modify_ignore.tmpl; do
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

# --- ~/Library/Application Support/obsidian/obsidian.json ---------------------
cp "$SRC/private_Library/private_Application Support/private_obsidian/modify_obsidian.json" "$T/obs.sh"
printf '{"vaults":{"v1":{"path":"/tmp/vault","ts":1}}}' | sh "$T/obs.sh" > "$T/obs.json"
modifier_cases "obsidian.json" "sh $T/obs.sh" "$T/obs.json" \
  "jq '.vaults.v2={\"path\":\"/tmp/other\",\"ts\":2}'" \
  "jq '.cli=false'" \
  "jq -e '.cli==true'" \
  "jq -e '.vaults.v1.path==\"/tmp/vault\" and .vaults.v2.path==\"/tmp/other\"'"
check "obsidian CLI shim has valid sh syntax" "sh -n $SRC/dot_local/bin/executable_obsidian"
check "obsidian.json is ignored when absent (no stray Library folder)" \
  "mkdir -p $T/no-obs && ! HOME=$T/no-obs chezmoi --source $REPO managed | grep -q '^Library'"

# --- ~/.t3/userdata/settings.json -------------------------------------------
t3="sh $SRC/private_dot_t3/private_userdata/modify_private_settings.json"
printf '{"providerInstances":{"claudeAgent":{"driver":"claudeAgent","usageAccess":"allowed"}}}\n' | $t3 > "$T/t3.json"
modifier_cases "t3 settings.json" "$t3" "$T/t3.json" \
  "jq '.chatWidth=3 | (.providerInstances.codex,.providerInstances[\"claude-chrome\"]).config.binaryPath=\"local\" | .providerInstances.codex.config.launchArgs=\"local-args\" | (.providerInstances.claudeAgent,.providerInstances[\"claude-chrome\"]) |= (.environment=[{name:\"MINE\",value:\"1\"},{name:\"GITHUB_PERSONAL_ACCESS_TOKEN\",value:\"\",sensitive:true,valueRedacted:true}])'" \
  "jq '.providerInstances[\"claude-chrome\"].displayName=\"old\" | (.providerInstances.claudeAgent,.providerInstances[\"claude-chrome\"]).config.launchArgs=\"wrong\" | .providerInstances[] |= (.driver=\"other\")'" \
  "jq -e '.providerInstances | .codex.driver==\"codex\" and .claudeAgent.config.launchArgs==\"--no-chrome\" and .[\"claude-chrome\"].config.launchArgs==\"--chrome --append-system-prompt-file ~/.t3/claude-chrome.md\" and .[\"claude-chrome\"].displayName==\"Claude w/ Chrome\" and all((.claudeAgent,.[\"claude-chrome\"]); .driver==\"claudeAgent\")'" \
  "jq -e --slurpfile before $T/p '.chatWidth==3 and (.providerInstances | .codex.config.binaryPath==\"local\" and .codex.config.launchArgs==\"local-args\" and .claudeAgent.usageAccess==\"allowed\" and .[\"claude-chrome\"].config.binaryPath==\"local\" and map_values(.environment)==(\$before[0].providerInstances|map_values(.environment)))'"
check "t3: empty settings get all three providers without credentials" \
  "echo '{}' | $t3 | jq -e '.providerInstances | keys==[\"claude-chrome\",\"claudeAgent\",\"codex\"] and all(.[]; has(\"environment\")|not)'"
check "t3: no settings file yet stays empty" "test -z \"\$($t3 < /dev/null)\""

# --- ~/.config/AGENTS.md (global agent instructions) ------------------------
python3 "$SRC/dot_config/modify_AGENTS.md" < /dev/null > "$T/agents.md"
modifier_cases "global AGENTS.md" "python3 $SRC/dot_config/modify_AGENTS.md" "$T/agents.md" \
  "cat - <(printf '\n<mine>\nlocal rule\n</mine>\n')" \
  "sed 's/terms defined,/terms left undefined,/'" \
  "grep -q 'terms defined,' " "grep -q '^local rule' "

# --- one-time release (synthetic old-machine fixture) ------------------------
echo "release (run_once_before_20261211)"
H="$T/home"; mkdir -p "$H/.claude/hooks" "$H/.agents/skills/grill-me" "$H/.agents/skills/code-review-mp" "$H/.codex"
git -C "$REPO" show 3f8f7b8:dot_agents/skills/grill-me/SKILL.md > "$H/.agents/skills/grill-me/SKILL.md"
{ git -C "$REPO" show 3f8f7b8:dot_agents/skills/code-review-mp/SKILL.md; echo edited; } > "$H/.agents/skills/code-review-mp/SKILL.md"
git -C "$REPO" show 1aab978^:dot_claude/hooks/executable_dispatch-model-choice.sh > "$H/.claude/hooks/dispatch-model-choice.sh"
printf '{"alwaysThinkingEnabled": true, "permissionMode": "plan"}\n' > "$H/.claude/settings.json"
printf '# chezmoi-managed: portable Codex defaults\napprovals_reviewer = "user"\n\n[features]\nhooks = true\nmemories = true\n\n[tui]\nstatus_line_use_colors = true\n' > "$H/.codex/config.toml"
printf '<mine>\nlocal rule\n</mine>\n' | python3 <(git -C "$REPO" show 43b6904^:modify_AGENTS.md) > "$H/AGENTS.md"
HOME="$H" python3 "$SRC/run_once_before_20261211-release-retired-ownership.py" >/dev/null
check "unchanged chezmoi file is removed" "test ! -e $H/.agents/skills/grill-me"
check "user-edited file is kept" "test -f $H/.agents/skills/code-review-mp/SKILL.md"
check "retired hook is removed" "test ! -e $H/.claude/hooks/dispatch-model-choice.sh"
check "settings: chezmoi value released, user value kept" "jq -e '(has(\"alwaysThinkingEnabled\")|not) and .permissionMode==\"plan\"' $H/.claude/settings.json"
check "codex: owned lines released, user value + hooks + memory kept" "! grep -q 'chezmoi-managed\|status_line_use_colors\|^\[tui\]' $H/.codex/config.toml && grep -q 'approvals_reviewer = \"user\"' $H/.codex/config.toml && grep -q 'hooks = true' $H/.codex/config.toml && grep -q 'memories = true' $H/.codex/config.toml"
check "AGENTS.md: chezmoi blocks released, machine block kept" "! grep -q '<operating_frame>' $H/AGENTS.md && grep -q '^local rule' $H/AGENTS.md"
cp -R "$H" "$T/home2"; HOME="$H" python3 "$SRC/run_once_before_20261211-release-retired-ownership.py" >/dev/null
check "second run is a no-op" "diff -r $H $T/home2"
H3="$T/home3"; mkdir -p "$H3"; git -C "$REPO" show c874f37^:AGENTS.md > "$H3/AGENTS.md"
HOME="$H3" python3 "$SRC/run_once_before_20261211-release-retired-ownership.py" >/dev/null
check "AGENTS.md: old whole-file version is removed" "test ! -e $H3/AGENTS.md"
python3 <(git -C "$REPO" show 43b6904^:modify_AGENTS.md) < /dev/null > "$H3/AGENTS.md"
HOME="$H3" python3 "$SRC/run_once_before_20261211-release-retired-ownership.py" >/dev/null
check "AGENTS.md: removed when only chezmoi blocks were in it" "test ! -e $H3/AGENTS.md"

echo "release (run_once_before_20261213 gmail)"
G="$T/gmail"; mkdir -p "$G/.claude"; gmail_rel="$SRC/run_once_before_20261213-release-gmail-connector.py"
printf '{"x":1,"allowedMcpServers":[{"serverUrl":"https://mcp.slack.com/mcp"},{"serverUrl":"https://gmailmcp.googleapis.com/mcp/v1"},{"serverName":"local"}]}' > "$G/.claude/settings.json"
HOME="$G" python3 "$gmail_rel"
check "gmail: chezmoi's allowlist entry removed, the rest kept" "jq -e '.x==1 and .allowedMcpServers==[{\"serverUrl\":\"https://mcp.slack.com/mcp\"},{\"serverName\":\"local\"}]' $G/.claude/settings.json"
cp "$G/.claude/settings.json" "$T/gmail2"; HOME="$G" python3 "$gmail_rel"
check "gmail: second run is a no-op" "cmp -s $T/gmail2 $G/.claude/settings.json"
printf '{"allowedMcpServers":[{"serverUrl":"https://gmailmcp.googleapis.com/mcp/v1","note":"mine"}]}' > "$G/.claude/settings.json"
HOME="$G" python3 "$gmail_rel"
check "gmail: an entry chezmoi did not write is kept" "jq -e '.allowedMcpServers[0].note==\"mine\"' $G/.claude/settings.json"
check "gmail: missing settings file is fine" "HOME=$T/nohome python3 $gmail_rel"

echo "release (GitHub credentials)"
G="$T/github"; mkdir -p "$G/.claude" "$G/.t3/userdata"
release_github() { HOME="$G" PATH="$M/bin:$PATH" python3 "$SRC/run_once_before_20261214-release-github-token.py"; }
settings="$G/.t3/userdata/settings.json"
cat > "$settings" <<'JSON'
{"providerInstances":{
  "claudeAgent":{"environment":[{"name":"GITHUB_PERSONAL_ACCESS_TOKEN","value":"owned"},{"name":"MINE","value":"keep"}]},
  "claude-chrome":{"environment":[{"name":"GITHUB_PERSONAL_ACCESS_TOKEN","value":"owned","sensitive":false}]},
  "other":{"environment":[{"name":"GITHUB_PERSONAL_ACCESS_TOKEN","value":"owned"}]}}}
JSON
printf '{"enabledPlugins":{"github@claude-plugins-official":true,"mine":true}}' > "$G/.claude/settings.json"
cp "$settings" "$G/before"
check "no gh credential leaves T3 intact and warns" "release_github 2>$G/warn && grep -q 'claudeAgent' $G/warn && cmp -s $G/before $settings"
check "release removes only the previously enabled Claude GitHub switch" \
  "jq -e '.enabledPlugins=={mine:true}' $G/.claude/settings.json"
echo owned > "$G/token"
release_github
check "release removes both matching T3 tokens and preserves other variables and providers" \
  "jq -e '.providerInstances | .claudeAgent.environment==[{name:\"MINE\",value:\"keep\"}] and .[\"claude-chrome\"].environment==[] and .other.environment[0].value==\"owned\"' $settings"
cp "$settings" "$G/after"
check "release is idempotent" "release_github && cmp -s $G/after $settings"
jq '.providerInstances.claudeAgent.environment[0].value="different" | .providerInstances["claude-chrome"].environment[0].sensitive=true' "$G/before" > "$settings"
printf '{"enabledPlugins":{"github@claude-plugins-official":false}}' > "$G/.claude/settings.json"
cp "$settings" "$G/edited"
check "release keeps user credentials and disabled plugin settings" \
  "release_github && cmp -s $G/edited $settings && jq -e '.enabledPlugins[\"github@claude-plugins-official\"]==false' $G/.claude/settings.json"

echo "release (run_once_before_20261222 t3 claude-chrome preference)"
TC="$T/t3-chrome-rel"; mkdir -p "$TC/.t3/userdata"
t3_rel="$SRC/run_once_before_20261222-release-t3-claude-chrome-preference.py"
git -C "$REPO" show e584de0^:home/private_dot_t3/claude-browser.md > "$TC/.t3/claude-browser.md"
git -C "$REPO" show e584de0^:home/private_dot_t3/private_userdata/modify_private_settings.json > "$T/t3-old.sh"
printf '{"providerInstances":{"codex":{"driver":"codex"}}}\n' | sh "$T/t3-old.sh" > "$TC/.t3/userdata/settings.json"
chmod 600 "$TC/.t3/userdata/settings.json"
HOME="$TC" python3 "$t3_rel"
check "release removes unedited claude-browser.md and historical codex launchArgs" \
  "test ! -e $TC/.t3/claude-browser.md && jq -e '.providerInstances.codex | has(\"config\") | not' $TC/.t3/userdata/settings.json && test \"\$(stat -f %Lp $TC/.t3/userdata/settings.json)\" = 600"
printf 'custom browser note\n' > "$TC/.t3/claude-browser.md"
printf '{"providerInstances":{"codex":{"driver":"codex","config":{"launchArgs":"-c custom=1"}}}}\n' > "$TC/.t3/userdata/settings.json"
cp "$TC/.t3/userdata/settings.json" "$TC/edited.json"
HOME="$TC" python3 "$t3_rel"
check "release keeps edited claude-browser.md and custom codex launchArgs" \
  "test -f $TC/.t3/claude-browser.md && cmp -s $TC/edited.json $TC/.t3/userdata/settings.json"

echo "release (run_once_before_20261214 mysql-mcp)"
R="$T/rel"; mkdir -p "$R/.local/bin" "$R/.config/mysql-mcp" "$R/.claude" "$R/.codex"
mysql_rel="$SRC/run_once_before_20261214-release-mysql-mcp.py"
py=$(python3 -c 'import sys; print(sys.executable)')
rel(){ HOME="$R" PATH="$M/bin:$PATH" "$py" "$mysql_rel"; }
git -C "$REPO" show 645e6c6:home/dot_local/bin/executable_mysql-mcp > "$R/.local/bin/mysql-mcp"
git -C "$REPO" show 645e6c6:home/dot_config/mysql-mcp/dev.toml > "$R/.config/mysql-mcp/dev.toml"
{ git -C "$REPO" show 645e6c6:home/dot_config/mysql-mcp/prod.toml; echo '# mine'; } > "$R/.config/mysql-mcp/prod.toml"
printf '{"x":1,"allowedMcpServers":[{"serverName":"chrome-devtools"},{"serverName":"mysql-dev"},{"serverName":"mysql-prod"}]}\n' > "$R/.claude/settings.json"
jq -n --arg c "$R/.local/bin/mysql-mcp" '{numStartups:3, mcpServers:{"mysql-dev":{type:"stdio",command:$c,args:["dev"],env:{A:"1"}}, "mysql-prod":{type:"stdio",command:"/elsewhere",args:["prod"]}, mine:{type:"stdio",command:"x"}}}' > "$R/.claude.json"
printf 'model = "gpt"\n\n[mcp_servers.mysql-dev]\ncommand = "%s"\nargs = ["dev"]\n\n[mcp_servers.mysql-dev.env]\nA = "1"\n\n[[things]]\nname = "a"\n\n# my note\n[mcp_servers.mine]\ncommand = "x"\n\n%s[mcp_servers.mysql-prod]\ncommand = "%s"\nargs = ["prod"]\n# ZEROOPS-END\n' \
  "$R/.local/bin/mysql-mcp" "$fake_zeroops" "$R/.local/bin/mysql-mcp" > "$R/.codex/config.toml"
rel
check "unchanged wrapper and config removed; an edited config kept" \
  "test ! -e $R/.local/bin/mysql-mcp && test ! -e $R/.config/mysql-mcp/dev.toml && grep -q '# mine' $R/.config/mysql-mcp/prod.toml"
check "allowlist: chezmoi's two entries removed, the rest kept" \
  "jq -e '.x==1 and .allowedMcpServers==[{serverName:\"chrome-devtools\"}]' $R/.claude/settings.json"
check "Claude: chezmoi's server removed through the CLI even with an env; a changed one kept" \
  "grep -qx 'remove mysql-dev' $R/claude.log && jq -e '.numStartups==3 and (.mcpServers|keys)==[\"mine\",\"mysql-prod\"]' $R/.claude.json"
printf 'model = "gpt"\n\n[[things]]\nname = "a"\n\n# my note\n[mcp_servers.mine]\ncommand = "x"\n\n%s# ZEROOPS-END\n' "$fake_zeroops" > "$T/codex-expected"
check "Codex: both tables and the subtable removed line by line; comments, other tables, an array of tables and ZeroOps kept" \
  "cmp -s $T/codex-expected $R/.codex/config.toml"
cp -R "$R" "$T/rel2"; rel
check "second run is a no-op" "diff -r $R $T/rel2"
check "a machine that never had the setup is untouched" \
  "mkdir -p $T/fresh && HOME=$T/fresh PATH=$M/bin:\$PATH $py $mysql_rel && test -z \"\$(ls -A $T/fresh)\""
mkdir -p "$T/noclaude"; jq -n --arg c "$T/noclaude/.local/bin/mysql-mcp" '{mcpServers:{"mysql-dev":{type:"stdio",command:$c,args:["dev"]}}}' > "$T/noclaude/.claude.json"
check "a Claude server to remove without the claude CLI fails, so the next apply retries" \
  "! HOME=$T/noclaude PATH=/usr/bin:/bin $py $mysql_rel 2> $T/err && grep -q 'Cannot find the claude CLI' $T/err"

# --- Homebrew formulae (brew stubbed) ----------------------------------------
echo "brew formulae script"
render "$SRC/run_after_brew.sh.tmpl" "$T/brew.sh"
B="$T/brew"; mkdir -p "$B/bin"
printf '#!/bin/sh\necho "$*" >> "%s/brew.log"\n[ "$1" = list ] && [ -e "%s/installed-$3" ]\n' "$B" "$B" > "$B/bin/brew"; chmod +x "$B/bin/brew"
formulae=$(jq -r '.brew[]' "$SRC/.chezmoidata/brew.json")
printf 'install --formula %s\n' $formulae > "$T/brew-expected"
PATH="$B/bin:$PATH" bash "$T/brew.sh"
check "every missing formula is installed" "! grep -vxF -f $B/brew.log $T/brew-expected"
for f in $formulae; do touch "$B/installed-$f"; done; rm "$B/brew.log"; PATH="$B/bin:$PATH" bash "$T/brew.sh"
check "installed formulae are left to brew" "! grep -q install $B/brew.log"
check "no brew: nothing to do" "PATH=/usr/bin:/bin bash $T/brew.sh"

# --- end-to-end chezmoi apply in a throwaway HOME ----------------------------
echo "end-to-end apply"
E="$T/e2e"; mkdir -p "$E/bin"; printf '#!/bin/sh\nexit 0\n' > "$E/bin/npx"; chmod +x "$E/bin/npx"
for tool in claude codex; do printf '#!/bin/sh\necho "%s $*" >> "%s/installs.log"\n' "$tool" "$T" > "$E/bin/$tool"; chmod +x "$E/bin/$tool"; done
printf '#!/bin/sh\necho "brew $*" >> "%s/installs.log"\n[ "$1" != list ]\n' "$T" > "$E/bin/brew"; chmod +x "$E/bin/brew"
printf 'export MINE=1\n' > "$E/.zshrc"
cz(){ HOME="$E" PATH="$E/bin:$PATH" chezmoi --source "$REPO" --exclude=externals --no-tty "$@" < /dev/null; }
mkdir -p "$E/.t3/userdata/providers/antigravity/fake-id/config"
printf '{"plugins":{"swarm":{"enabled":true}}}\n' > "$E/.t3/userdata/providers/antigravity/fake-id/config/config.json"
chmod 600 "$E/.t3/userdata/providers/antigravity/fake-id/config/config.json"
cp "$M/bin/gh" "$E/bin/gh"
cp "$G/before" "$E/.t3/userdata/settings.json"
echo owned > "$E/token"
mkdir -p "$E/.claude"
printf '{"enabledPlugins":{"github@claude-plugins-official":true}}' > "$E/.claude/settings.json"
printf '# >>> chezmoi:portable\nexport GITHUB_PERSONAL_ACCESS_TOKEN=old\n# <<< chezmoi:portable\nexport MINE=1\n' > "$E/.zshenv"
mkdir -p "$E/.codex"
printf '%s\n' "$zeroops" > "$E/.codex/hooks.json"
cp "$T/cfg-in" "$E/.codex/config.toml"
mkdir -p "$E/.config"
python3 <(git -C "$REPO" show e0bd604:home/dot_config/modify_AGENTS.md) < /dev/null > "$E/.config/AGENTS.md"
mkdir -p "$E/Library/Application Support/obsidian"
printf '{"vaults":{"v1":{"path":"/tmp/vault","ts":1}}}' > "$E/Library/Application Support/obsidian/obsidian.json"
check "first apply succeeds without prompting" "cz apply"
check "Obsidian: enables cli while keeping vaults (macOS only)" \
  "[ \"\$(uname -s)\" != Darwin ] || jq -e '.cli==true and .vaults.v1.path==\"/tmp/vault\"' \"$E/Library/Application Support/obsidian/obsidian.json\""
check "apply retires the GitHub plugin and both T3 tokens, and removes only the owned shell export" \
  "jq -e '.enabledPlugins|has(\"github@claude-plugins-official\")|not' $E/.claude/settings.json && ! grep -q 'claude plugin install github@' $T/installs.log && jq -e '.providerInstances|.claudeAgent.environment==[{name:\"MINE\",value:\"keep\"}] and .[\"claude-chrome\"].environment==[]' $E/.t3/userdata/settings.json && ! grep -q GITHUB_PERSONAL_ACCESS_TOKEN $E/.zshenv && grep -qx 'export MINE=1' $E/.zshenv && test -x $E/.local/bin/github-mcp-headers"
check "Claude routes GitHub comment tools to the attribution hook" \
  "jq -e 'any(.hooks.PreToolUse[]; .matcher as \$m | (\"mcp__github__add_issue_comment\"|test(\$m)) and any(.hooks[]; .command|endswith(\"gh-comment-attribution.sh\")))' $E/.claude/settings.json && echo '{\"tool_name\":\"mcp__github__add_issue_comment\",\"tool_input\":{\"body\":\"hello\"}}' | HOME=$E $E/.claude/hooks/gh-comment-attribution.sh | jq -e '.hookSpecificOutput.permissionDecision==\"deny\"'"
check "T3 deploys the native Chrome preference for Claude w/ Chrome" \
  "cmp -s $SRC/private_dot_t3/claude-chrome.md $E/.t3/claude-chrome.md"
check "T3 strips claude-chrome delegation preferences from Codex and default Claude" \
  "test ! -e $E/.t3/claude-browser.md && jq -e '(.providerInstances.codex | has(\"config\") | not) and .providerInstances.claudeAgent.config.launchArgs==\"--no-chrome\"' $E/.t3/userdata/settings.json && cmp -s $E/.config/AGENTS.md $T/agents.md"
check "Codex hooks deployed alongside ZeroOps SessionStart" "cmp -s $T/codex.json $E/.codex/hooks.json && test -x $E/.claude/hooks/chezmoi-guard.sh && test -x $E/.claude/hooks/gh-comment-attribution.sh"
HOME="$E" chezmoi --source "$REPO" execute-template < "$SRC/dot_codex/modify_private_config.toml.tmpl" > "$T/cfg-e2e.py"
check "Codex config: owned tables applied outside the ZeroOps block" "python3 $T/cfg-e2e.py < $T/cfg-in | cmp -s - $E/.codex/config.toml && grep -q '^command = \"$E/.local/bin/dbhub\"' $E/.codex/config.toml"
# A fresh login shell (env -i) runs macOS's path_helper; Homebrew must still come before /usr/bin.
brew_first() { env -i HOME="$1" PATH=/usr/bin:/bin:/usr/sbin:/sbin zsh -lc 'p=":$PATH:"; h=${p%%:/opt/homebrew/bin:*}; u=${p%%:/usr/bin:*}; [ ${#h} -lt ${#u} ]'; }
check "login shells put Homebrew's tools ahead of the system's (skipped without Homebrew)" "test ! -x /opt/homebrew/bin/brew || brew_first $E"
check "missing Homebrew formulae are installed" "! sed 's/^/brew /' $T/brew-expected | grep -vxF -f $T/installs.log"
check "Claude MCP server added and the dbhub command deployed" "grep -qx 'claude mcp add-json --scope user dbhub {\"args\":\[\],\"command\":\"$E/.local/bin/dbhub\",\"type\":\"stdio\"}' $T/installs.log && test -x $E/.local/bin/dbhub && test ! -e $E/.local/bin/mysql-mcp && test ! -e $E/.config/mysql-mcp"
check "missing always-on plugins are installed with each tool's CLI" \
  "grep -qx 'claude plugin install atlassian@claude-plugins-official --scope user' $T/installs.log && grep -qx 'claude plugin install claude-md-management@claude-plugins-official --scope user' $T/installs.log && grep -qx 'claude plugin install gopls-lsp@claude-plugins-official --scope user' $T/installs.log && grep -qx 'claude plugin install skill-creator@claude-plugins-official --scope user' $T/installs.log && grep -qx 'claude plugin install typescript-lsp@claude-plugins-official --scope user' $T/installs.log && grep -qx 'codex plugin add github@openai-curated-remote' $T/installs.log"
check "per-project plugin marketplaces are registered with the claude CLI" \
  "grep -qx 'claude plugin marketplace add astral-sh/agent-plugins' $T/installs.log && test \"\$(grep -c marketplace $T/installs.log)\" = 1"
mkdir -p "$E/.claude/plugins"; printf '{"astral-sh":{}}' > "$E/.claude/plugins/known_marketplaces.json"
check "global instructions linked for Claude, Codex and Antigravity" "test \"\$(readlink $E/.claude/CLAUDE.md)\" = ../.config/AGENTS.md && test \"\$(readlink $E/.codex/AGENTS.md)\" = ../.config/AGENTS.md && test \"\$(readlink $E/.gemini/config/AGENTS.md)\" = ../../.config/AGENTS.md && grep -q '^<premises_and_facts>' $E/.config/AGENTS.md"
check "Antigravity skills.json, mcp_config.json and hooks.json deployed" \
  "jq -e '.entries==[{\"path\":\"~/.agents/skills\"}]' $E/.gemini/config/skills.json && jq -e '(.mcpServers | keys)==[\"atlassian\",\"dbhub\"] and .mcpServers.dbhub.command==\"$E/.local/bin/dbhub\" and .mcpServers.atlassian.serverUrl==\"https://mcp.atlassian.com/v2/mcp\"' $E/.gemini/config/mcp_config.json && jq -e 'keys==[\"chezmoi-guard\",\"gh-comment-attribution\"]' $E/.gemini/config/hooks.json"
check "T3 Antigravity config links plugins, AGENTS.md, hooks.json and merges command(gh)" \
  "test \"\$(readlink $E/.t3/userdata/providers/antigravity/fake-id/config/plugins)\" = $E/.gemini/config/plugins && test \"\$(readlink $E/.t3/userdata/providers/antigravity/fake-id/config/AGENTS.md)\" = $E/.gemini/config/AGENTS.md && test \"\$(readlink $E/.t3/userdata/providers/antigravity/fake-id/config/hooks.json)\" = $E/.gemini/config/hooks.json && jq -e '.plugins.swarm.enabled==true and .userSettings.globalPermissionGrants.allow==[\"command(gh)\"]' $E/.t3/userdata/providers/antigravity/fake-id/config/config.json && test \"\$(stat -f %Lp $E/.t3/userdata/providers/antigravity/fake-id/config/config.json)\" = 600"
jq '.statusLine.command="x" | .advisorModel="opus" | .spinnerTipsEnabled=false' "$E/.claude/settings.json" > "$T/s" && mv "$T/s" "$E/.claude/settings.json"
echo 'export MORE=2' >> "$E/.zshrc"
check "re-apply after owned + peripheral edits succeeds" "cz apply"
check "owned value restored" "jq -e '.statusLine.command==\"~/.claude/statusline.sh\" and .advisorModel==\"fable\" and .spinnerTipsEnabled==false' $E/.claude/settings.json"
check "peripheral shell lines kept" "grep -q '^export MINE=1' $E/.zshrc && grep -q '^export MORE=2' $E/.zshrc"
check "a registered marketplace is not added again" "test \"\$(grep -c 'marketplace add' $T/installs.log)\" = 1"
check "status is clean apart from run scripts" "test -z \"\$(cz status | grep -v '^ R ')\""

# Exercise the deployed handlers with Codex payloads, without sending a comment.
printf '#!/bin/sh\nexec chezmoi-real --source "%s" "$@"\n' "$REPO" > "$E/bin/chezmoi"
ln -s "$(command -v chezmoi)" "$E/bin/chezmoi-real"
chmod +x "$E/bin/chezmoi"
guard() { (cd "$E" && HOME="$E" PATH="$E/bin:$PATH" ./.claude/hooks/chezmoi-guard.sh); }
attribution() { HOME="$E" "$E/.claude/hooks/gh-comment-attribution.sh" codex; }
patch_event() { jq -cn --arg command "$1" '{tool_name:"apply_patch",tool_input:{$command}}'; }

patch_event $'*** Begin Patch\n*** Add File: scratch\n+text\n*** Update File: .zshrc\n@@\n-export MINE=1\n+export MINE=2\n*** End Patch' > "$T/patch"
check "Codex patch touching a managed target gets advice naming its source" \
  "guard < $T/patch | jq -e '.hookSpecificOutput | (.additionalContext|contains(\"home/modify_dot_zshrc.tmpl\"))'"
patch_event $'*** Begin Patch\n*** Add File: scratch\n+text\n*** End Patch' > "$T/patch"
check "Codex allows a patch touching only an unmanaged target" "guard < $T/patch > $T/hook-output && test ! -s $T/hook-output"
printf '%s\n' '{"tool_name":"Bash","tool_input":{"command":"gh pr comment 1 --body hello"}}' > "$T/gh-event"
check "Codex denies an unattributed gh comment" \
  "attribution < $T/gh-event | jq -e '.hookSpecificOutput | .permissionDecision==\"deny\" and (.permissionDecisionReason|contains(\"https://developers.openai.com/codex\"))'"
printf '%s\n' '{"tool_name":"mcp__GitHub__add_issue_comment","tool_input":{"body":"hello"}}' > "$T/gh-event"
check "Codex denies an unattributed GitHub MCP comment" \
  "attribution < $T/gh-event | jq -e '.hookSpecificOutput.permissionDecision==\"deny\"'"
jq '.tool_input.body += " https://developers.openai.com/codex"' "$T/gh-event" > "$T/attributed"
check "Codex allows a GitHub MCP comment with its footer" "attribution < $T/attributed > $T/hook-output && test ! -s $T/hook-output"

# Exercise the deployed handlers with Antigravity payloads.
agy_guard() { (cd "$E" && HOME="$E" PATH="$E/bin:$PATH" ./.claude/hooks/chezmoi-guard.sh antigravity); }
agy_attr() { HOME="$E" "$E/.claude/hooks/gh-comment-attribution.sh" antigravity; }
printf '%s\n' '{"toolCall":{"name":"edit_file","args":{"Path":".zshrc"}}}' > "$T/agy-edit"
check "Antigravity edit touching a managed target returns allow with source hint" \
  "agy_guard < $T/agy-edit | jq -e '.decision==\"allow\" and (.reason|contains(\"home/modify_dot_zshrc.tmpl\"))'"
printf '%s\n' '{"toolCall":{"name":"write_file","args":{"Path":"scratch"}}}' > "$T/agy-edit"
check "Antigravity edit on an unmanaged target returns empty JSON object" \
  "agy_guard < $T/agy-edit | jq -e '.=={}'"
printf '%s\n' '{"toolCall":{"name":"run_command","args":{"CommandLine":"gh pr comment 1 --body hello"}}}' > "$T/agy-gh"
check "Antigravity denies an unattributed gh comment" \
  "agy_attr < $T/agy-gh | jq -e '.decision==\"deny\" and (.reason|contains(\"https://antigravity.google\"))'"
printf '%s\n' '{"toolCall":{"name":"mcp__github__add_issue_comment","args":{"body":"hello"}}}' > "$T/agy-gh"
check "Antigravity denies an unattributed GitHub MCP comment" \
  "agy_attr < $T/agy-gh | jq -e '.decision==\"deny\"'"
jq '.toolCall.args.body += " https://antigravity.google"' "$T/agy-gh" > "$T/agy-gh-ok"
check "Antigravity allows a GitHub MCP comment with its footer" \
  "agy_attr < $T/agy-gh-ok | jq -e '.=={}'"

# --- storage-cleanup skill: survey and reclaim on throwaway repositories -------
echo "storage-cleanup survey and reclaim"
SC="$T/sc-scripts"; mkdir -p "$SC"   # deployed names, so reclaim.py can import survey
for s in survey reclaim; do cp "$SRC/dot_agents/skills/storage-cleanup/scripts/executable_$s.py" "$SC/$s.py"; done
W="$(cd "$T" && pwd -P)/sc"; mkdir -p "$W"   # resolved, as the scripts report paths
(
  export HOME="$W" GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t GIT_CONFIG_NOSYSTEM=1
  cd "$W" && git init -q -b main s && git -C s commit -q --allow-empty -m sub
  git init -q -b main m && cd m
  printf 'node_modules/\n*.env\nnotes.md\nbig.bin\n.deps/\n' > .gitignore; echo '{}' > package.json; echo v1 > app.txt
  echo '*.txt diff=up' > .gitattributes; git config diff.up.textconv 'tr a-z A-Z'; git config diff.noprefix true   # patches must ignore both
  git add . && git commit -qm base && echo shared > notes.md
  for b in clean dirty secret big locked race hidden reflog subwt nest kept fresh stale c1/wt c1_wt; do git worktree add -q "../$b" -b "${b//\//-}"; done
  git -C ../clean commit -q --allow-empty -m 'local only'
  mkdir -p ../clean/node_modules/x && echo js > ../clean/node_modules/x/i.js && echo shared > ../clean/notes.md
  mkdir -p ../clean/.tool_cache/v && echo '*' > ../clean/.tool_cache/.gitignore && echo 1 > ../clean/.tool_cache/v/data   # tagged cache with its own .gitignore, like pytest's
  printf 'Signature: 8a477f597d28d172789f06886806bc55\n' > ../clean/.tool_cache/CACHEDIR.TAG
  echo v2 > ../dirty/app.txt && echo new > ../dirty/new.txt
  git worktree add -q --detach ../detached && git -C ../detached commit -q --allow-empty -m 'detached work'
  git -C ../reflog checkout -q --detach && git -C ../reflog commit -q --allow-empty -m 'reflog only' && git -C ../reflog checkout -q --detach main
  git -C ../hidden update-index --assume-unchanged app.txt && echo hidden > ../hidden/app.txt
  git -C ../subwt -c protocol.file.allow=always submodule -q add "$W/s" sub
  git init -q ../nest/inner
  echo token=1 > ../secret/local.env
  head -c 2097152 /dev/zero > ../big/big.bin
  git worktree lock ../locked
  git worktree add -q "../kept sp" -b keptsp && git worktree add -q --detach ../.agentwt/dot && git -C ../.agentwt/dot commit -q --allow-empty -m 'dot work'
  mkdir -p "$W/.local/state/storage-cleanup" && printf '%s 2026-12-16\n' "$W/kept" "$W/kept sp" > "$W/.local/state/storage-cleanup/keep.txt"
  for w in fresh stale; do echo edit > ../$w/app.txt; a=$(git -C ../$w rev-parse --path-format=absolute --git-dir); touch -t 202001010000 "$a/HEAD" "$a/index" "$a/logs/HEAD"; done
  touch -t 202001010000 ../stale/app.txt
  echo a > ../c1/wt/same.txt && echo b > ../c1_wt/same.txt   # paths whose plain slugs collide
  mkdir ../orphan && echo "gitdir: $W/m/.git/worktrees/gone" > ../orphan/.git && echo v1 > ../orphan/app.txt
  git worktree add -q ../ro -b ro && mkdir -p ../ro/node_modules/m && echo x > ../ro/node_modules/m/f && chmod a-w ../ro/node_modules/m   # like Go module sources
  git worktree add -q ../outer -b outer && mkdir ../outer/.deps
  git clone -q "$W/m" ../outer/.deps/c1 && git -C ../outer/.deps/c1 commit -q --allow-empty -m 'only in nested clone'
  git clone -q --shared "$W/m" ../outer/.deps/c2   # borrows objects from m
) >/dev/null 2>&1
touch "$T/sc-mark"; sleep 1
HOME="$W" python3 "$SC/survey.py" --min-idle-days 0 --salvage-cap-mb 1 > "$T/sc.json" 2>"$T/sc.err"
HOME="$W" python3 "$SC/survey.py" --min-idle-days 1 --salvage-cap-mb 1 > "$T/sc-idle.json" 2>>"$T/sc.err"
mkdir -p "$T/nolsof" && printf '#!/bin/sh\nexit 0\n' > "$T/nolsof/lsof" && chmod +x "$T/nolsof/lsof"   # as in a sandbox that hides processes
PATH="$T/nolsof:$PATH" HOME="$W" python3 "$SC/survey.py" --min-idle-days 0 --salvage-cap-mb 1 > "$T/sc-nolsof.json" 2>>"$T/sc.err"
v() { jq -r --arg p "$W/$1" '(.worktrees + .orphans)[] | select(.path == $p) | .verdict' "${2:-$T/sc.json}"; }
check "survey writes nothing, not even the git index" "test -z \"\$(find $W -newer $T/sc-mark)\""
check "survey verdicts: clean remove; uncommitted, hidden, detached, reflog-only, unique ignored salvage; over cap and orphan ask" \
  "test \"\$(for w in clean dirty hidden detached reflog secret big orphan; do v \$w; done | tr '\n' ' ')\" = 'remove salvage salvage salvage salvage salvage ask ask '"
check "skipped: locked, kept by the user, initialised submodule" \
  "test \"\$(for w in locked kept subwt; do v \$w; done | tr '\n' ' ')\" = 'skip skip skip '"
check "a kept path containing a space is skipped" "test \"\$(v 'kept sp')\" = skip"
check "when open files cannot be listed, nothing counts as unused" "test \"\$(v clean $T/sc-nolsof.json)\" = skip"
check "a worktree with checkouts nested inside is asked about, not skipped" "test \"\$(v outer) \$(v nest)\" = 'ask ask'"
check "a submodule inside a worktree is not mistaken for an orphan" "test -z \"\$(v subwt/sub)\""
check "a fresh edit to a tracked file counts as activity" "test \"\$(v fresh $T/sc-idle.json) \$(v stale $T/sc-idle.json)\" = 'skip salvage'"
(
  export HOME="$W" GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t GIT_CONFIG_NOSYSTEM=1
  mkdir -p "$W/pr" && cd "$W/pr" && git init -q -b main p && git -C p commit -q --allow-empty -m base
  git -C p remote add origin https://github.com/example/p.git
  for b in inpr notpr; do git -C p worktree add -q "../$b" -b "$b"; done
) >/dev/null 2>&1
mkdir -p "$T/gh-ok" "$T/gh-fail"   # stand-ins for gh: one lists an open pull request, one fails
printf '#!/bin/sh\necho inpr\n' > "$T/gh-ok/gh"; printf '#!/bin/sh\nexit 1\n' > "$T/gh-fail/gh"; chmod +x "$T/gh-ok/gh" "$T/gh-fail/gh"
PATH="$T/gh-ok:$PATH" HOME="$W" python3 "$SC/survey.py" --root "$W/pr" --min-idle-days 0 > "$T/sc-pr.json" 2>>"$T/sc.err"
PATH="$T/gh-fail:$PATH" HOME="$W" python3 "$SC/survey.py" --root "$W/pr" --min-idle-days 0 > "$T/sc-prfail.json" 2>>"$T/sc.err"
check "a worktree whose branch has an open pull request is held back; others are not" \
  "test \"\$(v pr/inpr $T/sc-pr.json) \$(v pr/notpr $T/sc-pr.json)\" = 'skip remove'"
check "when open pull requests cannot be listed, GitHub worktrees are held back" "test \"\$(v pr/notpr $T/sc-prfail.json)\" = skip"
echo late > "$W/race/late.txt"   # appears after the survey said "remove"
HOME="$W" python3 "$SC/reclaim.py" --out "$W/rec" --min-idle-days 0 --salvage-cap-mb 1 \
  "$W/clean" "$W/dirty" "$W/hidden" "$W/detached" "$W/reflog" "$W/secret" "$W/big" "$W/locked" "$W/kept" "$W/race" "$W/orphan" "$W/c1/wt" "$W/c1_wt" "$W/.agentwt/dot" "$W/kept sp" > "$T/sc-out.json" 2>>"$T/sc.err"
R="$W/rec"
check "removed worktrees are gone; over-cap, locked, kept and unconfirmed orphan stay" \
  "test ! -e $W/clean -a ! -e $W/dirty -a ! -e $W/hidden -a ! -e $W/detached -a ! -e $W/reflog -a ! -e $W/secret -a -e $W/big/big.bin -a -e $W/locked -a -e $W/kept -a -e \"$W/kept sp\" -a -e $W/orphan"
check "a branch keeps its unpushed commit after its worktree is removed" "test \"\$(git -C $W/m log -1 --format=%s clean)\" = 'local only'"
check "uncommitted changes restore byte for byte despite textconv and noprefix settings" \
  "git -C $W/m worktree add -q $T/sc-restore dirty && git -C $T/sc-restore apply $R/dirty-*.patch && tar -xzf $R/dirty-*.files.tar.gz -C $T/sc-restore && test \"\$(cat $T/sc-restore/app.txt $T/sc-restore/new.txt)\" = \"\$(printf 'v2\nnew')\""
check "an edit hidden by --assume-unchanged is saved" "tar -xzOf $R/hidden-*.files.tar.gz app.txt | grep -qx hidden"
check "detached and reflog-only commits restore from bundles" \
  "git -C $W/m fetch -q $R/detached-*.bundle 'refs/storage-cleanup/*:refs/heads/restored/*' && git -C $W/m fetch -q $R/reflog-*.bundle 'refs/storage-cleanup/*:refs/heads/restored2/*' && test \"\$(git -C $W/m for-each-ref --format='%(subject)' refs/heads/restored refs/heads/restored2 | sort | tr '\n' ' ')\" = 'detached work reflog only '"
check "commits of a worktree under a dot-folder are bundled too" "git bundle list-heads $R/.agentwt_dot-*.bundle | grep -q refs/storage-cleanup/"
check "a unique ignored file is saved; regenerable and duplicated ones are not" \
  "tar -tzf $R/secret-*.files.tar.gz | grep -qx local.env && ! ls $R/clean-* 2>/dev/null"
check "a change made after the survey is saved, not lost" "tar -tzf $R/race-*.files.tar.gz | grep -qx late.txt"
check "paths with colliding names get separate saved copies" \
  "test \"\$(for f in $R/c1*.files.tar.gz; do tar -xzOf \$f same.txt; done | sort | tr '\n' ' ')\" = 'a b '"
check "the receipt records each path and the space freed" "test \$(grep -c '\"path\"' $R/receipt.jsonl) -eq 15 && tail -1 $R/receipt.jsonl | jq -e 'has(\"freed_bytes\")'"
check "no temporary refs are left behind" "test -z \"\$(git -C $W/m for-each-ref refs/storage-cleanup)\""
HOME="$W" python3 "$SC/reclaim.py" --out "$R" --min-idle-days 0 --salvage-cap-mb 1 --confirmed "$W/big" "$W/orphan" "$W/outer" >/dev/null 2>>"$T/sc.err"
HOME="$W" python3 "$SC/reclaim.py" --out "$R" --min-idle-days 0 --salvage-cap-mb 1 "$W/ro" >/dev/null 2>>"$T/sc.err"
check "a worktree with read-only folders is removed" "test ! -e $W/ro"
check "confirmed nested checkouts: outer removed, a commit only in a nested clone restores from its bundle" \
  "test ! -e $W/outer && git -C $W/m fetch -q \$(ls $R/outer_.deps_c1-*.bundle) 'refs/heads/*:refs/heads/nested/*' && git -C $W/m log --format=%s --branches='nested/*' | grep -qx 'only in nested clone'"
check "confirmed: over-cap worktree removed with unsaved files listed; orphan archived and removed" \
  "test ! -e $W/big -a ! -e $W/orphan && grep '\"$W/big\"' $R/receipt.jsonl | tail -1 | jq -e '.saved.not_saved == [\"big.bin\"]' && tar -tzf $R/orphan-*.files.tar.gz | grep -qx app.txt"
(
  export HOME="$W" GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t GIT_CONFIG_NOSYSTEM=1
  git -C "$W/m" worktree add -q "$W/auto_clean" -b auto-clean
  git -C "$W/m" worktree add -q "$W/auto_dirty" -b auto-dirty && echo edit > "$W/auto_dirty/app.txt"
  git -C "$W/m" worktree add -q "$W/auto_big" -b auto-big && head -c 2097152 /dev/zero > "$W/auto_big/big.bin"
) >/dev/null 2>&1
RA="$W/rec-auto"
check "autonomous --remove-only rejects --confirmed and --no-pr-check" \
  "! HOME=\"$W\" python3 \"$SC/reclaim.py\" --remove-only --confirmed --out \"$RA\" \"$W/auto_clean\" 2>/dev/null && ! HOME=\"$W\" python3 \"$SC/reclaim.py\" --remove-only --no-pr-check --out \"$RA\" \"$W/auto_clean\" 2>/dev/null"
HOME="$W" python3 "$SC/reclaim.py" --remove-only --out "$RA" --min-idle-days 0 --salvage-cap-mb 1 "$W/auto_clean" "$W/auto_dirty" "$W/auto_big" >/dev/null 2>>"$T/sc.err"
check "autonomous --remove-only removes clean worktrees and skips salvage/ask without writing backups" \
  "test ! -e $W/auto_clean -a -e $W/auto_dirty/app.txt -a -e $W/auto_big/big.bin && ! ls $RA/*.patch $RA/*.bundle $RA/*.tar.gz 2>/dev/null && grep '\"$W/auto_dirty\"' $RA/receipt.jsonl | jq -e '.action == \"skipped\"'"
check "deployed: model-invocable skills with autonomous-safe mode, Codex policy, executable scripts" \
  "! grep -qx 'disable-model-invocation: true' $E/.claude/skills/storage-cleanup/SKILL.md && ! grep -qx 'disable-model-invocation: true' $E/.agents/skills/storage-cleanup/SKILL.md && grep -q 'allow_implicit_invocation: true' $E/.agents/skills/storage-cleanup/agents/openai.yaml && grep -q '^## Autonomous-safe mode' $E/.claude/skills/storage-cleanup/SKILL.md && grep -q -- '--remove-only' $E/.agents/skills/storage-cleanup/SKILL.md && test -x $E/.agents/skills/storage-cleanup/scripts/survey.py -a -x $E/.agents/skills/storage-cleanup/scripts/reclaim.py && grep -q \"$E/.agents/skills/storage-cleanup/scripts/survey.py\" $E/.claude/skills/storage-cleanup/SKILL.md"

check "deployed: model-routing skill in both ~/.agents/skills and ~/.claude/skills with identical shared body" \
  "test -f $E/.agents/skills/model-routing/SKILL.md -a -f $E/.claude/skills/model-routing/SKILL.md && cmp -s <(awk 'c==2{print} /^---$/{c++}' $E/.agents/skills/model-routing/SKILL.md) <(awk 'c==2{print} /^---$/{c++}' $E/.claude/skills/model-routing/SKILL.md) && grep -q '^# model-routing$' $E/.agents/skills/model-routing/SKILL.md"

echo; [ "$fails" -eq 0 ] && echo "all passed" || { echo "$fails failed"; exit 1; }
