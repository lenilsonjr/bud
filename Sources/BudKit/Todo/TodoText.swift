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
        let days = DayText.days(from: now, to: due, calendar: calendar)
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

    /// A day the way the card writes it: "Today", "Tomorrow", else "Sat 5 Dec", in the
    /// calendar's locale.
    public static func day(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        if (0...1).contains(DayText.days(from: now, to: date, calendar: calendar)) {
            return DayText.relative(date, now: now, calendar: calendar)
        }
        return DayText.formatter(format: "EEE d MMM", calendar: calendar).string(from: date)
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
        firstURLRange(in: text).flatMap { URL(string: String(text[$0])) }
    }

    /// The punctuation that ends a sentence, left out at the end of an address.
    static let closing = ".,;:!?"

    /// Where the first web address sits in the text, without the punctuation that ends a
    /// sentence after it. A closing bracket ends it unless it closes one the address opened, so
    /// an address with brackets in it reads whole.
    public static func firstURLRange(in text: String) -> Range<String.Index>? {
        var from = text.startIndex
        while let start = text.range(of: "http", options: .caseInsensitive, range: from..<text.endIndex) {
            var end = start.lowerBound, depth = 0
            while end < text.endIndex {
                let c = text[end]
                if c.isWhitespace || "]>\"'".contains(c) { break }
                if c == "(" { depth += 1 }
                if c == ")" { if depth == 0 { break }; depth -= 1 }
                end = text.index(after: end)
            }
            while end > start.lowerBound, closing.contains(text[text.index(before: end)]) { end = text.index(before: end) }
            if let url = URL(string: String(text[start.lowerBound..<end])), let scheme = url.scheme?.lowercased(),
               scheme == "http" || scheme == "https", url.host?.isEmpty == false {
                return start.lowerBound..<end
            }
            from = start.upperBound
        }
        return nil
    }

    /// The note without the line that holds a vault link alone, which the card draws as the
    /// link instead: the first line that reads `line`, trimmed, goes. Nil when nothing is left.
    public static func note(_ note: String?, without line: String?) -> String? {
        guard let note else { return nil }
        guard let line else { return note }
        // Split on "\n" alone, so a "\r" before it stays with its line and is trimmed with it.
        var lines = note.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false).map { String(String.UnicodeScalarView($0)) }
        if let at = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespacesAndNewlines) == line }) { lines.remove(at: at) }
        let rest = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return rest.isEmpty ? nil : rest
    }

    /// The host a link mark shows, without a leading "www.".
    public static func host(_ url: URL) -> String? {
        guard let host = url.host, !host.isEmpty else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}

extension StringProtocol {
    /// The text with its first letter a capital and the rest as it is: "fix the footer" reads
    /// "Fix the footer".
    var firstCapitalized: String { prefix(1).uppercased() + dropFirst() }
}
