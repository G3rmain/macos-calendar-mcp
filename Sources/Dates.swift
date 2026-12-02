import Foundation

/// ISO 8601 parsing and formatting. A value without a time zone is local time;
/// a bare date ("2026-12-02") is flagged `isDay` (start of that day, local time).
enum Dates {
    private static let zoned: [ISO8601DateFormatter] = {
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return [plain, fractional]
    }()

    private static func formatter(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = .current
        f.dateFormat = format
        return f
    }

    private static let local = [
        "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm",
    ].map(formatter)
    private static let day = formatter("yyyy-MM-dd")
    private static let output = formatter("yyyy-MM-dd'T'HH:mm:ssXXXXX")

    static func parse(_ text: String) -> (date: Date, isDay: Bool)? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        for f in zoned { if let d = f.date(from: t) { return (d, false) } }
        for f in local { if let d = f.date(from: t) { return (d, false) } }
        if let d = day.date(from: t) { return (d, true) }
        return nil
    }

    static func format(_ date: Date) -> String { output.string(from: date) }
    static func formatDay(_ date: Date) -> String { day.string(from: date) }

    /// "09:30" → (9, 30)
    static func clock(_ text: String) -> (hour: Int, minute: Int)? {
        let parts = text.split(separator: ":").map { Int($0) }
        guard parts.count == 2, let h = parts[0], let m = parts[1], (0...23).contains(h), (0...59).contains(m) else {
            return nil
        }
        return (h, m)
    }
}
