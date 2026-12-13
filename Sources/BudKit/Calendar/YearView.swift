#if canImport(SwiftUI) && !os(tvOS)
import SwiftUI

/// The year, or a custom range: small months in rows of four, each its name, the weekday
/// letters and six rows of days. A day crossed by a long bud is shaded in the thread's soft
/// tone, a day with a bud on it carries a dot, and today sits in the leaf. Three rows fit the
/// frame; a longer custom range scrolls.
struct YearView: View {
    let grid: YearGrid

    var body: some View {
        MaybeScroll {
            VStack(alignment: .leading, spacing: 18) {
                ForEach(Array(grid.rows.enumerated()), id: \.offset) { _, row in
                    HStack(alignment: .top, spacing: 24) {
                        ForEach(row, id: \.month) { month in
                            SmallMonthView(month: month, weekdays: grid.weekdays)
                        }
                        // A short last row keeps its months the width of a full one.
                        ForEach(row.count..<YearGrid.columns, id: \.self) { _ in
                            Color.clear.frame(maxWidth: .infinity).frame(height: 1)
                        }
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.surface)
        .accessibilityIdentifier("calendar-year")
    }
}

/// One small month: the name in the leaf for this month, dim for one gone by; the letters; the
/// days, each a number over a dot, with the cell shaded where a long bud crosses it.
struct SmallMonthView: View {
    let month: SmallMonth
    let weekdays: [String]
    @Environment(\.newTodoOpener) private var opener
    @Environment(\.newEventOffered) private var events
    /// The days a drag across the month spans while it moves, lit as a landing is.
    @State private var drawing: ClosedRange<Date>? = nil
    /// How wide the rows of days are, for a drag to read the day under it.
    @State private var rowsWidth: CGFloat = 0

    /// The board's measures: the row, the number's pill and the dot under it.
    static let rowHeight: CGFloat = 24
    static let numberSize = CGSize(width: 18, height: 16)
    static let dotSize: CGFloat = 4
    /// The room between two rows of days.
    static let rowGap: CGFloat = 6
    /// The space the rows of days are measured in: the pointer and the cells agree on it.
    static let space = "calendar-small-month-rows"

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(month.title)
                .textStyle(TextStyle(typeface: .text, size: 17, weight: 500))
                .foregroundStyle(month.isCurrent ? Theme.leaf : month.isPast ? Theme.text2 : Theme.text)
                .lineLimit(1)
            HStack(spacing: 0) {
                ForEach(Array(weekdays.enumerated()), id: \.offset) { _, letter in
                    Text(letter)
                        .textStyle(TextStyle(typeface: .text, size: 9, weight: 700))
                        .foregroundStyle(Theme.text3)
                        .frame(maxWidth: .infinity)
                }
            }
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Self.rowGap) {
                ForEach(Array(month.weeks.enumerated()), id: \.offset) { _, week in
                    HStack(spacing: 0) {
                        ForEach(Array(week.enumerated()), id: \.offset) { _, day in
                            if let day {
                                cell(day)
                            } else {
                                Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
                            }
                        }
                    }
                    .frame(height: Self.rowHeight)
                }
            }
            #if os(macOS)
            .background {
                GeometryReader { geo in
                    Color.clear
                        .onAppear { rowsWidth = geo.size.width }
                        .onChange(of: geo.size.width) { _, width in rowsWidth = width }
                }
            }
            .coordinateSpace(name: Self.space)
            #endif
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(month.title)
    }

    private func cell(_ day: SmallMonth.Day) -> some View {
        VStack(spacing: 1) {
            Text("\(day.number)")
                .textStyle(TextStyle(typeface: .text, size: 10, weight: day.isToday ? 700 : 500))
                .foregroundStyle(day.isToday ? Theme.onLeaf : day.isPast ? Theme.text3 : Theme.text)
                .frame(width: Self.numberSize.width, height: Self.numberSize.height)
                .background(day.isToday ? Theme.leaf : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            Circle()
                .fill(day.dot.map { Color($0.tone) } ?? .clear)
                .frame(width: Self.dotSize, height: Self.dotSize)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(lit(day) ? Theme.leafFill : day.shade.map { Color($0.soft) } ?? .clear)
        .overlay { if lit(day) { Rectangle().strokeBorder(Theme.leafLine, lineWidth: 1) } }
        .newTodoSpot(NewTodoHere(day: day.date))
        #if os(macOS)
        .gesture(drawSpan)
        #endif
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label(day))
    }

    /// Whether the day is inside the span a drag is drawing.
    private func lit(_ day: SmallMonth.Day) -> Bool {
        drawing?.contains(day.date) == true
    }

    #if os(macOS)
    /// The press and drag across the month's days: the days it spans light while it moves;
    /// letting go over another day opens the event sheet all day across them, or the to-do
    /// sheet on the first with no calendar account. It stays inside the month it began in; a
    /// drag that stays on its day opens nothing.
    private var drawSpan: some Gesture {
        let (weeks, width, calendar) = (month.weeks, rowsWidth, opener?.calendar ?? .current)
        func day(at point: CGPoint) -> Date? {
            guard let cell = DragCreate.cell(
                at: point, width: width, columns: weeks.first?.count ?? 7, pitch: Self.rowHeight + Self.rowGap, rows: weeks.count
            ), weeks[cell.row].indices.contains(cell.column) else { return nil }
            return weeks[cell.row][cell.column]?.date
        }
        func span(_ value: DragGesture.Value) -> ClosedRange<Date>? {
            guard let press = day(at: value.startLocation), let now = day(at: value.location) else { return drawing }
            return DragCreate.days(from: press, to: now, calendar: calendar)
        }
        return DragGesture(minimumDistance: DragCreate.threshold, coordinateSpace: .named(Self.space))
            .onChanged { value in
                guard opener != nil else { return }
                let days = span(value)
                if drawing != days { drawing = days }
            }
            .onEnded { value in
                let days = span(value)
                drawing = nil
                guard let opener, let days else { return }
                opener.open(DragCreate.here(days), as: events ? .event : .todo)
            }
    }
    #endif

    /// "3, today, a bud", as a reader hears a day.
    private func label(_ day: SmallMonth.Day) -> String {
        var parts = ["\(day.number)"]
        if day.isToday { parts.append("today") }
        if day.dot != nil { parts.append("a bud") }
        if day.shade != nil { parts.append("in a long bud") }
        return parts.joined(separator: ", ")
    }
}
#endif
