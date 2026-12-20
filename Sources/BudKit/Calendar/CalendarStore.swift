import Foundation

// MARK: the calendar

#if canImport(SwiftUI)
extension BudStore {
    /// The threads the left column lists, coloured in turn.
    public var calendarThreads: [CalendarThread] { CalendarThread.list(in: tree) }

    /// The day the calendar looks at: the one it was moved to, or today.
    public var calendarFocus: Date { calendarDate ?? now }

    /// The month on show with its buds placed, after the threads and switches. Built from one
    /// walk of the tree; a view reads it once a render.
    public var monthGrid: MonthGrid {
        let month = CalendarMonth(containing: calendarFocus, now: now, calendar: calendar)
        return MonthGrid(
            month: month, entries: CalendarEntry.all(in: tree, calendar: calendar, repeating: repeatIndex.todos), state: calendarState,
            events: shownCalendarEvents
        )
    }

    /// Moves one of a bud's days onto `day`, keeping its time of day, and offers to move it
    /// back. Only that key reaches the file: `when` or `due`, nothing else. The one step every
    /// drag on a calendar ends in, whichever view it was dragged in; a drop on the day it is
    /// already on changes nothing and says nothing. A routine shown on its stamped day has no
    /// `when` of its own: dragging it gives it one, and Undo takes it away again.
    public func moveDate(_ key: DateKey, of id: UUID, to day: Date) {
        guard let bud = tree.bud(id) else { return }
        // What the file carries, which Undo puts back: nil for a routine on its stamped day.
        let kept = key == .when ? bud.when : bud.due
        let stamped = key == .when && bud.when == nil ? bud.from.flatMap(Tree.stampOccurrence) : nil
        guard let old = kept ?? stamped else { return }
        let new = key.moved(old, toDay: day, calendar: calendar)
        guard calendar.startOfDay(for: new) != calendar.startOfDay(for: old) else { return }
        set(key, of: id, to: new)
        let label = DayText.short(new, calendar: calendar)
        let message = key == .when ? "Scheduled \(bud.text) for \(label)" : "Made \(bud.text) due \(label)"
        toasts.show(Undoable(message: message, systemImage: key == .when ? "calendar" : "flag") { [weak self] in
            Task { @MainActor in self?.set(key, of: id, to: kept) }
        })
    }

    /// Moves both of a bud's days by whole `days`, each keeping its time of day, and offers to
    /// move them back: a bar's body dragged on the month. A routine shown on its stamped day
    /// gets a `when` of its own, as `moveDate` gives it. With `due` false the due stays where it
    /// is. False when nothing moved.
    @discardableResult
    public func moveDates(of id: UUID, byDays days: Int, due: Bool = true) -> Bool {
        guard days != 0, let bud = tree.bud(id) else { return false }
        // A routine is drawn from its stamp only when it has neither day of its own.
        let stamped = bud.when == nil && bud.due == nil ? bud.from.flatMap(Tree.stampOccurrence) : nil
        let (oldWhen, oldDue) = (bud.when, bud.due)
        func shift(_ date: Date?) -> Date? { date.map { DateKey.moved($0, byDays: days, calendar: calendar) } }
        let (newWhen, newDue) = (shift(oldWhen ?? stamped), due ? shift(oldDue) : oldDue)
        guard let shown = newWhen ?? newDue else { return false }
        if newWhen != oldWhen { setWhen(id, newWhen) }
        if newDue != oldDue { setDue(id, newDue) }
        toasts.show(Undoable(message: "Moved \(bud.text) to \(DayText.short(shown, calendar: calendar))", systemImage: "calendar") { [weak self] in
            Task { @MainActor in
                if newWhen != oldWhen { self?.setWhen(id, oldWhen) }
                if newDue != oldDue { self?.setDue(id, oldDue) }
            }
        })
        return true
    }

    /// Moves a block's body to the slot's start, and offers to move it back. Its length stays
    /// as it is, none when it has none; a due with a time on the same day, which ends the
    /// block, moves by as much and keeps its place after the start. A drop where it is changes
    /// nothing.
    public func move(_ id: UUID, to slot: HourSlot) {
        guard let bud = tree.bud(id), bud.movesByHour(calendar: calendar), let oldWhen = bud.when else { return }
        let new = slot.when(calendar: calendar)
        guard new != oldWhen else { return }
        let oldDue = bud.due
        let newDue = bud.blockEnd(calendar: calendar) != nil ? oldDue.map { $0.addingTimeInterval(new.timeIntervalSince(oldWhen)) } : oldDue
        setWhen(id, new)
        if newDue != oldDue { setDue(id, newDue) }
        let label = "\(DayText.short(new, calendar: calendar)), \(CalendarDays.time(slot.start))"
        toasts.show(Undoable(message: "Moved \(bud.text) to \(label)", systemImage: "calendar") { [weak self] in
            Task { @MainActor in
                self?.setWhen(id, oldWhen)
                if newDue != oldDue { self?.setDue(id, oldDue) }
            }
        })
    }

    /// Move to tomorrow, from a block's menu: the same time of day, the day after the block's,
    /// and Undo puts it back. A timed due that ends the block goes with it; a deadline on
    /// another day stays. A bud with no `when` changes nothing; false then.
    @discardableResult
    public func moveToTomorrow(_ id: UUID) -> Bool {
        guard let bud = tree.bud(id), bud.isTodo, bud.when != nil else { return false }
        return moveDates(of: id, byDays: 1, due: bud.blockEnd(calendar: calendar) != nil)
    }

    /// Whether a block's body drags in the hours: a to-do placed by its own timed `when`, or
    /// an event this device can change; never a due moment.
    func carries(_ block: CalendarDays.Block) -> Bool {
        if let event = block.event { return carriesEvent(event) }
        guard !block.isDue else { return false }
        return tree.bud(block.entry)?.movesByHour(calendar: calendar) == true
    }

    /// Whether an event's block, row or bar drags: one the store has read that this device can
    /// change. A repeat, or an event on a calendar this device cannot write, stays.
    func carriesEvent(_ id: String) -> Bool {
        guard let event = calendarEventsByID[id] else { return false }
        return canEditEvent(event)
    }

    /// Moves an event to new ends, its other fields as they are, with the toast "Moved “Title”"
    /// whose Undo writes the old ends back. A drop where it was picked up, or an event this
    /// device cannot change, writes nothing; a refusal shows the failure toast and the event
    /// stays where the calendar has it.
    public func moveEvent(_ id: String, to ends: EventEnds) async {
        guard let item = calendarEventsByID[id], item.ends != ends else { return }
        guard let soil, let event = soil.moving(item, to: ends) else {
            return failed(item.repeats ? SourceError.unreadable("repeat") : SourceError.notHeld, verb: "change")
        }
        await updateEvent(event, of: item, message: EventEditText.moved(item.title))
    }

    /// Moves an event's end by its block's bottom edge pulled `minutes` down, the start kept.
    public func pullEvent(_ id: String, by minutes: Int) async {
        guard let item = calendarEventsByID[id] else { return }
        await moveEvent(id, to: item.ends(stretching: minutes, calendar: calendar))
    }

    /// Takes a to-do off the hours: its `when` keeps its day and loses its time, its length
    /// goes, and Undo puts both back. A block dropped on today's list or on Pull from. A bud
    /// with no time and no length changes nothing; false then.
    @discardableResult
    public func unschedule(_ id: UUID) -> Bool {
        guard let bud = tree.bud(id), let when = bud.when else { return false }
        let day = calendar.startOfDay(for: when)
        let oldLength = bud.length
        guard day != when || oldLength != nil else { return false }
        put(id, when: day, length: nil)
        toasts.show(Undoable(message: "Took the time off \(bud.text)", systemImage: "clock") { [weak self] in
            Task { @MainActor in self?.put(id, when: when, length: oldLength) }
        })
        return true
    }

    /// Puts a to-do dropped on the hours into its slot: its `when` at the slot's start and its
    /// length the slot's, and offers to put both back. A note, or a drop where it already is,
    /// changes nothing. False when nothing was dropped.
    @discardableResult
    public func schedule(_ id: UUID, in slot: HourSlot) -> Bool {
        guard let bud = tree.bud(id), bud.isTodo else { return false }
        let new = slot.when(calendar: calendar)
        let (oldWhen, oldLength, oldDue) = (bud.when, bud.length, bud.due)
        let due = slot.due(keeping: oldDue, calendar: calendar)
        guard new != oldWhen || slot.length != oldLength || due != oldDue else { return true }
        setWhen(id, new)
        if slot.length != oldLength { setLength(id, slot.length) }
        if due != oldDue { setDue(id, due) }
        let label = "\(DayText.short(new, calendar: calendar)), \(CalendarDays.time(slot.start))"
        toasts.show(Undoable(message: "Scheduled \(bud.text) for \(label)", systemImage: "calendar") { [weak self] in
            Task { @MainActor in
                self?.setWhen(id, oldWhen)
                if slot.length != oldLength { self?.setLength(id, oldLength) }
                if due != oldDue { self?.setDue(id, oldDue) }
            }
        })
        return true
    }

    /// Gives a timed to-do a new length, from its block's bottom edge. A bud whose block the
    /// length does not end, or the length it has, changes nothing.
    public func resize(_ id: UUID, to minutes: Int) {
        guard let bud = tree.bud(id), bud.stretches(calendar: calendar), bud.length != minutes else { return }
        setLength(id, minutes)
    }

    /// The one day's write, here and in the vault, without a toast.
    private func set(_ key: DateKey, of id: UUID, to date: Date?) {
        switch key {
        case .when: setWhen(id, date)
        case .due: setDue(id, date)
        }
    }

    /// Shows or hides a thread's buds at once.
    public func toggleThread(_ id: UUID) { calendarState.toggle(thread: id) }

    /// The events the calendar views draw: every one but those of a hidden calendar. The day
    /// page's column and the rail draw `calendarEvents`, every one.
    public var shownCalendarEvents: [CalendarEvent] {
        CalendarEvent.shown(calendarEvents, hiding: calendarState.hiddenCalendars)
    }

    /// The calendars the Calendars list shows, in the order the accounts read them, each with
    /// its colour; none without a calendar account read on this device.
    public var readCalendars: [SourceStore.EventCalendar] { soil?.readCalendars ?? [] }

    /// Shows or hides a calendar's events at once.
    public func toggleCalendar(_ id: String) { calendarState.toggle(calendar: id) }

    /// Turns a Show switch over at once.
    public func toggle(_ show: CalendarShow) { calendarState.toggle(show) }

    /// Moves the calendar back or forward by its range: a day, a week, a month, a quarter or a
    /// year at a time, or a custom range's own months.
    public func shiftCalendar(by steps: Int) {
        shiftCalendar(by: steps, stepping: calendarState.range)
    }

    /// Moves the calendar back or forward by `range` rather than its own: the phone's week
    /// steps its chosen day.
    public func shiftCalendar(by steps: Int, stepping range: CalendarRange) {
        calendarDate = range.shift(calendarFocus, by: steps, custom: customRange, calendar: calendar)
    }

    /// Looks at `day` in the range on show: a day tapped in the phone's week strip.
    public func chooseCalendarDay(_ day: Date) {
        calendarDate = calendar.isDate(day, inSameDayAs: now) ? nil : day
    }

    /// Moves the range a rung in or out around the same day: year, quarter, month, week, day.
    /// Nothing past either end.
    public func zoomCalendar(_ zoom: CalendarZoom) {
        guard let range = calendarState.range.zoomed(zoom) else { return }
        calendarState.range = range
    }

    /// Back to today.
    public func calendarToday() { calendarDate = nil }

    /// Asks the calendars for the events of the range the calendar shows, as its date or range
    /// changes; the soil reads what it does not hold yet.
    func askForCalendarRange() {
        guard !holdingCalendarAsk else { return }
        soil?.wants(calendarState.range.interval(containing: calendarFocus, custom: customRange, calendar: calendar))
    }

    /// Asks the calendars for the events of one day, as the day page or the rail moves to it.
    func askForEvents(on day: Date) {
        soil?.wants(CalendarRange.day.interval(containing: day, calendar: calendar))
    }
}
#endif
