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

/// The rule of every running repeat, by the to-do it was set on and by the repeat that lands
/// copies, worked out once per change of the triggers so a list of to-dos reads it cheaply. A
/// paused repeat shows none.
public struct RepeatIndex: Sendable {
    private var byTodo: [String: Trigger.Rule] = [:]
    private var byTrigger: [String: Trigger.Rule] = [:]

    public init(_ triggers: [Trigger] = []) {
        for trigger in triggers where trigger.enabled {
            guard let todo = trigger.todo else { continue }
            byTodo[todo] = trigger.rule
            byTrigger[trigger.id] = trigger.rule
        }
    }

    /// The rule `bud` repeats on: set on it, or on the repeat that landed it.
    public func rule(of bud: Bud) -> Trigger.Rule? {
        if let rule = byTodo[bud.id.uuidString] { return rule }
        guard let from = bud.from, from.hasPrefix("tpl/") else { return nil }
        return byTrigger[String(from.dropFirst(4).prefix { $0 != "/" })]
    }

    /// The to-dos the running repeats were set on.
    public var todos: Set<UUID> { Set(byTodo.keys.compactMap(UUID.init(uuidString:))) }
}
