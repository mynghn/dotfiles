#!/usr/bin/env python3
"""Remove git worktrees, saving anything that exists only in them first.

Each path is inspected again right before it is touched, with the same rules as
survey.py, so a worktree that changed since the survey is not removed on stale facts.

  remove   -> git worktree remove (no --force, so git itself refuses if anything appeared)
  salvage  -> save, verify the saved copy, then git worktree remove --force
  ask      -> only with --confirmed: save what fits under the cap, list the rest, remove.
              Checkouts nested inside are handled first: a nested worktree by these same rules,
              a nested clone by bundling its commits that no remote has (or, when it borrows
              objects from another local repository, by proving that repository has them),
              saving its uncommitted changes and untracked files, then deleting it.
  skip     -> never touched

With --remove-only (autonomous-safe mode), only worktrees whose fresh verdict is
'remove' are touched; 'salvage', 'ask', and 'skip' are all left alone, and
--confirmed / --no-pr-check are rejected.

Read-only folders (Go module sources, for example) are made writable when a removal
fails on them. A run that was interrupted can be resumed with a new --out folder;
saved copies are never overwritten.

Saved data and a receipt (one JSON line per path) go to --out, by default
~/storage-recovery/<timestamp>/. To restore a worktree from its receipt line:
  git -C <repo> worktree add <path> <branch, or head for a detached one>
  lost commits         git -C <repo> fetch <bundle> 'refs/storage-cleanup/*:refs/heads/restored/*'
  a nested clone       git clone <bundle> <path>, or clone its recorded remote and fetch the bundle
  uncommitted changes  git -C <path> apply <patch>
  files                tar -xzf <tarball> -C <path>
  ignored files that were identical to the main worktree's copy: copy them from the main worktree
  regenerable folders (node_modules, virtual environments...): reinstall
"""
import argparse, hashlib, json, os, re, shutil, subprocess, sys, tempfile, time

sys.path.insert(0, os.path.dirname(os.path.realpath(__file__)))
import survey  # noqa: E402

HOME = survey.HOME


def run(*cmd, cwd=None, env=None):
    r = subprocess.run(cmd, cwd=cwd, capture_output=True, env=None if env is None else {**os.environ, **env})
    if r.returncode:
        raise RuntimeError(f"{' '.join(cmd)}: {r.stderr.decode(errors='replace').strip()}")
    return r.stdout


def stem(out, path):
    """A readable, collision-free file name stem for a path."""
    readable = re.sub(r"[^A-Za-z0-9._-]", "_", os.path.relpath(path, HOME))[-80:]
    return os.path.join(out, f"{readable}-{hashlib.sha1(path.encode(errors='surrogateescape')).hexdigest()[:8]}")


def fresh(p):
    if os.path.lexists(p):
        raise RuntimeError(f"{p} already exists; refusing to overwrite a saved copy")
    return p


def locate(path):
    """(main worktree, admin dir, locked) for a linked worktree, or None if it is not one."""
    rc, gd = survey.git(path, "rev-parse", "--path-format=absolute", "--git-dir")
    rc2, common = survey.git(path, "rev-parse", "--path-format=absolute", "--git-common-dir")
    gd, common = gd.decode().strip(), common.decode().strip()
    if rc or rc2 or gd == common:
        return None  # not a git checkout, or a main worktree
    main_wt, linked, _ = survey.worktrees_of(os.path.dirname(common) if common.endswith("/.git") else common)
    for wt, admin, locked in linked:
        if os.path.realpath(wt) == os.path.realpath(path):
            return main_wt, admin, locked
    return None


def tar(src_dir, rels, dest, cap):
    """Archive files smallest first until `cap` bytes; return the ones that did not fit."""
    rels = sorted(rels, key=lambda r: survey.size(os.path.join(src_dir, r)))
    kept, total = [], 0
    for r in rels:
        total += survey.size(os.path.join(src_dir, r))
        if total > cap:
            break
        kept.append(r)
    if kept:
        lst = dest + ".list"
        with open(lst, "wb") as fh:
            fh.write(b"\0".join(r.encode(errors="surrogateescape") for r in kept))
        run("tar", "-czf", fresh(dest), "-C", src_dir, "--null", "-T", lst)
        os.remove(lst)
        n = len(run("tar", "-tzf", dest).splitlines())
        if n < len(kept):
            raise RuntimeError(f"{dest} holds {n} entries, expected {len(kept)}")
    return rels[len(kept):]


def salvage(f, out, cap, partial):
    """Save what exists only in this worktree. Returns receipt fields; raises if a copy fails to verify."""
    wt, base, saved = f["path"], stem(out, f["path"]), {}
    if f["lost_commits"]:
        ns = "refs/storage-cleanup/" + base[-8:]  # the path hash: a readable stem can start with "." and make an invalid ref
        refs = [f"{ns}/{i}" for i in range(len(f["lost_commit_tips"]))]
        survey.git(wt, "update-ref", "--stdin", check=True,
                   stdin="".join(f"create {r} {t}\n" for r, t in zip(refs, f["lost_commit_tips"])).encode())
        try:
            run("git", "-C", wt, "bundle", "create", fresh(base + ".bundle"), *refs, "--not", "--branches", "--remotes", "--tags")
            run("git", "-C", wt, "bundle", "verify", base + ".bundle")
        finally:
            survey.git(wt, "update-ref", "--stdin", stdin="".join(f"delete {r}\n" for r in refs).encode())
        saved["bundle"] = base + ".bundle"
    if f["tracked_changes"]:
        # Pin the format so user config (textconv, external diff, noprefix) cannot make the patch lossy.
        patch = run("git", "--no-optional-locks", "-c", "diff.noprefix=false", "-C", wt, "diff", "--binary", "--no-textconv",
                    "--no-ext-diff", "--src-prefix=a/", "--dst-prefix=b/", "HEAD")
        with open(fresh(base + ".patch"), "wb") as fh:
            fh.write(patch)
        with tempfile.TemporaryDirectory() as tmp:  # prove the patch applies to HEAD, without touching the worktree
            env = {"GIT_INDEX_FILE": os.path.join(tmp, "index")}
            run("git", "-C", wt, "read-tree", "HEAD", env=env)
            run("git", "-C", wt, "apply", "--cached", "--check", base + ".patch", env=env)
        saved["patch"] = base + ".patch"
    if f["save_files"]:
        left = tar(wt, f["save_files"], base + ".files.tar.gz", cap)
        if os.path.exists(base + ".files.tar.gz"):
            saved["files"] = base + ".files.tar.gz"
        if left and not partial:
            raise RuntimeError(f"{len(left)} files did not fit under the cap")
        if left:
            saved["not_saved"] = left  # the user agreed to drop these
    return saved


def writable(path):
    subprocess.run(["chmod", "-R", "u+w", path], capture_output=True)


def remove_worktree(main_wt, path, force):
    """git worktree remove; if it fails on read-only folders, make them writable and retry.
    A failure can leave the registration gone and part of the folder behind; finish that too."""
    args = ["worktree", "remove"] + (["--force"] if force else []) + [path]
    rc, _ = survey.git(main_wt, *args)
    if rc == 0:
        return
    writable(path)
    registered = any(os.path.realpath(w) == os.path.realpath(path) for w, _, _ in survey.worktrees_of(main_wt)[1])
    if registered:
        survey.git(main_wt, *args, check=True)
    elif os.path.lexists(path):
        shutil.rmtree(path)


def borrowed_from(clone):
    """Repositories a clone borrows objects from (git clone --shared or --reference)."""
    try:
        with open(os.path.join(clone, ".git", "objects", "info", "alternates")) as fh:
            return [os.path.dirname(os.path.dirname(l.strip())) if l.strip().endswith("/.git/objects")
                    else os.path.dirname(l.strip()) for l in fh if l.strip() and not l.startswith("#")]
    except OSError:
        return []


def nested_clone(n, out, cap):
    """Save what exists only in a full clone nested inside a worktree, then delete it."""
    base, saved = stem(out, n), {}
    _, remote = survey.git(n, "remote", "get-url", "origin")
    saved["remote"], saved["head"] = remote.decode().strip() or None, run("git", "-C", n, "rev-parse", "HEAD").decode().strip()
    _, lost = survey.git(n, "rev-list", "--count", "--all", "--not", "--remotes", check=True)
    if lost.strip() != b"0":
        try:
            run("git", "-C", n, "bundle", "create", fresh(base + ".bundle"), "--all", "--not", "--remotes")
            run("git", "-C", n, "bundle", "verify", base + ".bundle")
            saved["bundle"] = base + ".bundle"
        except RuntimeError:
            if os.path.lexists(base + ".bundle"):
                os.remove(base + ".bundle")
            # A clone that borrows objects cannot always be bundled; accept it only if every
            # local ref is reachable in a repository it borrows from, which this run does not delete.
            _, tips = survey.git(n, "for-each-ref", "--format=%(objectname)", "refs/heads", "refs/tags", "refs/stash")
            sources = borrowed_from(n)
            for t in set(tips.decode().split()):
                if not any(survey.git(src, "for-each-ref", "--contains", t, "--format=x")[1].strip() for src in sources):
                    raise RuntimeError(f"cannot bundle {n}, and commit {t} is in no repository it borrows from")
            saved["commits_in"] = sources
    _, st = survey.git(n, "status", "--porcelain", "--untracked-files=no")
    if st.strip():
        patch = run("git", "--no-optional-locks", "-c", "diff.noprefix=false", "-C", n, "diff", "--binary", "--no-textconv",
                    "--no-ext-diff", "--src-prefix=a/", "--dst-prefix=b/", "HEAD")
        with open(fresh(base + ".patch"), "wb") as fh:
            fh.write(patch)
        saved["patch"] = base + ".patch"
    _, others = survey.git(n, "ls-files", "-z", "--others", "--exclude-standard")
    untracked = [u for u in others.decode(errors="surrogateescape").split("\0") if u]
    if untracked:
        left = tar(n, untracked, base + ".files.tar.gz", cap)
        if os.path.exists(base + ".files.tar.gz"):
            saved["files"] = base + ".files.tar.gz"
        if left:
            saved["not_saved"] = left
    writable(n)
    shutil.rmtree(n)
    return saved


def reclaim_worktree(path, loc, out, ctx, confirmed, remove_only=False):
    """Act on one linked worktree by its fresh verdict. Returns receipt fields."""
    main_wt, admin, locked = loc
    f = survey.inspect(path, main_wt, admin, locked, ctx)
    rec = {"repo": main_wt, "branch": f.get("branch"), "head": f.get("head"), "verdict": f["verdict"]}
    if f["verdict"] == "ask" and confirmed and not remove_only and f.get("nested_checkouts"):
        rec["nested"] = []
        for n in sorted(f["nested_checkouts"], key=lambda p: -p.count("/")):
            inner = locate(n)
            if inner:
                sub = reclaim_worktree(n, inner, out, ctx, confirmed, remove_only=remove_only)
                if sub["action"] == "skipped":
                    raise RuntimeError(f"nested worktree {n} cannot be removed: {sub.get('reasons')}")
                rec["nested"].append({"path": n, **sub})
            else:
                rec["nested"].append({"path": n, "action": "saved and deleted clone", "saved": nested_clone(n, out, ctx["cap"])})
        f = survey.inspect(path, main_wt, admin, locked, ctx)
        rec["verdict"] = f["verdict"]
    if f["verdict"] == "remove":
        remove_worktree(main_wt, path, force=False)
        rec["action"] = "removed"
    elif remove_only:
        rec.update(action="skipped", reasons=f["reasons"] + [f"verdict is '{f['verdict']}', skipped by --remove-only"])
    elif f["verdict"] == "salvage" or (f["verdict"] == "ask" and confirmed and not f.get("nested_checkouts")):
        rec["saved"] = salvage(f, out, ctx["cap"], partial=f["verdict"] == "ask")
        remove_worktree(main_wt, path, force=True)
        rec["action"] = "saved and removed"
    else:
        rec.update(action="skipped", reasons=f["reasons"])
    return rec


def orphan(path, out, ctx):
    """A worktree whose repository is gone: archive what is not regenerable, then delete."""
    if survey.is_orphan(path) is None:
        raise RuntimeError("not an orphan (git still recognises it)")
    if ctx["open"] is None or any(p == path or p.startswith(path + "/") for p in ctx["open"]):
        raise RuntimeError("a running process uses it, or open files cannot be listed")
    rels, newest = [], 0
    for d, dirs, files in os.walk(path):
        if d != path and os.path.lexists(os.path.join(d, ".git")):
            raise RuntimeError(f"contains another checkout: {d}")
        dirs[:] = [x for x in dirs if not survey.regenerable(os.path.join(d, x))]
        for name in files:
            st = os.lstat(os.path.join(d, name))
            if st.st_flags & survey.DATALESS:
                raise RuntimeError(f"cloud-only file {os.path.join(d, name)}")
            newest = max(newest, st.st_mtime)
            rels.append(os.path.relpath(os.path.join(d, name), path))
    if newest and (time.time() - newest) / 86400 < ctx["min_idle"]:
        raise RuntimeError("changed recently")
    base, saved = stem(out, path), {}
    left = tar(path, rels, base + ".files.tar.gz", ctx["cap"])
    if os.path.exists(base + ".files.tar.gz"):
        saved["files"] = base + ".files.tar.gz"
    if left:
        saved["not_saved"] = left
    writable(path)
    shutil.rmtree(path)
    return saved


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("paths", nargs="+", help="absolute worktree paths, usually from survey.py")
    ap.add_argument("--confirmed", action="store_true",
                    help="the user approved removing these paths even where the verdict is 'ask' (orphans, over-cap)")
    ap.add_argument("--remove-only", action="store_true",
                    help="autonomous-safe mode: only remove worktrees with fresh verdict 'remove' (no salvage, no --force, no ask)")
    ap.add_argument("--out", default=os.path.join(HOME, "storage-recovery", time.strftime("%Y%m%d-%H%M%S")))
    ap.add_argument("--min-idle-days", type=float, default=3)
    ap.add_argument("--salvage-cap-mb", type=int, default=200)
    ap.add_argument("--no-pr-check", action="store_true", help="do not hold back worktrees whose branch has an open pull request")
    args = ap.parse_args()
    if args.remove_only and args.confirmed:
        sys.exit("--remove-only cannot be combined with --confirmed")
    if args.remove_only and args.no_pr_check:
        sys.exit("--remove-only cannot be combined with --no-pr-check")
    if any(not os.path.isabs(p) for p in args.paths):
        sys.exit("paths must be absolute")
    os.makedirs(args.out, mode=0o700, exist_ok=True)
    receipt = open(os.path.join(args.out, "receipt.jsonl"), "a")
    ctx = survey.context(args)
    free_before, counts = shutil.disk_usage(HOME).free, {}

    # Deepest first, so a checkout nested inside another is handled before its parent.
    for path in sorted({os.path.realpath(p) for p in args.paths}, key=lambda p: -p.count("/")):
        rec = {"path": path, "at": time.strftime("%Y-%m-%dT%H:%M:%S%z")}
        try:
            loc = locate(path) if os.path.isdir(path) else None
            if survey.under(path, ctx["cloud"]) or survey.under(path, ctx["keep"]):
                rec.update(action="skipped", reasons=["inside a cloud-synced folder or kept by the user"])
            elif loc is None:
                if not args.confirmed:
                    rec.update(action="skipped", reasons=["not a linked worktree, or an orphan without --confirmed"])
                else:
                    rec.update(action="removed orphan", saved=orphan(path, args.out, ctx))
            else:
                rec.update(reclaim_worktree(path, loc, args.out, ctx, args.confirmed, remove_only=args.remove_only))
        except Exception as e:  # one failure must not stop the batch; the receipt records it
            rec.update(action="failed", error=str(e))
        counts[rec["action"]] = counts.get(rec["action"], 0) + 1
        receipt.write(json.dumps(rec) + "\n")
        receipt.flush()

    free_after = shutil.disk_usage(HOME).free
    summary = {"summary": counts, "freed_bytes": free_after - free_before, "free_bytes": free_after, "out": args.out}
    receipt.write(json.dumps(summary) + "\n")
    print(json.dumps(summary, indent=1))


if __name__ == "__main__":
    main()
