# macOS Calendar MCP

[![CI](https://github.com/G3rmain/macos-calendar-mcp/actions/workflows/ci.yml/badge.svg)](https://github.com/G3rmain/macos-calendar-mcp/actions/workflows/ci.yml)

A local [MCP](https://modelcontextprotocol.io) server that lets Claude (or any MCP client) read and manage
the **macOS Calendar**: every account you have in Calendar.app (iCloud, Exchange/Microsoft 365, Google,
CalDAV, local and subscribed calendars) through Apple's EventKit.

- Native Swift, no dependencies, a single universal binary (Apple Silicon + Intel).
- Runs entirely on your Mac and makes no network requests. Event data only goes to the MCP client
  that calls it (and from there to your model provider, like any tool result).
- Solves the macOS permission problem that breaks most calendar MCP servers (see [How the permission works](#how-the-permission-works)).

[Leer en español](README.es.md)

## Tools

| Tool | What it does |
|---|---|
| `list_calendars` | Calendars with id, account and whether they are writable; also the current time and time zone |
| `list_events` | Events in a date range, filtered by calendars or text; `details` adds notes, attendees, alerts |
| `get_event` | Full details of one event or occurrence |
| `find_free_slots` | Free slots within working hours, skipping declined and canceled events |
| `create_event` | Timed or all-day events, with location, notes, URL, alerts and recurrence |
| `update_event` | Changes only the fields you send; recurring events need `occurrence` or `span: "all"` |
| `delete_event` | Deletes an event, one occurrence, the following ones or the whole series |

Set `CALENDAR_MCP_READ_ONLY=1` to expose only the first four.

Things worth knowing:

- Dates are ISO 8601. Without a time zone they are local time; a bare date (`2026-12-02`) means a whole day.
- Every occurrence of a recurring event shares the same `id`; pass its `start` as `occurrence` to act on one.
- Same-named calendars (several "Calendar" or "Work", one per account) are addressed as `Work [iCloud]` or by id.
- Google marks events it creates from Gmail (flights, bookings) as *free*. `find_free_slots` does not
  treat them as busy but lists them separately; `count_free_events: true` counts them.
- EventKit cannot invite attendees, so `create_event` creates events without guests.

## Requirements

- macOS 14 Sonoma or later
- Xcode or the Command Line Tools (`xcode-select --install`) to build it

## Install

```bash
git clone https://github.com/G3rmain/macos-calendar-mcp.git
```

```bash
cd macos-calendar-mcp && ./install.sh
```

`install.sh` builds the binary, installs `~/Applications/Calendar MCP.app`, signs it, and asks for
Calendar access: click **Allow** in the dialog that says *“Calendar MCP” would like full access to your calendar*.

Then register it with your client.

**Claude Code**

```bash
claude mcp add --scope user calendar -- "$HOME/Applications/Calendar MCP.app/Contents/MacOS/calendar-mcp"
```

Or install it as a plugin (still run `install.sh` once):

```
/plugin marketplace add G3rmain/macos-calendar-mcp
/plugin install macos-calendar@macos-calendar-mcp
```

**Claude Desktop**: add this to `~/Library/Application Support/Claude/claude_desktop_config.json`
(replace `YOUR_USER`) and restart the app:

```json
{
  "mcpServers": {
    "calendar": {
      "command": "/Users/YOUR_USER/Applications/Calendar MCP.app/Contents/MacOS/calendar-mcp"
    }
  }
}
```

**Other MCP clients**: it is a standard stdio server; point them at the same executable.

## How the permission works

macOS attributes a privacy permission to the *responsible* process. A plain binary started by
Claude.app would be judged as Claude.app, which does not declare `NSCalendarsUsageDescription`, so
EventKit access is denied without even showing a prompt. That is why most calendar MCP servers
ask you to launch the client from a terminal or to grant the permission to the whole client.

This server ships as a small app bundle with its own Info.plist and, on startup, re-spawns itself with
`responsibility_spawnattrs_setdisclaim` (see [`Sources/Launcher.swift`](Sources/Launcher.swift)).
macOS then evaluates *Calendar MCP* itself: it shows up in System Settings → Privacy & Security →
Calendars, and only this app gets access, not the MCP client.

`responsibility_spawnattrs_setdisclaim` is a private API, but a long-stable one used by Terminal,
iTerm2, Chromium and LLDB. If Apple ever removes it, the server would behave like a plain binary.

## Signing

The Calendar permission is tied to the app's code signature. `install.sh` uses the first valid
code-signing identity in your keychain, or ad hoc signing if there is none.

- **With an identity** (a free *Apple Development* certificate from Xcode → Settings → Accounts, a
  *Developer ID*, or a self-signed code-signing certificate from Keychain Access → Certificate Assistant),
  the permission survives rebuilds.
- **Ad hoc**, every rebuild is a "new" app for macOS and you may have to grant access again.

Pick a specific identity with `CALENDAR_MCP_SIGN_IDENTITY="<name or SHA-1>" ./install.sh`.

## Troubleshooting

Check the permission:

```bash
"$HOME/Applications/Calendar MCP.app/Contents/MacOS/calendar-mcp" --status
```

Ask for it again (the dialog only appears for an app launched by macOS, hence `open`):

```bash
open -W "$HOME/Applications/Calendar MCP.app" --args --authorize
```

If it says `denied`, reset it and ask again:

```bash
tccutil reset Calendar io.github.g3rmain.calendar-mcp
```

The client shows no tools: restart it after registering the server, and check `claude mcp list`
(Claude Code) or Settings → Developer (Claude Desktop).

## Uninstall

Remove the server from your client (`claude mcp remove calendar --scope user`, or delete the entry
from `claude_desktop_config.json`), then:

```bash
rm -rf "$HOME/Applications/Calendar MCP.app" && tccutil reset Calendar io.github.g3rmain.calendar-mcp
```

## Development

- `./install.sh` rebuilds and reinstalls (`--no-authorize` skips the permission request).
- `scripts/mcp-call.py list_events '{"from": "2026-12-01"}'` calls tools against the installed app.
- `scripts/smoke-test.py <binary>` checks the protocol without touching your calendar; CI runs it.

The MCP layer is a ~150-line JSON-RPC loop in [`Sources/MCP.swift`](Sources/MCP.swift); the
EventKit logic lives in [`Sources/CalendarService.swift`](Sources/CalendarService.swift).

## License

[MIT](LICENSE)
