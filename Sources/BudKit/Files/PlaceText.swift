import Foundation

/// The head every place page shares: a small eyebrow, the place's name and one line under it.
public struct PlaceHeadText: Equatable, Sendable {
    public let eyebrow: String
    public let title: String
    public let line: String

    public init(title: String, line: String) {
        eyebrow = "PLACE"
        self.title = title
        self.line = line
    }
}

/// The words of the place pages (the Inbox, the Trash and the Archive), told from the tree
/// alone so they test on any platform.
public enum PlaceText {
    // MARK: heads

    /// The Mac and the iPad say what lands in the Inbox; the iPhone, how many wait.
    public static func inbox(count: Int, compact: Bool) -> PlaceHeadText {
        guard compact else {
            return PlaceHeadText(
                title: "Inbox",
                line: "Captures from ⌘N outside a list, the + on iPhone and the share sheet. Nothing here gets sorted for you.")
        }
        switch count {
        case 0: return PlaceHeadText(title: "Inbox", line: "Nothing to file")
        case 1: return PlaceHeadText(title: "Inbox", line: "1 capture to file")
        default: return PlaceHeadText(title: "Inbox", line: "\(count) captures to file")
        }
    }

    public static func trash(count: Int, compact: Bool) -> PlaceHeadText {
        guard compact else {
            return PlaceHeadText(
                title: "Trash", line: "Every branch trashed and not yet restored, newest first. Restore puts it back where it was.")
        }
        return PlaceHeadText(title: "Trash", line: count == 1 ? "1 trashed branch" : "\(count) trashed branches")
    }

    public static func archive(count: Int, compact: Bool) -> PlaceHeadText {
        let chapters = count == 0
            ? "No finished chapters yet"
            : (count == 1 ? "1 finished chapter" : "\(count) finished chapters")
        guard !compact else { return PlaceHeadText(title: "Archive", line: chapters) }
        return PlaceHeadText(
            title: "Archive", line: "\(chapters). Closing a thread files it here; reopening it takes it back to its area.")
    }

    // MARK: the Inbox

    /// The hint under the iPhone's list.
    public static let inboxSwipeHint = "Swipe left to file; drag onto an area from the iPad sidebar."

    /// The device a capture came from as a person names it: "iPhone", "iPad", "mac", "Apple TV".
    /// A source this table does not know reads as it was recorded.
    public static func sourceName(_ source: String) -> String {
        switch source.lowercased() {
        case "iphone": return "iPhone"
        case "ipad": return "iPad"
        case "mac": return "mac"
        case "tv": return "Apple TV"
        default: return source
        }
    }

    /// "from iPhone · 09:14"; a capture with no source shows the time alone.
    public static func captureCaption(source: String?, time: String) -> String {
        guard let source, !source.isEmpty else { return time }
        return "from \(sourceName(source)) · \(time)"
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

    /// The tag at the right of a capture: raw until something is planted inside it.
    public static func captureTag(raw: Bool) -> String { raw ? "raw" : "enriched" }

    // MARK: the Trash

    /// Where a trashed branch hung, as "Area › Folder"; nil when it hung from Everything or its
    /// place is gone too.
    public static func trashCrumb(_ branch: TrashedBranch, in tree: Tree) -> String? {
        let parent = branch.head.parent
        guard parent != rootID else { return nil }
        guard parent == inboxID || parent == warehouseID || tree.bud(parent) != nil else { return nil }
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

    /// The link a bud is written as in a body, `[[Title]]`, or its path when the title is shared.
    public static func link(to bud: Bud, in tree: Tree) -> String {
        "[[\(LinkPicker.target(for: bud, in: tree))]]"
    }
}

/// What a button on a Trash row, or the Empty Trash button, does, and whether it asks first.
/// Restore and Delete act on one branch at once; Empty Trash asks once, since it takes
/// everything.
public enum TrashAction: Equatable, Sendable {
    case restore(UUID)
    case delete(UUID)
    case emptyTrash

    public var asks: Bool { self == .emptyTrash }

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
    case copyLink
    case trash
}

/// The Archive row's menu: Open, Reopen in its area, Copy link, a line, Move to Trash.
public enum ArchiveMenuModel {
    public static func items(area: String?) -> [ArchiveMenuItem] {
        [.open, .reopen(area: area), .copyLink, .trash]
    }
}

extension ArchiveMenuItem: MenuLabeled {
    public var label: MenuLabel {
        switch self {
        case .open: return .open
        case .reopen(let area):
            return MenuLabel(title: area.map { "Reopen in \($0)" } ?? "Reopen", symbol: "arrow.counterclockwise")
        case .copyLink: return MenuLabel(title: "Copy link", symbol: "link")
        case .trash: return MenuLabel(title: "Move to Trash", symbol: "trash")
        }
    }

    public var destructive: Bool { self == .trash }
    public var partsFromAbove: Bool { self == .trash }

    /// The keys shown beside the item: ↩, ⇧⌘R, ⌘L, ⌘⌫.
    public var shortcut: String {
        switch self {
        case .open: return "↩"
        case .reopen: return "⇧⌘R"
        case .copyLink: return "⌘L"
        case .trash: return "⌘⌫"
        }
    }
}
