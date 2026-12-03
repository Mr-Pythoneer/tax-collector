import Foundation

/// Date and time wording used throughout.
public enum Fmt {
    /// "3d 4h", "2h 05m", "12m 30s", "40s".
    public static func span(_ seconds: TimeInterval) -> String {
        let s = Int(abs(seconds).rounded(.down))
        let d = s / 86400, h = (s % 86400) / 3600, m = (s % 3600) / 60, sec = s % 60
        if d > 0 { return "\(d)d \(h)h" }
        if h > 0 { return "\(h)h \(String(format: "%02d", m))m" }
        if m > 0 { return "\(m)m \(String(format: "%02d", sec))s" }
        return "\(sec)s"
    }

    /// "in 2h 05m" or "12m ago".
    public static func relative(_ date: Date, now: Date) -> String {
        let left = date.timeIntervalSince(now)
        return left > 0 ? "in \(span(left))" : "\(span(left)) ago"
    }

    public static let dateTime: DateFormatter = {
        let f = DateFormatter()
        f.doesRelativeDateFormatting = true
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    public static let time: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .none
        f.timeStyle = .short
        return f
    }()

    public static func formatted(_ date: Date, _ template: String) -> String {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate(template)
        return f.string(from: date)
    }
}

