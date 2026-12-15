import Foundation

/// The size a widget is drawn at, as WidgetKit's families name them, kept apart from WidgetKit
/// so the Mac's catalog draws the same faces.
public enum WidgetSize: Sendable, CaseIterable {
    case small, medium, large
    /// The Lock Screen's three.
    case circular, rectangular, inline

    /// The most rows of a list the size holds; "and 3 more" goes under them.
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

    /// The list's mark: the leaf for Today, the sidebar's tray for the Inbox.
    var glyph: String {
        switch self {
        case .today: return "leaf"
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
    /// The rows past the last one drawn, said on the line under them.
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
        rows = Array(all.prefix(size.lines))
        more = total - rows.count
    }

    /// Nothing to list and nothing to count: the face shows its title line alone.
    var isEmpty: Bool { rows.isEmpty && count == 0 }

    /// "3 for today", the Lock Screen's line.
    var inline: String { "\(count) for today" }

    /// "and 3 more".
    var moreLine: String? { more > 0 ? "and \(more) more" : nil }
}
