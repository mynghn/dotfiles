"""Build the hash manifest embedded in the 2026-12-11 release script.

For every file chezmoi ever deployed for a retired skill or hook, record the
sha256 of each historical version (templates rendered with this machine's data),
so the release deletes a file only when it is byte-identical to something
chezmoi wrote. Symlinks record every link target chezmoi ever set.
"""
import hashlib, json, re, subprocess, sys
SKILLS = ["chezmoi-freshness", "code-review-mp", "grill-me", "illustrated-explainer",
          "ko-quality", "software-digest", "software-digest-ko"]
def git(*a): return subprocess.run(["git", *a], capture_output=True, check=True).stdout
def target(src):
    parts = []
    for p in src.split("/"):
        p = re.sub(r"^(executable_|private_|symlink_)", "", p)
        p = re.sub(r"\.tmpl$", "", p)
        parts.append("." + p[4:] if p.startswith("dot_") else p)
    return "/".join(parts)
paths = set()
for line in git("log", "--all", "--format=", "--name-only").decode().splitlines():
    m = re.match(r"dot_(agents|claude)/skills/(?:symlink_)?([^/]+?)(?:\.tmpl)?(?:/|$)", line)
    if (m and m.group(2) in SKILLS) or line == "dot_claude/hooks/executable_dispatch-model-choice.sh":
        paths.add(line)
files, links = {}, {}
for src in sorted(paths):
    tgt = target(src)
    for c in git("log", "--all", "--format=%H", "--", src).decode().split():
        try: blob = git("show", f"{c}:{src}")
        except subprocess.CalledProcessError: continue
        if src.endswith(".tmpl"):
            r = subprocess.run(["chezmoi", "execute-template"], input=blob, capture_output=True)
            if r.returncode: continue
            blob = r.stdout
        if "/symlink_" in "/" + src:
            links.setdefault(tgt, set()).add(blob.decode().strip())
        else:
            files.setdefault(tgt, set()).add(hashlib.sha256(blob).hexdigest())
json.dump({"files": {k: sorted(v) for k, v in sorted(files.items())},
           "links": {k: sorted(v) for k, v in sorted(links.items())}}, sys.stdout, indent=1)
