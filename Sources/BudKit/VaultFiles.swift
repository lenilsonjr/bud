import Foundation

/// The files of an area's listing that are not buds, renamed, moved and trashed on disk under
/// the vault's folder. Every path is relative to the vault's folder, as the listing gives it;
/// the vault's watch reads each change back.
public enum VaultFiles {
    public enum Failure: Error, Equatable, Sendable {
        /// The name is empty, or not a file's name.
        case badName
        /// The name is the one the file has: nothing to do.
        case sameName
        /// Something already has that name.
        case taken(String)
        /// The file is not where the listing said.
        case missing(String)
        /// The file is in that folder already.
        case alreadyThere(String)
    }

    /// The name a file takes when it is renamed to `name`: typed without its extension, it keeps
    /// its own, so a dot inside a name ("Issue 2.5") is no extension unless it is the file's own
    /// or one the system knows. Nil for an empty name, one that names a folder path or a hidden
    /// file, or the name it has.
    public static func renamed(_ path: String, to name: String) -> String? {
        try? checked(path, to: name)
    }

    /// `renamed`, saying why a name is refused: `sameName` for the name it has, `badName` for one
    /// no file can take.
    static func checked(_ path: String, to name: String) throws -> String {
        let typed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty, !typed.contains("/"), !typed.hasPrefix(".") else { throw Failure.badName }
        let old = (path as NSString).lastPathComponent
        let ext = (old as NSString).pathExtension
        let typedExt = (typed as NSString).pathExtension.lowercased()
        let keepsTyped = ext.isEmpty || typedExt == ext.lowercased() || knownExtensions.contains(typedExt)
        let new = keepsTyped ? typed : "\(typed).\(ext)"
        guard new != old else { throw Failure.sameName }
        return new
    }

    /// The extensions a typed name may change a file to: the kinds the listing names, and a few
    /// common documents beside them.
    static let knownExtensions: Set<String> = [
        "pdf", "png", "jpg", "jpeg", "gif", "heic", "webp", "tiff", "svg", "mov", "mp4", "m4v", "mp3", "m4a", "wav",
        "aiff", "txt", "md", "csv", "xlsx", "numbers", "zip", "docx", "pages", "key", "pptx", "json", "html", "rtf",
    ]

    /// The path `path` takes beside itself under the name `name`.
    public static func sibling(_ path: String, named name: String) -> String {
        let folder = (path as NSString).deletingLastPathComponent
        return folder.isEmpty ? name : "\(folder)/\(name)"
    }

    /// Renames the file at `path` under `root` to `name`, as `renamed` reads it. Returns the new
    /// path.
    @discardableResult
    public static func rename(_ path: String, to name: String, in root: URL, files: FileManager = .default) throws -> String {
        let new = try checked(path, to: name)
        let target = sibling(path, named: new)
        try move(path, to: target, in: root, files: files)
        return target
    }

    /// Moves the file at `path` into `folder`, under its own name or the next free one, as a
    /// file dropped from outside lands. Returns its new path; `alreadyThere` when it is in that
    /// folder, or the folder is outside the vault.
    public static func move(_ path: String, into folder: URL, in root: URL, files: FileManager = .default) throws -> String {
        let source = root.appendingPathComponent(path)
        guard files.fileExists(atPath: source.path) else { throw Failure.missing(path) }
        guard let target = AreaListing.destination(for: source, into: folder, exists: { files.fileExists(atPath: $0.path) }),
              let relative = relative(target, to: root) else { throw Failure.alreadyThere(path) }
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        try files.moveItem(at: source, to: target)
        return relative
    }

    /// The buds a file can move into: areas and folders, whose folder on disk holds files. A
    /// to-do, a document or a project is a file of its own, and Everything is the vault's top,
    /// which holds areas, not files.
    public static func targets(_ hits: [SearchHit], isFolder: (UUID) -> Bool) -> [SearchHit] {
        hits.filter { $0.id != rootID && isFolder($0.id) }
    }

    /// Moves the file at `path` to `.trash/<path>` in the vault, beside the buds trashed there,
    /// under the next free name when one is there already. Returns where it went.
    @discardableResult
    public static func trash(_ path: String, in root: URL, files: FileManager = .default) throws -> String {
        let folder = (path as NSString).deletingLastPathComponent
        let trash = root.appendingPathComponent(folder.isEmpty ? trashFolder : "\(trashFolder)/\(folder)")
        return try move(path, into: trash, in: root, files: files)
    }

    /// Moves a file from `path` to `target`, both under `root`: a rename, or Undo of one.
    public static func move(_ path: String, to target: String, in root: URL, files: FileManager = .default) throws {
        let source = root.appendingPathComponent(path), destination = root.appendingPathComponent(target)
        guard files.fileExists(atPath: source.path) else { throw Failure.missing(path) }
        if files.fileExists(atPath: destination.path) {
            // On a volume that ignores case, a rename that changes only the case finds the file
            // itself there; any other file is a clash, on any volume.
            guard target != path, target.lowercased() == path.lowercased(), sameFile(source, destination, files: files) else {
                throw Failure.taken(target)
            }
            // Through a name of its own first, so the volume sees two plain moves.
            let step = source.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).renaming")
            try files.moveItem(at: source, to: step)
            do {
                try files.moveItem(at: step, to: destination)
            } catch {
                try? files.moveItem(at: step, to: source)
                throw error
            }
            return
        }
        try files.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try files.moveItem(at: source, to: destination)
    }

    /// Whether two addresses name one file on disk, as a volume that ignores case makes them.
    static func sameFile(_ a: URL, _ b: URL, files: FileManager) -> Bool {
        func number(_ url: URL) -> String? {
            (try? files.attributesOfItem(atPath: url.path))?[.systemFileNumber].map { "\($0)" }
        }
        guard let one = number(a), let other = number(b) else { return false }
        return one == other
    }

    /// `url`'s path under `root`, nil when it is not under it.
    public static func relative(_ url: URL, to root: URL) -> String? {
        let base = root.standardizedFileURL.path, full = url.standardizedFileURL.path
        guard full.hasPrefix(base + "/") else { return nil }
        return String(full.dropFirst(base.count + 1))
    }

    static let trashFolder = ".trash"
}
