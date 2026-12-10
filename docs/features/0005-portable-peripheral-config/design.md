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
| `~/.claude/settings.json` | statusLine; sync switches; the GitHub plugin; hook entries whose command is a chezmoi hook script; chezmoi's `allowedMcpServers` entries, unioned with the machine's | jq modifier |
| `~/.config/zed/settings.json` | 19 hand-tuned leaves | Python JSONC modifier |
| `~/.agents/.skill-lock.json` | archify and find-skills entries (`.chezmoidata/skills.json`). The npx installer installs only these. | Templated jq modifier |
| `~/.zshrc`, `~/.zshenv` | `portable` region: oh-my-zsh + plugins and starship; brew, plus the GitHub plugin token from the active gh account | `region.py` |
| `~/.config/git/ignore` | `portable` region (the single global ignore file) | `region.py` |
| `~/.gitconfig` | lfs filter; gh credential helper at `lookPath "gh"` (skipped without gh); `core.excludesfile` kept unset (deliberate permanent rule) | `git config --file` |
| oh-my-zsh, zsh-autosuggestions, zsh-syntax-highlighting | Whole checkouts | chezmoi git-repo externals |
| `~/.config/AGENTS.md` | Owned tagged blocks at the head; other blocks pass through. `~/.claude/CLAUDE.md` and `~/.codex/AGENTS.md` link here | Python modifier |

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
