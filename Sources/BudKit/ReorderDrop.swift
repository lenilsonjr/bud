#if canImport(SwiftUI) && !os(tvOS)
import SwiftUI
import UniformTypeIdentifiers

/// A row that takes a drag of one of its section's rows, and draws the line where it would land:
/// above the row over its upper part, below it over its lower part. Dropped there, the store
/// writes the level's new sequence. A row that holds things, `into`, still takes a bud dropped
/// over its middle, or any bud from outside the section, and moves it inside, lighting while one
/// hovers there; a sibling of `section` only when `siblingsInto`. On a row that holds nothing a
/// bud from outside moves into `page`, the folder the row is listed in, as a drop on the page
/// would. Whatever none of these takes shows the forbidden cursor. Left off in a still picture,
/// which cannot draw a drop destination.
struct ReorderDrop: ViewModifier {
    @Environment(\.stillPicture) private var still
    @Environment(\.stillDropLine) private var stillLine
    let row: UUID
    /// The rows the drag moves among, in the order shown.
    let section: [UUID]
    let store: BudStore
    var into: UUID? = nil
    var siblingsInto = true
    var page: UUID? = nil
    /// Says while a bud hovers to go inside the row.
    var onTarget: ((Bool) -> Void)? = nil

    @State private var line: DropLine?
    @State private var height: CGFloat = 0
    /// The bud in hand, once read, and which hover it was read for.
    @State private var held = DropHold()

    func body(content: Content) -> some View {
        if still {
            let shown = stillLine?.row == row ? stillLine?.edge : nil
            content.overlay(alignment: shown?.alignment ?? .top) { if let shown { DropLineView(edge: shown) } }
        } else {
            content
                .background(GeometryReader { geo in
                    Color.clear
                        .onAppear { height = geo.size.height }
                        .onChange(of: geo.size.height) { _, now in height = now }
                })
                .overlay(alignment: line?.alignment ?? .top) { if let line { DropLineView(edge: line) } }
                .onDrop(of: [.text], delegate: Delegate(drop: self, line: $line, held: $held))
        }
    }

    /// Where a bud over the row lands: in a gap of the section, inside the row, or in the page.
    enum Landing: Equatable {
        case gap(Int)
        case inside(UUID)
        case page(UUID)
    }

    /// Where `bud`, `y` points down the row, lands; nil where nothing takes it.
    @MainActor func landing(of bud: UUID, y: CGFloat) -> Landing? {
        guard let index = section.firstIndex(of: row) else { return nil }
        if let from = section.firstIndex(of: bud) {
            if bud == row { return nil }
            if let into, siblingsInto, y > height * 0.25, y < height * 0.75 { return takes(bud, into) ? .inside(into) : nil }
            let gap = DragOrder.gap(over: index, y: Double(y), height: Double(height))
            return DragOrder.stays(from, at: gap) ? nil : .gap(gap)
        }
        if let into { return takes(bud, into) ? .inside(into) : nil }
        if let page, takes(bud, page) { return .page(page) }
        return nil
    }

    /// Whether `place` takes `bud` inside it, as the store's drop says: not where it is already,
    /// not under itself, never an area.
    @MainActor private func takes(_ bud: UUID, _ place: UUID) -> Bool {
        store.takes(bud, into: place)
    }

    @MainActor func land(_ bud: UUID, _ landing: Landing) -> Bool {
        switch landing {
        case .gap(let gap): return store.drop(bud, at: gap, in: section)
        case .inside(let place), .page(let place): return store.land(bud, on: .into(place))
        }
    }

    private struct Delegate: DropDelegate {
        let drop: ReorderDrop
        @Binding var line: DropLine?
        @Binding var held: DropHold

        func validateDrop(info: DropInfo) -> Bool { DropHold.validates(info) }

        func dropEntered(info: DropInfo) {
            let y = info.location.y
            let hover = held.enter()
            DropHold.read(info) { id in
                // A read that lands after the bud left the row is for no hover.
                guard held.take(id, for: hover) else { return }
                show(drop.landing(of: id, y: y))
            }
        }

        func dropUpdated(info: DropInfo) -> DropProposal? {
            guard let bud = held.bud else { return DropProposal(operation: .move) }
            let y = info.location.y
            let landing = MainActor.assumeIsolated { drop.landing(of: bud, y: y) }
            show(landing)
            return DropProposal(operation: landing == nil ? .forbidden : .move)
        }

        func dropExited(info: DropInfo) {
            held.leave()
            show(nil)
        }

        func performDrop(info: DropInfo) -> Bool {
            let y = info.location.y
            let bud = held.bud
            held.leave()
            show(nil)
            if let bud {
                return MainActor.assumeIsolated {
                    guard let landing = drop.landing(of: bud, y: y) else { return false }
                    return drop.land(bud, landing)
                }
            }
            // Not read while it hovered: read it now and land it once it is.
            DropHold.read(info) { id in
                guard let landing = drop.landing(of: id, y: y) else { return }
                _ = drop.land(id, landing)
            }
            return true
        }

        private func show(_ landing: Landing?) {
            let wanted: DropLine?
            switch landing {
            case .gap(let gap)?:
                let index = drop.section.firstIndex(of: drop.row) ?? 0
                wanted = gap <= index ? .above : .below
            default:
                wanted = nil
            }
            if line != wanted { line = wanted }
            if case .inside? = landing { drop.onTarget?(true) } else { drop.onTarget?(false) }
        }
    }
}

extension DropHold {
    /// A bud's id comes as text; a file from outside is the page's to take.
    static func validates(_ info: DropInfo) -> Bool {
        info.hasItemsConforming(to: [.text]) && !info.hasItemsConforming(to: [.fileURL])
    }

    /// Reads the bud's id a drag carries, on the main actor; nothing for any other text.
    static func read(_ info: DropInfo, _ then: @escaping @MainActor (UUID) -> Void) {
        guard let provider = info.itemProviders(for: [.text]).first else { return }
        _ = provider.loadObject(ofClass: NSString.self) { object, _ in
            guard let text = object as? NSString,
                  let id = UUID(uuidString: (text as String).trimmingCharacters(in: .whitespacesAndNewlines)) else { return }
            Task { @MainActor in then(id) }
        }
    }
}

/// A drop target for a bud that says before the drop whether it takes it: one it turns down
/// shows the forbidden cursor and no light. `onTarget` says while one it takes hovers.
struct CheckedBudDrop: ViewModifier {
    @Environment(\.stillPicture) private var still
    let accepts: @MainActor (UUID) -> Bool
    var onTarget: ((Bool) -> Void)? = nil
    let onDrop: (UUID) -> Bool
    @State private var held = DropHold()

    func body(content: Content) -> some View {
        if still {
            content
        } else {
            content.onDrop(of: [.text], delegate: Delegate(drop: self, held: $held))
        }
    }

    private struct Delegate: DropDelegate {
        let drop: CheckedBudDrop
        @Binding var held: DropHold

        func validateDrop(info: DropInfo) -> Bool { DropHold.validates(info) }

        func dropEntered(info: DropInfo) {
            let hover = held.enter()
            DropHold.read(info) { id in
                guard held.take(id, for: hover) else { return }
                drop.onTarget?(drop.accepts(id))
            }
        }

        func dropUpdated(info: DropInfo) -> DropProposal? {
            guard let bud = held.bud else { return DropProposal(operation: .move) }
            let takes = MainActor.assumeIsolated { drop.accepts(bud) }
            return DropProposal(operation: takes ? .move : .forbidden)
        }

        func dropExited(info: DropInfo) {
            held.leave()
            drop.onTarget?(false)
        }

        func performDrop(info: DropInfo) -> Bool {
            let bud = held.bud
            held.leave()
            drop.onTarget?(false)
            if let bud {
                return MainActor.assumeIsolated { drop.accepts(bud) && drop.onDrop(bud) }
            }
            DropHold.read(info) { id in
                if drop.accepts(id) { _ = drop.onDrop(id) }
            }
            return true
        }
    }
}

/// Which side of a row the drop line is on.
enum DropLine: Equatable {
    case above, below

    var alignment: Alignment { self == .above ? .top : .bottom }
}

/// The line a drop would land on: the leaf's colour across the row's edge.
struct DropLineView: View {
    let edge: DropLine

    var body: some View {
        Capsule()
            .fill(Theme.leaf)
            .frame(height: 2)
            .offset(y: edge == .above ? -1 : 1)
            .allowsHitTesting(false)
    }
}

/// The drop line a still picture shows on a row, since a picture has no pointer to drag one with.
struct StillDropLine: Equatable {
    var row: UUID
    var edge: DropLine
}

private struct StillDropLineKey: EnvironmentKey {
    static let defaultValue: StillDropLine? = nil
}

extension EnvironmentValues {
    var stillDropLine: StillDropLine? {
        get { self[StillDropLineKey.self] }
        set { self[StillDropLineKey.self] = newValue }
    }
}

extension View {
    /// Lets the row take a drag of one of `section`'s rows and reorder the level, and, for a row
    /// that holds things, a bud dropped inside it. See `ReorderDrop`.
    func reorderDrop(
        _ row: UUID, in section: [UUID], store: BudStore, into: UUID? = nil, siblingsInto: Bool = true,
        page: UUID? = nil, onTarget: ((Bool) -> Void)? = nil
    ) -> some View {
        modifier(ReorderDrop(
            row: row, section: section, store: store, into: into, siblingsInto: siblingsInto, page: page,
            onTarget: onTarget))
    }
}
#endif
