#if canImport(SwiftUI)
import SwiftUI
#if canImport(AppIntents) && canImport(WidgetKit) && os(iOS)
import AppIntents
import WidgetKit
#endif

/// The face of the Today or the Inbox widget at a Home Screen size: the mark and the title, the
/// number, the rows that fit and "and 3 more" under them. A row opens its bud and its box checks
/// it; a note has no box, as on the Inbox page. Empty, only the title line. Today counts and
/// lists the day's own lines, never Left from.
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

    private var empty: Bool { lines.rows.isEmpty && lines.count == 0 }

    public var body: some View {
        let lines = lines
        Group {
            if size == .small { small(lines) } else { listed(lines) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// The mark and the title in the display face.
    private var titleLine: some View {
        HStack(spacing: 8) {
            Image(systemName: list.glyph)
                .textRole(.heading)
                .foregroundStyle(Theme.leaf)
            Text(list.title)
                .textRole(.title)
                .foregroundStyle(Theme.text)
                .lineLimit(1)
        }
        .widgetAccent()
    }

    /// The title line, the number large under it, two titles and "and 11 more".
    private func small(_ lines: WidgetLines) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            titleLine
            if !empty {
                Text("\(lines.count)")
                    .textRole(.display)
                    .foregroundStyle(Theme.leaf)
                    .widgetAccent()
                ForEach(lines.rows) { row in
                    Text(row.title)
                        .textRole(.body)
                        .foregroundStyle(row.done ? Theme.text3 : Theme.text)
                        .lineLimit(1)
                }
                if let more = lines.moreLine {
                    Text(more)
                        .textRole(.label)
                        .foregroundStyle(Theme.text3)
                        .padding(.top, 3)
                }
            }
        }
    }

    /// The title line with the number at its right, a row per line, hairlines between them on
    /// the large size, and "and 3 more" under them.
    private func listed(_ lines: WidgetLines) -> some View {
        let hairlines = size == .large
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                titleLine
                Spacer(minLength: 8)
                if !empty {
                    Text("\(lines.count)")
                        .textRole(.title)
                        .foregroundStyle(Theme.leaf)
                        .widgetAccent()
                }
            }
            .padding(.bottom, hairlines ? 8 : 2)
            ForEach(Array(lines.rows.enumerated()), id: \.element.id) { index, row in
                WidgetRow(row: row, room: hairlines ? 4 : 1)
                if hairlines, index < lines.rows.count - 1 {
                    Theme.line.frame(height: 1).padding(.leading, WidgetRow.boxRoom)
                }
            }
            if let more = lines.moreLine {
                Text(more)
                    .textRole(.label)
                    .foregroundStyle(Theme.text3)
                    .padding(.leading, WidgetRow.boxRoom)
                    .padding(.top, hairlines ? 8 : 3)
            }
        }
    }
}

/// One row: the box, the title and "2 of 5" after it when the to-do has to-dos inside. Checked,
/// the box fills and the title goes quiet.
struct WidgetRow: View {
    let row: WidgetSnapshot.Row
    /// The room above and below the row.
    var room: CGFloat = 2

    /// The box and the gap after it, which a note keeps empty and the "more" line lines up with.
    static let boxRoom: CGFloat = 18 + 10

    var body: some View {
        HStack(spacing: 10) {
            box
            opens {
                HStack(spacing: 10) {
                    Text(row.title)
                        .textRole(.body)
                        .foregroundStyle(row.done ? Theme.text3 : Theme.text)
                        .lineLimit(1)
                    if let progress = row.progress {
                        Text(progress)
                            .textRole(.label)
                            .foregroundStyle(Theme.text3)
                            .fixedSize()
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.vertical, room)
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

/// The round-cornered box of a to-do as the list draws it, filled with the check when done.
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

/// The Capture widget: a leaf-green card with the plus in its middle and the word under it, or
/// on the Lock Screen the plus alone. It opens the Inbox with the add line taking the keyboard.
public struct CaptureWidgetFace: View {
    let size: WidgetSize

    public init(size: WidgetSize) {
        self.size = size
    }

    public var body: some View {
        if size == .small {
            VStack(spacing: 8) {
                Image(systemName: "plus")
                    .textRole(.display)
                Text("Capture")
                    .textRole(.heading)
            }
            .foregroundStyle(Theme.onLeaf)
            .widgetAccent()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.leafFill)
            .accessibilityElement(children: .combine)
        } else {
            Image(systemName: "plus")
                .textRole(.title)
                .foregroundStyle(Theme.text)
                .accessibilityLabel("Capture")
        }
    }
}

/// Today on the Lock Screen: the number in a ring, the leaf and "Today" with the first two
/// titles, or the leaf and "3 for today" on one line.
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
                Circle().strokeBorder(Theme.text, lineWidth: 2)
                Text("\(lines.count)")
                    .textRole(.title)
                    .foregroundStyle(Theme.text)
                    .minimumScaleFactor(0.5)
            }
            .accessibilityLabel(lines.inline)
        case .inline:
            Label {
                Text(lines.inline)
            } icon: {
                Image(systemName: WidgetList.today.glyph)
            }
        default:
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Image(systemName: WidgetList.today.glyph)
                    Text(WidgetList.today.title)
                }
                .textRole(.heading)
                ForEach(lines.rows) { row in
                    Text(row.title)
                        .textRole(.body)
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

extension View {
    /// Marks a part the system tints when the Home Screen draws widgets tinted: the mark, the
    /// title and the number. Elsewhere it changes nothing.
    @ViewBuilder func widgetAccent() -> some View {
        #if canImport(WidgetKit) && os(iOS)
        widgetAccentable()
        #else
        self
        #endif
    }
}

#if canImport(WidgetKit) && os(iOS)
extension View {
    /// A list widget's ground: white cards in light, the Theme's surface in dark. The system
    /// takes it away when it tints the Home Screen.
    public func budWidgetBackground() -> some View {
        containerBackground(Theme.surface, for: .widget)
    }

    /// The Capture widget's ground: the leaf green it is drawn on.
    public func budCaptureBackground() -> some View {
        containerBackground(Theme.leafFill, for: .widget)
    }
}
#endif
#endif
