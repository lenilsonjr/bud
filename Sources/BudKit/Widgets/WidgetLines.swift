import Foundation

/// The size a widget is drawn at, as WidgetKit's families name them, kept apart from WidgetKit
/// so the Mac's catalog draws the same faces.
public enum WidgetSize: Sendable, CaseIterable {
    case small, medium, large
    /// The Lock Screen's three.
    case circular, rectangular, inline

    /// The most lines of a list the size holds, the "and 3 more" line among them.
    var lines: Int {
        switch self {
        case .small, .rectangular: return 2
        case .medium: return 4
        case .large: return 10
        case .circular, .inline: return 0
        }
    }
}

/// The list a widget shows.
public enum WidgetList: Sendable {
    case today, inbox

    var title: String {
        switch self {
        case .today: return "Today"
        case .inbox: return "Inbox"
        }
    }

    /// The sidebar's glyph for the list.
    var glyph: String {
        switch self {
        case .today: return "sun.max"
        case .inbox: return "tray"
        }
    }

    /// Where a tap anywhere but a row opens the app.
    public var link: DeepLink {
        switch self {
        case .today: return .today
        case .inbox: return .inbox
        }
    }
}

/// What a list widget draws at a size: its number, the rows that fit and how many did not.
struct WidgetLines: Equatable {
    let count: Int
    let rows: [WidgetSnapshot.Row]
    /// The rows past the last one drawn, said on the last line.
    let more: Int

    init(_ list: WidgetList, _ snapshot: WidgetSnapshot, at date: Date, size: WidgetSize, calendar: Calendar = .current) {
        let all: [WidgetSnapshot.Row]
        let total: Int
        switch list {
        case .today:
            let page = snapshot.page(at: date, calendar: calendar)
            (all, total, count) = (page.rows, page.rows.count, page.count)
        case .inbox:
            (all, total, count) = (snapshot.inbox, max(snapshot.inboxCount, snapshot.inbox.count), snapshot.inboxOpen)
        }
        let room = size.lines
        if total <= room {
            rows = Array(all.prefix(room))
            more = 0
        } else {
            // The last line says how many more there are; the small faces have no room for it.
            let shown = size == .small || size == .rectangular ? room : room - 1
            rows = Array(all.prefix(shown))
            more = total - rows.count
        }
    }

    /// "3 for today", the Lock Screen's line.
    var inline: String { "\(count) for today" }

    /// "and 3 more".
    var moreLine: String? { more > 0 ? "and \(more) more" : nil }
}
