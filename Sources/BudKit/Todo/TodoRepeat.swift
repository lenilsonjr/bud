import Foundation

/// The words and steps of a to-do's repeat: every day, every week on a weekday or every month on
/// a day, at a time. A repeat lands a fresh copy of the to-do, with the to-dos inside it, each
/// time it comes round.
public enum TodoRepeat {
    public static let step = 15

    /// `Every day`, `Every Monday`, `Every month on the 15th`: the value the card shows.
    public static func text(_ rule: Trigger.Rule) -> String {
        switch rule.every {
        case .day: return "Every day"
        case .week: return "Every \(weekday(rule.weekday))"
        case .month: return "Every month on the \(TriggerText.ordinal(rule.day))"
        }
    }

    /// `09:00`.
    public static func time(_ rule: Trigger.Rule) -> String { String(format: "%02d:%02d", rule.hour, rule.minute) }

    /// The name of a weekday as `Calendar` counts them, Sunday 1.
    public static func weekday(_ number: Int) -> String {
        TriggerText.weekdays.indices.contains(number - 1) ? TriggerText.weekdays[number - 1] : "Monday"
    }

    /// What the picker starts from for a to-do that does not repeat yet: every week, on the
    /// weekday and the day of the month of its own day, else of `now`, at its own time, else 09:00.
    public static func draft(when: Date?, now: Date, calendar: Calendar = .current) -> Trigger.Rule {
        let day = when ?? now
        let parts = calendar.dateComponents([.weekday, .day, .hour, .minute], from: day)
        let timed = when.flatMap { TodoText.clock($0, calendar: calendar) } != nil
        return Trigger.Rule(
            every: .week, hour: timed ? parts.hour ?? 9 : 9, minute: timed ? parts.minute ?? 0 : 0,
            weekday: parts.weekday ?? 2, day: parts.day ?? 1
        )
    }

    /// The rule a quarter of an hour later per step, or earlier, kept within the day.
    public static func moved(_ rule: Trigger.Rule, by steps: Int) -> Trigger.Rule {
        let minutes = min(max(0, rule.hour * 60 + rule.minute + steps * step), 24 * 60 - step)
        var next = rule
        next.hour = minutes / 60
        next.minute = minutes % 60
        return next
    }
}
