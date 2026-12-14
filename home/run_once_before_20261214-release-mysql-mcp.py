#!/usr/bin/env python3
"""One-time release of the MySQL-only MCP setup (mysql-dev, mysql-prod), replaced by dbhub.

FROZEN: run_once_ re-runs when this file's content changes, so never edit it
after it ships; a later release gets a new script.

Removes only what chezmoi wrote from commit 645e6c6 (2026-12-14):
- ~/.local/bin/mysql-mcp and ~/.config/mysql-mcp/{dev,prod}.toml, if unchanged
  (hash-guarded), then the folder if it is empty;
- the allowlist entries {"serverName": "mysql-dev"} and {"serverName": "mysql-prod"}
  in ~/.claude/settings.json;
- the user-scope Claude servers mysql-dev and mysql-prod, through `claude mcp remove`,
  if their type, command and args are still chezmoi's (other keys such as env do not
  keep them: the wrapper they run is gone);
- the Codex tables [mcp_servers.mysql-dev] and [mcp_servers.mysql-prod] with their
  subtables, if command and args are still chezmoi's. Removed line by line, never
  reserialised: ZeroOps finds its block in that file by comment markers.
The Keychain items mysql-mcp-dev and mysql-mcp-prod belong to the user and stay.
Idempotent; a machine that never had the setup is a no-op. Exits 1, so the next apply
retries, if a Claude server needs removing and the claude CLI cannot be found.
"""
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import tomllib

HOME = Path(os.environ.get("HOME", str(Path.home())))
WRAPPER = str(HOME / ".local/bin/mysql-mcp")
SERVERS = {"mysql-dev": ["dev"], "mysql-prod": ["prod"]}
FILES = {
    ".local/bin/mysql-mcp": "642b6d11bbbf3e6a047588933d7ba50d4dbad04a16aeda86cb3fc42a79040970",
    ".config/mysql-mcp/dev.toml": "12b9f814755476bf102ba6783592317aa6155f7c947cee6de42f63eba09c2822",
    ".config/mysql-mcp/prod.toml": "eadf33ff2b8d4d2c4c8726a86f37bfef56728501b78d6085ad666dc5f80397b9",
}
ALLOWED = [{"serverName": name} for name in SERVERS]
MARKERS = ("# ZEROOPS-BEGIN", "# ZEROOPS-END")


def replace(path, text):
    with tempfile.NamedTemporaryFile("w", dir=path.parent, delete=False) as tmp:
        tmp.write(text)
    os.chmod(tmp.name, path.stat().st_mode & 0o777)
    os.replace(tmp.name, path)


def release_files():
    for relative, digest in FILES.items():
        path = HOME / relative
        try:
            data = path.read_bytes()
        except FileNotFoundError:
            continue
        if hashlib.sha256(data).hexdigest() == digest:
            path.unlink()
        else:
            print(f"Kept {path}: it differs from what chezmoi wrote.", file=sys.stderr)
    try:
        (HOME / ".config/mysql-mcp").rmdir()
    except OSError:
        pass


def release_allowlist():
    path = HOME / ".claude/settings.json"
    try:
        original = path.read_text()
        data = json.loads(original)
    except (FileNotFoundError, json.JSONDecodeError):
        return
    servers = data.get("allowedMcpServers") if isinstance(data, dict) else None
    if not isinstance(servers, list) or not any(entry in servers for entry in ALLOWED):
        return
    data["allowedMcpServers"] = [entry for entry in servers if entry not in ALLOWED]
    newline = "\n" if original.endswith("\n") else ""
    replace(path, json.dumps(data, indent=2, ensure_ascii=False) + newline)


def chezmoi_wrote(entry, args):
    return isinstance(entry, dict) and entry.get("command") == WRAPPER and entry.get("args") == args


def release_claude():
    try:
        data = json.loads((HOME / ".claude.json").read_text())
    except (FileNotFoundError, json.JSONDecodeError):
        return
    servers = data.get("mcpServers") or {} if isinstance(data, dict) else {}
    stale = [name for name, args in SERVERS.items()
             if chezmoi_wrote(servers.get(name), args) and servers[name].get("type") == "stdio"]
    if not stale:
        return
    claude = shutil.which("claude") or str(HOME / ".local/bin/claude")
    if not os.access(claude, os.X_OK):
        sys.exit("Cannot find the claude CLI to remove the Claude MCP servers "
                 f"{', '.join(stale)}. Install it, or run `claude mcp remove --scope user <name>` "
                 "for each, then run chezmoi apply again.")
    for name in stale:
        result = subprocess.run([claude, "mcp", "remove", "--scope", "user", name],
                                capture_output=True, text=True)
        if result.returncode != 0:
            sys.exit(f"`claude mcp remove --scope user {name}` failed: {result.stderr.strip()}")


def header_path(line):
    """Key path of a [table] header line, ("[[array of tables]]",) for an array
    header, or None for any other line."""
    if not re.match(r"^\s*\[", line):
        return None
    if line.lstrip().startswith("[["):
        return ("[[array of tables]]",)
    try:
        node, path = tomllib.loads(line), []
    except tomllib.TOMLDecodeError:
        return None
    while isinstance(node, dict) and len(node) == 1:
        key, node = next(iter(node.items()))
        path.append(key)
    return tuple(path)


def release_codex():
    path = HOME / ".codex/config.toml"
    try:
        raw = path.read_text()
        tables = tomllib.loads(raw).get("mcp_servers", {})
    except FileNotFoundError:
        return
    except tomllib.TOMLDecodeError:
        print(f"Left {path} alone: it is not valid TOML.", file=sys.stderr)
        return
    stale = {name for name, args in SERVERS.items() if chezmoi_wrote(tables.get(name), args)}
    if not stale:
        return
    kept, pending, dropping = [], [], False
    for line in raw.splitlines(keepends=True):
        table = header_path(line)
        if line.startswith(MARKERS) or table is not None:
            ends = line.startswith(MARKERS) or not (
                len(table) >= 2 and table[0] == "mcp_servers" and table[1] in stale)
            if dropping and ends:
                # Comments and blank lines after a dropped table belong to what follows.
                if kept and not kept[-1].strip():
                    while pending and not pending[0].strip():
                        pending.pop(0)
                kept += pending
            pending, dropping = [], not ends
        if not dropping:
            kept.append(line)
        elif not line.strip() or line.lstrip().startswith("#"):
            pending.append(line)
        else:
            pending = []
    if dropping:
        kept += [line for line in pending if line.lstrip().startswith("#")]
    out = "".join(kept)
    # Accept the edit only if it removed exactly the stale tables and nothing else.
    expected = tomllib.loads(raw)
    for name in stale:
        del expected["mcp_servers"][name]
    if not expected["mcp_servers"]:
        del expected["mcp_servers"]
    try:
        clean = tomllib.loads(out) == expected
    except tomllib.TOMLDecodeError:
        clean = False
    if not clean:
        print(f"Left {path} alone: could not remove {', '.join(sorted(stale))} cleanly.",
              file=sys.stderr)
        return
    replace(path, out)


release_files()
release_allowlist()
release_codex()
release_claude()
