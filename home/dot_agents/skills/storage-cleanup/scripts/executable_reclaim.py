#!/usr/bin/env python3
"""Remove git worktrees, saving anything that exists only in them first.

Each path is inspected again right before it is touched, with the same rules as
survey.py, so a worktree that changed since the survey is not removed on stale facts.

  remove   -> git worktree remove (no --force, so git itself refuses if anything appeared)
  salvage  -> save, verify the saved copy, then git worktree remove --force
  ask      -> only with --confirmed: save what fits under the cap, list the rest, remove
  skip     -> never touched

Saved data and a receipt (one JSON line per path) go to --out, by default
~/storage-recovery/<timestamp>/. To restore a worktree from its receipt line:
  git -C <repo> worktree add <path> <branch, or head for a detached one>
  lost commits         git -C <repo> fetch <bundle> 'refs/storage-cleanup/*:refs/heads/restored/*'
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
    shutil.rmtree(path)
    return saved


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("paths", nargs="+", help="absolute worktree paths, usually from survey.py")
    ap.add_argument("--confirmed", action="store_true",
                    help="the user approved removing these paths even where the verdict is 'ask' (orphans, over-cap)")
    ap.add_argument("--out", default=os.path.join(HOME, "storage-recovery", time.strftime("%Y%m%d-%H%M%S")))
    ap.add_argument("--min-idle-days", type=float, default=3)
    ap.add_argument("--salvage-cap-mb", type=int, default=200)
    ap.add_argument("--no-pr-check", action="store_true", help="do not hold back worktrees whose branch has an open pull request")
    args = ap.parse_args()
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
                main_wt, admin, locked = loc
                f = survey.inspect(path, main_wt, admin, locked, ctx)
                rec.update(repo=main_wt, branch=f.get("branch"), head=f.get("head"), verdict=f["verdict"])
                if f["verdict"] == "remove":
                    survey.git(main_wt, "worktree", "remove", path, check=True)
                    rec["action"] = "removed"
                elif f["verdict"] == "salvage" or (f["verdict"] == "ask" and args.confirmed):
                    rec["saved"] = salvage(f, args.out, ctx["cap"], partial=f["verdict"] == "ask")
                    survey.git(main_wt, "worktree", "remove", "--force", path, check=True)
                    rec["action"] = "saved and removed"
                else:
                    rec.update(action="skipped", reasons=f["reasons"])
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
