#!/bin/sh
# Starts the installed Calendar MCP app. Used by the Claude Code plugin (.claude-plugin/plugin.json).
APP="${CALENDAR_MCP_APP:-$HOME/Applications/Calendar MCP.app}"
EXEC="$APP/Contents/MacOS/calendar-mcp"
if [ ! -x "$EXEC" ]; then
  ROOT=$(cd "$(dirname "$0")/.." && pwd)
  echo "calendar-mcp is not installed at $APP. Build and install it once with: \"$ROOT/install.sh\"" >&2
  exit 1
fi
exec "$EXEC" "$@"
