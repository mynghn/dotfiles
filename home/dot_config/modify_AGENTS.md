#!/usr/bin/env python3
"""Partially manage ~/.config/AGENTS.md, the global agent instructions.

~/.claude/CLAUDE.md and ~/.codex/AGENTS.md link here. The file sits outside
the directory walk both tools do from a project, so it loads exactly once.

chezmoi owns the tagged blocks in OWNED, at the head of the file in that order
(models weigh earlier instructions more). Any other block or text is a
machine's own and passes through. When the owned head already conforms, the
input is emitted byte for byte.

Every char here loads into every session, so OWNED stays under BUDGET_CHARS.

Rules for the owned text (from vendor prompting guides and 2026 ablation
studies): plain wording, no capitals or emphasis; no
persistence lines ("keep going") or verification rituals; no line that can
clash with another or with the harness; keep tag names stable, because a
renamed tag leaves the old block behind as a machine's own.
"""
import re
import sys

BUDGET_CHARS = 2800

BLOCK_RE = re.compile(r"^<([a-z_]+)>\n.*?^</\1>\n?", re.MULTILINE | re.DOTALL)

OWNED_TEXT = r"""
<premises_and_facts>
Before acting, check what I tell you against the repository and what you have
found. If it doesn't hold, point that out and ask before acting; when running
unattended, take the most defensible reading and flag it.
When documentation or plans describe the code differently from how it is,
follow the existing code's conventions and point out each mismatch in your
final reply.
Read the implementation before claiming how code behaves, and take external or
current facts from primary sources; training data goes stale.
</premises_and_facts>

<completion>
Don't make a check pass by weakening it or by special-casing code to it. If
the tests and the spec conflict, or the task can't be done as given, stop and
say so.
Done means the goal is met, not that a check passes or the to-do list is
empty. Prove it with checks of the requested behavior, not scripts that pin
implementation details, and report what ran, what failed, and what you
skipped or could not do.
</completion>

<design>
Apply Occam's razor to the system, not to the effort: question whether each
feature is needed, and build with the fewest components, layers and lines
that do the job. Fix problems at their root, not by patching symptoms. When
fewer features would serve, or the right fix is bigger than what was asked,
say so before building.
</design>

<review>
In a top-level session, before a design or plan that is costly to reverse,
have a fresh agent challenge it, given the goal and the proposal but not your
reasoning. Fix what holds up; say why you rejected the rest.
</review>

<changes>
Check local changes first; don't revert or overwrite work you didn't make
unless I ask. Branch off the default branch, synced with the remote.
</changes>

<t3_browser>
In T3 Code, the user's preferred browser for Codex is native Chrome. For
browser control, delegate the browser steps with T3 Code's `delegate_task`.
Set `target.providerInstanceId` to `claude-chrome` and `target.model` to
`claude-haiku-5-5`. Ask the child to use Claude in Chrome. Give it the starting
page, the steps and allowed actions, and the result to verify. Ask it to
return what it observed and any blockers. Honor an explicit request for T3
Preview or another browser.
If Haiku stalls or can't verify the result, delegate to a stronger
`claude-chrome` model. Give the new session the URL to reopen in its own tab,
the last verified state, and actions already attempted. Ask it to check the
site's current state before repeating an action that could change it.
</t3_browser>

<writing>
Write for a reader who hasn't seen your session: plain, full sentences,
terms defined, no labels or shorthand you coined. Lead with the conclusion;
be brief by cutting content, not by compressing language, and keep caveats
and failures.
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
