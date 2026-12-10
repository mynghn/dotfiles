# Portable vs peripheral config in one file — design proposal

Status: proposal, awaiting decisions (bottom). Branch: `feat/portable-peripheral-config`.

## Rule
Each managed file declares what chezmoi owns by **structural address**, never by exact text:
a JSON key path, a tagged Markdown block name, a skill name, or the presence of one include line.
Every address is in one of three states:

- **set**: chezmoi restores it on apply.
- **removed** (tombstone): chezmoi deletes it on apply. This is how a retirement reaches other machines.
- **untouched**: peripheral. It is never rewritten, and changing it keeps `chezmoi status` silent.

Extend the two modifiers that already follow this rule, `modify_settings.json` (jq key paths) and `modify_AGENTS.md` (tagged blocks). Don't build a framework.

## Per file
| File | Address | Set | Removed | Untouched (peripheral) |
|---|---|---|---|---|
| `~/.claude/settings.json` | jq key path | statusLine, own hooks, sync flags, allowedMcpServers, per-plugin `enabledPlugins` keys (github, LSPs) | Old overrides (`alwaysThinkingEnabled`, `permissionMode`, `includeGitInstructions`, `effortLevel`, `modelSettings`), Orca hooks, compound-engineering/figma plugin keys | `env` (ZeroOps), `advisorModel`, socar plugins and marketplace, anything else |
| `~/AGENTS.md` | `<tag>` block name | Owned blocks | Metacognition blocks (retired), any block in a `RETIRED` list. This replaces today's "delete it by hand on each machine". | Unknown blocks |
| `~/.agents/.skill-lock.json` | skill name | archify, find-skills | Retired skills | Entries other tools add |
| `~/.zshrc`, `~/.zshenv` | One include line, found by regex on the path, anywhere in the file | `source ~/.config/zsh/portable-{rc,env}.zsh`, appended if missing | — | Every other line, including installer appends and tokens |
| `~/.codex/config.toml` | — | Nothing (Codex runs on defaults) | — | Whole file. If tables are owned later, use line surgery, never parse-and-reserialise, because ZeroOps finds its block by comment markers. |

The portable shell content lives in chezmoi-owned files under `~/.config/zsh/`. Tokens in those files are fetched at startup (`$(gh auth token)`), never stored as literals.

## Per-machine differences
One data key, `machine_class = personal | work`, set once per machine through `promptStringOnce` in `.chezmoi.toml.tmpl`. Ownership can depend on it. For example, socar-marketplace stays untouched on work machines and can be tombstoned on personal ones.

## Other machines (one-time)
Commit `8ca3866` stopped setting several keys but tombstones nothing. The reset on this machine ran from a temp script that is not in the repo. Other machines therefore still have the old settings, Orca hooks, compound-engineering and the old Codex `config.toml`. Fix with tombstones (above) plus an optional `run_once_` migration that parks, not deletes, what tombstones can't express, such as whole files.

## Instruction double-load (verify)
This session's opening context held the `AGENTS.md` text twice: once from `~/.claude/CLAUDE.md` (a symlink) and once from `~/AGENTS.md`, found by walking up from a working folder under `~`. That contradicts the documented deduplication on 2.1.341. If a fresh session under `~` shows the same, move the real file off the walk path (for example `~/.config/agents/AGENTS.md`) and point both global links there.

## Acceptance (scripted, non-interactive, per file)
1. Change a peripheral part: `chezmoi status` stays silent and `chezmoi apply` does not prompt.
2. Change an owned part: apply restores it, and the rest of the file is byte-identical.
3. Plant a tombstoned address: apply removes it.

Dependencies: `jq` and `python3` on every machine. chezmoi's `setValueAtPath`/`toPrettyJson` were rejected for JSON because they sort keys, and Claude rewrites the file in its own order, so status would never settle.
