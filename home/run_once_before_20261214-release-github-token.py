#!/usr/bin/env python3
"""Release the GitHub plugin switch and T3 tokens once. Freeze after shipping."""

import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile


def update(path, release):
    if not path.is_file():
        return
    original = path.read_text()
    data = json.loads(original)
    if not release(data):
        return
    with tempfile.TemporaryDirectory(dir=path.parent) as folder:
        tmp = Path(folder) / path.name
        newline = "\n" if original.endswith("\n") else ""
        tmp.write_text(json.dumps(data, ensure_ascii=False, indent=2) + newline)
        tmp.chmod(path.stat().st_mode & 0o777)
        if path.read_text() != original:
            sys.exit(f"{path} changed during migration. Retry chezmoi apply.")
        os.replace(tmp, path)


def release_plugin(settings):
    plugins = settings.get("enabledPlugins", {})
    key = "github@claude-plugins-official"
    if plugins.get(key) is True:
        del plugins[key]
        return True
    return False


def active_token():
    try:
        return subprocess.check_output(
            ["gh", "auth", "token", "--hostname", "github.com"],
            text=True, stderr=subprocess.DEVNULL,
        ).strip()
    except (FileNotFoundError, subprocess.CalledProcessError):
        return ""


def release_tokens(settings):
    providers = settings.get("providerInstances", {})
    changed = False
    token = None
    for name in ("claudeAgent", "claude-chrome"):
        env = providers.get(name, {}).get("environment", [])
        for entry in env.copy():
            if entry.get("name") != "GITHUB_PERSONAL_ACCESS_TOKEN":
                continue
            if entry.get("sensitive", False) is not False or "secret" in entry or "valueRedacted" in entry:
                continue
            if token is None:
                token = active_token()
            if token and entry.get("value") == token:
                env.remove(entry)
                changed = True
            else:
                print(f"Kept unverified GitHub token in T3 provider {name}.", file=sys.stderr)
    return changed


update(Path.home() / ".t3/userdata/settings.json", release_tokens)
update(Path.home() / ".claude/settings.json", release_plugin)
