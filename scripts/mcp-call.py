#!/usr/bin/env python3
"""Call calendar-mcp tools from the command line (handy for development).

    scripts/mcp-call.py list_calendars '{}'
    scripts/mcp-call.py list_events '{"from": "2026-12-01", "to": "2026-12-07"}' get_event '{"id": "..."}'

The server binary defaults to ~/Applications/Calendar MCP.app; override it with CALENDAR_MCP_BIN.
"""
import json
import os
import subprocess
import sys

DEFAULT_BIN = os.path.expanduser("~/Applications/Calendar MCP.app/Contents/MacOS/calendar-mcp")


def main() -> int:
    args = sys.argv[1:]
    if not args or len(args) % 2:
        print(__doc__.strip(), file=sys.stderr)
        return 2
    binary = os.environ.get("CALENDAR_MCP_BIN", DEFAULT_BIN)
    messages = [
        {"jsonrpc": "2.0", "id": 0, "method": "initialize",
         "params": {"protocolVersion": "2025-06-18", "capabilities": {},
                    "clientInfo": {"name": "mcp-call", "version": "0"}}},
        {"jsonrpc": "2.0", "method": "notifications/initialized"},
    ]
    for i in range(0, len(args), 2):
        messages.append({"jsonrpc": "2.0", "id": i // 2 + 1, "method": "tools/call",
                         "params": {"name": args[i], "arguments": json.loads(args[i + 1])}})
    stdin = "".join(json.dumps(m) + "\n" for m in messages)
    proc = subprocess.run([binary], input=stdin, capture_output=True, text=True, timeout=120)
    failed = False
    for line in proc.stdout.splitlines():
        message = json.loads(line)
        if message.get("id") == 0:
            continue
        result = message.get("result") or {}
        is_error = result.get("isError") or "error" in message
        failed |= bool(is_error)
        print(f"--- {args[(message['id'] - 1) * 2]}{' (error)' if is_error else ''}")
        for item in result.get("content", []):
            text = item["text"]
            try:
                print(json.dumps(json.loads(text), ensure_ascii=False, indent=2))
            except ValueError:
                print(text)
        if "error" in message:
            print(message["error"])
    if proc.stderr:
        print(proc.stderr, file=sys.stderr, end="")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
