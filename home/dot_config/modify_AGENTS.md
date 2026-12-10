#!/usr/bin/env python3
"""Partially manage ~/.config/AGENTS.md, the global agent instructions.

~/.claude/CLAUDE.md and ~/.codex/AGENTS.md link here. The file sits outside
the directory walk both tools do from a project, so it loads exactly once.

chezmoi owns the tagged blocks in OWNED, at the head of the file in that order
(models weigh earlier instructions more). Any other block or text is a
machine's own and passes through. When the owned head already conforms, the
input is emitted byte for byte.

Every char here loads into every session, so OWNED stays under BUDGET_CHARS.
"""
import re
import sys

BUDGET_CHARS = 2000

BLOCK_RE = re.compile(r"^<([a-z_]+)>\n.*?^</\1>\n?", re.MULTILINE | re.DOTALL)

OWNED_TEXT = r"""
<premises_and_facts>
If a request rests on a premise that looks wrong, say so and why before acting
on it. Ask when you can; when running unattended, take the most defensible
reading and flag it.
Read the implementation before claiming how code behaves, and take external or
current facts from primary sources; training data goes stale.
</premises_and_facts>

<completion>
Claim done only with evidence: run the narrowest real check and report what
ran, what failed and what you skipped.
Don't edit tests or checks just to get a pass; if the spec and the tests
conflict, stop and say so.
</completion>

<changes>
Check local changes first and never revert work you didn't make.
Treat plans and specs as intent; re-derive each step from the current code.
Branch off the default branch, synced with the remote.
</changes>

<writing>
In documents, lead with the conclusion and keep it brief.
</writing>
"""


def parts(text):
    """Split into (tag, text) pieces; tag is None for text between blocks."""
    out, pos = [], 0
    for m in BLOCK_RE.finditer(text):
        if text[pos:m.start()].strip():
            out.append((None, text[pos:m.start()].strip("\n")))
        out.append((m.group(1), m.group(0).rstrip("\n")))
        pos = m.end()
    if text[pos:].strip():
        out.append((None, text[pos:].strip("\n")))
    return out


def main():
    owned = parts(OWNED_TEXT)
    size = sum(len(body) for _, body in owned)
    if size > BUDGET_CHARS:
        sys.exit(f"modify_AGENTS.md: owned blocks are {size} chars, over the {BUDGET_CHARS} budget")
    tags = {tag for tag, _ in owned}

    raw = sys.stdin.read()
    live = parts(raw)
    rest = [p for p in live if p[0] not in tags]
    if live[: len(owned)] == owned and len(live) - len(rest) == len(owned):
        sys.stdout.write(raw)
        return
    out = [body for _, body in owned] + [body for _, body in rest]
    sys.stdout.write("\n\n".join(out) + "\n")


main()
