import Foundation

/// The page a bud opens as: an area's or a folder's listing, a project's page, or a document.
public enum PageKind: Hashable, Sendable {
    case area
    case folder
    case project
    case document

    /// What `id` opens as on its own page: an open bud right under the root is an area; then a
    /// folder; then a to-do with to-dos inside is a project; anything else a document. Nil for
    /// the root and for a bud the tree does not hold. The sidebar's pages, the iPhone's pushed
    /// pages and `BudStore.rename(page:)` all route by it.
    public static func of(
        _ id: UUID, in tree: Tree, isFolder: (UUID) -> Bool, isProject: (UUID) -> Bool
    ) -> PageKind? {
        guard let bud = tree.bud(id), id != rootID else { return nil }
        if bud.parent == rootID, !bud.isDone { return .area }
        if isFolder(id) { return .folder }
        if isProject(id) { return .project }
        return .document
    }

    /// The symbol a row of this kind wears when it has no emoji to show.
    public var symbol: String {
        switch self {
        case .area, .folder: return "folder"
        case .project: return "checklist"
        case .document: return "doc.text"
        }
    }
}
