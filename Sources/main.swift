import Foundation

let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
let arguments = CommandLine.arguments

if arguments.contains("--version") {
    print("calendar-mcp \(version)")
    exit(0)
}
if arguments.contains("--help") || arguments.contains("-h") {
    print("""
    calendar-mcp \(version) — MCP server for the macOS Calendar (stdio).

    Usage:
      calendar-mcp              Run the MCP server (an MCP client starts it for you)
      calendar-mcp --status     Print the Calendar permission status
      calendar-mcp --authorize  Ask for Calendar access (run it through `open`, see README)
      calendar-mcp --version

    Environment:
      CALENDAR_MCP_READ_ONLY=1  Expose only the read tools
    """)
    exit(0)
}

// When another process (an MCP client, a terminal) launched us, relaunch as our own responsible
// process so macOS applies this app's Calendar permission instead of the parent's.
if ProcessInfo.processInfo.environment[Launcher.childMarker] == nil {
    Launcher.relaunchAsResponsibleProcess()
}

let service = CalendarService()

if arguments.contains("--authorize") || arguments.contains("--status") {
    if arguments.contains("--authorize"), CalendarService.status == .notDetermined {
        _ = service.requestAccess()
    }
    let status = CalendarService.status
    print("Calendar permission: \(CalendarService.statusName(status))")
    exit(status == .fullAccess ? 0 : 1)
}

let readOnly = ProcessInfo.processInfo.environment["CALENDAR_MCP_READ_ONLY"] == "1"
let instructions = """
macOS Calendar: every account synced in Calendar.app (iCloud, Exchange, Google/CalDAV…). \
Local time zone: \(TimeZone.current.identifier) (UTC\(Dates.format(Date()).suffix(6))). Dates are ISO 8601; \
without a time zone they are local time, and a bare date means a whole day. \
All occurrences of a recurring event share one `id`: to read, change or delete one, also pass \
`occurrence` (its `start`). Same-named calendars are addressed as “Title [Account]”. \
\(readOnly ? "Read-only mode." : "Confirm with the user before deleting or moving events they did not ask about.")
"""

MCPServer(tools: Tools.all(service, readOnly: readOnly), instructions: instructions, version: version).start()
RunLoop.main.run()
