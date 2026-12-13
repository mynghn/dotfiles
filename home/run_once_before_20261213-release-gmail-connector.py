#!/usr/bin/env python3
"""One-time release of the Gmail connector from chezmoi's Claude MCP allowlist.

FROZEN: run_once_ re-runs when this file's content changes, so never edit it
after it ships; a later release gets a new script.

Until 2026-12-13 chezmoi added {"serverUrl": "https://gmailmcp.googleapis.com/mcp/v1"}
to allowedMcpServers in ~/.claude/settings.json. Gmail is now off by default:
a repo turns it on by adding that same entry to its .claude/settings.local.json
(allowlists from every settings scope combine). This removes the entry only if
it still holds exactly chezmoi's value; anything else is left alone.
Idempotent.
"""
import json, os
from pathlib import Path

ENTRY = {"serverUrl": "https://gmailmcp.googleapis.com/mcp/v1"}
path = Path(os.environ.get("HOME", str(Path.home()))) / ".claude/settings.json"
try:
    data = json.loads(path.read_text())
except (FileNotFoundError, json.JSONDecodeError):
    raise SystemExit(0)
servers = data.get("allowedMcpServers") if isinstance(data, dict) else None
if isinstance(servers, list) and ENTRY in servers:
    data["allowedMcpServers"] = [s for s in servers if s != ENTRY]
    path.write_text(json.dumps(data, indent=2, ensure_ascii=False) + "\n")
