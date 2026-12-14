#if canImport(SwiftUI)
import SwiftUI
#if canImport(AppIntents) && canImport(WidgetKit) && os(iOS)
import AppIntents
import WidgetKit
#endif

/// The face of the Today or the Inbox widget at a Home Screen size. A row opens its bud and its
/// box checks it; a note has no box, as on the Inbox page. Empty, only the title line.
public struct ListWidgetFace: View {
    let list: WidgetList
    let snapshot: WidgetSnapshot
    let size: WidgetSize
    let date: Date
    let calendar: Calendar

    public init(_ list: WidgetList, snapshot: WidgetSnapshot, size: WidgetSize, date: Date, calendar: Calendar = .current) {
        self.list = list
        self.snapshot = snapshot
        self.size = size
        self.date = date
        self.calendar = calendar
    }

    private var lines: WidgetLines { WidgetLines(list, snapshot, at: date, size: size, calendar: calendar) }

    public var body: some View {
        let lines = lines
        Group {
            if size == .small { small(lines) } else { listed(lines) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// The number on its own line under the mark, and the first two titles.
    private func small(_ lines: WidgetLines) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: list == .today ? "leaf.fill" : list.glyph)
                    .foregroundStyle(Theme.leaf)
                Text(list.title)
                    .foregroundStyle(Theme.text2)
            }
            .textRole(.label)
            if !lines.rows.isEmpty || lines.count > 0 {
                Text("\(lines.count)")
                    .textRole(.display)
                    .foregroundStyle(Theme.text)
                    .padding(.top, 4)
                Spacer(minLength: 4)
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(lines.rows) { row in
                        Text(row.title)
                            .textRole(.label)
                            .foregroundStyle(row.done ? Theme.text3 : Theme.text)
                            .lineLimit(1)
                    }
                }
            }
        }
    }

    /// The title line with the number, then a row per line and "and 3 more" when they do not all fit.
    private func listed(_ lines: WidgetLines) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: list.glyph)
                    .foregroundStyle(Theme.leaf)
                Text(list.title)
                    .foregroundStyle(Theme.text)
                Spacer(minLength: 8)
                if lines.count > 0 {
                    Text("\(lines.count)")
                        .foregroundStyle(Theme.text3)
                }
            }
            .textRole(.heading)
            .padding(.bottom, 6)
            ForEach(lines.rows) { row in
                WidgetRow(row: row)
            }
            if let more = lines.moreLine {
                Text(more)
                    .textRole(.caption)
                    .foregroundStyle(Theme.text3)
                    .padding(.leading, WidgetRow.boxRoom)
                    .padding(.top, 4)
            }
        }
    }
}

/// One row: the box, the title and "2 of 5" after it when the to-do has to-dos inside.
struct WidgetRow: View {
    let row: WidgetSnapshot.Row

    /// The box and the gap after it, which a note keeps empty and the last line lines up with.
    static let boxRoom: CGFloat = 18 + 10

    var body: some View {
        HStack(spacing: 10) {
            box
            opens {
                HStack(spacing: 6) {
                    Text(row.title)
                        .textRole(.body)
                        .foregroundStyle(row.done ? Theme.text3 : Theme.text)
                        .lineLimit(1)
                    if let progress = row.progress {
                        Text(progress)
                            .textRole(.mono)
                            .foregroundStyle(Theme.text3)
                            .fixedSize()
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.vertical, 3)
    }

    @ViewBuilder private var box: some View {
        if row.note {
            Color.clear.frame(width: 18, height: 18)
        } else {
            #if canImport(AppIntents) && canImport(WidgetKit) && os(iOS)
            if row.done {
                WidgetBox(done: true)
            } else {
                Button(intent: CheckTodo(id: row.id)) { WidgetBox(done: false) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Check \(row.title)")
            }
            #else
            WidgetBox(done: row.done)
            #endif
        }
    }

    /// The title, which opens the bud in the app where a widget can follow a link.
    @ViewBuilder private func opens<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        #if os(iOS)
        Link(destination: DeepLink.bud(row.id).url) { content() }
        #else
        content()
        #endif
    }
}

/// The round-cornered box of a to-do as the list draws it, filled when done.
struct WidgetBox: View {
    let done: Bool

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(Theme.leafFill.opacity(done ? 1 : 0))
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(done ? Theme.leafFill : Theme.lineStrong, lineWidth: 1.5)
            if done {
                Image(systemName: "checkmark")
                    .font(Theme.font(TextStyle(typeface: .text, size: 10, weight: 700)))
                    .foregroundStyle(Theme.onLeaf)
            }
        }
        .frame(width: 18, height: 18)
        .contentShape(Rectangle())
        .accessibilityLabel(done ? "Done" : "Open")
    }
}

/// The Capture widget: one button that opens the Inbox's add line, or on the Lock Screen the
/// plus alone.
public struct CaptureWidgetFace: View {
    let size: WidgetSize

    public init(size: WidgetSize) {
        self.size = size
    }

    public var body: some View {
        if size == .small {
            VStack(alignment: .leading, spacing: 0) {
                Image(systemName: "plus")
                    .textRole(.title)
                Spacer(minLength: 8)
                Text("Capture")
                    .textRole(.heading)
            }
            .foregroundStyle(Theme.onLeaf)
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Theme.leafFill, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
            .accessibilityElement(children: .combine)
        } else {
            Image(systemName: "plus")
                .textRole(.title)
                .foregroundStyle(Theme.text)
                .accessibilityLabel("Capture")
        }
    }
}

/// Today on the Lock Screen: the number in a ring, the title and the first two titles, or one
/// line of text.
public struct LockTodayFace: View {
    let snapshot: WidgetSnapshot
    let size: WidgetSize
    let date: Date
    let calendar: Calendar

    public init(snapshot: WidgetSnapshot, size: WidgetSize, date: Date, calendar: Calendar = .current) {
        self.snapshot = snapshot
        self.size = size
        self.date = date
        self.calendar = calendar
    }

    private var lines: WidgetLines { WidgetLines(.today, snapshot, at: date, size: size, calendar: calendar) }

    public var body: some View {
        let lines = lines
        switch size {
        case .circular:
            ZStack {
                Circle().strokeBorder(Theme.text3, lineWidth: 2)
                Text("\(lines.count)")
                    .textRole(.title)
                    .foregroundStyle(Theme.text)
                    .minimumScaleFactor(0.5)
            }
            .accessibilityLabel(lines.inline)
        case .inline:
            Text(lines.inline)
        default:
            VStack(alignment: .leading, spacing: 1) {
                Text(WidgetList.today.title)
                    .textRole(.heading)
                ForEach(lines.rows) { row in
                    Text(row.title)
                        .textRole(.label)
                        .lineLimit(1)
                        .foregroundStyle(row.done ? Theme.text3 : Theme.text)
                }
            }
            .foregroundStyle(Theme.text)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

}

/// What the widgets' extension needs of the package beyond the faces.
public enum WidgetFaces {
    /// Registers the package's typefaces in this process, once, as the app does at launch.
    public static func registerFonts() {
        _ = FontLoader.registered
    }
}

#if canImport(WidgetKit) && os(iOS)
extension View {
    /// The widget's ground: the window's colour, as the app's pages sit on.
    public func budWidgetBackground() -> some View {
        containerBackground(Theme.window, for: .widget)
    }
}
#endif
#endif
