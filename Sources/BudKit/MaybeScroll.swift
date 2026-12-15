#if canImport(SwiftUI) && !os(tvOS)
import SwiftUI

/// Whether views are being drawn to a still picture. The picture renderer draws nothing inside a
/// `ScrollView`, so lists lay out flat when this is set.
struct StillPictureKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var stillPicture: Bool {
        get { self[StillPictureKey.self] }
        set { self[StillPictureKey.self] = newValue }
    }

    /// A phone-width window: the bar, Files and the palette lay out for one hand. Set from the
    /// size class on iOS, and by a picture that wants the phone layout.
    var compact: Bool {
        get { self[CompactKey.self] }
        set { self[CompactKey.self] = newValue }
    }
}

/// The card a still picture lights, since a picture has no pointer to light one.
struct StillLitKey: EnvironmentKey {
    static let defaultValue: UUID? = nil
}

extension EnvironmentValues {
    var stillLit: UUID? {
        get { self[StillLitKey.self] }
        set { self[StillLitKey.self] = newValue }
    }
}

private struct CompactKey: EnvironmentKey {
    static let defaultValue = false
}

/// Whether a still picture shows the page in its editor, since a picture has no click to open it.
struct StillEditingKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var stillEditing: Bool {
        get { self[StillEditingKey.self] }
        set { self[StillEditingKey.self] = newValue }
    }
}

extension EnvironmentValues {
    /// Opens Go anywhere from wherever a gesture asks for it; the root view sets it.
    var goAnywhere: () -> Void {
        get { self[GoAnywhereKey.self] }
        set { self[GoAnywhereKey.self] = newValue }
    }
}

private struct GoAnywhereKey: EnvironmentKey {
    static let defaultValue: () -> Void = {}
}

/// A column whose rows are built as they scroll into view, for a long listing. A still picture
/// has no scrolling, so it lays the rows out at once in a plain stack and draws as before.
struct MaybeLazyVStack<Content: View>: View {
    @Environment(\.stillPicture) private var still
    var alignment: HorizontalAlignment = .center
    var spacing: CGFloat? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        if still {
            VStack(alignment: alignment, spacing: spacing, content: content)
        } else {
            LazyVStack(alignment: alignment, spacing: spacing, content: content)
        }
    }
}

/// A vertical scroll view in the app; a plain column in a still picture.
struct MaybeScroll<Content: View>: View {
    @Environment(\.stillPicture) private var still
    @ViewBuilder let content: () -> Content

    var body: some View {
        if still {
            content().frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            ScrollView { content() }
        }
    }
}
#endif

#if canImport(SwiftUI) && !os(tvOS)
/// A drop target for a bud dragged by its id. The picture renderer cannot draw a drop
/// destination, so it is left off in a still picture.
struct BudDrop: ViewModifier {
    @Environment(\.stillPicture) private var still
    /// Says while a bud hovers over the target, when it wants to know.
    var onTarget: ((Bool) -> Void)? = nil
    let onDrop: (UUID) -> Bool

    func body(content: Content) -> some View {
        if still {
            content
        } else {
            content.dropDestination(for: String.self) { items, _ in
                guard let id = items.first.flatMap(UUID.init(uuidString:)) else { return false }
                return onDrop(id)
            } isTargeted: { onTarget?($0) }
        }
    }
}

extension View {
    /// Accepts a dragged bud and hands over its id; `onTarget` says while one hovers.
    func budDrop(onTarget: ((Bool) -> Void)? = nil, _ onDrop: @escaping (UUID) -> Bool) -> some View {
        modifier(BudDrop(onTarget: onTarget, onDrop: onDrop))
    }

    /// Accepts a dragged bud as `budDrop` does, and lights itself while one hovers: the leaf's
    /// soft ground and a dashed leaf line, as a board column's drop slot draws. With `accepts`,
    /// a bud it turns down shows the forbidden cursor and no light.
    func budDropTarget(
        cornerRadius: CGFloat = Radius.sm, accepts: (@MainActor (UUID) -> Bool)? = nil, _ onDrop: @escaping (UUID) -> Bool
    ) -> some View {
        modifier(LitBudDrop(cornerRadius: cornerRadius, accepts: accepts, onDrop: onDrop))
    }

    /// Lets a to-do, a file or a card be dragged by its id, to a list, a folder, a column or a
    /// place in the sidebar.
    func budDraggable(_ id: UUID) -> some View {
        modifier(BudDraggable(text: id.uuidString))
    }

    /// Lets a row be dragged by a text of its own, as a file's address.
    func textDraggable(_ text: String) -> some View {
        modifier(BudDraggable(text: text))
    }
}

/// A drop target that lights while a bud hovers over it.
struct LitBudDrop: ViewModifier {
    var cornerRadius: CGFloat
    var accepts: (@MainActor (UUID) -> Bool)? = nil
    let onDrop: (UUID) -> Bool
    @State private var targeted = false

    func body(content: Content) -> some View {
        let lit = content
            // The ground under the content, the line above it, so a lit ground of its own (a
            // selected row) still shows the line.
            .background { DropHighlight(on: targeted, cornerRadius: cornerRadius) }
            .overlay { DropHighlight(on: targeted, cornerRadius: cornerRadius, filled: false) }
        if let accepts {
            lit.modifier(CheckedBudDrop(accepts: accepts, onTarget: { if targeted != $0 { targeted = $0 } }, onDrop: onDrop))
        } else {
            lit.budDrop(onTarget: { targeted = $0 }, onDrop)
        }
    }
}

/// The light a drop target shows while a bud hovers over it.
struct DropHighlight: View {
    let on: Bool
    var cornerRadius: CGFloat = Radius.sm
    /// Draws the soft ground under the line; false draws the line alone.
    var filled = true

    var body: some View {
        if on {
            let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            shape
                .fill(filled ? Theme.leafSoft : Color.clear)
                .overlay(shape.strokeBorder(Theme.leafLine, style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
                .allowsHitTesting(false)
        }
    }
}

/// A bud that can be dragged by its id, or a file by its address. The picture renderer has no
/// pointer, so a still picture leaves the drag off.
struct BudDraggable: ViewModifier {
    @Environment(\.stillPicture) private var still
    let text: String

    func body(content: Content) -> some View {
        if still {
            content
        } else {
            content.draggable(text)
        }
    }
}
#endif
