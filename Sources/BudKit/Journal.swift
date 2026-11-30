import Foundation

/// One line of a day's journal: the local time it was written, `HH:MM`, and its text. A vault on
/// disk keeps a day in `Journal/2026-11-30.md`, a line as `- 09:10 Slept well.`
public struct JournalLine: Hashable, Sendable {
    public var time: String
    public var text: String

    public init(time: String, text: String) {
        self.time = time
        self.text = text
    }

    /// The date a day's file is named by, `2026-11-30`, in the calendar's time zone.
    public static func day(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// The time of day a line is saved with, `09:10`, in the calendar's time zone.
    public static func time(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    /// The text as a line holds it: one line, single spaces, nil when nothing is left.
    public static func clean(_ text: String) -> String? {
        let words = text.split(whereSeparator: { $0.isWhitespace || $0.isNewline })
        return words.isEmpty ? nil : words.joined(separator: " ")
    }
}
