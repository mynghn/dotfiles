#!/usr/bin/env python3
"""FROZEN: retire T3 Code's Codex and default Claude claude-chrome preferences."""
import hashlib
import json
import os
import stat
from pathlib import Path

CLAUDE_BROWSER_SHA256 = "98d3b8fc91e3eaaadad8a4917d04942e94bcf7832cc01810970511a66b71be28"
CODEX_LAUNCH_ARGS_SHA256 = {
    "312e89fac50bb155ba757cf8c4faa3ba012fd9f1e0802330395449912096c244",
    "926dfeacc1ad5921980f3ca33db888aa5b60294e0f7561b5ec90ee4f44264042",
    "ebc7ee76548ce4819e38894c216c6b6ac12ee54e475e4119f5b3abb216ba5306",
}

home = Path.home()

# 1. Remove unedited ~/.t3/claude-browser.md.
browser_md = home / ".t3" / "claude-browser.md"
if browser_md.is_file():
    if hashlib.sha256(browser_md.read_bytes()).hexdigest() == CLAUDE_BROWSER_SHA256:
        browser_md.unlink()

# 2. Remove chezmoi-written providerInstances.codex.config.launchArgs.
settings_path = home / ".t3" / "userdata" / "settings.json"
if settings_path.is_file():
    raw = settings_path.read_text()
    data = json.loads(raw)
    codex_cfg = (
        data.get("providerInstances", {})
        .get("codex", {})
        .get("config", {})
    )
    launch_args = codex_cfg.get("launchArgs")
    if (
        isinstance(launch_args, str)
        and hashlib.sha256(launch_args.encode()).hexdigest() in CODEX_LAUNCH_ARGS_SHA256
    ):
        del codex_cfg["launchArgs"]
        if not codex_cfg:
            del data["providerInstances"]["codex"]["config"]
        mode = stat.S_IMODE(settings_path.stat().st_mode)
        tmp = settings_path.with_name(settings_path.name + ".tmp")
        out = json.dumps(data, indent=2, ensure_ascii=False)
        if raw.endswith("\n"):
            out += "\n"
        tmp.write_text(out)
        os.chmod(tmp, mode)
        os.replace(tmp, settings_path)
