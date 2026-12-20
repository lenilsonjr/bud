import Foundation

/// The page a bud opens as: an area's or a folder's listing, a project's page, or a document.
public enum PageKind: Hashable, Sendable {
    case area
    case folder
    case project
    case document

    /// What `id` opens as on its own page. Right under the root, an open to-do is a project
    /// and an open note an area, as `SidebarItem.isArea` tells one, or else a loose note's
    /// document; `madeArea` says which were made as areas this session. Below it a folder; then
    /// a to-do with to-dos inside is a project; anything else a document. Nil for the root and
    /// for a bud the tree does not hold. The sidebar's pages, the iPhone's pushed pages and
    /// `BudStore.rename(page:)` all route by it.
    public static func of(
        _ id: UUID, in tree: Tree, isFolder: (UUID) -> Bool, isProject: (UUID) -> Bool,
        madeArea: (UUID) -> Bool = { _ in false }
    ) -> PageKind? {
        guard let bud = tree.bud(id), id != rootID else { return nil }
        if bud.parent == rootID, !bud.isDone {
            if bud.isTodo { return .project }
            return SidebarItem.isArea(bud, in: tree, made: madeArea(id) ? [id] : []) ? .area : .document
        }
        if isFolder(id) { return .folder }
        if isProject(id) { return .project }
        return .document
    }

    /// The symbol a row or a head of this kind wears when it has no emoji to show: an area's
    /// grid, apart from a folder's folder. `BudMark` is what rows ask.
    public var symbol: String {
        switch self {
        case .area: return "square.grid.2x2"
        case .folder: return "folder"
        case .project: return "checkmark.square"
        case .document: return "doc.text"
        }
    }
}
