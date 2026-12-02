import Foundation

private func object(_ properties: [String: Any], required: [String] = []) -> [String: Any] {
    var o: [String: Any] = ["type": "object", "properties": properties, "additionalProperties": false]
    if !required.isEmpty { o["required"] = required }
    return o
}

private func string(_ d: String) -> [String: Any] { ["type": "string", "description": d] }
private func integer(_ d: String) -> [String: Any] { ["type": "integer", "description": d] }
private func boolean(_ d: String) -> [String: Any] { ["type": "boolean", "description": d] }
private func choice(_ values: [String], _ d: String) -> [String: Any] { ["type": "string", "enum": values, "description": d] }

private let isoDate = "ISO 8601. No time zone = local time; a bare date (2026-12-02) = whole day."
private let eventID = string("Event `id` (from list_events).")
private let occurrence = string("For recurring events: the `start` (or `occurrence`) of the specific occurrence.")
private let span = choice(["this", "future", "all"], "For recurring events: only this occurrence (default), this and following ones, or the whole series.")
private let calendarFilter: [String: Any] = [
    "type": "array", "items": ["type": "string"],
    "description": "Calendar titles, “Title [Account]” or ids. Omit for all calendars.",
]

private func eventFields(new: Bool) -> [String: Any] {
    [
        "title": string("Event title."),
        "start": string("Start. \(isoDate)"),
        "end": string(new
            ? "End. Defaults to 1 hour after start (same day for all-day events). For all-day events this is the last day, inclusive."
            : "New end. If only `start` changes, the duration is kept."),
        "all_day": boolean("All-day event. Inferred when `start` is a bare date."),
        "calendar": string(new ? "Calendar title, “Title [Account]” or id. Defaults to the default calendar." : "Move to this calendar (title, “Title [Account]” or id)."),
        "location": string("Location (\"\" clears it)."),
        "notes": string("Notes (\"\" clears them)."),
        "url": string("URL (\"\" clears it)."),
        "alert_minutes": ["type": "array", "items": ["type": "number"], "description": "Minutes before start for each alert; replaces existing alerts ([] removes them)."],
        "availability": choice(["busy", "free", "tentative", "unavailable"], "How the time shows to others."),
    ]
}

enum Tools {
    static func all(_ c: CalendarService, readOnly: Bool) -> [Tool] {
        var tools = [
            Tool(
                name: "list_calendars", title: "List calendars",
                description: "Lists the calendars in Calendar.app (all accounts) with id, account and whether they are writable. Also returns the current date/time and time zone.",
                inputSchema: object([:]), readOnly: true, destructive: false, run: c.listCalendars),
            Tool(
                name: "list_events", title: "List events",
                description: "Events between `from` and `to` (default: today and the next 7 days), sorted by start. Each occurrence of a recurring event is listed separately. Filter by calendars or by text in title/location/notes.",
                inputSchema: object([
                    "from": string("Range start. \(isoDate) Defaults to today at 00:00."),
                    "to": string("Range end (a bare date includes that day). Defaults to `from` + 7 days."),
                    "calendars": calendarFilter,
                    "text": string("Search text (case- and accent-insensitive)."),
                    "details": boolean("Include notes, attendees, alerts and recurrence for each event."),
                    "limit": integer("Maximum number of events (default 200)."),
                ]),
                readOnly: true, destructive: false, run: c.listEvents),
            Tool(
                name: "get_event", title: "Get event",
                description: "Full details of an event: notes, attendees and their responses, organizer, alerts, recurrence.",
                inputSchema: object(["id": eventID, "occurrence": occurrence], required: ["id"]),
                readOnly: true, destructive: false, run: c.getEvent),
            Tool(
                name: "find_free_slots", title: "Find free slots",
                description: "Free slots of at least `duration_minutes` within working hours. Ignores all-day, canceled and declined events, and by default subscribed and birthday calendars. Events marked as free do not block time (Google marks events it creates from Gmail this way): they are listed in `ignored_because_marked_free`; mention them to the user or pass `count_free_events`.",
                inputSchema: object([
                    "from": string("Range start. \(isoDate) Defaults to today."),
                    "to": string("Range end (a bare date includes that day). Defaults to `from` + 7 days."),
                    "duration_minutes": integer("Minimum slot length (default 30)."),
                    "day_start": string("Working day start, HH:MM (default 09:00)."),
                    "day_end": string("Working day end, HH:MM (default 18:00)."),
                    "include_weekends": boolean("Consider Saturdays and Sundays (default false)."),
                    "count_free_events": boolean("Also treat events marked as free as busy (default false)."),
                    "calendars": calendarFilter,
                ]),
                readOnly: true, destructive: false, run: c.findFreeSlots),
        ]
        guard !readOnly else { return tools }

        var create = eventFields(new: true)
        create["recurrence"] = object([
            "frequency": choice(["daily", "weekly", "monthly", "yearly"], "Frequency."),
            "interval": integer("Repeat every N periods (default 1)."),
            "days_of_week": ["type": "array", "items": ["type": "string"], "description": "For weekly: monday, tuesday, wednesday, thursday, friday, saturday, sunday."],
            "until": string("Last date (YYYY-MM-DD)."),
            "count": integer("Number of occurrences (alternative to `until`)."),
        ], required: ["frequency"])

        var update = eventFields(new: false)
        update["id"] = eventID
        update["occurrence"] = occurrence
        update["span"] = span

        tools += [
            Tool(
                name: "create_event", title: "Create event",
                description: "Creates an event. It cannot invite attendees (EventKit does not allow it).",
                inputSchema: object(create, required: ["title", "start"]),
                readOnly: false, destructive: false, run: c.createEvent),
            Tool(
                name: "update_event", title: "Update event",
                description: "Changes an event; only the fields you send are modified. Recurring events require `occurrence` or `span: \"all\"`.",
                inputSchema: object(update, required: ["id"]),
                readOnly: false, destructive: true, run: c.updateEvent),
            Tool(
                name: "delete_event", title: "Delete event",
                description: "Deletes an event (or one occurrence, the following ones, or the whole series). Cannot be undone from here.",
                inputSchema: object(["id": eventID, "occurrence": occurrence, "span": span], required: ["id"]),
                readOnly: false, destructive: true, run: c.deleteEvent),
        ]
        return tools
    }
}
