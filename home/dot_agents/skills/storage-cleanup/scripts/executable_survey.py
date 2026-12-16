#!/usr/bin/env python3
"""Read-only inventory of git worktrees, with a removal verdict for each.

Prints JSON to stdout. Changes nothing on disk: git runs with
--no-optional-locks, so even the index is left alone.

Removing a linked worktree deletes its folder and its private git folder. The
branch and its commits stay in the repository. What is lost:
  - uncommitted changes, including ones hidden by --assume-unchanged or --skip-worktree
  - untracked and ignored files
  - commits reachable only from this worktree's HEAD or HEAD reflog
  - commits of submodules initialised in this worktree

Verdicts:
  remove   nothing is lost: ignored files are regenerable or identical to the main worktree's copy
  salvage  something would be lost, and saving it fits under --salvage-cap-mb
  ask      saving would exceed the cap, other checkouts are nested inside, or the worktree's
           repository is gone (orphan)
  skip     kept by the user, locked, in use, recently active, its branch has an open pull
           request, has initialised submodules, inside a cloud-synced folder, or not inspectable
"""
import argparse, hashlib, json, os, re, shutil, subprocess, sys, threading, time
from concurrent.futures import ThreadPoolExecutor

HOME = os.path.realpath(os.path.expanduser("~"))
KEEP_FILE = os.path.join(HOME, ".local", "state", "storage-cleanup", "keep.txt")
DATALESS = 0x40000000  # SF_DATALESS: file content lives in the cloud; reading it downloads it
PRUNE_NAMES = {"node_modules", ".venv", "venv", "__pycache__", ".pnpm-store", ".gradle", ".Trash", ".npm", ".cache"}
CACHEDIR_SIG = b"Signature: 8a477f597d28d172789f06886806bc55"


def git(cwd, *args, check=False, stdin=None, env=None):
    r = subprocess.run(["git", "--no-optional-locks", "-C", cwd, *args], input=stdin, capture_output=True,
                       env=None if env is None else {**os.environ, **env})
    if check and r.returncode:
        raise RuntimeError(f"git {' '.join(args)} in {cwd}: {r.stderr.decode(errors='replace').strip()}")
    return r.returncode, r.stdout


def cloud_roots():
    """Folders owned by a File Provider (iCloud Drive, Dropbox, Google Drive...), found structurally."""
    roots = [os.path.join(HOME, "Library"), os.path.join(HOME, ".Trash")]
    for name in os.listdir(HOME):
        p = os.path.join(HOME, name)
        if os.path.isdir(p) and not os.path.islink(p):
            r = subprocess.run(["xattr", "-p", "com.apple.file-provider-domain-id", p], capture_output=True)
            if r.returncode == 0:
                roots.append(p)
    return roots


def under(path, roots):
    return any(path == r or path.startswith(r.rstrip("/") + "/") for r in roots)


def lsof_paths():
    """Every path a process has open or uses as its working directory; None if that cannot be read."""
    r = subprocess.run(["lsof", "-n", "-w", "-F", "n"], capture_output=True)
    paths = {l[1:].decode(errors="replace") for l in r.stdout.splitlines() if l.startswith(b"n/")}
    return paths or None  # a sandbox can hide every process; that is "cannot tell", not "nothing in use"


_pr_lock = threading.Lock()


def open_pr_branches(repo, ctx):
    """Head branches of open GitHub pull requests for `repo`: an empty set if it has no GitHub remote,
    None if they cannot be listed. Asked once per repository; gh runs inside the checkout so it picks
    the account configured for it."""
    if not ctx["pr_check"]:
        return set()
    with _pr_lock:
        if repo not in ctx["prs"]:
            _, url = git(repo, "remote", "get-url", "origin")
            if b"github.com" not in url:
                ctx["prs"][repo] = set()
            else:
                try:
                    r = subprocess.run(["gh", "pr", "list", "--state", "open", "--limit", "1000", "--json", "headRefName",
                                        "--jq", ".[].headRefName"], cwd=repo, capture_output=True, timeout=120)
                    ctx["prs"][repo] = set(r.stdout.decode().split()) if r.returncode == 0 else None
                except (OSError, subprocess.TimeoutExpired):
                    ctx["prs"][repo] = None
        return ctx["prs"][repo]


def kept_paths():
    try:
        with open(KEEP_FILE) as fh:
            lines = [l.strip() for l in fh if l.strip() and not l.startswith("#")]
    except OSError:
        return []
    # "<absolute path> <date>"; the path may contain spaces, so only split off a trailing date
    return [re.sub(r"\s+\d{4}-\d{2}-\d{2}$", "", l) for l in lines]


def cachedir_tagged(d):
    try:
        with open(os.path.join(d, "CACHEDIR.TAG"), "rb") as f:
            return f.read(len(CACHEDIR_SIG)) == CACHEDIR_SIG
    except OSError:
        return False


def regenerable(d):
    """A directory a package manager or build tool recreates from files that stay in git."""
    name, parent = os.path.basename(d), os.path.dirname(d)
    has = lambda *fs: any(os.path.exists(os.path.join(parent, f)) for f in fs)
    if os.path.isfile(os.path.join(d, "pyvenv.cfg")):
        src = os.path.join(d, "src")  # editable installs clone repositories here; those may hold local commits
        return not (os.path.isdir(src) and any(os.path.exists(os.path.join(src, x, ".git")) for x in os.listdir(src)))
    if cachedir_tagged(d) or name == "__pycache__":
        return True
    if name == "node_modules":
        return has("package.json")
    if name in ("dist", "build", ".next", ".turbo", ".svelte-kit", "coverage"):
        return has("package.json")
    if name in ("build", ".gradle", ".kotlin"):
        return has("build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts")
    if name == "target":
        return has("Cargo.toml", "pom.xml")
    if name in (".terraform", ".terragrunt-cache"):
        return has("terragrunt.hcl") or any(f.endswith(".tf") for f in os.listdir(parent))
    if name == "charts":  # ignored Helm dependency archives, rebuilt by `helm dependency build`
        return has("Chart.yaml")
    return False


def sha256(p):
    h = hashlib.sha256()
    with open(p, "rb") as f:
        for b in iter(lambda: f.read(1 << 20), b""):
            h.update(b)
    return h.hexdigest()


def same_file(a, b):
    try:
        sa, sb = os.lstat(a), os.lstat(b)
    except OSError:
        return False
    return sa.st_size == sb.st_size and sha256(a) == sha256(b)


def size(p):
    try:
        return os.lstat(p).st_size
    except OSError:
        return 0


def ignored_files(wt, main_wt, cap):
    """Ignored files that exist only in this worktree, and checkouts nested inside its ignored folders.

    A file is disposable if it sits in a regenerable directory or is byte-identical
    to the same path in the main worktree, which this skill never removes. Once the
    unique bytes pass `cap`, the rest is listed as unique without hashing, so the list
    stays complete and nested checkouts are still found.
    """
    _, out = git(wt, "ls-files", "-z", "--others", "--ignored", "--exclude-standard", "--directory")
    unique, nested, regen, total = [], [], {}, [0]

    def inside_regenerable(p):
        """Git lists files one by one inside a folder with its own .gitignore (pytest does this), so check every enclosing folder."""
        d = os.path.dirname(p)
        while d.startswith(wt + "/"):
            if d not in regen:
                regen[d] = regenerable(d)
            if regen[d]:
                return True
            d = os.path.dirname(d)
        return False

    def consider(rel):
        p = os.path.join(wt, rel)
        st = os.lstat(p)
        if st.st_flags & DATALESS:
            raise RuntimeError(f"cloud-only file {p}")
        if os.path.basename(p) == ".DS_Store" or p.endswith(".pyc"):
            return
        if total[0] <= cap and main_wt and not os.path.islink(p) and same_file(p, os.path.join(main_wt, rel)):
            return
        unique.append(rel)
        total[0] += st.st_size

    for rel in filter(None, out.decode(errors="surrogateescape").split("\0")):
        p = os.path.join(wt, rel.rstrip("/"))
        if inside_regenerable(p):
            continue
        if not os.path.isdir(p) or os.path.islink(p):
            consider(rel.rstrip("/"))
            continue
        if regenerable(p):
            continue
        for d, dirs, files in os.walk(p):
            if os.path.lexists(os.path.join(d, ".git")):
                nested.append(d)
                dirs[:] = []
                continue
            dirs[:] = [x for x in dirs if not regenerable(os.path.join(d, x))]
            for f in files:
                consider(os.path.relpath(os.path.join(d, f), wt))
    return unique, total[0], nested


def hidden_changes(wt):
    """Tracked files whose edits `git status` does not show: --assume-unchanged (lowercase tag) or --skip-worktree (S)."""
    _, out = git(wt, "ls-files", "-v", "-z")
    flagged = [e[2:] for e in out.decode(errors="surrogateescape").split("\0") if len(e) > 2 and (e[0].islower() or e[0] == "S")]
    flagged = [r for r in flagged if os.path.isfile(os.path.join(wt, r)) and not os.path.islink(os.path.join(wt, r))]
    if not flagged:
        return []
    _, staged = git(wt, "ls-files", "-s", "-z", "--", *flagged)
    index = {}
    for e in staged.decode(errors="surrogateescape").split("\0"):
        if "\t" in e:
            meta, path = e.split("\t", 1)
            index[path] = meta.split()[1]
    # --no-filters keeps this read-only (a clean filter such as git-lfs may write); a filtered file then
    # looks changed, which only errs toward saving it.
    _, disk = git(wt, "hash-object", "--no-filters", "--stdin-paths", stdin="\n".join(flagged).encode(errors="surrogateescape"))
    return [r for r, h in zip(flagged, disk.decode().split()) if index.get(r) != h]


def lost_commits(wt, admin_dir):
    """Commits reachable only from this worktree's HEAD or its HEAD reflog, which die with the worktree."""
    tips = set()
    try:
        with open(os.path.join(admin_dir, "logs", "HEAD"), errors="replace") as fh:
            tips = {l.split()[1] for l in fh if len(l.split()) > 1}
    except OSError:
        pass
    _, head = git(wt, "rev-parse", "HEAD")
    tips.add(head.decode().strip())
    tips.discard("0" * 40)
    _, out = git(wt, "rev-list", "--ignore-missing", *sorted(tips), "--not", "--branches", "--remotes", "--tags", check=True)
    lost = set(out.decode().split())
    return sorted(tips & lost), len(lost)


def inspect(wt, main_wt, admin_dir, locked, ctx):
    """Facts about one linked worktree, then a verdict. Also used by reclaim.py right before acting."""
    f = {"path": wt, "repo": main_wt, "admin_dir": admin_dir, "locked": locked, "reasons": []}
    if under(wt, ctx["cloud"]):
        f.update(verdict="skip", reasons=["inside a cloud-synced or system folder"])
        return f
    if under(wt, ctx["keep"]):
        f.update(verdict="skip", reasons=[f"kept by the user in {KEEP_FILE}"])
        return f
    try:
        _, head = git(wt, "rev-parse", "HEAD", check=True)
        f["head"] = head.decode().strip()
        rc, br = git(wt, "symbolic-ref", "--short", "-q", "HEAD")
        f["branch"] = br.decode().strip() if rc == 0 else None
        _, st = git(wt, "status", "--porcelain=v1", "-z", "--untracked-files=all", "--ignore-submodules=none", check=True)
        entries = [e for e in st.decode(errors="surrogateescape").split("\0") if len(e) > 3 and e[2] == " "]
        changed = [e[3:] for e in entries if not e.startswith("??")]
        untracked = [e[3:] for e in entries if e.startswith("??")]
        nested = [os.path.join(wt, u.rstrip("/")) for u in untracked if u.endswith("/")]  # git shows a nested repository as one folder
        untracked = [u for u in untracked if not u.endswith("/")]
        hidden = hidden_changes(wt)
        f["lost_commit_tips"], f["lost_commits"] = lost_commits(wt, admin_dir)
        unique, unique_bytes, nested_ignored = ignored_files(wt, main_wt, ctx["cap"])
        f.update(tracked_changes=len(changed), hidden_changes=hidden, untracked=untracked,
                 unique_ignored=unique, nested_checkouts=nested + nested_ignored)
        f["save_files"] = untracked + hidden + unique
        f["salvage_bytes"] = sum(size(os.path.join(wt, r)) for r in untracked + hidden) + unique_bytes
        stamps = [os.path.join(admin_dir, x) for x in ("HEAD", "index", "logs/HEAD")]
        stamps += [os.path.join(wt, r) for r in changed + untracked + hidden + unique]
        mtimes = [os.lstat(p).st_mtime for p in stamps if os.path.lexists(p)]
        transcripts = os.path.join(HOME, ".claude", "projects", re.sub(r"[^A-Za-z0-9]", "-", wt))
        if os.path.isdir(transcripts):
            mtimes += [os.lstat(os.path.join(transcripts, x)).st_mtime for x in os.listdir(transcripts)]
        f["idle_days"] = round((time.time() - max(mtimes)) / 86400, 1) if mtimes else None
    except (RuntimeError, OSError, ValueError) as e:
        f.update(verdict="skip", reasons=[f"could not inspect: {e}"])
        return f

    if locked:
        f["reasons"].append("locked with `git worktree lock`")
    if ctx["open"] is None:
        f["reasons"].append("cannot list open files (lsof returned nothing), so use cannot be ruled out")
    elif any(p == wt or p.startswith(wt + "/") for p in ctx["open"]):
        f["reasons"].append("a running process uses it")
    if f["idle_days"] is not None and f["idle_days"] < ctx["min_idle"]:
        f["reasons"].append(f"active {f['idle_days']} days ago")
    if f["branch"]:
        heads = open_pr_branches(main_wt, ctx)
        if heads is None:
            f["reasons"].append("could not list open pull requests with gh; pass --no-pr-check to ignore them")
        elif f["branch"] in heads:
            f["reasons"].append("its branch has an open pull request; the work is still in progress")
    if os.path.isdir(os.path.join(admin_dir, "modules")):
        f["reasons"].append("manual: has submodules initialised here; their commits live only in this worktree")
    if f["reasons"]:
        f["verdict"] = "skip"
    elif f["nested_checkouts"]:
        f["verdict"] = "ask"  # reclaim.py --confirmed saves and removes the inner checkouts first
        f["reasons"].append("contains other checkouts; with --confirmed their unique commits and changes are saved first")
    elif not (f["tracked_changes"] or f["save_files"] or f["lost_commits"]):
        f["verdict"] = "remove"
    elif f["salvage_bytes"] <= ctx["cap"]:
        f["verdict"] = "salvage"
    else:
        f["verdict"] = "ask"
        f["reasons"].append(f"saving unique data would take over {ctx['cap'] >> 20} MB")
    return f


def is_orphan(d):
    """A .git file naming a linked worktree's git folder that no longer exists."""
    try:
        with open(os.path.join(d, ".git")) as fh:
            gitdir = fh.read().split("gitdir:", 1)[-1].strip()
    except OSError:
        return None
    gitdir = os.path.normpath(os.path.join(d, gitdir))  # relative paths are relative to the worktree
    if "/worktrees/" not in gitdir or "/modules/" in gitdir or os.path.isdir(gitdir):
        return None
    if git(d, "rev-parse", "--git-dir")[0] == 0:
        return None
    return gitdir


def find_repos(roots, cloud, max_depth):
    """Main repositories and orphan worktrees."""
    repos, orphans = set(), []
    for root in roots:
        base = root.rstrip("/").count("/")
        for d, dirs, files in os.walk(root):
            if under(d, cloud) or d.count("/") - base >= max_depth:
                dirs[:] = []
                continue
            if ".git" in dirs:
                repos.add(d)
            elif ".git" in files:
                gone = is_orphan(d)
                if gone:
                    orphans.append({"path": d, "missing_gitdir": gone, "verdict": "ask",
                                    "reasons": ["its repository is gone; git cannot tell tracked from untracked files"]})
            dirs[:] = [x for x in dirs if x not in PRUNE_NAMES and x != ".git"]
    return sorted(repos), orphans


def worktrees_of(repo):
    """(main worktree, [(path, admin dir, locked)] for linked worktrees, prunable entries)."""
    _, out = git(repo, "worktree", "list", "--porcelain", "-z")
    rows, cur = [], {}
    for field in out.decode(errors="surrogateescape").split("\0") + [""]:
        if field == "":
            if cur:
                rows.append(cur)
            cur = {}
            continue
        k, _, v = field.partition(" ")
        cur[k] = v or True
    linked, prunable = [], []
    for r in rows[1:]:  # rows[0] is the main worktree
        if "prunable" in r:
            prunable.append(r["worktree"])
            continue
        rc, gd = git(r["worktree"], "rev-parse", "--path-format=absolute", "--git-dir")
        if rc == 0:
            linked.append((r["worktree"], gd.decode().strip(), "locked" in r))
    return (rows[0]["worktree"] if rows else repo), linked, prunable


def context(args):
    return {"cloud": cloud_roots(), "open": lsof_paths(), "keep": kept_paths(), "prs": {},
            "pr_check": not args.no_pr_check, "min_idle": args.min_idle_days, "cap": args.salvage_cap_mb << 20}


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--root", action="append", help="folder to search (default: home)")
    ap.add_argument("--max-depth", type=int, default=7)
    ap.add_argument("--min-idle-days", type=float, default=3)
    ap.add_argument("--salvage-cap-mb", type=int, default=200)
    ap.add_argument("--jobs", type=int, default=8)
    ap.add_argument("--no-pr-check", action="store_true", help="do not hold back worktrees whose branch has an open pull request")
    args = ap.parse_args()
    ctx = context(args)
    repos, orphans = find_repos([os.path.realpath(r) for r in (args.root or [HOME])], ctx["cloud"], args.max_depth)

    jobs, report_repos, seen = [], [], set()
    for repo in repos:
        try:
            main_wt, linked, prunable = worktrees_of(repo)
        except (KeyError, OSError):
            continue
        if main_wt != repo:
            continue  # the same repository is reached through its main worktree
        report_repos.append({"path": repo, "linked_worktrees": len(linked), "prunable_entries": prunable})
        for wt, admin, locked in linked:
            if wt not in seen:
                seen.add(wt)
                jobs.append((wt, main_wt, admin, locked))
    with ThreadPoolExecutor(args.jobs) as ex:
        found = list(ex.map(lambda j: inspect(*j, ctx), jobs))

    summary = {}
    for f in found + orphans:
        summary[f["verdict"]] = summary.get(f["verdict"], 0) + 1
    json.dump({"generated": time.strftime("%Y-%m-%dT%H:%M:%S%z"), "free_bytes": shutil.disk_usage(HOME).free,
               "summary": summary, "repos": report_repos, "worktrees": found, "orphans": orphans},
              sys.stdout, indent=1)


if __name__ == "__main__":
    main()
