import Foundation

/// The head every place page shares: a small eyebrow, the place's name and, while it holds
/// anything, how much.
public struct PlaceHeadText: Equatable, Sendable {
    public let eyebrow: String
    public let title: String
    public let line: String?

    public init(title: String, line: String?) {
        eyebrow = "PLACE"
        self.title = title
        self.line = line
    }
}

/// The words of the place pages (the Inbox, the Trash and the Archive), told from the tree
/// alone so they test on any platform.
public enum PlaceText {
    // MARK: heads

    public static func inbox(count: Int) -> PlaceHeadText {
        PlaceHeadText(title: "Inbox", line: count == 0 ? nil : (count == 1 ? "1 capture" : "\(count) captures"))
    }

    public static func trash(count: Int) -> PlaceHeadText {
        PlaceHeadText(title: "Trash", line: count == 0 ? nil : (count == 1 ? "1 bud" : "\(count) buds"))
    }

    /// The finished chapters and the archived areas, each counted while there is one.
    public static func archive(chapters: Int, areas: Int = 0) -> PlaceHeadText {
        var parts: [String] = []
        if chapters > 0 { parts.append(chapters == 1 ? "1 finished chapter" : "\(chapters) finished chapters") }
        if areas > 0 { parts.append(areas == 1 ? "1 area" : "\(areas) areas") }
        return PlaceHeadText(title: "Archive", line: parts.isEmpty ? nil : parts.joined(separator: " · "))
    }

    // MARK: empty states

    public static let inboxEmpty = "Nothing in the Inbox."
    public static let trashEmpty = "The Trash is empty."
    public static let archiveEmpty = "No finished chapters yet."

    /// The label over the archived areas, under the finished chapters.
    public static let archivedAreas = "Areas"

    // MARK: the Inbox

    /// "from iPhone · 09:14"; a capture with no source shows the time alone.
    public static func captureCaption(source: String?, time: String) -> String {
        guard let source, !source.isEmpty else { return time }
        return "from \(CaptureSource.deviceName(source)) · \(time)"
    }

    /// What marks a capture's row: the box of a to-do, a link, a mail, or the dot of a note.
    public enum CaptureMark: Equatable, Sendable {
        case todo, link, mail, note
    }

    public static func mark(of bud: Bud) -> CaptureMark {
        if bud.isTodo { return .todo }
        if let from = bud.from, from.lowercased().hasPrefix("mail:") { return .mail }
        let text = bud.text.lowercased()
        if text.hasPrefix("http://") || text.hasPrefix("https://") { return .link }
        return .note
    }

    // MARK: the Trash

    /// Where a trashed branch hung, as "Area › Folder"; nil when it hung from Everything or its
    /// place is gone too.
    public static func trashCrumb(_ branch: TrashedBranch, in tree: Tree) -> String? {
        let parent = branch.head.parent
        guard parent != rootID else { return nil }
        guard parent == inboxID || parent == warehouseID || parent == archiveID || tree.bud(parent) != nil else { return nil }
        return (tree.breadcrumb(of: parent) + [tree.title(of: parent)]).joined(separator: " › ")
    }

    // MARK: the Archive

    /// The line under a finished chapter: its area and when it closed, and on the iPhone, where
    /// no badge shows, how much is inside. A part the tree does not record is left out.
    public static func archiveCaption(area: String?, closed: String?, inside: Int, compact: Bool) -> String {
        var parts: [String] = []
        if let area { parts.append(area) }
        if let closed { parts.append(compact ? closed : "closed \(closed)") }
        if compact, inside > 0 { parts.append("\(inside) inside") }
        return parts.joined(separator: " · ")
    }

    /// The area a finished chapter's line and menu name, and the day it closed as rows write it;
    /// each nil when the tree does not keep it.
    public static func archiveFacts(of chapter: Bud, in tree: Tree, calendar: Calendar = .current) -> (area: String?, closed: String?) {
        (tree.closedArea(of: chapter.id).map { AreaRow($0).name }, chapter.closed.map { DayText.short($0, calendar: calendar) })
    }

    /// The link a bud is written as in a body, `[[Title]]`, or its path when the title is shared.
    public static func link(to bud: Bud, in tree: Tree) -> String {
        "[[\(LinkPicker.target(for: bud, in: tree))]]"
    }
}

/// The word a capture carries for its device, and the name a person calls that device by: one
/// table for the Inbox's rows and the device's own name.
public enum CaptureSource {
    /// "Mac", "iPad", "iPhone", "TV" or "Apple Watch"; a word this table does not know reads as it
    /// was recorded.
    public static func deviceName(_ source: String) -> String {
        switch source.lowercased() {
        case "mac": return "Mac"
        case "ipad": return "iPad"
        case "iphone": return "iPhone"
        case "tv": return "TV"
        case "watch": return "Apple Watch"
        default: return source
        }
    }
}

/// What a button on a Trash row, or the Empty Trash button, does, and whether it asks first.
/// Restore acts at once, since Undo takes it back; Delete… and Empty Trash… ask once, since
/// nothing brings back what they take.
public enum TrashAction: Equatable, Sendable {
    case restore(UUID)
    case delete(UUID)
    case emptyTrash

    public var asks: Bool {
        switch self {
        case .restore: return false
        case .delete, .emptyTrash: return true
        }
    }

    /// The branch the dialog names, or nil for the whole Trash.
    public var branch: UUID? {
        switch self {
        case .restore(let id), .delete(let id): return id
        case .emptyTrash: return nil
        }
    }

    /// The words on the button.
    public var title: String {
        switch self {
        case .restore: return "Restore"
        case .delete: return "Delete…"
        case .emptyTrash: return "Empty Trash…"
        }
    }

    /// The change to the tree, once asked when it asks.
    public func apply(to tree: inout Tree) {
        switch self {
        case .restore(let id): tree.restore(id)
        case .delete(let id): tree.deleteForever(id)
        case .emptyTrash: tree.emptyTrash()
        }
    }
}

/// One item of a finished chapter's menu in the Archive.
public enum ArchiveMenuItem: Hashable, Sendable {
    case open
    /// Back to the area it came from, named when the tree knows it.
    case reopen(area: String?)
    /// An archived area back to the top level.
    case restore
    case copyLink
    /// An item of the bud menu, as every other row carries it.
    case bud(BudMenuItem)
    case trash
}

/// The Archive row's menu: Open, Reopen in its area and Copy link, then after a line what the
/// bud menu offers besides (Rename…, the emoji, Move to…, Tag…, Keep as template), then after
/// another Move to Trash. `budItems` is `BudMenuModel.items` for the chapter; its Open, its
/// state items and its Trash are this menu's own.
public enum ArchiveMenuModel {
    /// An archived area's menu: Open, Restore, Copy link, then after a line Move to Trash.
    public static let areaItems: [ArchiveMenuItem] = [.open, .restore, .copyLink, .trash]

    public static func items(area: String?, budItems: [BudMenuItem] = []) -> [ArchiveMenuItem] {
        let skipped: Set<BudMenuItem> = [.open, .openAsFile, .close, .reopen, .trash]
        return [.open, .reopen(area: area), .copyLink] + budItems.filter { !skipped.contains($0) }.map(ArchiveMenuItem.bud)
            + [.trash]
    }

    /// The items with a line before the bud menu's group and before Move to Trash.
    public static func rows(_ items: [ArchiveMenuItem]) -> [MenuRow<ArchiveMenuItem>] {
        let firstBud = items.firstIndex { if case .bud = $0 { return true } else { return false } }
        return items.enumerated().map { index, item in
            MenuRow(item: item, dividerBefore: index > 0 && (index == firstBud || item == .trash))
        }
    }
}

extension ArchiveMenuItem: MenuLabeled {
    public var label: MenuLabel {
        switch self {
        case .open: return .open
        case .reopen(let area):
            return MenuLabel(title: area.map { "Reopen in \($0)" } ?? "Reopen", symbol: "arrow.counterclockwise")
        case .restore: return MenuLabel(title: "Restore", symbol: "arrow.uturn.backward")
        case .copyLink: return MenuLabel(title: "Copy link", symbol: "link")
        case .bud(let item): return item.label
        case .trash: return MenuLabel(title: "Move to Trash", symbol: "trash")
        }
    }

    public var destructive: Bool { self == .trash }
    public var partsFromAbove: Bool { self == .trash }

    /// The command whose key the item shows: Return, ⇧⌘R, ⌘L, ⌘⌫ until recorded over.
    public var command: Command.ID? {
        switch self {
        case .open: return .choose
        case .reopen: return .reopenInArea
        case .restore: return nil
        case .copyLink: return .copyLink
        case .bud(let item): return item == .moveTo ? .moveTo : nil
        case .trash: return .trash
        }
    }
}

/// What a finished chapter's page shows while it sits in the Archive: above the title the day it
/// closed and a button that reopens it in the area it left, and at the page bar's end the day
/// again. A page that is not a finished chapter has none.
public struct ClosedChapter: Equatable, Sendable {
    /// "Closed on 2 Nov.", or "Closed." for one closed before the day was kept.
    public let line: String
    /// "Reopen in Home", or "Reopen" when the area it left is not an open area.
    public let button: String
    /// "Closed 2 Nov" at the page bar's end, in place of the hint to edit.
    public let barNote: String
    /// The area it goes back to, when there is one.
    public let area: UUID?

    public init?(id: UUID, in tree: Tree, calendar: Calendar = .current) {
        // A closed thread at the top level is the Archive's.
        guard let chapter = tree.bud(id), chapter.parent == rootID, chapter.isDone else { return nil }
        let area = tree.closedArea(of: id)
        let day = chapter.closed.map { DayText.short($0, calendar: calendar) }
        line = day.map { "Closed on \($0)." } ?? "Closed."
        button = area.map { "Reopen in \(AreaRow($0).name)" } ?? "Reopen"
        barNote = day.map { "Closed \($0)" } ?? "Closed"
        self.area = area?.id
    }
}
