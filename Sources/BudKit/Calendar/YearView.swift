#if canImport(SwiftUI) && !os(tvOS)
import SwiftUI

/// The year, or a custom range: small months in rows of four, one or two on a phone, each its
/// name, the weekday letters and six rows of days. A day crossed by a long bud is shaded in the
/// thread's soft tone, a day with a bud on it carries a dot, and today sits in the leaf. Three
/// rows fit the frame; a longer custom range, and the year on a phone, scroll.
struct YearView: View {
    let grid: YearGrid
    @Environment(\.compact) private var compact

    var body: some View {
        Group {
            if compact {
                // On a phone the months run one or two across and scroll down.
                GeometryReader { geo in
                    months(columns: CalendarPhone.yearColumns(fitting: geo.size.width), margin: CalendarPhone.yearMargin, gap: CalendarPhone.yearGap)
                }
            } else {
                months(columns: YearGrid.columns, margin: 24, gap: 24)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.surface)
        .accessibilityIdentifier("calendar-year")
    }

    private func months(columns: Int, margin: CGFloat, gap: CGFloat) -> some View {
        MaybeScroll {
            VStack(alignment: .leading, spacing: 18) {
                ForEach(Array(grid.rows(columns: columns).enumerated()), id: \.offset) { _, row in
                    HStack(alignment: .top, spacing: gap) {
                        ForEach(row, id: \.month) { month in
                            SmallMonthView(month: month, weekdays: grid.weekdays)
                        }
                        // A short last row keeps its months the width of a full one.
                        ForEach(row.count..<columns, id: \.self) { _ in
                            Color.clear.frame(maxWidth: .infinity).frame(height: 1)
                        }
                    }
                }
            }
            .padding(.horizontal, margin)
            .padding(.vertical, 20)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// One small month: the name in the leaf for this month, dim for one gone by; the letters; the
/// days, each a number over a dot, with the cell shaded where a long bud crosses it.
struct SmallMonthView: View {
    let month: SmallMonth
    let weekdays: [String]
    /// The days a drag across the month spans while it moves, lit as a landing is.
    @GestureState private var drawing: ClosedRange<Date>? = nil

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
            GeometryReader { geo in
                VStack(alignment: .leading, spacing: Self.rowGap) {
                    ForEach(Array(month.weeks.enumerated()), id: \.offset) { _, week in
                        HStack(spacing: 0) {
                            ForEach(Array(week.enumerated()), id: \.offset) { _, day in
                                if let day {
                                    cell(day, size: geo.size)
                                } else {
                                    Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
                                }
                            }
                        }
                        .frame(height: Self.rowHeight)
                    }
                }
                .frame(width: geo.size.width, alignment: .topLeading)
                .coordinateSpace(name: Self.space)
            }
            .frame(height: Self.rowsHeight(month.weeks.count))
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(month.title)
    }

    /// How tall `rows` rows of days stand with the room between them.
    static func rowsHeight(_ rows: Int) -> CGFloat {
        CGFloat(rows) * rowHeight + CGFloat(max(0, rows - 1)) * rowGap
    }

    /// A day: its number over its dot, shaded where a long bud crosses it, lit while a drag
    /// spans it. `size` is the rows of days a drag from it reads.
    private func cell(_ day: SmallMonth.Day, size: CGSize) -> some View {
        let lit = drawing?.contains(day.date) == true
        return VStack(spacing: 1) {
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
        .background(lit ? Theme.leafFill : day.shade.map { Color($0.soft) } ?? .clear)
        .overlay { if lit { Rectangle().strokeBorder(Theme.leafLine, lineWidth: 1) } }
        .newTodoSpot(NewTodoHere(day: day.date), days: DaySpanDrag(
            space: Self.space, day: { [month = month] in month.day(under: $0, in: size, gap: Self.rowGap, clamped: true) }, drawing: $drawing
        ))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label(day))
    }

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
