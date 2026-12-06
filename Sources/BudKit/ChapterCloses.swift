import Foundation

/// The close each finished chapter carries, the day it went into the Archive and the area it
/// left, kept across the changes that take it out and put it back: a chapter reopened, or moved
/// off the top level, gives its close up here, and the same chapter closed again, or moved back,
/// gets it back, so every Undo restores the day and the area it had.
public struct ChapterCloses: Equatable, Sendable {
    /// A chapter's close: the day and the area it left.
    public struct Close: Equatable, Sendable {
        public var closed: Date?
        public var area: UUID?

        public init(closed: Date?, area: UUID?) {
            self.closed = closed
            self.area = area
        }
    }

    private var lifted: [UUID: Close] = [:]

    public init() {}

    /// Takes the close off a bud that leaves the Archive and keeps it. Returns whether the bud
    /// changed.
    @discardableResult
    public mutating func lift(_ id: UUID, in tree: inout Tree) -> Bool {
        guard let bud = tree.bud(id), bud.closed != nil || bud.closedFrom != nil else { return false }
        lifted[id] = Close(closed: bud.closed, area: bud.closedFrom)
        tree.setClosed(id, nil, from: nil)
        return true
    }

    /// Gives a bud that becomes a finished chapter its close: the one taken off it before, else
    /// the one it still carries, else `fresh`. With `renew`, as filing in the Archive does, it is
    /// `fresh` whatever came before. Returns whether the bud changed.
    @discardableResult
    public mutating func land(_ id: UUID, in tree: inout Tree, fresh: Close, renew: Bool = false) -> Bool {
        guard let bud = tree.bud(id) else { return false }
        let kept = lifted.removeValue(forKey: id)
        let carried = bud.closed != nil || bud.closedFrom != nil ? Close(closed: bud.closed, area: bud.closedFrom) : nil
        let close = renew ? fresh : (kept ?? carried ?? fresh)
        guard bud.closed != close.closed || bud.closedFrom != close.area else { return false }
        tree.setClosed(id, close.closed, from: close.area)
        return true
    }
}
