# Portable vs peripheral config in one file — design proposal

Status: rules agreed 2026-12-11; per-file ownership in [classification.md](classification.md). Branch: `feat/portable-peripheral-config`.

## Scope
chezmoi cares only about what chezmoi owns. Peripheral parts, whether app-written, installer-written or device-specific (ZeroOps, socar-marketplace, Codex trust entries, tokens), are managed on their own. chezmoi never reads, writes or complains about them.

## Rule
Each managed file declares what chezmoi owns by **structural address**, never by exact text: a JSON key path, a tagged Markdown block name, a skill name, or the presence of one include line.

- **Owned:** chezmoi overwrites it with its value on every apply. No other value is tolerated. If a key is opinionated, chezmoi wins.
- **Unowned:** never rewritten, and changing it keeps `chezmoi status` silent.

Extend the two modifiers that already follow this rule, `modify_settings.json` (jq key paths) and `modify_AGENTS.md` (tagged blocks). Don't build a framework.

## Retiring ownership ≠ enforcing absence
When chezmoi stops owning an address, it must clean up its old value once on each machine, then let the address become peripheral.

- **One-time release (`run_once_` script):** removes values chezmoi itself used to set. After that, a user's own `/config` choice for the same key survives. A permanent tombstone would delete that choice forever.
  - **Frozen once shipped:** `run_once_` is keyed by content, so an edit re-runs the script everywhere. Each new release gets a new script.
  - **Value-guarded:** a key is removed only if it still holds exactly the value chezmoi set. For example, the old Codex modifier wrote `approvals_reviewer = "auto_review"`, while this machine had `"user"`, which was the user's own choice.
- **Permanent absence (`.chezmoiremove`, or a modifier rule):** reserved for a deliberate opinion that something must never exist. It is never used for retirement. Retired skills and hooks get the same one-time release as keys and then become peripheral.

### Release list (values chezmoi set before 2026-12-11)
| File | Released addresses |
|---|---|
| `~/.claude/settings.json` | `alwaysThinkingEnabled`, `permissionMode`, `includeGitInstructions`. The dispatch hook entry is already dropped by the modifier's own-hooks rule. |
| `~/.codex/config.toml` (formerly `modify_private_config.toml`) | The `# chezmoi-managed: portable Codex defaults` comment, `approvals_reviewer`; `[features] hooks, memories`; `[desktop] show-context-window-usage, enabled-reasoning-efforts`; `[memories] generate_memories, use_memories`; `[tui] status_line, status_line_use_colors`. This list was checked against the full old modifier. Removal is line-based and value-guarded, and it skips anything between ZeroOps markers, tolerating an unpaired marker (this machine had `END` without `BEGIN`). **`[features] hooks = true` is kept:** ZeroOps adds its own copy only when no `[features]` table exists, so elsewhere its hooks may depend on chezmoi's line. Tables left empty are dropped. A `.bak` copy is kept. |

## Per file (steady state)
| File | Owned address |
|---|---|
| `~/.claude/settings.json` | statusLine, own hooks (entries pointing at `~/.claude/hooks/`), sync flags, `enabledPlugins["github@claude-plugins-official"]`. **`allowedMcpServers` is owned per entry:** chezmoi's entries are always present, and entries a machine adds are kept (a union). Everything else is peripheral: env/ZeroOps, other plugins, marketplaces, advisorModel. |
| `~/AGENTS.md` | Owned tagged blocks. The Metacognition blocks were never chezmoi-owned, so the user removes them by hand during the rewrite. A permanent rule would fight the planned Metacognition rebuild. Where the file lives depends on the double-load check below. |
| `~/.agents/.skill-lock.json` | A modifier owns the archify and find-skills entries by name and removes retired names. The reason is skills installed ad hoc through `find-skills`. (The earlier apply prompt was only a file-mode difference left by the reset.) `run_after_npx-skills.sh` installs **owned names only**. Otherwise a retired skill would be removed by `.chezmoiremove` and reinstalled on every apply. |
| `~/.zshrc`, `~/.zshenv` | **Open: include line vs in-file region.** With an include line, an uncommented `source …/portable-{rc,env}.zsh` line is detected by regex (a commented-out copy doesn't count). It is inserted at a defined point, because order matters in `.zshrc`. The portable content lives in chezmoi-owned files with no literal secrets. |
| `~/.codex/config.toml` | Nothing after the one-time release. |

## Acceptance (scripted, non-interactive, per file)
1. Change a peripheral part: `chezmoi status` stays silent and `chezmoi apply` does not prompt.
2. Change an owned part: apply restores it, and the rest of the file is byte-identical.
3. Release: the first apply removes the released values. A later user-set value survives the next apply.
4. A peripheral and an owned part both change before one apply. The owned part is restored and the peripheral part is kept.

Tests run with `HOME` pointed at a temp directory and `--exclude=scripts`, so they never touch the real home or call npx.

Dependencies: `jq`, `python3` and `awk` on every machine. chezmoi's `setValueAtPath`/`toPrettyJson` were rejected because they sort keys, and Claude rewrites the file in its own order, so status would never settle.

## Open, to verify
- Instruction double-load. This session's opening context held the `AGENTS.md` text twice: once from the `~/.claude/CLAUDE.md` symlink and once from `~/AGENTS.md`, found by walking up from a working folder under `~`. If a fresh session under `~` shows the same, move the real file off the walk path and point both global links at it.
- Whether Claude auto-installs an enabled plugin that is missing on a machine, or only warns.
