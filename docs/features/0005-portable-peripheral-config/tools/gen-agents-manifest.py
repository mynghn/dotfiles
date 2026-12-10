"""Build the ~/AGENTS.md manifest embedded in the 2026-12-11 release script.

chezmoi deployed ~/AGENTS.md first as a whole file (source `AGENTS.md`, until
c874f37) and then through a block modifier (`modify_AGENTS.md`, later
`home/modify_AGENTS.md`). Record the sha256 of every whole-file version and of
every tagged block chezmoi ever wrote, so the release removes only text that is
byte-identical to something chezmoi put there. The repo-only `AGENTS.md` added
in 43b6904 is never deployed and is skipped.
"""
import hashlib, json, re, subprocess, sys

BLOCK_RE = re.compile(r"^<([a-z_]+)>\n.*?^</\1>\n?", re.MULTILINE | re.DOTALL)
RAW_RE = re.compile(r'DOTFILES_AGENTS_BLOCKS = r"""(.*?)"""', re.DOTALL)


def git(*a):
    return subprocess.run(["git", *a], capture_output=True, check=True).stdout.decode()


def sha(text):
    return hashlib.sha256(text.encode()).hexdigest()


def blocks(text):
    return [m.group(0).rstrip("\n") for m in BLOCK_RE.finditer(text)]


files, block_hashes = set(), set()
repo_only = set(git("rev-list", "--all", "--ancestry-path", "43b6904^..").split())
for src in ("AGENTS.md", "modify_AGENTS.md", "home/modify_AGENTS.md"):
    for c in git("log", "--all", "--format=%H", "--", src).split():
        if src == "AGENTS.md" and c in repo_only:
            continue
        try:
            text = git("show", f"{c}:{src}")
        except subprocess.CalledProcessError:
            continue  # the commit deleted it
        if src == "AGENTS.md":
            files.add(sha(text))
            body = text
        else:
            m = RAW_RE.search(text)
            if not m:
                continue
            body = m.group(1)
        block_hashes.update(sha(b) for b in blocks(body))
json.dump({"files": sorted(files), "blocks": sorted(block_hashes)}, sys.stdout, indent=1)
