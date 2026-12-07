import Foundation

/// What a row or a head draws before a bud's name: its emoji when it has one, else the symbol of
/// what it opens as; a to-do with nothing inside always its box, ticked once done. Every row and
/// head that marks a bud asks `of(_:kind:)`, so the sidebar, the lists and the pages never
/// disagree.
public enum BudMark: Hashable, Sendable {
    case emoji(String)
    /// A system symbol's name.
    case symbol(String)
    /// A closed to-do: the ticked box, in the accent.
    case done

    /// The mark of `bud`, which opens as `kind` (`BudStore.pageKind`). A closed to-do, a project
    /// too, wears the ticked box; an open to-do with nothing inside, which opens as a document or
    /// has no page, the empty box, whatever emoji it has. Anything else the emoji it shows, its
    /// own or the one its title starts with, else the kind's symbol; nil, a bud with no page,
    /// the document's.
    public static func of(_ bud: Bud, kind: PageKind?) -> BudMark {
        if bud.isTodo, bud.isDone { return .done }
        if bud.isTodo, kind == .document || kind == nil { return .symbol(PageKind.todoSymbol) }
        return of(emoji: AreaRow(bud).emoji, kind: kind ?? .document)
    }

    /// The title a row writes beside `mark`: the name alone when the mark is its emoji, else the
    /// emoji and the name, so a to-do's box does not hide the emoji it has.
    public static func title(of bud: Bud, beside mark: BudMark) -> String {
        let row = AreaRow(bud)
        return mark.emoji == nil ? row.shown : row.name
    }

    /// The mark of a row that already split its emoji from its name.
    public static func of(emoji: String?, kind: PageKind) -> BudMark {
        emoji.map(BudMark.emoji) ?? .symbol(kind.symbol)
    }

    /// The mark of a listing's row: a bud's as `of(emoji:kind:)` gives it, a file's by its
    /// extension, a repository's branch.
    public static func of(_ row: ListingRow) -> BudMark {
        if let kind = row.kind.pageKind { return of(emoji: row.emoji, kind: kind) }
        if row.kind == .repository { return .symbol(PageKind.repositorySymbol) }
        guard case .path(let path) = row.target else { return .symbol(PageKind.symbol(forFile: "")) }
        return .symbol(PageKind.symbol(forFile: (path as NSString).pathExtension))
    }

    public var emoji: String? {
        if case .emoji(let emoji) = self { return emoji }
        return nil
    }

    public var symbol: String? {
        if case .symbol(let symbol) = self { return symbol }
        return nil
    }
}

extension PageKind {
    /// A plain to-do's mark, where a row shows one with no page of its own.
    public static let todoSymbol = "square"
    /// A git repository in a folder's listing.
    public static let repositorySymbol = "arrow.triangle.branch"
    /// A to-do whose body holds a note: the page mark beside its name.
    public static let noteSymbol = "doc.text"

    /// A file's symbol by its extension, the way `AreaListing.kind(ofExtension:)` names it: an
    /// image, a design file, a video, a sound, a sheet, an archive, else a plain page, as a PDF.
    public static func symbol(forFile ext: String) -> String {
        switch AreaListing.kind(ofExtension: ext) {
        case "Image": return "photo"
        case "Design file": return "pencil.tip"
        case "Video": return "film"
        case "Audio": return "waveform"
        case "Text": return "doc.plaintext"
        case "Spreadsheet": return "tablecells"
        case "Archive": return "doc.zipper"
        default: return "doc"
        }
    }
}

extension ListingRow.Kind {
    /// The page a bud's row opens as; nil for a file or a repository, which open none.
    public var pageKind: PageKind? {
        switch self {
        case .folder: return .folder
        case .project: return .project
        case .document: return .document
        case .file, .repository: return nil
        }
    }
}

extension AreaRow {
    /// The area's mark: its emoji, else the area's symbol.
    public var mark: BudMark { BudMark.of(emoji: emoji, kind: .area) }
}

#if canImport(SwiftUI)
import SwiftUI

/// A mark as a row draws it: the emoji as text, the symbol in `tint`. The caller sets the size
/// and the frame. The name beside it is what VoiceOver reads.
struct BudMarkView: View {
    let mark: BudMark
    var tint: Color = Theme.text2

    var body: some View {
        Group {
            switch mark {
            case .emoji(let emoji): Text(emoji)
            case .symbol(let symbol): Image(systemName: symbol).foregroundStyle(tint)
            case .done: Image(systemName: "checkmark.square.fill").foregroundStyle(Theme.leaf)
            }
        }
        .accessibilityHidden(true)
    }
}

extension BudStore {
    /// The mark of `id` as every row and head draws it; nil for a bud the tree does not hold.
    func mark(_ id: UUID) -> BudMark? {
        tree.bud(id).map { BudMark.of($0, kind: pageKind(id)) }
    }
}
#endif
