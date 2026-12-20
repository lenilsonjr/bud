import Foundation

/// One item of the bud menu, in the order `BudMenuModel.items` lists them.
public enum BudMenuItem: Hashable, Sendable {
    /// Opens the bud; on a block made for a thing, the thing it links to.
    case open
    /// A block made for a thing: the to-do itself, where Open goes on any other block.
    case openTodo
    /// The classic face only, away from Files.
    case openAsFile
    case rename
    case chooseEmoji
    case removeEmoji
    case close
    case reopen
    case today
    /// A to-do in a list that answers the ring's keys: its When picker, as ⌘S opens it.
    case when
    /// Its Deadline picker, as ⇧⌘D opens it.
    case deadline
    /// A to-do with a time on its `when`: the time comes off, the day stays.
    case unschedule
    /// A to-do's block on the hours: the same time, the next day.
    case moveToTomorrow
    case makeTodo
    /// A to-do in a list that answers the ring's keys: a new to-do right after it, as ⌘N.
    case addAfter
    case addInside
    /// An area on the day face: a project under it, which shows on the sidebar at once.
    case newProject
    /// A to-do in a list that answers the ring's keys: a new to-do first inside it, unfolded
    /// in the list, as ⇧⌘N, where any other row has Add inside…
    case addTodoInside
    case moveEarlier
    case moveLater
    case moveTo
    case tag
    case keepAsTemplate
    case archive
    case trash
}

/// Where a bud menu opens: which face, and what the surface around the bud offers.
public struct BudMenuPlace: Hashable, Sendable {
    /// Whether the day face shows: it renames every bud and offers its emoji; the classic face
    /// renames only where the surface has a name field and offers Open as file.
    public var dayFace: Bool
    /// Whether Files shows now, where Open as file would change nothing.
    public var inFiles: Bool
    /// Whether the surface has its own way to rename the bud in place.
    public var renamesInPlace: Bool
    /// Move earlier and Move later: only where every sibling is on screen.
    public var reorder: Bool
    /// Tag…, where the surface has the tag picker.
    public var tags: Bool
    /// Keep as template, where the menu offered it before the day face's rows had one.
    public var template: Bool
    /// A to-do's block on a calendar's hours, which offers Move to tomorrow.
    public var block: Bool
    /// A row of a list that answers the ring's keys, Today's: the menu offers a line for each
    /// key the row does not have one for yet.
    public var ringKeys: Bool
    /// In a list with the ring's keys, whether ⌘↑ and ⌘↓ find a line to trade places with on
    /// the level shown: Move earlier and Move later follow them there, in place of `reorder`.
    public var ringMoves: RingMoves?

    /// Which way a ringed line can move on its level.
    public struct RingMoves: Hashable, Sendable {
        public var earlier: Bool
        public var later: Bool

        public init(earlier: Bool, later: Bool) {
            self.earlier = earlier
            self.later = later
        }
    }
    /// What a block made for a thing links to, `Tree.madeTime`, read once by the menu: Open
    /// opens it and Open to-do the to-do. Nil for any other block or row.
    public var made: TimeFor?

    public init(
        dayFace: Bool, inFiles: Bool = true, renamesInPlace: Bool = false, reorder: Bool = false, tags: Bool = true,
        template: Bool = true, block: Bool = false, made: TimeFor? = nil, ringKeys: Bool = false,
        ringMoves: RingMoves? = nil
    ) {
        self.dayFace = dayFace
        self.inFiles = inFiles
        self.renamesInPlace = renamesInPlace
        self.reorder = reorder
        self.tags = tags
        self.template = template
        self.block = block
        self.made = block ? made : nil
        self.ringKeys = ringKeys
        self.ringMoves = ringMoves
    }
}

/// The items of the bud menu for one bud, told from the tree alone, so every row that carries
/// the menu draws the same list in the same order: Open, Rename, the emoji, then what changes
/// its state (Close or Reopen, Today, When and Deadline in a list with the ring's keys, Unschedule,
/// Move to tomorrow on a block, Make a to-do), then Add inside (in such a list Add a to-do after
/// and Add a to-do inside) and New project on an area, Move to and Tag, then Archive, and Trash
/// last. An item that does not apply is left out.
public enum BudMenuModel {
    /// `kind` is what the bud opens as (`BudStore.pageKind`): a folder, a document or a project
    /// carries an emoji, a plain to-do does not.
    public static func items(
        for id: UUID, in tree: Tree, kind: PageKind?, at place: BudMenuPlace, today: Date, calendar: Calendar
    ) -> [BudMenuItem] {
        guard id != rootID, let bud = tree.bud(id) else { return [] }
        var items: [BudMenuItem] = [.open]
        if place.made != nil { items.append(.openTodo) }
        if !place.dayFace, !place.inFiles { items.append(.openAsFile) }
        if place.dayFace || place.renamesInPlace { items.append(.rename) }
        if place.dayFace, wearsEmoji(bud, kind: kind) {
            items.append(.chooseEmoji)
            if AreaRow(bud).emoji != nil { items.append(.removeEmoji) }
        }
        if bud.isTodo { items.append(bud.isDone ? .reopen : .close) }
        if BudDrag.offersToday(id, in: tree, today: today, calendar: calendar) { items.append(.today) }
        let ringed = place.ringKeys && bud.isTodo
        if ringed { items += [.when, .deadline] }
        if isTimed(bud, calendar: calendar) { items.append(.unschedule) }
        if place.block, bud.isTodo, bud.when != nil { items.append(.moveToTomorrow) }
        if !bud.isTodo { items.append(.makeTodo) }
        items += ringed ? [.addAfter, .addTodoInside] : [.addInside]
        if place.dayFace, kind == .area { items.append(.newProject) }
        if let moves = place.ringMoves {
            if moves.earlier { items.append(.moveEarlier) }
            if moves.later { items.append(.moveLater) }
        } else if place.reorder {
            if tree.sibling(of: id, offset: -1) != nil { items.append(.moveEarlier) }
            if tree.sibling(of: id, offset: 1) != nil { items.append(.moveLater) }
        }
        items.append(.moveTo)
        if place.tags { items.append(.tag) }
        let ancestors = tree.ancestors(of: id)
        if place.template, !ancestors.contains(warehouseID), !ancestors.contains(inboxID) {
            items.append(.keepAsTemplate)
        }
        if BudDrag.action(for: id, on: .archive, in: tree, today: today, calendar: calendar) == .archive {
            items.append(.archive)
        }
        items.append(.trash)
        return items
    }

    /// Whether the bud has a page whose title carries an emoji: an area, a folder, a document
    /// or a project. A plain to-do opens as a card, which draws none.
    static func wearsEmoji(_ bud: Bud, kind: PageKind?) -> Bool {
        switch kind {
        case .area, .folder, .project: return true
        case .document: return !bud.isTodo
        case nil: return false
        }
    }

    /// The command whose key an item shows beside it, on the day face where the lists answer
    /// to those keys: Open is the list's Choose (↩), Trash its Move to the Trash (⌘⌫). A row of
    /// a list that answers the ring's keys shows the rest of them beside their lines. The menu
    /// reads the key from the device's layout, so a recorded key shows as recorded.
    public static func command(for item: BudMenuItem, dayFace: Bool, ringKeys: Bool = false) -> Command.ID? {
        guard dayFace else { return nil }
        switch item {
        case .open: return .choose
        case .trash: return .trash
        default: break
        }
        guard ringKeys else { return nil }
        switch item {
        case .rename: return .renameLine
        case .close, .reopen: return .check
        case .today: return .planToday
        case .when: return .pickWhen
        case .deadline: return .pickDeadline
        case .addAfter: return .newTodo
        case .addTodoInside: return .addTodoInside
        case .moveEarlier: return .moveUp
        case .moveLater: return .moveDown
        case .moveTo: return .moveTo
        default: return nil
        }
    }

    /// A to-do on the hours: its `when` has a time, or it has a length, as a block at midnight
    /// does. Unschedule takes the time and the length off.
    static func isTimed(_ bud: Bud, calendar: Calendar) -> Bool {
        guard bud.isTodo, let when = bud.when else { return false }
        return CalendarDays.isTimed(when, calendar: calendar) || bud.length != nil
    }
}

/// What swiping a to-do's row to the left offers on iPhone: in a day list Archive, in an area's
/// list Today, then Trash. The first is drawn in the accent, Trash in the danger tone. An action
/// that would change nothing for the to-do is left out, as the bud menu leaves it out.
public enum RowSwipe {
    public static func actions(
        for id: UUID, in tree: Tree, dayList: Bool, today: Date, calendar: Calendar
    ) -> [BudMenuItem] {
        guard id != rootID, tree.bud(id) != nil else { return [] }
        let first: BudMenuItem?
        if dayList {
            let files = BudDrag.action(for: id, on: .archive, in: tree, today: today, calendar: calendar) == .archive
            first = files ? .archive : nil
        } else {
            first = BudDrag.offersToday(id, in: tree, today: today, calendar: calendar) ? .today : nil
        }
        return (first.map { [$0] } ?? []) + [.trash]
    }
}

/// The menu of a file or a repository in an area's listing: neither is a bud, so neither has the
/// bud menu.
public enum FileMenuItem: Hashable, Sendable {
    case open
    /// Quick Look, what Space does.
    case preview
    /// The Mac only.
    case reveal
    case rename
    case moveTo
    case trash
    case copyPath
}

public enum FileMenuModel {
    /// A file: Open, Preview, Reveal in Finder (the Mac), Rename, Move to, Trash. A repository:
    /// Reveal in Finder (the Mac) and Copy path; it is never opened, moved or trashed as buds
    /// are. A row this device does not hold, or one that is a bud, has none. `mac` says
    /// whether Finder is there to reveal in.
    public static func items(for row: ListingRow, mac: Bool, away: Bool = false) -> [FileMenuItem] {
        guard case .path = row.target, !away else { return [] }
        switch row.kind {
        case .file:
            return [.open, .preview] + (mac ? [.reveal] : []) + [.rename, .moveTo, .trash]
        case .repository:
            return (mac ? [.reveal] : []) + [.copyPath]
        case .folder, .project, .document:
            return []
        }
    }
}

/// A menu item's words and its SF Symbol: one table for the bud menu and the file menu, so an
/// item both carry reads and looks the same in each.
public struct MenuLabel: Hashable, Sendable {
    public let title: String
    public let symbol: String

    static let open = MenuLabel(title: "Open", symbol: "arrow.up.left.and.arrow.down.right")
    static let rename = MenuLabel(title: "Rename…", symbol: "pencil")
    static let moveTo = MenuLabel(title: "Move to…", symbol: "arrow.turn.down.right")
    static let trash = MenuLabel(title: "Trash", symbol: "trash")
}

extension BudMenuItem {
    public var label: MenuLabel {
        switch self {
        case .open: return .open
        case .openTodo: return MenuLabel(title: "Open to-do", symbol: "checkmark.square")
        case .openAsFile: return MenuLabel(title: "Open as file", symbol: "doc.text")
        case .rename: return .rename
        case .chooseEmoji: return MenuLabel(title: "Choose an emoji…", symbol: "face.smiling")
        case .removeEmoji: return MenuLabel(title: "Remove the emoji", symbol: "xmark.circle")
        case .close: return MenuLabel(title: "Close", symbol: "checkmark.circle")
        case .reopen: return MenuLabel(title: "Reopen", symbol: "circle")
        case .today: return MenuLabel(title: "Today", symbol: "sun.max")
        case .unschedule: return MenuLabel(title: "Unschedule", symbol: "clock.badge.xmark")
        case .moveToTomorrow: return MenuLabel(title: "Move to tomorrow", symbol: "calendar.badge.clock")
        case .when: return MenuLabel(title: "When…", symbol: "calendar")
        case .deadline: return MenuLabel(title: "Deadline…", symbol: "flag")
        case .makeTodo: return MenuLabel(title: "Make a to-do", symbol: "checkmark.square")
        case .addAfter: return MenuLabel(title: "Add a to-do after", symbol: "plus")
        case .addInside: return MenuLabel(title: "Add inside…", symbol: "plus")
        case .addTodoInside: return MenuLabel(title: "Add a to-do inside", symbol: "text.badge.plus")
        case .newProject: return MenuLabel(title: "New project", symbol: "checkmark.square")
        case .moveEarlier: return MenuLabel(title: "Move earlier", symbol: "arrow.backward")
        case .moveLater: return MenuLabel(title: "Move later", symbol: "arrow.forward")
        case .moveTo: return .moveTo
        case .tag: return MenuLabel(title: "Tag…", symbol: "number")
        case .keepAsTemplate: return MenuLabel(title: "Keep as template", symbol: "square.on.square.dashed")
        case .archive: return MenuLabel(title: "Archive", symbol: "archivebox")
        case .trash: return .trash
        }
    }

    /// Trash takes things away; every other item is plain.
    public var destructive: Bool { self == .trash }
}

extension FileMenuItem {
    public var label: MenuLabel {
        switch self {
        case .open: return .open
        case .preview: return MenuLabel(title: "Preview", symbol: "eye")
        case .reveal: return MenuLabel(title: "Reveal in Finder", symbol: "folder")
        case .rename: return .rename
        case .moveTo: return .moveTo
        case .trash: return .trash
        case .copyPath: return MenuLabel(title: "Copy path", symbol: "doc.on.doc")
        }
    }

    public var destructive: Bool { self == .trash }
}

/// An item a menu draws from the shared table: its label, whether it takes things away, and
/// whether a line sets it apart from the items above.
public protocol MenuLabeled: Hashable {
    var label: MenuLabel { get }
    var destructive: Bool { get }
    /// Whether the item belongs to the group a line sets apart: Archive and Trash.
    var partsFromAbove: Bool { get }
}

extension BudMenuItem: MenuLabeled {
    public var partsFromAbove: Bool { self == .archive || self == .trash }
}

extension FileMenuItem: MenuLabeled {
    public var partsFromAbove: Bool { self == .trash }
}

/// One line of a menu: its item, and whether a divider comes before it.
public struct MenuRow<Item: Hashable>: Hashable {
    public let item: Item
    public let dividerBefore: Bool
}

public enum MenuLayout {
    /// `items` in order, with one divider before the first that parts from those above, and
    /// none at the very top.
    public static func rows<Item: MenuLabeled>(_ items: [Item]) -> [MenuRow<Item>] {
        let parting = items.firstIndex { $0.partsFromAbove }
        return items.enumerated().map { index, item in
            MenuRow(item: item, dividerBefore: index == parting && index > 0)
        }
    }
}
