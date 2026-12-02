import EventKit
import Foundation

/// EventKit access: every account configured in Calendar.app (iCloud, Exchange, Google/CalDAV, local, subscribed).
final class CalendarService {
    private(set) var store = EKEventStore()
    private let cal = Calendar.current

    // MARK: - Permission

    static var status: EKAuthorizationStatus { EKEventStore.authorizationStatus(for: .event) }

    static func statusName(_ s: EKAuthorizationStatus) -> String {
        switch s {
        case .notDetermined: return "not_determined"
        case .restricted: return "restricted"
        case .denied: return "denied"
        case .fullAccess: return "full_access"
        case .writeOnly: return "write_only"
        @unknown default: return "unknown(\(s.rawValue))"
        }
    }

    func requestAccess() -> Bool {
        let semaphore = DispatchSemaphore(value: 0)
        var granted = false
        store.requestFullAccessToEvents { ok, error in
            granted = ok
            if let error { fputs("calendar-mcp: \(error.localizedDescription)\n", stderr) }
            semaphore.signal()
        }
        semaphore.wait()
        if granted { store = EKEventStore() }
        return granted
    }

    func ensureAccess() throws {
        switch Self.status {
        case .fullAccess:
            return
        case .notDetermined:
            if requestAccess() { return }
            throw ToolError("Calendar access was not granted.")
        case .writeOnly:
            throw ToolError("“Calendar MCP” can only add events. Grant full access in System Settings → Privacy & Security → Calendars.")
        default:
            throw ToolError("“Calendar MCP” has no Calendar access. Enable it in System Settings → Privacy & Security → Calendars.")
        }
    }

    // MARK: - Calendars

    var calendars: [EKCalendar] { store.calendars(for: .event) }

    private static func label(_ c: EKCalendar) -> String { "\(c.title) [\(c.source?.title ?? "?")]" }

    /// Accepts the id, the title, or "Title [Account]" to tell same-named calendars apart.
    private static func matches(_ c: EKCalendar, _ name: String) -> Bool {
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        return c.calendarIdentifier == name
            || c.title.compare(name, options: options) == .orderedSame
            || label(c).compare(name, options: options) == .orderedSame
    }

    /// A name/id or a list of them. `nil` means all calendars.
    func resolveCalendars(_ value: Any?) throws -> [EKCalendar]? {
        var names: [String] = []
        if let s = value as? String { names = [s] } else if let l = value as? [Any] { names = l.compactMap { $0 as? String } }
        names = names.filter { !$0.isEmpty }
        if names.isEmpty { return nil }
        let all = calendars
        var result: [EKCalendar] = []
        for n in names {
            let found = all.filter { Self.matches($0, n) }
            if found.isEmpty {
                throw ToolError("No calendar named “\(n)”. Available: \(all.map(Self.label).joined(separator: ", "))")
            }
            for c in found where !result.contains(where: { $0.calendarIdentifier == c.calendarIdentifier }) { result.append(c) }
        }
        return result
    }

    func writableCalendar(_ value: Any?) throws -> EKCalendar {
        guard let n = value as? String, !n.isEmpty else {
            guard let c = store.defaultCalendarForNewEvents else {
                throw ToolError("There is no default calendar; pass `calendar`.")
            }
            return c
        }
        let writable = calendars.filter(\.allowsContentModifications)
        let found = writable.filter { Self.matches($0, n) }
        if found.count == 1 { return found[0] }
        if found.isEmpty {
            throw ToolError("No writable calendar “\(n)”. Writable: \(writable.map(Self.label).joined(separator: ", "))")
        }
        throw ToolError("Several calendars are named “\(n)”; use “Title [Account]” or the id: "
            + found.map { "\($0.calendarIdentifier) \(Self.label($0))" }.joined(separator: ", "))
    }

    func calendarDict(_ c: EKCalendar) -> [String: Any] {
        [
            "id": c.calendarIdentifier,
            "title": c.title,
            "account": c.source?.title ?? "",
            "type": Self.typeName(c.type),
            "writable": c.allowsContentModifications,
            "default": c.calendarIdentifier == store.defaultCalendarForNewEvents?.calendarIdentifier,
        ]
    }

    private static func typeName(_ t: EKCalendarType) -> String {
        switch t {
        case .local: return "local"
        case .calDAV: return "caldav"
        case .exchange: return "exchange"
        case .subscription: return "subscription"
        case .birthday: return "birthday"
        @unknown default: return "other"
        }
    }

    // MARK: - Events as dictionaries

    /// An occurrence edited on its own gets the id "<series>/RID=<n>"; the series id is always exposed.
    private static func seriesID(_ id: String) -> String {
        id.range(of: "/RID=").map { String(id[..<$0.lowerBound]) } ?? id
    }

    func eventDict(_ e: EKEvent, details: Bool) -> [String: Any] {
        var d: [String: Any] = [
            "id": Self.seriesID(e.eventIdentifier ?? e.calendarItemIdentifier),
            "title": e.title ?? "",
            "all_day": e.isAllDay,
        ]
        if let s = e.startDate { d["start"] = e.isAllDay ? Dates.formatDay(s) : Dates.format(s) }
        if let f = e.endDate { d["end"] = e.isAllDay ? Dates.formatDay(f) : Dates.format(f) }
        if let c = e.calendar { d["calendar"] = c.title; d["calendar_id"] = c.calendarIdentifier }
        if let l = e.location, !l.isEmpty { d["location"] = l }
        if e.hasRecurrenceRules || e.isDetached, let o = e.occurrenceDate {
            d["recurring"] = true
            d["occurrence"] = e.isAllDay ? Dates.formatDay(o) : Dates.format(o)
        }
        if let a = Self.availabilityName(e.availability) { d["availability"] = a }
        if e.status == .canceled { d["status"] = "canceled" } else if e.status == .tentative { d["status"] = "tentative" }
        if let me = e.attendees?.first(where: \.isCurrentUser) { d["my_response"] = Self.responseName(me.participantStatus) }
        if let n = e.attendees?.count, n > 0 { d["attendee_count"] = n }
        guard details else { return d }

        if let n = e.notes, !n.isEmpty { d["notes"] = n.count > 6000 ? String(n.prefix(6000)) + "…" : n }
        if let u = e.url { d["url"] = u.absoluteString }
        if let o = e.organizer { d["organizer"] = Self.participantDict(o) }
        if let a = e.attendees, !a.isEmpty { d["attendees"] = a.map(Self.participantDict) }
        if let alarms = e.alarms, !alarms.isEmpty {
            d["alert_minutes"] = alarms.compactMap { $0.absoluteDate == nil ? Int(-$0.relativeOffset / 60) : nil }
        }
        if let rules = e.recurrenceRules, !rules.isEmpty { d["recurrence"] = rules.map(Self.ruleDict) }
        if let z = e.timeZone { d["time_zone"] = z.identifier }
        if let c = e.creationDate { d["created"] = Dates.format(c) }
        if let m = e.lastModifiedDate { d["modified"] = Dates.format(m) }
        return d
    }

    private static func participantDict(_ p: EKParticipant) -> [String: Any] {
        var d: [String: Any] = ["response": responseName(p.participantStatus)]
        if let n = p.name, !n.isEmpty { d["name"] = n }
        let u = p.url.absoluteString
        if u.lowercased().hasPrefix("mailto:") { d["email"] = String(u.dropFirst(7)) }
        if p.isCurrentUser { d["is_me"] = true }
        if p.participantRole == .optional { d["optional"] = true }
        if p.participantType == .room { d["room"] = true }
        return d
    }

    private static func responseName(_ s: EKParticipantStatus) -> String {
        switch s {
        case .accepted: return "accepted"
        case .declined: return "declined"
        case .tentative: return "tentative"
        case .pending: return "pending"
        case .delegated: return "delegated"
        case .completed: return "completed"
        case .inProcess: return "in_process"
        default: return "unknown"
        }
    }

    private static func availabilityName(_ a: EKEventAvailability) -> String? {
        switch a {
        case .busy: return "busy"
        case .free: return "free"
        case .tentative: return "tentative"
        case .unavailable: return "unavailable"
        default: return nil
        }
    }

    private static let frequencies = ["daily", "weekly", "monthly", "yearly"]
    private static let weekdays: [(String, EKWeekday)] = [
        ("sunday", .sunday), ("monday", .monday), ("tuesday", .tuesday), ("wednesday", .wednesday),
        ("thursday", .thursday), ("friday", .friday), ("saturday", .saturday),
    ]

    private static func ruleDict(_ r: EKRecurrenceRule) -> [String: Any] {
        var d: [String: Any] = ["frequency": frequencies[min(r.frequency.rawValue, 3)], "interval": r.interval]
        if let end = r.recurrenceEnd {
            if let date = end.endDate { d["until"] = Dates.formatDay(date) } else if end.occurrenceCount > 0 { d["count"] = end.occurrenceCount }
        }
        if let days = r.daysOfTheWeek, !days.isEmpty {
            d["days_of_week"] = days.compactMap { dw in weekdays.first(where: { $0.1 == dw.dayOfTheWeek })?.0 }
        }
        return d
    }

    // MARK: - Reading

    private func date(_ a: [String: Any], _ key: String) throws -> (date: Date, isDay: Bool)? {
        guard let v = a[key], !(v is NSNull) else { return nil }
        guard let s = v as? String, let parsed = Dates.parse(s) else {
            throw ToolError("`\(key)` is not a valid ISO 8601 date (e.g. 2026-12-02 or 2026-12-02T10:00).")
        }
        return parsed
    }

    /// A date-only `to` includes that whole day.
    private func range(_ a: [String: Any], defaultDays: Int) throws -> (Date, Date) {
        let from = try date(a, "from")?.date ?? cal.startOfDay(for: Date())
        let to: Date
        if let t = try date(a, "to") {
            to = t.isDay ? cal.date(byAdding: .day, value: 1, to: t.date)! : t.date
        } else {
            to = cal.date(byAdding: .day, value: defaultDays, to: from)!
        }
        guard to > from else { throw ToolError("`to` must be after `from`.") }
        guard to.timeIntervalSince(from) <= 4 * 365 * 86400 else { throw ToolError("The maximum range is 4 years.") }
        return (from, to)
    }

    private func contains(_ e: EKEvent, _ text: String) -> Bool {
        [e.title, e.location, e.notes].contains { field in
            guard let field else { return false }
            return field.range(of: text, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }

    func listEvents(_ a: [String: Any]) throws -> Any {
        try ensureAccess()
        let (from, to) = try range(a, defaultDays: 7)
        let calendars = try resolveCalendars(a["calendars"])
        var events = store.events(matching: store.predicateForEvents(withStart: from, end: to, calendars: calendars))
        if let t = a["text"] as? String, !t.isEmpty { events = events.filter { contains($0, t) } }
        events.sort { $0.compareStartDate(with: $1) == .orderedAscending }
        let limit = max(1, (a["limit"] as? NSNumber)?.intValue ?? 200)
        return [
            "from": Dates.format(from), "to": Dates.format(to),
            "time_zone": TimeZone.current.identifier,
            "total": events.count, "truncated": events.count > limit,
            "events": events.prefix(limit).map { eventDict($0, details: a["details"] as? Bool ?? false) },
        ]
    }

    /// Finds an event by `id`; for recurring events, the occurrence closest to `occurrence`.
    /// With `forWriting`, recurring events require `occurrence` unless `span` is "all".
    func findEvent(_ a: [String: Any], forWriting: Bool) throws -> EKEvent {
        guard let id = a["id"] as? String, !id.isEmpty else { throw ToolError("Missing `id`.") }
        let wholeSeries = (a["span"] as? String) == "all"
        if !wholeSeries, let o = try date(a, "occurrence")?.date {
            let predicate = store.predicateForEvents(withStart: o.addingTimeInterval(-2 * 86400), end: o.addingTimeInterval(2 * 86400), calendars: nil)
            let candidates = store.events(matching: predicate).filter {
                Self.seriesID($0.eventIdentifier ?? "") == Self.seriesID(id) || $0.calendarItemIdentifier == id
            }
            func distance(_ e: EKEvent) -> TimeInterval {
                min(abs(e.startDate.timeIntervalSince(o)), abs((e.occurrenceDate ?? e.startDate).timeIntervalSince(o)))
            }
            if let e = candidates.min(by: { distance($0) < distance($1) }) { return e }
            throw ToolError("No occurrence of \(id) found near \(Dates.format(o)).")
        }
        let event = store.event(withIdentifier: id) ?? (store.calendarItem(withIdentifier: id) as? EKEvent)
        guard let event else { throw ToolError("No event with id \(id).") }
        if forWriting, !wholeSeries, event.hasRecurrenceRules {
            throw ToolError("“\(event.title ?? "")” is recurring: pass `occurrence` (the occurrence's `start`) or `span: \"all\"` for the whole series.")
        }
        return event
    }

    func getEvent(_ a: [String: Any]) throws -> Any {
        try ensureAccess()
        return eventDict(try findEvent(a, forWriting: false), details: true)
    }

    func findFreeSlots(_ a: [String: Any]) throws -> Any {
        try ensureAccess()
        let (from, to) = try range(a, defaultDays: 7)
        let duration = ((a["duration_minutes"] as? NSNumber)?.doubleValue ?? 30) * 60
        guard duration > 0 else { throw ToolError("`duration_minutes` must be positive.") }
        guard let dayStart = Dates.clock(a["day_start"] as? String ?? "09:00"),
              let dayEnd = Dates.clock(a["day_end"] as? String ?? "18:00")
        else { throw ToolError("`day_start`/`day_end` must be HH:MM (00:00–23:59).") }
        let weekends = a["include_weekends"] as? Bool ?? false
        let countFree = a["count_free_events"] as? Bool ?? false
        let calendars = try resolveCalendars(a["calendars"])
            ?? self.calendars.filter { $0.type != .subscription && $0.type != .birthday }

        let events = store.events(matching: store.predicateForEvents(withStart: from, end: to, calendars: calendars))
            .filter { e in
                !e.isAllDay && e.status != .canceled
                    && e.attendees?.first(where: \.isCurrentUser)?.participantStatus != .declined
            }
        let (blocking, markedFree) = events.reduce(into: ([EKEvent](), [EKEvent]())) { r, e in
            if e.availability == .free && !countFree { r.1.append(e) } else { r.0.append(e) }
        }
        var busy: [(Date, Date)] = []
        for b in blocking.map({ ($0.startDate!, $0.endDate!) }).sorted(by: { $0.0 < $1.0 }) {
            if let last = busy.last, b.0 <= last.1 { busy[busy.count - 1].1 = max(last.1, b.1) } else { busy.append(b) }
        }

        var slots: [[String: Any]] = []
        func add(_ s: Date, _ e: Date) {
            if e.timeIntervalSince(s) >= duration {
                slots.append(["start": Dates.format(s), "end": Dates.format(e), "minutes": Int(e.timeIntervalSince(s) / 60)])
            }
        }
        var day = cal.startOfDay(for: from)
        while day < to {
            defer { day = cal.date(byAdding: .day, value: 1, to: day)! }
            if !weekends && cal.isDateInWeekend(day) { continue }
            guard let open = cal.date(bySettingHour: dayStart.hour, minute: dayStart.minute, second: 0, of: day),
                  let close = cal.date(bySettingHour: dayEnd.hour, minute: dayEnd.minute, second: 0, of: day)
            else { continue }
            var cursor = max(open, from)
            let limit = min(close, to)
            guard cursor < limit else { continue }
            for (s, e) in busy where e > cursor && s < limit {
                if s > cursor { add(cursor, s) }
                cursor = max(cursor, e)
                if cursor >= limit { break }
            }
            if cursor < limit { add(cursor, limit) }
        }
        var result: [String: Any] = [
            "from": Dates.format(from), "to": Dates.format(to),
            "time_zone": TimeZone.current.identifier,
            "calendars_considered": calendars.map(Self.label),
            "slots": Array(slots.prefix(150)), "total": slots.count,
        ]
        if !markedFree.isEmpty {
            result["ignored_because_marked_free"] = markedFree
                .sorted { $0.compareStartDate(with: $1) == .orderedAscending }
                .prefix(50)
                .map { ["title": $0.title ?? "", "start": Dates.format($0.startDate), "end": Dates.format($0.endDate)] }
        }
        return result
    }

    // MARK: - Writing

    /// Sets start/end. Date-only values imply all-day; without `end` the duration is kept
    /// (1 hour / 1 day for new events). For all-day events `end` is the last day, inclusive.
    private func applySchedule(_ ev: EKEvent, start: (date: Date, isDay: Bool)?, end: (date: Date, isDay: Bool)?, allDay: Bool?) throws {
        let wasAllDay = ev.startDate != nil && ev.isAllDay
        let makeAllDay = allDay ?? start?.isDay ?? wasAllDay
        if makeAllDay {
            let first = cal.startOfDay(for: start?.date ?? ev.startDate ?? Date())
            var last = first
            if let end {
                last = cal.startOfDay(for: end.date)
            } else if wasAllDay, let s = ev.startDate, let e = ev.endDate {
                let days = cal.dateComponents([.day], from: cal.startOfDay(for: s), to: cal.startOfDay(for: e)).day ?? 0
                last = cal.date(byAdding: .day, value: days, to: first)!
            }
            guard last >= first else { throw ToolError("`end` cannot be before `start`.") }
            ev.isAllDay = true
            ev.startDate = first
            ev.endDate = last
        } else {
            guard let s = start?.date ?? (wasAllDay ? nil : ev.startDate) else {
                throw ToolError("Pass a `start` with a time to turn it into a timed event.")
            }
            let length: TimeInterval = (!wasAllDay && ev.startDate != nil && ev.endDate != nil)
                ? ev.endDate.timeIntervalSince(ev.startDate) : 3600
            let e = end?.date ?? s.addingTimeInterval(length)
            guard e > s else { throw ToolError("`end` must be after `start`.") }
            ev.isAllDay = false
            ev.startDate = s
            ev.endDate = e
        }
    }

    private func applyDetails(_ ev: EKEvent, _ a: [String: Any]) throws {
        if let s = a["location"] as? String { ev.location = s.isEmpty ? nil : s }
        if let s = a["notes"] as? String { ev.notes = s.isEmpty ? nil : s }
        if let s = a["url"] as? String { ev.url = s.isEmpty ? nil : URL(string: s) }
        if let l = a["alert_minutes"] as? [Any] {
            ev.alarms = l.compactMap { ($0 as? NSNumber)?.doubleValue }.map { EKAlarm(relativeOffset: -$0 * 60) }
        }
        if let s = a["availability"] as? String {
            let map: [String: EKEventAvailability] = ["busy": .busy, "free": .free, "tentative": .tentative, "unavailable": .unavailable]
            guard let v = map[s] else { throw ToolError("`availability` must be busy, free, tentative or unavailable.") }
            ev.availability = v
        }
    }

    private func rule(_ r: [String: Any]) throws -> EKRecurrenceRule {
        guard let f = r["frequency"] as? String, let i = Self.frequencies.firstIndex(of: f),
              let frequency = EKRecurrenceFrequency(rawValue: i)
        else { throw ToolError("`recurrence.frequency` must be daily, weekly, monthly or yearly.") }
        let interval = max(1, (r["interval"] as? NSNumber)?.intValue ?? 1)
        var end: EKRecurrenceEnd?
        if let u = r["until"] as? String {
            guard let d = Dates.parse(u)?.date else { throw ToolError("`recurrence.until` is not a valid date.") }
            end = EKRecurrenceEnd(end: cal.date(bySettingHour: 23, minute: 59, second: 59, of: d) ?? d)
        } else if let n = (r["count"] as? NSNumber)?.intValue, n > 0 {
            end = EKRecurrenceEnd(occurrenceCount: n)
        }
        var days: [EKRecurrenceDayOfWeek]?
        if let l = r["days_of_week"] as? [String], !l.isEmpty {
            days = try l.map { name in
                let n = name.lowercased()
                guard let d = Self.weekdays.first(where: { $0.0 == n }) else { throw ToolError("Unknown weekday: \(name)") }
                return EKRecurrenceDayOfWeek(d.1)
            }
        }
        return EKRecurrenceRule(recurrenceWith: frequency, interval: interval, daysOfTheWeek: days,
                                daysOfTheMonth: nil, monthsOfTheYear: nil, weeksOfTheYear: nil,
                                daysOfTheYear: nil, setPositions: nil, end: end)
    }

    private func resolveSpan(_ a: [String: Any]) throws -> EKSpan {
        switch a["span"] as? String ?? "this" {
        case "this": return .thisEvent
        case "future", "all": return .futureEvents
        default: throw ToolError("`span` must be this, future or all.")
        }
    }

    private func requireWritable(_ ev: EKEvent) throws {
        guard ev.calendar?.allowsContentModifications ?? false else {
            throw ToolError("The calendar “\(ev.calendar?.title ?? "?")” is read-only.")
        }
    }

    func createEvent(_ a: [String: Any]) throws -> Any {
        try ensureAccess()
        guard let title = (a["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else {
            throw ToolError("Missing `title`.")
        }
        guard let start = try date(a, "start") else { throw ToolError("Missing `start`.") }
        let ev = EKEvent(eventStore: store)
        ev.calendar = try writableCalendar(a["calendar"])
        ev.title = title
        try applySchedule(ev, start: start, end: try date(a, "end"), allDay: a["all_day"] as? Bool)
        try applyDetails(ev, a)
        if let r = a["recurrence"] as? [String: Any] { ev.recurrenceRules = [try rule(r)] }
        try store.save(ev, span: .thisEvent, commit: true)
        return ["created": true, "event": eventDict(ev, details: true)]
    }

    func updateEvent(_ a: [String: Any]) throws -> Any {
        try ensureAccess()
        let ev = try findEvent(a, forWriting: true)
        try requireWritable(ev)
        let span = try resolveSpan(a)
        if let t = a["title"] as? String, !t.isEmpty { ev.title = t }
        let start = try date(a, "start"), end = try date(a, "end"), allDay = a["all_day"] as? Bool
        if start != nil || end != nil || allDay != nil {
            try applySchedule(ev, start: start, end: end, allDay: allDay)
        }
        if let c = a["calendar"] as? String, !c.isEmpty { ev.calendar = try writableCalendar(c) }
        try applyDetails(ev, a)
        try store.save(ev, span: span, commit: true)
        return ["updated": true, "event": eventDict(ev, details: true)]
    }

    func deleteEvent(_ a: [String: Any]) throws -> Any {
        try ensureAccess()
        let ev = try findEvent(a, forWriting: true)
        try requireWritable(ev)
        let span = try resolveSpan(a)
        let summary = eventDict(ev, details: false)
        try store.remove(ev, span: span, commit: true)
        return ["deleted": true, "span": a["span"] as? String ?? "this", "event": summary]
    }

    func listCalendars(_ a: [String: Any]) throws -> Any {
        try ensureAccess()
        return [
            "now": Dates.format(Date()),
            "time_zone": TimeZone.current.identifier,
            "calendars": calendars
                .sorted { ($0.source?.title ?? "", $0.title) < ($1.source?.title ?? "", $1.title) }
                .map(calendarDict),
        ]
    }
}
