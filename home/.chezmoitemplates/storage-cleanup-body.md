# storage-cleanup

Free disk space on this machine by deleting what is provably disposable, including things that look precious at first glance: agent worktrees, their leftover files, tool caches.

**Run only on explicit request.** If the user did not name this skill in their current message (`/storage-cleanup`, `$storage-cleanup`, or "run the storage-cleanup skill"), stop now and do nothing. Being loaded or matched by topic is not a request.

The user invoked this skill on purpose. That invocation is their consent to delete everything that meets the rules below without asking. Do not ask per item, do not ask "shall I proceed", and do not stop at a report unless the user said "report only". Ask once, at the end, about the items the rules cannot settle.

## The rule

Delete what can be recovered. Save first what is cheap to save. Ask only when neither holds.

- **Recoverable** means a named mechanism brings it back: the branch still holds the commits, the package manager reinstalls the folder, the tool rebuilds its cache.
- **Cheap to save** means a git bundle, a patch or a tarball under the salvage cap (200 MB per worktree by default) preserves everything that exists only there.
- Size, age and names are never evidence on their own. A folder called `tmp` can hold the only copy of a week's work; a 40 GB cache can be safe to drop. Name-based rules apply only when a marker backs them (`node_modules` next to a `package.json`, a folder holding `pyvenv.cfg`, a valid `CACHEDIR.TAG`).

## Never

- **Cloud-synced folders.** iCloud Drive (often `~/Desktop` and `~/Documents`), `~/Library/Mobile Documents`, `~/Library/CloudStorage`, or any folder with the `com.apple.file-provider-domain-id` extended attribute. Do not even read them: reading a cloud-only file downloads it, and deleting one deletes it on every device. A file whose `ls -lO` flags show `dataless` is cloud-only.
- **Main checkouts of repositories**, branches, stashes, and git objects (`git gc --prune=now`, `git reflog expire`). They cost little space and hold the recovery paths everything else relies on.
- **Credentials and keys**: `~/.ssh`, `~/.gnupg`, `~/.aws`, `~/.kube`, keychains, token and auth files of any tool.
- **App data** in `~/Library/Application Support`, `~/Library/Containers` and `~/Library/Group Containers`, VM and container disk images, container volumes and stopped containers. Report them; the owning app is the way to shrink them.
- **Agent memory and configuration**, for example `~/.claude/settings.json`, `~/.claude/projects/*/memory`, `~/.codex/config.toml`, and auth files.
- **The Trash.** Emptying it is the user's call.
- Anything a running process has open, and anything listed in `~/.local/state/storage-cleanup/keep.txt`.

When deleting by hand, use literal absolute paths. Never build an `rm` target from a variable that could be empty, never use `sudo`, and never pass `--force` twice to git. Some tools leave read-only folders (Go module sources, for example); if `rm -rf` reports "Permission denied", run `chmod -R u+w <path>` on that same path and delete again.

If the agent's permission system refuses a deletion, stop that item and give the user the exact command to run or approve. Do not split it into narrower commands to get past the refusal.

## Procedure

If the invocation names a target ("free 50 GB") stop once it is reached. If it says "report only", run steps 1 and 2 and the inventory parts of 3 and 4, delete nothing, and report.

### 1. Measure

Record free space on the data volume: `df -h /System/Volumes/Data` on macOS, `df -h ~` elsewhere. Re-measure after every batch. Free space is the only true measure: APFS clones (pnpm, uv and Finder copies share blocks) make `du` count the same bytes many times, so one repository can "use" more than the whole disk. Report sizes from `du` as upper bounds, never as space freed.

### 2. Worktrees

`git worktree remove` keeps the branch and its commits in the repository. It loses: uncommitted changes (including edits hidden by `--assume-unchanged` or `--skip-worktree`), untracked files, ignored files (removed silently, even without `--force`), commits reachable only from that worktree's HEAD or HEAD reflog, and commits of submodules initialised in it. The survey checks each of these.

```sh
python3 {{ .chezmoi.homeDir }}/.agents/skills/storage-cleanup/scripts/survey.py > "$TMPDIR/storage-survey.json"
jq '.summary' "$TMPDIR/storage-survey.json"
```

It finds repositories under the home folder (skipping cloud-synced folders and `~/Library`), lists every linked worktree through `git worktree list` (agents nest them deep, for example `<repo>/.claude/worktrees/agent-*`), and gives each a verdict:

| Verdict | Meaning | Action |
|---|---|---|
| `remove` | Nothing is lost. Ignored files are regenerable or byte-identical to the main worktree's copy. | Remove. |
| `salvage` | Something would be lost, and saving it fits under the cap. | Save, verify, remove. |
| `ask` | Saving would exceed the cap, or the repository is gone (orphan). | Ask at step 5. |
| `skip` | Listed in `keep.txt`, locked, used by a process, active within 3 days (git activity, edited files, or a Claude Code transcript for that folder), its branch is the head of an open GitHub pull request, has initialised submodules or other checkouts inside, or not inspectable. | Leave. |

The open pull request check runs `gh pr list` inside each repository (so `gh` picks the account configured for it). If `gh` fails, that repository's worktrees are skipped; pass `--no-pr-check` to both scripts only if the user says open pull requests do not matter.

Before acting, check what the survey cannot see: agent threads that are idle but not finished. The survey sees Claude Code transcripts and open pull requests only. Where the tools exist, also exclude:

- the checkout of every unsettled T3 Code thread (`t3_thread_list` with `settled: false`, then `t3_worktree_list` for each thread: the ref marked `current` gives its worktree);
- worktrees of pinned or unarchived recent Codex chats (`sqlite3 ~/.codex/state_5.sqlite "select cwd from threads where is_pinned = 1 or archived = 0"`, if that database exists).

Otherwise the 3-day idle rule is the only guard; raise it with `--min-idle-days` if the user keeps threads open for long.

Then remove everything with verdict `remove` or `salvage` (paths are passed NUL-separated, so spaces and quotes are safe):

```sh
out=~/storage-recovery/$(date +%Y%m%d-%H%M%S)
jq -j '.worktrees[] | select(.verdict == "remove" or .verdict == "salvage") | .path + "\u0000"' "$TMPDIR/storage-survey.json" \
  | xargs -0 -n 50 python3 {{ .chezmoi.homeDir }}/.agents/skills/storage-cleanup/scripts/reclaim.py --out "$out"
```

`reclaim.py` inspects each path again right before acting and follows the new verdict, so a worktree that changed since the survey is saved or skipped, not lost. It writes bundles, patches (checked to apply to HEAD) and tarballs plus a `receipt.jsonl` (path, branch, head commit, what was saved) to the output folder; its docstring lists the restore commands. Hundreds of worktrees take more than an hour, longer than a background command may run, so start one background command per batch of about 50 paths (the `xargs -n 50` above, split across commands) and wait for each command's completion notice. Do not poll with `pgrep -f <script name>`: the waiting command's own command line contains the name, so it never sees the work end. If a run is cut off anyway, the folder it was working on is left half-deleted, which is safe, because saving happens first. Resume with the paths not yet in `receipt.jsonl` and a new `--out` folder; the script refuses to overwrite earlier saved copies.

Do not run `git worktree prune`. A worktree that is only temporarily missing (on an unmounted volume, or moved) loses its link and its detached commits, and the records it would drop take a few kilobytes. Report the survey's `prunable_entries` instead.

### 3. Caches, through their owners

Use each tool's own command; editing a cache by hand can corrupt it while the tool runs (uv says so explicitly). Run what is installed, one at a time, measuring after each:

| Tool | Command | What it drops |
|---|---|---|
| uv | `uv cache prune` | entries no longer used. `uv cache clean` drops everything and is also recoverable (re-download), but ask first: it can be tens of gigabytes to fetch again |
| Go | `go clean -cache` | build cache (not the module cache) |
| pnpm | `pnpm store prune` | packages no project references |
| npm | `npm cache clean --force` | the whole download cache; npm calls it self-healing |
| Homebrew | `brew cleanup` | old versions, and downloads older than 120 days |
| Podman / Docker | `podman image prune -f`, `podman builder prune -f` | dangling images and build cache |

Gradle and Playwright clean their caches themselves; leave them.

**Container images pulled from a public registry** are recoverable by pulling again. Remove the ones no container uses (in any state), by name or ID, without `--force`, so the engine itself refuses one in use:

```sh
podman images --format '{{ "{{" }}.ID{{ "}}" }} {{ "{{" }}.Repository{{ "}}" }}:{{ "{{" }}.Tag{{ "}}" }}' \
  | grep -E ' (docker\.io|ghcr\.io|quay\.io|registry\.k8s\.io|public\.ecr\.aws|mcr\.microsoft\.com|gcr\.io)/' \
  | grep -vFf <(podman ps -a --format '{{ "{{" }}.ImageID{{ "}}" }}') \
  | awk '{print ($2 ~ /:<none>$/ ? $1 : $2)}' | xargs podman rmi   # untagged ones by ID
```

Leave locally built images (`localhost/...`), which may not be rebuildable, and images from private registries (for example `*.dkr.ecr.*.amazonaws.com`), whose tags lifecycle policies may have deleted; list them in step 5. Never remove containers or volumes: a stopped container's filesystem and a volume can hold the only copy of data.

VM-backed engines (Podman, Docker Desktop, OrbStack) keep images in a sparse disk file, so space freed inside the VM returns to the Mac only once the guest discards the freed blocks. Measure free space on the Mac before and after. If it did not move, run `podman machine ssh sudo fstrim -av` (it only discards unused blocks) and measure again; if it still did not move, report that rather than touching the disk image.

Then caches without a prune command. A folder with a valid `CACHEDIR.TAG` (first 43 bytes `Signature: 8a477f597d28d172789f06886806bc55`) holds only regenerable data by that tag's specification; delete its contents when its owner is not running.

`~/Library/Caches/<app>` ("files the app can re-create easily", by Apple's contract) and `~/.cache/<tool>` ("non-essential", by the XDG specification) are only a presumption, because apps break those contracts. On one real machine they held an IDE's local file history (`JetBrains/*/LocalHistory`), backups, a cached cloud credential and evaluation outputs; Hugging Face keeps its login token in `~/.cache/huggingface/token`. So for each such folder:

1. Prefer the tool's own clean command if it has one.
2. Look inside. Delete only download, HTTP, build and updater caches: package archives, browser cache data, installer downloads, compiled artefacts.
3. Leave anything that looks like history, backups, credentials, tokens, logs the user may want, or outputs of work. Credentials are covered by the Never list even inside a cache.
4. Delete only when the owner is not running (`pgrep -f` on the app or tool name). If you cannot tell who owns it, leave it.

Leave `~/Library/Caches/com.apple.*` to macOS.

### 4. Dependency folders in idle projects

In main checkouts with no git activity for 30 days, these folders are reinstallable: `node_modules` (next to `package.json`), virtual environments (folders holding `pyvenv.cfg`, unless their `src/` holds editable git clones), Cargo or Maven `target`, Gradle `build` and `.gradle`, and folders with a valid `CACHEDIR.TAG`. Before deleting one, confirm git ignores it (`git check-ignore -q <folder>`), that it holds no tracked files (`git ls-files <folder>` is empty), and that it contains no other checkout (no `.git` inside). Delete, measure, and stop this step early if free space barely moves: clones from the package manager's store often share most of their blocks.

### 5. Ask once

Collect everything the rules could not settle into one question, with paths, `du` upper bounds and the reason each is not provable. Typical items:

- worktrees with verdict `ask` (too much unique data, or orphans);
- worktrees that contain other checkouts (verdict `ask`). With `--confirmed`, `reclaim.py` handles the inner ones first: a nested worktree by the same rules, a nested clone by bundling commits no remote has, saving its changes and untracked files, then deleting it. A clone that borrows objects from a local repository (`git clone --shared`) may not bundle; it is deleted only if every one of its branches is reachable in that repository;
- worktrees skipped with a reason starting `manual:` (initialised submodules). The scripts never remove these, because the submodules' commits live inside the worktree; offer to push or bundle them by hand;
- agent output kept outside git: job scratch folders such as `~/.claude/jobs/*/tmp` (Claude Code's docs list `jobs/` as state to keep), evaluation outputs under `~/.claude/projects/*/artifacts`;
- agent transcripts: suggest lowering Claude Code's `cleanupPeriodDays` setting rather than deleting transcripts by hand;
- earlier `~/storage-recovery/*` folders, which the user may now let go;
- container leftovers the default rule keeps: stopped containers, unused volumes, and unused images that were built locally or pulled from private registries (`podman container prune -f`, `podman volume prune -f`, `podman image prune -a -f`, then `podman machine ssh sudo fstrim -av`). A volume or a stopped container can hold the only copy of test data, so name what each holds when you ask;
- large app data and VM disks, which only their apps can shrink.

In Claude Code use AskUserQuestion with multiple selection; elsewhere a numbered list. For worktrees the user approves, run `reclaim.py --confirmed --out "$out" <approved paths>`, passing only the approved paths: `--confirmed` applies to every path in that call. It still saves what fits under the cap and lists the rest in the receipt. Append every path the user says to keep, with today's date, as a line `<absolute path> <date>` to `~/.local/state/storage-cleanup/keep.txt`. Both scripts skip those paths from then on, and you should not ask about them again.

### 6. Report

Lead with the free-space change. Then, per category: what was removed, what was saved and where (the receipt path), what was skipped and why, and anything that failed, quoting the error. Do not round failures into successes.
