import Foundation

/// How a deadline reads in a row: "5 days left" before the date, "today" on it, "1 day ago"
/// after it, counted in whole days on the calendar given.
public struct DeadlineText: Hashable, Sendable {
    /// The colour the text takes: plain before the date, attention on it, danger after it.
    public enum Tone: Hashable, Sendable { case plain, attention, danger }

    public let text: String
    public let tone: Tone

    public init(text: String, tone: Tone) {
        self.text = text
        self.tone = tone
    }

    public init(due: Date, now: Date, calendar: Calendar = .current) {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: due)).day ?? 0
        switch days {
        case 0: self.init(text: "today", tone: .attention)
        case 1...: self.init(text: "\(days) \(days == 1 ? "day" : "days") left", tone: .plain)
        default: self.init(text: "\(-days) \(days == -1 ? "day" : "days") ago", tone: .danger)
        }
    }
}

/// The small texts of a to-do's row and card, each nil when the to-do carries no value for it.
public enum TodoText {
    /// The time and the length on the right of a row, as in "09:00, 1h30". A `when` at midnight
    /// carries no time; a length alone reads "1h30".
    public static func time(when: Date?, length: Int?, calendar: Calendar = .current) -> String? {
        let clock: String? = when.flatMap { TodoText.clock($0, calendar: calendar) }
        let span: String? = length.map { TodoText.length($0) }
        switch (clock, span) {
        case let (clock?, span?): return "\(clock), \(span)"
        case let (clock?, nil): return clock
        case let (nil, span?): return span
        case (nil, nil): return nil
        }
    }

    /// "14:00" when the date carries a time of day, nil at midnight.
    public static func clock(_ date: Date, calendar: Calendar = .current) -> String? {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        let hour = parts.hour ?? 0, minute = parts.minute ?? 0
        guard hour != 0 || minute != 0 else { return nil }
        return String(format: "%02d:%02d", hour, minute)
    }

    /// A length in minutes the way a row writes it: "45m", "1h", "1h30".
    public static func length(_ minutes: Int) -> String {
        let hours = minutes / 60, rest = minutes % 60
        if hours == 0 { return "\(rest)m" }
        return rest == 0 ? "\(hours)h" : "\(hours)h\(String(format: "%02d", rest))"
    }

    /// A day the way the card writes it: "Today", "Tomorrow", else "Sat 5 Dec".
    public static func day(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "Today" }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) {
            return "Tomorrow"
        }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.calendar = calendar
        format.timeZone = calendar.timeZone
        format.dateFormat = "EEE d MMM"
        return format.string(from: date)
    }

    /// The When value on the card: "Today, 14:00, 1h", or the day alone.
    public static func when(_ when: Date?, length: Int?, now: Date, calendar: Calendar = .current) -> String? {
        guard let when else { return nil }
        let day = TodoText.day(when, now: now, calendar: calendar)
        return TodoText.time(when: when, length: length, calendar: calendar).map { "\(day), \($0)" } ?? day
    }

    /// The count of the to-dos inside, as in "2/5"; nil when it holds none.
    public static func count(_ progress: ProgressRecord) -> String? {
        progress.total == 0 ? nil : "\(progress.done)/\(progress.total)"
    }

    /// The first web address in the text: an `http` or `https` run up to a space or a closing
    /// bracket.
    public static func firstURL(in text: String) -> URL? {
        var rest = Substring(text)
        while let start = rest.range(of: "http", options: .caseInsensitive) {
            let run = rest[start.lowerBound...].prefix { !$0.isWhitespace && !")]>\"'".contains($0) }
            let trimmed = String(run).trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?"))
            if let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
               scheme == "http" || scheme == "https", url.host?.isEmpty == false {
                return url
            }
            rest = rest[start.upperBound...]
        }
        return nil
    }

    /// The host a link mark shows, without a leading "www.".
    public static func host(_ url: URL) -> String? {
        guard let host = url.host, !host.isEmpty else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// The note of a to-do: its body without the list lines that only hold a link, which the
    /// card shows as to-dos inside. Nil when nothing else is written.
    public static func note(_ body: String) -> String? {
        let kept = body.split(separator: "\n", omittingEmptySubsequences: false).filter { line in
            let text = line.trimmingCharacters(in: .whitespaces)
            guard let mark = text.first, "-*+".contains(mark) else { return true }
            var item = text.dropFirst().trimmingCharacters(in: .whitespaces)
            for box in ["[ ]", "[x]", "[X]"] where item.hasPrefix(box) {
                item = item.dropFirst(box.count).trimmingCharacters(in: .whitespaces)
            }
            return !(item.hasPrefix("[[") && item.hasSuffix("]]") && item.dropFirst(2).dropLast(2).allSatisfy { $0 != "[" && $0 != "]" })
        }
        let note = kept.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return note.isEmpty ? nil : note
    }
}
