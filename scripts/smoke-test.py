#!/usr/bin/env python3
"""Protocol smoke test: needs no Calendar access, so it runs in CI.

    scripts/smoke-test.py "path/to/Calendar MCP.app/Contents/MacOS/calendar-mcp"
"""
import json
import os
import subprocess
import sys

READ_TOOLS = {"list_calendars", "list_events", "get_event", "find_free_slots"}
WRITE_TOOLS = {"create_event", "update_event", "delete_event"}


def session(binary, messages, env=None):
    stdin = "".join(json.dumps(m) + "\n" for m in messages)
    proc = subprocess.run([binary], input=stdin, capture_output=True, text=True, timeout=60,
                          env={**os.environ, **(env or {})})
    assert proc.returncode == 0, f"exit {proc.returncode}: {proc.stderr}"
    return {m["id"]: m for m in map(json.loads, proc.stdout.splitlines())}


def main() -> int:
    binary = sys.argv[1]
    init = {"jsonrpc": "2.0", "id": 1, "method": "initialize",
            "params": {"protocolVersion": "2025-06-18", "capabilities": {},
                       "clientInfo": {"name": "smoke-test", "version": "0"}}}
    messages = [
        init,
        {"jsonrpc": "2.0", "method": "notifications/initialized"},
        {"jsonrpc": "2.0", "id": 2, "method": "tools/list"},
        {"jsonrpc": "2.0", "id": 3, "method": "ping"},
        {"jsonrpc": "2.0", "id": 4, "method": "no/such/method"},
        {"jsonrpc": "2.0", "id": 5, "method": "tools/call", "params": {"name": "nope", "arguments": {}}},
    ]
    r = session(binary, messages)
    assert r[1]["result"]["protocolVersion"] == "2025-06-18", r[1]
    assert r[1]["result"]["serverInfo"]["name"] == "macos-calendar", r[1]
    tools = {t["name"]: t for t in r[2]["result"]["tools"]}
    assert set(tools) == READ_TOOLS | WRITE_TOOLS, sorted(tools)
    for name, tool in tools.items():
        assert tool["inputSchema"]["type"] == "object", name
        assert tool["annotations"]["readOnlyHint"] == (name in READ_TOOLS), name
    assert r[3]["result"] == {}, r[3]
    assert r[4]["error"]["code"] == -32601, r[4]
    assert r[5]["error"]["code"] == -32602, r[5]

    r = session(binary, [init, {"jsonrpc": "2.0", "id": 2, "method": "tools/list"}], {"CALENDAR_MCP_READ_ONLY": "1"})
    assert {t["name"] for t in r[2]["result"]["tools"]} == READ_TOOLS

    r = session(binary, [dict(init, params=dict(init["params"], protocolVersion="1999-01-01"))])
    assert r[1]["result"]["protocolVersion"] == "2025-11-25", r[1]
    print(f"OK: {len(tools)} tools, read-only mode and protocol negotiation work")
    return 0


if __name__ == "__main__":
    sys.exit(main())
