import Foundation

/// A key the app answers to, named without SwiftUI so the table and its tests build anywhere.
public struct Key: Hashable, Sendable {
    /// The key itself, before any modifier: a letter, or one of the named keys the app uses.
    public enum Base: Hashable, Sendable {
        case letter(Character)
        case space, escape, `return`, tab, upArrow, downArrow, leftArrow, rightArrow, delete

        /// The letter a typed character is in the table: a letter, a number or a sign, kept
        /// small. Nil for a control character or a combining mark, which the table cannot name.
        public init?(typed character: Character) {
            guard character.isLetter || character.isNumber || character.isPunctuation || character.isSymbol else { return nil }
            self = .letter(character.lowercased().first ?? character)
        }
    }

    public struct Modifiers: OptionSet, Hashable, Sendable {
        public let rawValue: UInt8
        public init(rawValue: UInt8) { self.rawValue = rawValue }

        public static let control = Modifiers(rawValue: 1 << 0)
        public static let option = Modifiers(rawValue: 1 << 1)
        public static let shift = Modifiers(rawValue: 1 << 2)
        public static let command = Modifiers(rawValue: 1 << 3)
    }

    public let base: Base
    public let modifiers: Modifiers

    public init(_ base: Base, _ modifiers: Modifiers = []) {
        self.base = base
        self.modifiers = modifiers
    }

    public init(_ letter: Character, _ modifiers: Modifiers = []) {
        self.init(.letter(letter), modifiers)
    }

    /// Whether a modifier beyond Shift is part of the key. A bare key is a letter in a text
    /// field, and Shift alone a capital, so only a modified one can stand in a menu as its key
    /// equivalent.
    public var hasModifiers: Bool { !modifiers.subtracting(.shift).isEmpty }

    /// The key a Mac key event is, when the table can name it: the named keys by their key
    /// code, the rest by the characters with the modifiers ignored, since the characters
    /// themselves carry what Option made of the key (å for ⌥A). Nil for a key the table has no
    /// name for: a function key, Home, Page Up.
    public init?(characters: String, keyCode: UInt16, modifiers: Modifiers) {
        if let named = KeyboardLayout.named[keyCode] {
            self.init(named, modifiers)
            return
        }
        guard let character = characters.first, characters.count == 1, let base = Base(typed: character) else { return nil }
        self.init(base, modifiers)
    }

    /// The key the way the board draws it: ⌘K, ⇧⌘G, ⌥Space, Esc.
    public var label: String {
        var text = ""
        if modifiers.contains(.control) { text += "⌃" }
        if modifiers.contains(.option) { text += "⌥" }
        if modifiers.contains(.shift) { text += "⇧" }
        if modifiers.contains(.command) { text += "⌘" }
        switch base {
        case .letter(let letter): text += letter.uppercased()
        case .space: text += "Space"
        case .escape: text += "Esc"
        case .return: text += "↩"
        case .tab: text += "⇥"
        case .upArrow: text += "↑"
        case .downArrow: text += "↓"
        case .leftArrow: text += "←"
        case .rightArrow: text += "→"
        case .delete: text += "⌫"
        }
        return text
    }
}

/// One thing the app does on a key: a row of the one table every key is bound through. A later
/// sheet shows the table; a later recorder changes what each row answers to.
public struct Command: Hashable, Identifiable, Sendable {
    /// Where a command fires. Everywhere is the window; the canvas and Files are the views with
    /// keys of their own; a document is a bud's own page in Files. On the sidebar's face, a list
    /// is a list of to-dos or of projects, an area the page of an area or a folder, and the
    /// calendar its own row's page; the day is the day page, Today's row.
    public enum Scope: String, CaseIterable, Sendable {
        case everywhere = "Everywhere", canvas = "Canvas", files = "Files", document = "Document"
        case day = "Day", list = "List", area = "Area", calendar = "Calendar"
    }

    /// Which face of the window a command works on: both, the classic views only, or the
    /// sidebar's only. The sheet and the menu list a face's rows alone, and two rows of different
    /// faces may share a key.
    public enum Face: Sendable {
        case both, classic, day

        /// Whether a row of this face works on the face that is on.
        public func works(onDay day: Bool) -> Bool {
            switch self {
            case .both: return true
            case .classic: return !day
            case .day: return day
            }
        }
    }

    public enum ID: String, CaseIterable, Sendable {
        case goAnywhere, capture, goAnywhereDesktop, undo, canvas, files, board, calendar, shortcuts, newUnderThis
        case rowDown, rowUp, choose, openInFiles, close
        case open, back, nextMatch, previousMatch, soil, nest, rise
        case closeOrReopen, read, linkAsTyped
        case newTodo, today, inbox, dayCalendar, projects, firstArea, nextSidebarRow, previousSidebarRow, toggleRail
        case check, trash, closeProject, reopenInArea, copyLink, moveTo
        case addTodoInside, moveUp, moveDown, planToday, pickWhen, pickDeadline, renameLine
        case preview, openBelow, upALevel, nextCard, previousCard
        case previousRange, nextRange, calendarToday
        case previousDay, nextDay, backToToday
    }

    public let id: ID
    public let name: String
    public let scope: Scope
    /// The key the command answers to until the person records another.
    public let key: Key
    /// Whether the control that has the keyboard acts on the key itself, never the store: a
    /// list's rows, the bar's levels, the toast's Undo. Such a row is no menu item, since the
    /// menu runs commands through the store.
    public var inPlace = false
    /// The face the row works on.
    public var face: Face = .both
    /// The menu the Mac lists the row in: the Commands menu, or File, where New to-do takes New
    /// Window's place and key.
    public var menu: Menu = .commands

    public enum Menu: Sendable { case commands, file }

    /// Every command, in the order the menu lists them. Next row, Previous row, Choose and Close
    /// are the keys of whatever list has the keyboard: Go anywhere, the link picker, the tag and
    /// move pickers, the inline add bar.
    public static let all: [Command] = [
        Command(id: .goAnywhere, name: "Go anywhere", scope: .everywhere, key: Key("k", .command)),
        Command(id: .capture, name: "Capture", scope: .everywhere, key: Key(.space, .option)),
        Command(id: .goAnywhereDesktop, name: "Go anywhere from the desktop", scope: .everywhere, key: Key(.space, [.option, .shift])),
        Command(id: .undo, name: "Undo", scope: .everywhere, key: Key("z", .command), inPlace: true),
        Command(id: .canvas, name: "Canvas", scope: .everywhere, key: Key("1", .command), face: .classic),
        Command(id: .files, name: "Files", scope: .everywhere, key: Key("2", .command), face: .classic),
        Command(id: .board, name: "Board", scope: .everywhere, key: Key("3", .command), face: .classic),
        Command(id: .calendar, name: "Calendar", scope: .everywhere, key: Key("4", .command), face: .classic),
        Command(id: .shortcuts, name: "Keyboard shortcuts", scope: .everywhere, key: Key("/", .command)),
        Command(id: .newUnderThis, name: "New under this", scope: .everywhere, key: Key("n"), face: .classic),
        Command(id: .rowDown, name: "Next row", scope: .everywhere, key: Key(.downArrow), inPlace: true),
        Command(id: .rowUp, name: "Previous row", scope: .everywhere, key: Key(.upArrow), inPlace: true),
        Command(id: .choose, name: "Choose", scope: .everywhere, key: Key(.return), inPlace: true),
        Command(id: .openInFiles, name: "Open in Files", scope: .everywhere, key: Key(.return, .command), inPlace: true, face: .classic),
        Command(id: .close, name: "Close", scope: .everywhere, key: Key(.escape), inPlace: true),
        Command(id: .open, name: "Open", scope: .canvas, key: Key(.space), face: .classic),
        Command(id: .back, name: "Back", scope: .canvas, key: Key(.escape), face: .classic),
        Command(id: .nextMatch, name: "Next match", scope: .canvas, key: Key("g", .command), face: .classic),
        Command(id: .previousMatch, name: "Previous match", scope: .canvas, key: Key("g", [.command, .shift]), face: .classic),
        Command(id: .soil, name: "Soil", scope: .canvas, key: Key("j", .command), face: .classic),
        Command(id: .nest, name: "Add inside the last one", scope: .canvas, key: Key(.tab), inPlace: true, face: .classic),
        Command(id: .rise, name: "Back up a level", scope: .canvas, key: Key(.tab, .shift), inPlace: true, face: .classic),
        Command(id: .closeOrReopen, name: "Close or reopen", scope: .document, key: Key(.return, .command)),
        Command(id: .read, name: "Read", scope: .document, key: Key(.escape)),
        Command(id: .linkAsTyped, name: "Link as typed", scope: .document, key: Key(.tab), inPlace: true),
        Command(id: .newTodo, name: "New to-do", scope: .everywhere, key: Key("n", .command), face: .day, menu: .file),
        Command(id: .today, name: "Today", scope: .everywhere, key: Key("1", .command), face: .day),
        Command(id: .inbox, name: "Inbox", scope: .everywhere, key: Key("2", .command), face: .day),
        Command(id: .dayCalendar, name: "Calendar", scope: .everywhere, key: Key("3", .command), face: .day),
        Command(id: .projects, name: "Projects", scope: .everywhere, key: Key("4", .command), face: .day),
        Command(id: .firstArea, name: "Areas, in the sidebar's order", scope: .everywhere, key: Key("5", .command), face: .day),
        Command(id: .nextSidebarRow, name: "Next sidebar row", scope: .everywhere, key: Key(.downArrow, .option), inPlace: true, face: .day),
        Command(id: .previousSidebarRow, name: "Previous sidebar row", scope: .everywhere, key: Key(.upArrow, .option), inPlace: true, face: .day),
        Command(id: .toggleRail, name: "Show or hide the calendar", scope: .everywhere, key: Key("r", .command), face: .day),
        Command(id: .check, name: "Check", scope: .list, key: Key(.space), inPlace: true, face: .day),
        Command(id: .trash, name: "Move to the Trash", scope: .list, key: Key(.delete, .command), inPlace: true, face: .day),
        Command(id: .closeProject, name: "Close the project", scope: .list, key: Key("[", .command), inPlace: true, face: .day),
        Command(id: .reopenInArea, name: "Reopen in its area", scope: .list, key: Key("r", [.command, .shift]), inPlace: true, face: .day),
        Command(id: .copyLink, name: "Copy link", scope: .list, key: Key("l", .command), inPlace: true, face: .day),
        Command(id: .moveTo, name: "Move to…", scope: .list, key: Key("m", [.command, .shift]), inPlace: true, face: .day),
        Command(id: .addTodoInside, name: "Add a to-do inside", scope: .list, key: Key("n", [.command, .shift]), inPlace: true, face: .day),
        Command(id: .moveUp, name: "Move up", scope: .list, key: Key(.upArrow, .command), inPlace: true, face: .day),
        Command(id: .moveDown, name: "Move down", scope: .list, key: Key(.downArrow, .command), inPlace: true, face: .day),
        Command(id: .planToday, name: "Today", scope: .list, key: Key("t", .command), inPlace: true, face: .day),
        Command(id: .pickWhen, name: "When…", scope: .list, key: Key("s", .command), inPlace: true, face: .day),
        Command(id: .pickDeadline, name: "Deadline…", scope: .list, key: Key("d", [.command, .shift]), inPlace: true, face: .day),
        Command(id: .renameLine, name: "Rename", scope: .list, key: Key("e", .command), inPlace: true, face: .day),
        Command(id: .preview, name: "Quick Look", scope: .area, key: Key(.space), inPlace: true, face: .day),
        Command(id: .openBelow, name: "Open", scope: .area, key: Key(.downArrow, .command), inPlace: true, face: .day),
        Command(id: .upALevel, name: "Up a level", scope: .area, key: Key(.upArrow, .command), inPlace: true, face: .day),
        Command(id: .nextCard, name: "Next card", scope: .area, key: Key(.rightArrow), inPlace: true, face: .day),
        Command(id: .previousCard, name: "Previous card", scope: .area, key: Key(.leftArrow), inPlace: true, face: .day),
        Command(id: .previousRange, name: "Previous", scope: .calendar, key: Key(.leftArrow), inPlace: true, face: .day),
        Command(id: .nextRange, name: "Next", scope: .calendar, key: Key(.rightArrow), inPlace: true, face: .day),
        Command(id: .calendarToday, name: "Today", scope: .calendar, key: Key("t"), inPlace: true, face: .day),
        Command(id: .previousDay, name: "Previous day", scope: .day, key: Key(.leftArrow), inPlace: true, face: .day),
        Command(id: .nextDay, name: "Next day", scope: .day, key: Key(.rightArrow), inPlace: true, face: .day),
        Command(id: .backToToday, name: "Back to today", scope: .day, key: Key("t"), inPlace: true, face: .day),
    ]

    /// The rows the Mac answers to from the desktop, with another app in front: the app registers
    /// their keys system-wide, by the key's place on the keyboard, and again whenever one is
    /// recorded. The sheet lists them last, in their own group. Capture lands one line in the
    /// Inbox; Go anywhere from the desktop floats the palette over whatever is in front.
    public static let systemWide: [ID] = [.capture, .goAnywhereDesktop]

    /// The rows the iPhone leaves out: it has no rail to show or hide yet.
    public static let notOnPhone: Set<ID> = [.toggleRail]

    private static let byID: [ID: Command] = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })

    /// The row for an id. Every id has one: the table is checked against the cases in its tests.
    public static func of(_ id: ID) -> Command { byID[id]! }

    /// A scope's commands in the table's order, for the menu and the sheet.
    public static func all(in scope: Scope) -> [Command] {
        all.filter { $0.scope == scope }
    }

    /// A scope's commands that work on one face, in the table's order.
    public static func all(in scope: Scope, dayFace: Bool) -> [Command] {
        all(in: scope).filter { $0.face.works(onDay: dayFace) }
    }

    /// The rows the Mac menu bar lists for a scope: the ones the store performs. A menu key
    /// equivalent is answered before any view sees the key, so a row that acts in place stays
    /// out, and no two menu rows may share a modified key whatever their scope.
    public static func menu(in scope: Scope, dayFace: Bool = false) -> [Command] {
        all(in: scope, dayFace: dayFace).filter { !$0.inPlace && $0.menu == .commands }
    }

    /// The rows the Mac lists in the File menu on a face.
    public static func fileMenu(dayFace: Bool) -> [Command] {
        all.filter { $0.face.works(onDay: dayFace) && !$0.inPlace && $0.menu == .file }
    }

    /// The scopes with a menu row on a face, in the table's order.
    public static func menuScopes(dayFace: Bool = false) -> [Scope] {
        Scope.allCases.filter { !menu(in: $0, dayFace: dayFace).isEmpty }
    }
}
