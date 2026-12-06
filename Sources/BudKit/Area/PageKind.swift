import Foundation

/// The page a bud opens as: an area's or a folder's listing, a project's page, or a document.
public enum PageKind: Hashable, Sendable {
    case area
    case folder
    case project
    case document

    /// What `id` opens as: an open bud right under the root is an area; a to-do with to-dos
    /// inside is a project, as its listing row says; then a folder; anything else a document.
    /// Nil for a bud the tree does not hold.
    public static func of(
        _ id: UUID, in tree: Tree, isFolder: (UUID) -> Bool, isProject: (UUID) -> Bool
    ) -> PageKind? {
        guard let bud = tree.bud(id), id != rootID else { return nil }
        if bud.parent == rootID, !bud.isDone { return .area }
        if isProject(id) { return .project }
        if isFolder(id) { return .folder }
        return .document
    }
}
