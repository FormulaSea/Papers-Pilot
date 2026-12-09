import Foundation

/// Loosely typed JSON, read safely. The server's responses are large and change
/// often, so screens read the fields they need instead of decoding fixed structs.
struct J {
    let value: Any?

    init(_ value: Any?) {
        if value is NSNull {
            self.value = nil
        } else if let j = value as? J {
            self.value = j.value
        } else {
            self.value = value
        }
    }

    subscript(key: String) -> J {
        J((value as? [String: Any])?[key])
    }

    var exists: Bool { value != nil }

    var dict: [String: Any] { (value as? [String: Any]) ?? [:] }

    var list: [J] { ((value as? [Any]) ?? []).map { J($0) } }

    var string: String { string("") }

    func string(_ fallback: String) -> String {
        if let s = value as? String { return s.isEmpty ? fallback : s }
        if let n = value as? NSNumber { return n.stringValue }
        return fallback
    }

    var int: Int { int(0) }

    func int(_ fallback: Int) -> Int {
        if let s = value as? String {
            if let i = Int(s) { return i }
            if let d = Double(s) { return Int(d) }
            return fallback
        }
        if let n = value as? NSNumber { return n.intValue }
        return fallback
    }

    var double: Double? {
        if let s = value as? String { return Double(s) }
        if let n = value as? NSNumber { return n.doubleValue }
        return nil
    }

    var bool: Bool {
        if let s = value as? String { return s == "true" || s == "1" }
        if let n = value as? NSNumber { return n.boolValue }
        return false
    }

    var strings: [String] { list.map { $0.string }.filter { !$0.isEmpty } }
}

extension Dictionary where Key == String, Value == Any {
    var j: J { J(self) }
}

enum Dates {
    private static let isoFrac: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private static let plain: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return f
    }()

    private static let day: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    /// Parses the date formats the server sends (with or without a time zone).
    static func parse(_ s: String) -> Date? {
        if s.isEmpty { return nil }
        if let d = isoFrac.date(from: s) { return d }
        if let d = iso.date(from: s) { return d }
        let head = String(s.prefix(19))
        if head.count == 19, let d = plain.date(from: head) { return d }
        return day.date(from: String(s.prefix(10)))
    }

    static func nowISO() -> String { iso.string(from: Date()) }

    /// Whole days from today until the date (negative if it has passed).
    static func daysUntil(_ date: Date) -> Int {
        let cal = Calendar.current
        let a = cal.startOfDay(for: Date())
        let b = cal.startOfDay(for: date)
        return cal.dateComponents([.day], from: a, to: b).day ?? 0
    }

    static func daysAgo(_ iso: String) -> Int? {
        guard let d = parse(iso) else { return nil }
        return max(0, -daysUntil(d))
    }

    static func agoText(_ days: Int?) -> String {
        guard let days = days else { return "" }
        if days == 0 { return "today" }
        if days == 1 { return "yesterday" }
        if days < 14 { return "\(days) days ago" }
        if days < 60 { return "\(Int((Double(days) / 7.0).rounded())) weeks ago" }
        return "\(Int((Double(days) / 30.0).rounded())) months ago"
    }
}
