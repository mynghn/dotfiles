
# --- chezmoi owned-region helper (.chezmoitemplates/region.py) -------------
# A line-oriented file holds one chezmoi-owned region between ID markers:
#   # >>> chezmoi:<id> ... >>>
#   ...owned content...
#   # <<< chezmoi:<id> ... <<<
# Markers are found by ID, tolerant of spacing and trailing text. Everything
# outside the region is peripheral and passes through untouched. If the region
# already holds the owned content, the input is emitted byte for byte.
import re
import sys


def own_region(region_id, content, placement="top"):
    raw = sys.stdin.read()
    begin = re.compile(r"^[ \t]*#[ \t]*>>>[ \t]*chezmoi:%s\b" % re.escape(region_id))
    end = re.compile(r"^[ \t]*#[ \t]*<<<[ \t]*chezmoi:%s\b" % re.escape(region_id))
    body = content if content.endswith("\n") else content + "\n"
    block = ("# >>> chezmoi:%s (owned by chezmoi; edit the chezmoi source) >>>\n" % region_id
             + body + "# <<< chezmoi:%s <<<\n" % region_id)

    lines = raw.splitlines(keepends=True)
    spans, i = [], 0
    while i < len(lines):
        if begin.match(lines[i]):
            j = i + 1
            while j < len(lines) and not end.match(lines[j]):
                j += 1
            if j == len(lines):
                sys.exit("chezmoi:%s region has no end marker (line %d); fix it by hand" % (region_id, i + 1))
            spans.append((i, j))
            i = j + 1
        else:
            i += 1

    if len(spans) == 1 and "".join(lines[spans[0][0] + 1:spans[0][1]]) == body:
        sys.stdout.write(raw)
        return

    if spans:
        # Replace the first region in place; drop any duplicates.
        out, last = [], 0
        for n, (a, b) in enumerate(spans):
            out.extend(lines[last:a])
            if n == 0:
                out.append(block)
            last = b + 1
        out.extend(lines[last:])
        sys.stdout.write("".join(out))
        return

    if placement == "top":
        head = lines[:1] if lines and lines[0].startswith("#!") else []
        rest = lines[len(head):]
        sep = "\n" if rest and rest[0].strip() else ""
        sys.stdout.write("".join(head) + block + sep + "".join(rest))
    else:
        text = raw if (not raw or raw.endswith("\n")) else raw + "\n"
        sys.stdout.write(text + ("\n" if text.strip() else "") + block)
# ---------------------------------------------------------------------------
