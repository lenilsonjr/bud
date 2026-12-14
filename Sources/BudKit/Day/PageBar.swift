#if canImport(SwiftUI) && !os(tvOS)
import SwiftUI

/// The bar across the top of every page of the day face: where the page is on the left, the
/// crumbs to it or its name; on the right what the page puts there, as a document's "Saved",
/// then the rail's toggle with the rail's day and its key. Under it the page, and the rail at
/// its right while it is open. What leaves the rail in hand is drawn over both.
struct PageBar<Content: View>: View {
    @ObservedObject var store: BudStore
    @ViewBuilder let content: () -> Content
    @Environment(\.keys) private var keys
    /// What the page asks the bar to show before the toggle.
    @State private var notes: [PageBarNote] = []
    /// What the rail has in hand, drawn over the page.
    @State private var carry: RailCarry?

    /// How tall the bar is. On the Mac it runs from the window's top edge, the window's controls
    /// inside its height at the sidebar's left, as the window hides its title bar.
    static var height: CGFloat {
        #if os(macOS)
        return 44
        #else
        return 56
        #endif
    }

    /// Whether the rail may sit beside the page: on the Mac where the page keeps its room; the
    /// iPad lays it over the page.
    static var railBeside: Bool {
        #if os(macOS)
        return true
        #else
        return false
        #endif
    }

    var body: some View {
        VStack(spacing: 0) {
            bar
            GeometryReader { geo in
                let beside = Self.railBeside && Rail.fitsBeside(pageWidth: geo.size.width)
                let over = store.railOpen && !beside
                // Only where the rail always lies over the page, the iPad: on a narrow Mac
                // window a click in the page is meant for the page.
                let tapCloses = over && !Self.railBeside
                HStack(spacing: 0) {
                    content()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        // On the iPad a tap on the page closes the rail lying over it, and
                        // still reaches the page, so a row held there still drags onto it.
                        .simultaneousGesture(TapGesture().onEnded { store.railOpen = false }, including: tapCloses ? .all : .subviews)
                    if store.railOpen && beside { rail }
                }
                // Where the page would lose its room, and always on the iPad, the rail lies
                // over it from the right edge instead.
                .overlay(alignment: .trailing) {
                    if over {
                        rail.shadow(color: Theme.shadowStrong, radius: 16, x: -4)
                            .transition(.move(edge: .trailing))
                    }
                }
                .animation(.easeOut(duration: 0.2), value: over)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .environment(\.inPageBar, true)
        .onPreferenceChange(PageBarNotes.self) { notes = $0 }
        .coordinateSpace(name: Rail.pageSpace)
        .overlay(alignment: .topLeading) { carried }
    }

    private var rail: some View {
        RailView(store: store) { carry = $0 }
            .frame(width: Rail.width)
            .frame(maxHeight: .infinity, alignment: .top)
            .overlay(alignment: .leading) { Theme.line.frame(width: 1) }
    }

    private var bar: some View {
        HStack(spacing: 16) {
            crumbs
            Spacer(minLength: 16)
            ForEach(notes) { note in note.view }
            RailToggle(store: store, key: keys.key(for: .toggleRail))
        }
        .padding(.horizontal, 24)
        .frame(height: Self.height)
        .frame(maxWidth: .infinity)
        #if os(macOS)
        // Where the title bar would be: the bar moves the window.
        .windowGrip()
        #endif
        .background(Theme.canvas)
        .overlay(alignment: .bottom) { Theme.line.frame(height: 1) }
    }

    /// The crumbs to the page: each place above it a button that opens it, the page itself last.
    private var crumbs: some View {
        let trail = PageCrumb.trail(store)
        return HStack(spacing: 8) {
            ForEach(Array(trail.enumerated()), id: \.offset) { index, crumb in
                if index > 0 {
                    Image(systemName: "chevron.right").imageScale(.small).foregroundStyle(Theme.text3)
                }
                if index == trail.count - 1 {
                    // The page's name sets the bar's line, which the sidebar's mark sits on.
                    Text(crumb.name)
                        .textRole(.body)
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                        .alignmentGuide(.pageBarLine) { $0[.firstTextBaseline] }
                } else {
                    Button(crumb.name) { if let id = crumb.id { store.openAsFile(id) } }
                        .buttonStyle(.plain)
                        .textRole(.body)
                        .foregroundStyle(Theme.text2)
                        .lineLimit(1)
                        .disabled(crumb.id == nil)
                }
            }
        }
    }

    /// A block carried off the rail under the pointer, and the hint beside it.
    @ViewBuilder private var carried: some View {
        if let carry {
            ZStack(alignment: .topLeading) {
                if let entry = carry.entry {
                    ColumnBlock(entry: entry)
                        .frame(width: 220, height: 44)
                        .position(x: carry.point.x, y: carry.point.y)
                }
                if let hint = carry.hint {
                    RailHint(text: hint)
                        .fixedSize()
                        // Under a block in hand; to the left of a to-do over the rail.
                        .position(x: carry.point.x - (carry.entry == nil ? 130 : 0), y: carry.point.y + (carry.entry == nil ? 30 : 44))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .allowsHitTesting(false)
        }
    }
}

/// One step of the page bar's crumbs: a place that opens when it has an id, or a name alone.
struct PageCrumb: Equatable {
    var id: UUID?
    var name: String

    /// The crumbs to what the window shows: the row's name, the places down to an area's page
    /// or the project over a row, or the name of a page with no row.
    @MainActor
    static func trail(_ store: BudStore) -> [PageCrumb] {
        let tree = store.tree
        func places(to id: UUID) -> [PageCrumb] {
            AreaListing.crumbs(id, in: tree).compactMap { step in tree.bud(step).map { PageCrumb(id: step, name: AreaRow($0).name) } }
        }
        if let project = store.project, tree.bud(project) != nil { return places(to: project) }
        switch store.opened {
        case .today: return [PageCrumb(name: "Today")]
        case .inbox: return [PageCrumb(name: "Inbox")]
        case .calendar: return [PageCrumb(name: "Calendar")]
        case .projects: return [PageCrumb(name: "Projects")]
        case .archive:
            return [PageCrumb(name: "Archive")] + (store.page.flatMap { id in tree.bud(id).map { [PageCrumb(id: id, name: AreaRow($0).name)] } } ?? [])
        case .area(let area):
            return places(to: store.page ?? area)
        case nil:
            if let place = store.place { return [PageCrumb(name: place.rawValue)] }
            if let lens = store.lens { return [PageCrumb(name: lens.rawValue)] }
            if let id = store.savedLens, let lens = store.saved(id) { return [PageCrumb(name: lens.name)] }
            return [PageCrumb(name: tree.title(of: store.center))]
        }
    }
}

/// The rail's toggle: the calendar glyph, the rail's day as "Mon 30", and the key. Lit while
/// the rail is open.
struct RailToggle: View {
    @ObservedObject var store: BudStore
    let key: Key

    var body: some View {
        let open = store.railOpen
        let shape = RoundedRectangle(cornerRadius: Radius.button, style: .continuous)
        Button { store.railOpen.toggle() } label: {
            HStack(spacing: 8) {
                Image(systemName: "calendar")
                Text(Rail.toggleLabel(store.railDay, calendar: store.calendar))
                    .textRole(.label)
                Keycap(key)
            }
            .foregroundStyle(open ? Theme.leaf : Theme.text2)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Theme.raised, in: shape)
            .overlay(shape.stroke(open ? Theme.leaf : Theme.lineStrong, lineWidth: 1))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .help(open ? "Hide the calendar" : "Show the calendar")
        .accessibilityLabel("Calendar, \(Rail.title(store.railDay, calendar: store.calendar))")
        .accessibilityAddTraits(open ? .isSelected : [])
        .accessibilityIdentifier("rail-toggle")
    }
}

/// The hint beside the pointer while something is in hand over or off the rail.
struct RailHint: View {
    let text: String
    var symbol = "calendar"

    var body: some View {
        Label(text, systemImage: symbol)
            .textRole(.label)
            .foregroundStyle(Theme.hubInk)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Theme.hub, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
    }
}

/// A short note a page puts in the page bar before the rail's toggle, as a document's "Saved"
/// or "Click to edit", drawn as the page drew it.
struct PageBarNote: Equatable, Identifiable {
    var id: String { text }
    var text: String

    var view: some View {
        Text(text)
            .textRole(.label)
            .foregroundStyle(Theme.text3)
            .accessibilityIdentifier("page-bar-state")
    }
}

/// The notes the page puts in the page bar, in its order.
struct PageBarNotes: PreferenceKey {
    static var defaultValue: [PageBarNote] { [] }
    static func reduce(value: inout [PageBarNote], nextValue: () -> [PageBarNote]) { value += nextValue() }
}

private struct InPageBarKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Whether the page is drawn under the page bar, which shows what it puts in its trailing
    /// slot.
    var inPageBar: Bool {
        get { self[InPageBarKey.self] }
        set { self[InPageBarKey.self] = newValue }
    }
}

#if os(macOS)
/// The window's grip under a bar, so a drag there moves the window. A still picture leaves it
/// out: it cannot draw an AppKit view and would mark the bar in its place.
private struct WindowGrip: ViewModifier {
    @Environment(\.stillPicture) private var still

    func body(content: Content) -> some View {
        content.background { if !still { WindowDragArea() } }
    }
}

extension View {
    /// Lets a drag on this view move the window, as the title bar it stands in for would.
    func windowGrip() -> some View {
        modifier(WindowGrip())
    }
}
#endif

extension View {
    /// Puts `notes` in the page bar over this page, before the rail's toggle.
    func pageBarNotes(_ notes: [PageBarNote]) -> some View {
        preference(key: PageBarNotes.self, value: notes)
    }
}
#endif
