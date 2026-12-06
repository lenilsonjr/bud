#if canImport(SwiftUI)
import Foundation
import SwiftUI

extension BudStore {
    /// Writes what a choice in the When picker sets: the day, its time and its length, at once.
    public func setWhen(_ id: UUID, choosing choice: TodoWhen) {
        let write = choice.write(now: now)
        setWhen(id, write.when, length: write.length)
    }

    /// Takes a tag off the to-do, from its own list and as a `#tag` in its body, when it
    /// carries it; else adds it to its own list.
    public func toggleTag(_ id: UUID, _ tag: String) {
        guard let bud = tree.bud(id) else { return }
        guard bud.carries(tag) else { return addTag(id, tag) }
        if let body = BudTags.removing(body: bud.body, tag: tag) { setBody(id, body) }
        if bud.tags.contains(where: { BudTags.key($0) == BudTags.key(tag) }) { removeTag(id, tag) }
    }

    /// Puts `url` in the to-do as its link, in place of the first web address in its body; nil
    /// takes that address out.
    public func setLink(_ id: UUID, _ url: URL?) {
        guard let bud = tree.bud(id) else { return }
        let body = TodoLink.body(bud.body, setting: url)
        if body != bud.body { setBody(id, body) }
    }

    /// A to-do typed in "Add a to-do", holding `link` when it is a linked item. The link is
    /// only written to the to-do; nothing is asked of the service it points at.
    @discardableResult
    public func add(_ title: String, todo: Bool, under parent: UUID, link: URL?) -> Bud? {
        guard let bud = add(title, todo: todo, under: parent) else { return nil }
        if let link { setLink(bud.id, link) }
        return tree.bud(bud.id)
    }

    /// Today's page's "Add a to-do", holding `link` when it is a linked item.
    @discardableResult
    public func addToday(_ title: String, link: URL?) -> Bud? {
        guard let bud = addToday(title) else { return nil }
        if let link { setLink(bud.id, link) }
        return tree.bud(bud.id)
    }
}
#endif

#if canImport(SwiftUI) && !os(tvOS)
import SwiftUI

/// The picker a part of the card's row of icons opens, wired to the store.
struct TodoCardPicker: View {
    let kind: TodoCardPart.Kind
    let bud: Bud
    let area: UUID?
    @ObservedObject var store: BudStore
    let done: () -> Void

    var body: some View {
        switch kind {
        case .when:
            TodoWhenPicker(when: bud.when, length: bud.length, now: store.now) { store.setWhen(bud.id, choosing: $0); done() }
        case .deadline:
            TodoDeadlinePicker(due: bud.due, now: store.now) { day in
                store.setDue(bud.id, day.map { Calendar.current.startOfDay(for: $0) })
                done()
            }
        case .tags:
            TodoTagsPicker(carried: store.tree.bud(bud.id)?.allTags ?? bud.allTags, counts: store.tree.tagCounts()) { store.toggleTag(bud.id, $0) }
        case .area:
            TodoAreaPicker(areas: SidebarItem.areas(in: store.tree), current: area) { chosen in
                // Already there: a to-do inside a project of that area stays where it is.
                if chosen != area { store.move(bud.id, under: chosen) }
                done()
            }
        case .link:
            TodoLinkPicker(link: TodoText.firstURL(in: bud.body)) { store.setLink(bud.id, $0); done() }
        case .repeats:
            TodoRepeatPicker(rule: store.repeatRule(of: bud.id), when: bud.when, now: store.now) { store.setRepeat(bud.id, $0); done() }
        }
    }
}

/// The frame every picker shares: its name on top, then its lines.
struct TodoPickerPanel<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .textRole(.label)
                .foregroundStyle(Theme.text3)
                .padding(.horizontal, 8)
                .padding(.bottom, 4)
            content
        }
        .padding(8)
        .frame(width: 260, alignment: .leading)
    }
}

/// One line of a picker: an icon, a name and, on the right, a value. A lit line is the one the
/// to-do has now.
struct TodoPickerLine: View {
    let icon: String?
    let title: String
    var trailing: String? = nil
    var lit = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let icon {
                    Image(systemName: icon).imageScale(.small).frame(width: 16)
                }
                Text(title).textRole(.body).lineLimit(1)
                Spacer(minLength: 8)
                if let trailing {
                    Text(trailing).textRole(.mono).foregroundStyle(lit ? Theme.onLeaf : Theme.text3)
                }
            }
            .foregroundStyle(lit ? Theme.onLeaf : Theme.text)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(lit ? Theme.leafFill : .clear, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// A month of days to pick one from, with the month before and after a click away. Today wears
/// a star; the picked day is filled.
struct TodoMonthGrid: View {
    let picked: Date?
    let now: Date
    var calendar: Calendar = .current
    let choose: (Date) -> Void
    @State private var month: CalendarMonth

    init(picked: Date?, now: Date, calendar: Calendar = .current, choose: @escaping (Date) -> Void) {
        self.picked = picked
        self.now = now
        self.calendar = calendar
        self.choose = choose
        _month = State(initialValue: CalendarMonth(containing: picked ?? now, now: now, calendar: calendar))
    }

    var body: some View {
        VStack(spacing: 2) {
            HStack {
                Text(month.title).textRole(.label).foregroundStyle(Theme.text2)
                Spacer()
                ForEach([-1, 1], id: \.self) { step in
                    Button { month = month.shifted(by: step, now: now) } label: {
                        Image(systemName: step < 0 ? "chevron.left" : "chevron.right")
                            .imageScale(.small)
                            .foregroundStyle(Theme.text3)
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(step < 0 ? "Month before" : "Month after")
                }
            }
            .padding(.horizontal, 8)
            HStack(spacing: 0) {
                ForEach(Array(month.weekdays.enumerated()), id: \.offset) { _, name in
                    Text(String(name.prefix(1)))
                        .textRole(.caption)
                        .foregroundStyle(Theme.text3)
                        .frame(maxWidth: .infinity)
                }
            }
            ForEach(Array(month.weeks.enumerated()), id: \.offset) { _, week in
                HStack(spacing: 0) {
                    ForEach(week, id: \.self) { day in cell(day) }
                }
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder private func cell(_ day: CalendarMonth.Day) -> some View {
        let isPicked = picked.map { calendar.isDate($0, inSameDayAs: day.date) } ?? false
        Group {
            if day.inMonth {
                Button { choose(day.date) } label: {
                    ZStack {
                        Circle().fill(isPicked ? Theme.leafFill : .clear)
                        if day.isToday && !isPicked {
                            Image(systemName: "star.fill").imageScale(.small).foregroundStyle(Theme.text)
                        } else {
                            Text("\(day.number)")
                                .textRole(.label)
                                .foregroundStyle(isPicked ? Theme.onLeaf : Theme.text)
                        }
                    }
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(day.isToday ? "Today" : "\(day.number)")
            } else {
                Color.clear.frame(width: 28, height: 28)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// Today, Tomorrow, a day, a time with a length, or no date.
struct TodoWhenPicker: View {
    let when: Date?
    let now: Date
    var calendar: Calendar = .current
    let choose: (TodoWhen) -> Void
    @State private var draft: TodoTimeDraft
    @State private var timing: Bool
    @State private var day: Date

    init(when: Date?, length: Int?, now: Date, calendar: Calendar = .current, timing: Bool = false, choose: @escaping (TodoWhen) -> Void) {
        self.when = when
        self.now = now
        self.calendar = calendar
        self.choose = choose
        _draft = State(initialValue: TodoTimeDraft(when: when, length: length, now: now, calendar: calendar))
        _timing = State(initialValue: timing)
        _day = State(initialValue: when ?? now)
    }

    private func isDay(_ offset: Int) -> Bool {
        guard let when, let date = calendar.date(byAdding: .day, value: offset, to: now) else { return false }
        return calendar.isDate(when, inSameDayAs: date)
    }

    var body: some View {
        TodoPickerPanel(title: "When") {
            TodoPickerLine(icon: "sun.max", title: "Today", lit: isDay(0)) { choose(.today) }
            TodoPickerLine(icon: "sunrise", title: "Tomorrow", lit: isDay(1)) { choose(.tomorrow) }
            TodoMonthGrid(picked: timing ? day : when, now: now, calendar: calendar) { date in
                day = date
                if !timing { choose(.day(date)) }
            }
            TodoPickerLine(icon: "timer", title: "At a time", trailing: draft.text) { timing.toggle() }
            if timing {
                VStack(spacing: 4) {
                    stepper("Starts", draft.text.prefix(5).description, labels: ("Earlier", "Later")) { draft.moveStart(by: $0) }
                    stepper("Takes", draft.length == 0 ? "no length" : TodoText.length(draft.length), labels: ("Shorter", "Longer")) {
                        draft.moveLength(by: $0)
                    }
                    Button { choose(draft.choice(on: day, calendar: calendar)) } label: {
                        Text("Set \(TodoText.day(day, now: now, calendar: calendar)), \(draft.text)")
                            .textRole(.label)
                            .foregroundStyle(Theme.onLeaf)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background(Theme.leafFill, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 4)
            }
            TodoPickerLine(icon: "xmark", title: "No date") { choose(.none) }
        }
    }

    private func stepper(_ name: String, _ value: String, labels: (String, String), step: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 8) {
            Text(name).textRole(.label).foregroundStyle(Theme.text3)
            Spacer()
            stepButton("minus", label: labels.0) { step(-1) }
            Text(value).textRole(.mono).foregroundStyle(Theme.text).frame(minWidth: 64)
            stepButton("plus", label: labels.1) { step(1) }
        }
    }

    private func stepButton(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .imageScale(.small)
                .foregroundStyle(Theme.text2)
                .frame(width: 24, height: 22)
                .overlay(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// A day for the deadline, or none.
struct TodoDeadlinePicker: View {
    let due: Date?
    let now: Date
    var calendar: Calendar = .current
    let choose: (Date?) -> Void

    var body: some View {
        TodoPickerPanel(title: "Deadline") {
            TodoMonthGrid(picked: due, now: now, calendar: calendar) { choose($0) }
            TodoPickerLine(icon: "xmark", title: "No deadline") { choose(nil) }
        }
    }
}

/// The tags in use with their counts, the to-do's own ticked first, filtered as you type, and
/// creating what is typed. A pick ticks or unticks the tag and keeps the picker open.
struct TodoTagsPicker: View {
    static let shown = 8

    let carried: [String]
    let counts: [TagCount]
    let toggle: (String) -> Void
    @State private var query: String
    @FocusState private var focused: Bool

    init(carried: [String], counts: [TagCount], query: String = "", toggle: @escaping (String) -> Void) {
        self.carried = carried
        self.counts = counts
        self.toggle = toggle
        _query = State(initialValue: query)
    }

    var body: some View {
        let lines = TodoTagLine.lines(for: query, in: counts, carried: carried)
        let tags = lines.filter { if case .tag = $0 { return true } else { return false } }
        let create = lines.filter { if case .create = $0 { return true } else { return false } }
        TodoPickerPanel(title: "Tags") {
            TextField("Find or create a tag", text: $query)
                .textFieldStyle(.plain)
                .textRole(.body)
                .focused($focused)
                .onSubmit {
                    guard let tag = TodoTagLine.submitted(query, in: counts) else { return }
                    toggle(tag)
                    query = ""
                }
                #if os(iOS)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                #endif
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .overlay(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous).strokeBorder(Theme.leafLine, lineWidth: 1.5))
                .padding(.bottom, 4)
            ForEach(Array((tags.prefix(Self.shown) + create).enumerated()), id: \.offset) { _, line in
                Button { take(line) } label: { row(line) }.buttonStyle(.plain)
            }
        }
        .onAppear { focused = true }
    }

    private func take(_ line: TodoTagLine) {
        switch line {
        case .tag(let count, _): toggle(count.tag)
        case .create(let tag): toggle(tag); query = ""
        }
    }

    private func row(_ line: TodoTagLine) -> some View {
        HStack(spacing: 8) {
            switch line {
            case .tag(let count, let carried):
                Image(systemName: "checkmark")
                    .imageScale(.small)
                    .foregroundStyle(Theme.leaf)
                    .opacity(carried ? 1 : 0)
                    .frame(width: 16)
                Text(count.tag).foregroundStyle(Theme.text)
                Spacer(minLength: 8)
                Text("\(count.buds)").textRole(.mono).foregroundStyle(Theme.text3)
            case .create(let tag):
                Image(systemName: "plus").imageScale(.small).foregroundStyle(Theme.text2).frame(width: 16)
                Text("New tag \u{201C}\(tag)\u{201D}").foregroundStyle(Theme.text)
                Spacer(minLength: 0)
            }
        }
        .textRole(.body)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// The areas, each with its emoji; picking one moves the to-do there.
struct TodoAreaPicker: View {
    let areas: [AreaRow]
    let current: UUID?
    let choose: (UUID) -> Void

    var body: some View {
        TodoPickerPanel(title: "Area") {
            ForEach(areas, id: \.id) { area in
                Button { choose(area.id) } label: {
                    HStack(spacing: 8) {
                        Text(area.emoji ?? "").frame(width: 18)
                        Text(area.name).textRole(.body).foregroundStyle(Theme.text).lineLimit(1)
                        Spacer(minLength: 8)
                        if area.id == current {
                            Image(systemName: "checkmark").imageScale(.small).foregroundStyle(Theme.leaf)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// A web address for the to-do; empty or Remove takes the link out.
struct TodoLinkPicker: View {
    let link: URL?
    let save: (URL?) -> Void
    @State private var typed: String
    @FocusState private var focused: Bool

    init(link: URL?, save: @escaping (URL?) -> Void) {
        self.link = link
        self.save = save
        _typed = State(initialValue: link?.absoluteString ?? "")
    }

    private var blank: Bool { typed.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        let url = TodoLink.url(from: typed)
        TodoPickerPanel(title: "Link") {
            TextField("Web address", text: $typed)
                .textFieldStyle(.plain)
                .textRole(.body)
                .focused($focused)
                .onSubmit { if blank { save(nil) } else if let url { save(url) } }
                #if os(iOS)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                #endif
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .overlay(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous).strokeBorder(Theme.leafLine, lineWidth: 1.5))
            if !blank, url == nil {
                Text("Not a web address.").textRole(.caption).foregroundStyle(Theme.text3).padding(.horizontal, 8)
            }
            HStack(spacing: 6) {
                if link != nil {
                    TodoPickerLine(icon: "xmark", title: "Remove") { save(nil) }
                }
                Spacer(minLength: 0)
                Button { save(url) } label: {
                    Text("Save")
                        .textRole(.label)
                        .foregroundStyle(Theme.onLeaf)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(Theme.leafFill, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(url == nil)
                .opacity(url == nil ? 0.5 : 1)
            }
            .padding(.top, 6)
        }
        .onAppear { focused = true }
    }
}

/// Every day, every week on a weekday or every month on a day, at a time, or no repeat. The
/// choice waits for the button, so a weekday and a time are set together.
struct TodoRepeatPicker: View {
    let rule: Trigger.Rule?
    let choose: (Trigger.Rule?) -> Void
    @State private var draft: Trigger.Rule

    init(rule: Trigger.Rule?, when: Date?, now: Date, calendar: Calendar = .current, choose: @escaping (Trigger.Rule?) -> Void) {
        self.rule = rule
        self.choose = choose
        _draft = State(initialValue: rule ?? TodoRepeat.draft(when: when, now: now, calendar: calendar))
    }

    private static let names: [Trigger.Rule.Every: String] = [.day: "Every day", .week: "Every week", .month: "Every month"]

    var body: some View {
        let text = TodoRepeat.text(draft)
        TodoPickerPanel(title: "Repeat") {
            ForEach(Trigger.Rule.Every.allCases, id: \.self) { every in
                TodoPickerLine(icon: nil, title: Self.names[every] ?? "", lit: draft.every == every) { draft.every = every }
            }
            switch draft.every {
            case .day: EmptyView()
            case .week:
                HStack(spacing: 0) {
                    ForEach(1...7, id: \.self) { day in
                        cell(String(TodoRepeat.weekday(day).prefix(1)), picked: draft.weekday == day, label: TodoRepeat.weekday(day)) {
                            draft.weekday = day
                        }
                    }
                }
                .padding(.vertical, 4)
            case .month:
                VStack(spacing: 2) {
                    ForEach(0..<4, id: \.self) { week in
                        HStack(spacing: 0) {
                            ForEach(1...7, id: \.self) { column in
                                let day = week * 7 + column
                                cell("\(day)", picked: draft.day == day, label: "\(day)") { draft.day = day }
                            }
                        }
                    }
                }
                .padding(.vertical, 4)
            }
            HStack(spacing: 8) {
                Text("At").textRole(.label).foregroundStyle(Theme.text3)
                Spacer()
                stepButton("minus", label: "Earlier") { draft = TodoRepeat.moved(draft, by: -1) }
                Text(TodoRepeat.time(draft)).textRole(.mono).foregroundStyle(Theme.text).frame(minWidth: 64)
                stepButton("plus", label: "Later") { draft = TodoRepeat.moved(draft, by: 1) }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            Button { choose(draft) } label: {
                Text("Repeat \(text.prefix(1).lowercased() + text.dropFirst()), \(TodoRepeat.time(draft))")
                    .textRole(.label)
                    .foregroundStyle(Theme.onLeaf)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(Theme.leafFill, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 8)
            .padding(.bottom, 4)
            TodoPickerLine(icon: "xmark", title: "Doesn\u{2019}t repeat", lit: rule == nil) { choose(nil) }
        }
    }

    private func cell(_ title: String, picked: Bool, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ZStack {
                Circle().fill(picked ? Theme.leafFill : .clear)
                Text(title).textRole(.label).foregroundStyle(picked ? Theme.onLeaf : Theme.text)
            }
            .frame(width: 28, height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .accessibilityLabel(label)
    }

    private func stepButton(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .imageScale(.small)
                .foregroundStyle(Theme.text2)
                .frame(width: 24, height: 22)
                .overlay(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}
#endif
