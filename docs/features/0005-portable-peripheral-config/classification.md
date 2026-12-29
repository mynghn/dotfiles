# Portable vs peripheral: file-by-file classification

Decisions 2026-12-11; all built (see design.md).

**Portable** means chezmoi owns that part. **Peripheral** means it's left to the machine. **Stale** means it's a candidate for deletion (by the user, not chezmoi).
The rules are in [design.md](design.md). Every file may keep peripheral parts.

## Shell
| File | Portable (owned) | Peripheral | Stale |
|---|---|---|---|
| `~/.zshrc` | oh-my-zsh setup (`ZSH`, empty theme, `plugins=(git zsh-syntax-highlighting zsh-autosuggestions fast-syntax-highlighting)`), `starship init` | Toolchain installer lines (sdkman, nvm, pyenv, phpenv/phpbrew + PHP build options, maven, deno, gcloud, bun), `BUF_TOKEN`, AWS SSO helper + kubectl-prod/dev aliases, the `gh()` mynghn account router | About 70 lines of commented-out oh-my-zsh template |
| `~/.zshenv` | `brew shellenv` | Work secrets (`SOCAR_DB_*`, `ACCOUNTS_DRIVER_LICENSE_TOKEN`), `TEMPORAL_TARGET`,  | `CODEX_GITHUB_PERSONAL_ACCESS_TOKEN` (no consumer left; plaintext PAT, so revoke it) |
| `~/.zprofile` | `portable` region: `brew shellenv` again, after macOS's `path_helper`, so login shells (terminals, agent shells) find Homebrew's tools before the system's. Not a duplicate of `.zshenv`: `path_helper` runs between the two | JetBrains Toolbox, pipx and Antigravity PATH lines | — |
| `~/.profile`, `~/.bash_profile` | — | deno and sdkman installer lines | — |

The oh-my-zsh custom plugins (`zsh-syntax-highlighting`, `zsh-autosuggestions`, `fast-syntax-highlighting`) are git checkouts. If the plugin list is portable, those checkouts need to be portable too, as chezmoi externals.

## Git
| File | Portable | Peripheral | Stale |
|---|---|---|---|
| `~/.gitconfig` | `core.excludesfile`, the gh credential helper for github.com and gist, the git-lfs filter | `user.name`/`user.email` (work identity), the `includeIf` for leanplan → mynghn identity | Sourcetree difftool/mergetool and `commit.template = ~/.stCommitMsg` (if Sourcetree is unused) |
| `~/.gitignore_global` | The whole file | — | — |

## Terminal
| File | Status |
|---|---|
| `~/.tmux.conf`, `~/.config/starship.toml` | Already chezmoi-owned (whole file) |

## Claude Code
| File | Portable (owned) | Peripheral | Stale |
|---|---|---|---|
| `~/.claude/settings.json` | `statusLine`; `advisorModel`; own hooks (chezmoi-guard, gh-comment-attribution); sync flags; `allowedMcpServers` entries for GitHub’s MCP endpoint, the Atlassian and Datadog plugins and the `dbhub` server (unioned with the machine's); `deniedMcpServers` entry for the claude.ai Datadog connector; `env.DD_MCP_DOMAIN`; `enabledPlugins` for `.chezmoidata/plugins.json` (atlassian, claude-md-management, gopls-lsp, skill-creator, typescript-lsp on; php-lsp, kotlin-lsp, astral (Astral's ty language server and uv/ruff/ty skills), bigquery-data-analytics, datadog off at user level) | other `env` keys (ZeroOps), other `allowedMcpServers` entries (claude.ai connectors such as Slack and Datadog, T3's chrome-devtools and local server; a repo allows others, such as Gmail, in its `.claude/settings.local.json`), other plugins and marketplaces, including the socar marketplace and its plugins | the slack plugin, which duplicates the claude.ai Slack connector |
| `~/.claude/CLAUDE.md` (link to `~/.config/AGENTS.md`), `statusline.sh`, `hooks/*.sh` | Whole | — | — |
| `~/.claude/keybindings.json` | — | — | The only binding is for Orca, so delete it |
| `~/.local/bin/github-mcp-headers` | Whole file. Reads the active github.com credential from `gh` when Claude requests headers. | — | — |
| `~/.claude.json` | User MCP servers via `claude mcp`. GitHub owns `type`, `url` and `headersHelper`. `dbhub` owns `type`, `command` and `args`. | Everything else (app state, project trust, sign-in, usage counters, other servers) | 5 `.claude.json.backup.*` files |
| `~/.claude/settings.json.bak*` | — | — | Stale. They contain the old telemetry token. |

## Codex
| File | Portable | Peripheral |
|---|---|---|
| `~/.codex/AGENTS.md` (link to `~/.config/AGENTS.md`) | Whole | — |
| `~/.codex/config.toml` | Plugin switches (`_default` off; github, slack, google-drive, atlassian-rovo on) and account-app switches (`_default` off; GitHub, Slack, Google Drive, Atlassian on; Datadog and Data go per project); `command` and `args` of the `dbhub` MCP server | Everything else (trust entries, ZeroOps block, app-written settings, other plugin and marketplace tables, including socar's) |
| `~/.codex/memories/` | — | Whole |

## Skills
| Item | Portable | Peripheral |
|---|---|---|
| `grpcurl` (chezmoi source) | Whole | — |
| `.skill-lock.json` | archify and find-skills entries | Other entries (ad hoc `find-skills` installs) |

## T3 Code
| File | Portable | Peripheral |
|---|---|---|
| `~/.t3/userdata/settings.json` | Driver and launch arguments for the Codex and both Claude providers, plus the Chrome provider’s display name | All provider environments and other settings |

## Other coding agents
Gemini, Cursor, Copilot, Droid, Grok, Kimi, pi, omp, OpenClaude, Command Code, Hermes, Amp, Devin and Muse contain **only Orca's hook wiring**, written on 2026-07-30 with a `.bak` beside each file, plus their own app and auth state. Nothing in them is user-authored.
- **Since Orca is retired:** those hook entries, `~/.orca/agent-hooks` and `~/.claude/keybindings.json` are stale. `~/.orca/jira-tokens` is a credential, so the user decides what to do with it.
- **Everything else in these folders:** peripheral.

## Tools
| Item | Verdict |
|---|---|
| `~/.config/zed/settings.json` | **Portable (built)**: hand-tuned (font, panels, inlay hints, git diff base, theme, inline assistant model). Skip `prompts/` and `conversations/`. |
| `~/.config/git/ignore` vs `~/.gitignore_global` | **Duplicates.** Git reads the XDG file only when `core.excludesfile` is unset, so today only `~/.gitignore_global` is read. Keep one: own `~/.config/git/ignore` and drop the `core.excludesfile` override. |
| `~/.config/git/mynghn.identity` | Portable (personal identity), loaded by the peripheral `includeIf` |
| `~/.ssh/config` | Peripheral: it points at a device-specific key path |
| `~/.config/claude/notify.sh` | Stale: no hook calls it any more |
| `~/.config/qmd/index.yml`, `~/.config/metacognition` | Stale: they index or point at the retired Metacognition vault |
| `~/.config/zellij` | Stale: an 18 KB default dump with one change, unused since February |
| `~/.config/gh/config.yml`, `~/.docker/config.json`, `~/.config/containers`, `~/.config/uv`, `~/.testcontainers.properties`, `~/.gitflow_export`, `~/.config/cmux`, `~/.config/socar-cost-settlement`, `~/.config/aicc` | Peripheral: app- or installer-written, work-specific, or secrets |
| `~/.config/temporalio`, `~/.hgignore_global`, `~/.config/iterm2`, `~/.cmuxterm` (about 150 MB of logs), `~/.mgrep` | Stale |

## Memories
- **Codex keeps one global memory** for all projects: `~/.codex/memories/` (`MEMORY.md` is 839 lines, plus a user-profile summary and 22 rollout summaries) and `memories_v2/`.
- **Claude's auto-memory is per project:** `~/.claude/projects/<path>/memory/`, 19 projects. The `-Users-admin` entry is just the project for sessions started in `~`, not a global store.
- **All of it is peripheral.** Memory is machine-written and keeps accumulating.

## Identity
Work and personal identity (git `user.*`, the `gh()` account router, `includeIf` identities) is peripheral. It only matters on this machine.
