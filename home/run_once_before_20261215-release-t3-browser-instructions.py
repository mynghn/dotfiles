#!/usr/bin/env python3
"""FROZEN: remove unedited global browser rules now owned by T3 Code."""
import hashlib
import re
from pathlib import Path


DEPLOYED = {
    "ef56af0d7de0d94bbc714e2210900963c4cdfbe7c46d824ba8746954e7103335",
    "c7d6e68f796bf5caf82a17171aef38301f9a93cac3cc9064d4f638f792a04761",
    "5198a3095b9ae86b6ab5731ab468ea20880cd3000791d4c0fc433e5e3535fb48",
    "ecc9b9dd3105a507d92a879d26acb3724fad290cdd9d2d7b3f8fb31792709393",
}
BLOCK = re.compile(rb"(?ms)^(<t3_browser>\n.*?^</t3_browser>)(?:\n\n|\n|\Z)")


def release(match):
    if hashlib.sha256(match[1]).hexdigest() in DEPLOYED:
        return b""
    return match[0]


path = Path.home() / ".config" / "AGENTS.md"
if path.is_file():
    before = path.read_bytes()
    after = BLOCK.sub(release, before)
    if after != before:
        path.write_bytes(after)
