#if canImport(SwiftUI)
import Foundation

// MARK: a listing's files, from their menu

extension BudStore {
    /// Renames a file of a listing on disk, keeping its extension when the name has none, and
    /// offers to give it its old name back. A name the folder already has keeps the old one and
    /// says so. Returns whether it was renamed.
    @discardableResult
    public func renameFile(_ path: String, to name: String) -> Bool {
        guard let root = vaultFolder else { return false }
        let old = Self.fileName(path)
        do {
            let new = try VaultFiles.rename(path, to: name, in: root)
            filesChanged += 1
            toasts.show(Undoable(message: "Renamed to “\(Self.fileName(new))”", systemImage: "pencil") { [weak self] in
                Task { @MainActor in self?.putFile(new, back: path) }
            })
            return true
        } catch VaultFiles.Failure.sameName {
            return false
        } catch VaultFiles.Failure.taken(let target) {
            toasts.show(Undoable(message: "“\(Self.fileName(target))” is already there", systemImage: "exclamationmark.triangle"))
        } catch {
            toasts.show(Undoable(message: "Could not rename “\(old)”", systemImage: "exclamationmark.triangle"))
        }
        return false
    }

    /// Moves a file of a listing into the folder of `parent` on disk, under the next free name
    /// when its own is taken, and offers to put it back. Returns whether it moved.
    @discardableResult
    public func moveFile(_ path: String, into parent: UUID) -> Bool {
        guard let root = vaultFolder else { return false }
        guard let folder = folderURL(of: parent) else {
            toasts.show(Undoable(message: "Still saving. Try again in a moment", systemImage: "clock"))
            return false
        }
        let name = Self.fileName(path)
        do {
            let new = try VaultFiles.move(path, into: folder, in: root)
            filesChanged += 1
            toasts.show(Undoable(message: "Moved \(name) to \(tree.title(of: parent))") { [weak self] in
                Task { @MainActor in self?.putFile(new, back: path) }
            })
            return true
        } catch VaultFiles.Failure.alreadyThere {
            toasts.show(Undoable(message: "“\(name)” is already in \(tree.title(of: parent))", systemImage: "exclamationmark.triangle"))
            return false
        } catch {
            toasts.show(Undoable(message: "Could not move “\(name)”", systemImage: "exclamationmark.triangle"))
            return false
        }
    }

    /// Trashes a file of a listing and offers to take it back: on the Mac to the system's Trash,
    /// elsewhere to the vault's own `.trash`, beside the buds trashed there.
    public func trashFile(_ path: String) {
        guard let root = vaultFolder else { return }
        let name = Self.fileName(path)
        do {
            #if os(macOS)
            var resulting: NSURL?
            try FileManager.default.trashItem(at: root.appendingPathComponent(path), resultingItemURL: &resulting)
            let trashed = resulting.map { $0 as URL }
            filesChanged += 1
            toasts.show(Undoable(message: "Trashed \(name)") { [weak self] in
                Task { @MainActor in
                    guard let self else { return }
                    do {
                        guard let trashed else { throw VaultFiles.Failure.missing(path) }
                        let back = root.appendingPathComponent(path)
                        guard !FileManager.default.fileExists(atPath: back.path) else { throw VaultFiles.Failure.taken(path) }
                        try FileManager.default.createDirectory(at: back.deletingLastPathComponent(), withIntermediateDirectories: true)
                        try FileManager.default.moveItem(at: trashed, to: back)
                        self.filesChanged += 1
                    } catch {
                        self.couldNotPutBack(path)
                    }
                }
            })
            #else
            let trashed = try VaultFiles.trash(path, in: root)
            filesChanged += 1
            toasts.show(Undoable(message: "Trashed \(name)") { [weak self] in
                Task { @MainActor in self?.putFile(trashed, back: path) }
            })
            #endif
        } catch {
            toasts.show(Undoable(message: "Could not trash “\(name)”", systemImage: "exclamationmark.triangle"))
        }
    }

    /// Undo of a rename, a move or a trash: the file goes back where it was, if nothing has
    /// taken its place.
    private func putFile(_ path: String, back target: String) {
        guard let root = vaultFolder else { return couldNotPutBack(target) }
        do {
            try VaultFiles.move(path, to: target, in: root)
            filesChanged += 1
        } catch {
            couldNotPutBack(target)
        }
    }

    private func couldNotPutBack(_ path: String) {
        toasts.show(Undoable(message: "Could not put back “\(Self.fileName(path))”", systemImage: "exclamationmark.triangle"))
    }

    private static func fileName(_ path: String) -> String {
        (path as NSString).lastPathComponent
    }
}
#endif
