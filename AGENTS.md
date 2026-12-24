# chezmoi dotfiles repo

Source state lives in `home/` (`.chezmoiroot`). Repo-only files stay at the root: this file, `docs/`, `tests/`. chezmoi never deploys them.

## Git workflow

- Before editing, check the main checkout for uncommitted changes and other signs of parallel work. Fetch `origin/main` so you can start from the current remote branch.
- If there is no parallel work in the main checkout, fast-forward local `main` as needed, work and commit directly on it, then fetch `origin/main` and rebase/fast-forward if it moved before pushing `main` to `origin`.
- If there is parallel work in the main checkout, work and commit in a separate worktree based on `origin/main`. When the main checkout is free, fetch and fast-forward local `main` to `origin/main`, merge your work into it, re-run checks if `origin/main` moved, and push `main` to `origin`. Preserve any in-progress changes.
- Push a feature branch or open a pull request only when the user explicitly asks for that action.

## Config ownership
Most target files mix **portable** parts, which chezmoi owns, with **peripheral** parts written by apps, installers or the device. chezmoi must keep its parts and never fight the rest. Rationale: `docs/features/0005-portable-peripheral-config/design.md`.

- **Own by structural address, never by text match:** a JSON key path, a TOML/gitconfig key, an ID-marked region, a skill name.
- **Owned → overwrite every apply.** No other value is tolerated.
- **Unowned → pass through untouched.** If the owned parts already conform, emit the input byte for byte, so peripheral edits never show as drift and apply never prompts.
- **Retiring ownership → one-time release, then peripheral.** Write a new frozen `run_once_before_<date>-release-*.py` that removes only what chezmoi wrote: value-guarded, or hash-guarded against every historical version. Never edit a release once pushed. Never use `.chezmoiremove` for retirement. If the written values should stay as they are, skip the release and just stop owning them.
- **Permanent absence** (`.chezmoiremove`, or a rule in a modifier) is for deliberate "must never exist" opinions only. The current one: `.gitconfig` keeps `core.excludesfile` unset.

### Recipes (copy the nearest existing one)
| Target shape | Use | Example |
|---|---|---|
| JSON | `modify_` script with jq. Define `own`, then pass through if `own == .` | `home/dot_claude/modify_settings.json.tmpl` |
| JSONC (comments) | Python: strip comments, compare owned leaves, pass through raw | `home/dot_config/zed/modify_settings.json` |
| TOML that another tool also edits | Python: parse with `tomllib`, find tables by parsed key path, edit owned keys line by line, pass through raw | `home/dot_codex/modify_private_config.toml.tmpl` |
| Line-oriented (shell, ignore files) | `region.py`: one `# >>> chezmoi:<id>` region. Content goes in `.chezmoitemplates/` | `home/modify_dot_zshrc.tmpl` |
| gitconfig | `git config --file` on a temp copy, `--replace-all` | `home/modify_dot_gitconfig.tmpl` |
| Owned list inside a machine-written file | Data in `.chezmoidata/`, merged by name | `home/dot_agents/modify_dot_skill-lock.json.tmpl` |
| Whole file nobody else writes | A plain source file | `home/dot_tmux.conf` |

Never reserialise TOML that another tool locates by comment markers (ZeroOps does this in `~/.codex/config.toml`). If something has to change there, edit it line by line.

## Verify
Run `tests/acceptance.sh` after any change under `home/`, and add cases for new modifiers. It runs these four cases per modifier, then a release fixture and a full `chezmoi apply` in a throwaway `HOME`:
1. conforming input is byte-identical
2. a peripheral change is silent
3. owned drift is repaired and the peripheral part kept
4. the repair is idempotent

Never test against the real `$HOME`. Then run `chezmoi diff` before `chezmoi apply`.
