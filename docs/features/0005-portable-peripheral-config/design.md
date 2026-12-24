# Portable vs peripheral config in one file — design

Status: built 2026-12-11. The working rules and recipes are in the repo [AGENTS.md](../../../AGENTS.md); per-file decisions are in [classification.md](classification.md). This file keeps the reasoning.

## Why these rules
- **Structural addresses, not text matching.** Apps and installers keep rewriting the same canonical files that agents and apps read. Matching exact text breaks the first time another writer touches the file.
- **Byte-identical pass-through when conforming.** chezmoi asks for confirmation when a target changed since it last wrote it. A modifier that emits its input unchanged never triggers that, so other writers can't break `chezmoi apply`.
- **Retirement is a release, not a ban.** A permanent tombstone would also delete a value the user later sets on purpose. A one-time release removes only what chezmoi wrote, then lets the address become peripheral.
- **Releases are frozen.** `run_once_` scripts are keyed by content, so editing one re-runs it on every machine.
- **jq/Python over chezmoi's `setValueAtPath`/`toPrettyJson`.** Those sort keys. Claude rewrites `settings.json` in its own order, so status would never settle.
- **ID-marked regions over include lines (shell, ignore files).** A region works for any line-oriented format, including formats with no include mechanism, and keeps the whole picture in the one canonical file.
- **`.chezmoiroot = home`.** Keeps repo-only files (this repo's `AGENTS.md`, `docs/`, `tests/`) out of the deployed tree.

## Owned today
| Target | Owned | Mechanism |
|---|---|---|
| `~/.claude/settings.json` | statusLine; sync switches; advisorModel; update channel; plugin switches from `.chezmoidata/plugins.json` (always-on plugins `true`, per-project plugins `false`); hook entries whose command is a chezmoi hook script; `allowedMcpServers` entries for GitHub, Atlassian and Datadog by URL and `dbhub` by name, unioned with the machine's; a `deniedMcpServers` entry for the claude.ai Datadog connector, which the Datadog plugin replaces; `env.DD_MCP_DOMAIN`, the Datadog plugin's site | Templated jq modifier |
| `~/.codex/config.toml` | `plugins._default.enabled = false` and `apps._default.enabled = false`; `enabled = true` for the always-on plugins and account apps (GitHub, Slack, Google Drive, Atlassian, by connector ID), from `.chezmoidata/plugins.json`. App switches decide which ChatGPT account apps reach the model; plugin switches cover plugin bundles. `command` and `args` of the `dbhub` server in `.chezmoidata/mcp.json` (`mcp_servers.<name>`; other keys such as `env` pass through). Owned by parsed key path and edited line by line; owned tables found inside ZeroOps's markers are moved out above them | Templated Python modifier |
| Plugin installs | The always-on plugins, installed through each tool's CLI only when local state shows them missing. Per-project plugins are enabled in each repo's `.claude/settings.local.json` or `.codex/config.toml`, outside chezmoi. A repo can install a plugin only from a marketplace the machine knows, so the script also registers the marketplaces in `.chezmoidata/plugins.json` (Astral's `astral-sh`, for `astral@astral-sh`) with `claude plugin marketplace add` when `known_marketplaces.json` lacks them; the CLI's `extraKnownMarketplaces` entry in `settings.json` stays peripheral. The repo then sets `enabledPlugins` to true in its `.claude/settings.local.json`; Claude Code installs the plugin for that repo in the first session and loads it from the next. Work-specific (socar) marketplaces and plugins are peripheral: installed and switched by hand | `run_after_plugins.sh` |
| `~/.t3/userdata/settings.json` | Driver and launch arguments for both Claude providers and the Chrome provider’s display name. Provider environments are peripheral. | jq modifier |
| User-scope MCP servers in `~/.claude.json` | GitHub’s `type`, `url` and `headersHelper`, plus `type`, `command` and `args` of the `dbhub` server in `.chezmoidata/mcp.json` (running `~/.local/bin/dbhub`). The rest of the file is Claude's state and stays peripheral, so chezmoi never writes it: when an entry is missing or differs, the script replaces it with `claude mcp remove` and `claude mcp add-json --scope user` | `run_after_mcp-servers.sh` |
| Homebrew formulae | Presence of the formulae in `.chezmoidata/brew.json`, installed only when missing: gum, for `dbhub setup`; the agent toolset: ripgrep, fd and universal-ctags from OpenAI's `codex-universal` image, gh from Anthropic's Claude Code devcontainer, and ast-grep (community-recommended; jq is left out because macOS ships it), all named in the global `AGENTS.md` `<tools>` block so agents know they are there (not every model's built-in prompt mentions even rg); and the language servers for the user-level Go and TypeScript plugins (gopls, typescript-language-server). Python's server, ty, comes with Astral's own `astral` plugin, which runs it through `uvx` (uv must be installed). The PHP and Kotlin servers have no core formula and stay manual; versions and upgrades are left to brew | `run_after_brew.sh` |
| `~/.local/bin/dbhub` | Whole file: the command that starts one DBHub server (`npx @bytebase/dbhub@latest`) for every database on the machine. Databases are peripheral (this repo is public): `dbhub setup <name>` (through gum on a terminal) stores type, connection, description and read-only (the default) in the Keychain, never in a file; at start the command regenerates `~/.config/dbhub/dbhub.toml` with placeholders only | Plain source file |
| `~/.config/zed/settings.json` | 19 hand-tuned leaves | Python JSONC modifier |
| `~/.agents/.skill-lock.json` | archify and find-skills entries (`.chezmoidata/skills.json`). The npx installer installs only these. | Templated jq modifier |
| `~/.zshrc`, `~/.zshenv`, `~/.zprofile` | `portable` region: oh-my-zsh + plugins and starship; brew shell environment. `.zshenv` gives it to every shell; `.zprofile` loads it again in login shells, because macOS's `/etc/zprofile` (`path_helper`) runs in between and moves `/usr/bin` back in front, so Apple's `ctags`, `python3` and others would win over Homebrew's | `region.py` |
| `~/.config/git/ignore` | `portable` region (the single global ignore file) | `region.py` |
| `~/.gitconfig` | lfs filter; gh credential helper at `lookPath "gh"` (skipped without gh); `core.excludesfile` kept unset (deliberate permanent rule) | `git config --file` |
| oh-my-zsh, zsh-autosuggestions, zsh-syntax-highlighting | Whole checkouts | chezmoi git-repo externals |
| `~/.config/AGENTS.md` | Owned tagged blocks at the head; other blocks pass through. `~/.claude/CLAUDE.md`, `~/.codex/AGENTS.md` and `~/.gemini/config/AGENTS.md` link here | Python modifier |
| `~/.gemini/config/skills.json` | The `{"path": "~/.agents/skills"}` entry in `.entries`, so Antigravity discovers shared and Skills CLI-installed skills. Other entries and `inherits` pass through | jq modifier |
| `~/.gemini/config/mcp_config.json` | `command` (and non-empty `args`) of chezmoi's stdio MCP servers in `.chezmoidata/mcp.json` (`dbhub`), plus `serverUrl` for `atlassian` (`antigravityRemoteMcp`). Matches the schema written by `agy mcp add` (mode `0600`). Other keys (`disabled`, `env`, `headers`, `timeoutSeconds`), other servers (such as peripheral local `slack-mcp-server`), and top-level keys pass through. GitHub uses the host `gh` CLI (allowed via `command(gh)` in `config.json`) instead of HTTP MCP or the Antigravity `github` plugin | Templated jq modifier |
| `~/.gemini/config/config.json` | `"command(gh)"` in `userSettings.globalPermissionGrants.allow` (mode `0600`). All other settings, plugins, sidecars, and permission grants pass through | jq modifier |
| `~/.gemini/config/hooks.json` | Top-level `chezmoi-guard` and `gh-comment-attribution` `PreToolUse` hook entries (invoking the shared scripts with the `antigravity` client argument). Other named hooks pass through | jq modifier |
| `~/.t3/userdata/providers/antigravity/*/config/` and `antigravity-acp/` | `plugins`, `AGENTS.md` and `hooks.json` symlinks to `~/.gemini/config/` (created only when missing; existing files, directories or symlinks pass through), `mcp_oauth_tokens.json` symlink in `antigravity-acp/` to `~/.gemini/antigravity/mcp_oauth_tokens.json` when the desktop token file exists and the destination is missing, plus `"command(gh)"` in `config.json`'s `userSettings.globalPermissionGrants.allow` when `config.json` is a regular file (all other T3 settings and permissions pass through, preserving file mode) | `run_after_t3-antigravity.sh` |

## Release 2026-12-14 (MySQL servers)
`run_once_before_20261214-release-mysql-mcp.py` retires the `mysql-dev` and `mysql-prod` servers of commit 645e6c6, replaced by `dbhub`: the wrapper and its two configs (hash-guarded), their allowlist entries, the Claude servers (through `claude mcp remove`, when type, command and args are still chezmoi's) and the Codex tables with their subtables (line by line, when command and args are still chezmoi's). The Keychain items `mysql-mcp-dev` and `mysql-mcp-prod` are the user's and stay.

## Release 2026-12-11
`run_once_before_20261211-release-retired-ownership.py` removes:
- the 7 retired chezmoi skills and their links, plus the dispatch hook, hash-guarded against every historical version;
- the 8 skills installed through the old lock, if the lock entry still names the source chezmoi pinned;
- old settings keys, if they still hold chezmoi's value;
- old Codex `config.toml` lines, value-guarded;
- `~/AGENTS.md`: every block (or whole-file version) chezmoi ever wrote, hash-guarded; the file goes once nothing else is left.

It keeps:
- `[features] hooks = true`, which ZeroOps may rely on;
- all memory settings: Codex memory defaults to off, and the user keeps memory on.

## Global instructions
The real file used to be `~/AGENTS.md`, with both tools' user-level paths linked to it. Claude Code also finds `~/AGENTS.md` by walking up from any project under `~` that has no `CLAUDE.md`, so it loaded twice. `~/.config/AGENTS.md` is off that walk; each tool reaches it once through its own link. Codex never walks above a git root, so it needs its link either way.

## Open
- **A missing enabled plugin on a machine:** it is unverified whether Claude installs it automatically or only warns.

## Plugins, connectors and the MCP allowlist

Claude uses GitHub’s official HTTP MCP endpoint directly. The GitHub plugin supplies a static bearer header from an environment variable. The user-scope server instead runs `~/.local/bin/github-mcp-headers` at connection time and on authentication retry. It reads the active github.com token with `gh auth token`. If the credential expired, sign in again with `gh auth login --hostname github.com` and reconnect in `/mcp`. Codex uses its own GitHub app integration.

chezmoi owns only what it can install. An official plugin from the service's own vendor is preferred over a claude.ai connector for the same service, because chezmoi can install and switch a plugin and it often brings skills; a connector is used only where it is the best option. Datadog follows this: its official plugin loads only the toolsets chosen with `/ddtoolsets` instead of the connector's ~400 tools, so the connector is denied by name and the plugin is turned on per repo. Slack stays on the connector: its plugin uses the same server and adds mostly Slack-app-building skills. claude.ai connectors live in the claude.ai account and are added there, so chezmoi owns no allowlist entry for them. The `allowedMcpServers` list stays as a gate against the account's many other connectors: chezmoi owns entries for the servers it configures directly or through plugins, and every other entry (connectors, T3's local servers) is the machine's own. On a new machine those are added by hand to `~/.claude/settings.json`, or per repo in `.claude/settings.local.json`.

## Plugins and ZeroOps
Codex adds new tables to `config.toml` just before the file's last line, and ZeroOps keeps its block at the end of the file, closed by the `# ZEROOPS-END` comment. So Codex's tables (project trust, hook approvals, plugin switches) land inside ZeroOps's markers. ZeroOps's installer deletes everything between its markers when it rewrites its block, and its `--reconcile` start-up hook used to do that on every session start. The user removed that start-up hook from both tools on 2026-12-12: the telemetry settings it repairs don't change, and its token lasts years. Re-running the installer adds the hook back and wipes the markers' contents once more. The modifier moves its own tables out of the markers, but it can't rescue tables that ZeroOps has already deleted. The lasting fix belongs in ZeroOps: delete only its own `[otel]` table and marker lines, not everything between the markers.
