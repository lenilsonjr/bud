#if canImport(SwiftUI) && os(iOS)
import SwiftUI

/// The iPhone's window: the sidebar's rows as the first screen, and over them the page the Mac
/// shows beside them. What is pushed follows the store: a row, then the folders down to the one
/// open inside an area, then a project over it. Every ask to open something pushes its page,
/// one already open too; Back goes up a folder, then to the row, then to the rows.
struct PhoneDayFace: View {
    @ObservedObject var store: BudStore
    /// Whether the rows show rather than a page over them; the window holds it.
    @Binding var atRows: Bool
    /// Whether the rail's sheet is up, from the calendar glyph in the bar.
    @State private var railShown = false

    /// One pushed page: a row's, a bud's inside it, or one with no row (the Inbox, a lens,
    /// Everything).
    enum Route: Hashable {
        case row(SidebarItem)
        case bud(UUID)
        case elsewhere
    }

    var body: some View {
        NavigationStack(path: Binding(get: { atRows ? [] : Self.path(store) }, set: back)) {
            DaySidebar(store: store)
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(for: Route.self) { route in
                    destination(route)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Theme.canvas.ignoresSafeArea())
                        .navigationTitle(title(route))
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbarBackground(Theme.canvas, for: .navigationBar)
                        .toolbar {
                            // The bar's trailing group: Capture, then Settings, then the
                            // rail's toggle at the end.
                            ToolbarItemGroup(placement: .topBarTrailing) {
                                Button { store.perform(.capture) } label: {
                                    Image(systemName: "plus").foregroundStyle(Theme.text)
                                }
                                .accessibilityLabel("Capture")
                                Button { store.openSettings() } label: {
                                    Image(systemName: "gearshape").foregroundStyle(Theme.text)
                                }
                                .accessibilityLabel("Settings")
                                Button { railShown = true } label: {
                                    Image(systemName: "calendar").foregroundStyle(railShown ? Theme.leaf : Theme.text)
                                }
                                .accessibilityLabel("Calendar, \(Rail.title(store.railDay, calendar: store.calendar))")
                                .accessibilityIdentifier("rail-toggle")
                            }
                        }
                }
        }
        .onChange(of: store.navigations) { _, _ in atRows = false }
        .sheet(isPresented: $railShown) { PhoneRailSheet(store: store) }
    }

    /// What is pushed over the rows for what the store has open.
    static func path(_ store: BudStore) -> [Route] {
        var path: [Route]
        switch store.opened {
        case nil:
            // A page opened from a row, such as an Inbox to-do's, goes back to that row.
            path = (store.backRow.map { [Route.row($0)] } ?? []) + [.elsewhere]
        case .area(let row)?, .project(let row)?:
            path = [.row(store.opened ?? .area(row))]
            if let page = store.page, page != row {
                path += AreaListing.crumbs(page, in: store.tree).drop { $0 != row }.dropFirst().map(Route.bud)
            }
        case .archive?:
            path = [.row(.archive)] + (store.page.map { [Route.bud($0)] } ?? [])
        case let item?:
            path = [.row(item)]
        }
        // A project's own row is its page already.
        if let project = store.project, store.tree.bud(project) != nil, path.last != .bud(project),
           path.last != .row(.project(project)) {
            path.append(.bud(project))
        }
        return path
    }

    /// Back, or a swipe: opens what is left on top, or shows the rows when nothing is.
    private func back(to path: [Route]) {
        guard let last = path.last else {
            atRows = true
            return
        }
        switch last {
        case .row(let item): store.show(item)
        case .bud(let id): store.openAsFile(id)
        // Only a project pushed over it can have left: close it, or the path brings it back.
        case .elsewhere: store.closeProject()
        }
    }

    /// Each route's page by its own case, on top or under a push, so it keeps one view while
    /// a page is pushed over it or popped off it: a row's own page, a bud's, the project open
    /// over them, or the page with no row.
    @ViewBuilder private func destination(_ route: Route) -> some View {
        switch route {
        case .row(let item):
            // An area's or a project's row is its own page; the folders and pages inside it are
            // pushed.
            DayFace.rowPage(for: item, page: Self.ownPage(item), store: store)
        case .bud(let id):
            if id == store.project, store.tree.bud(id) != nil {
                DayFace.projectPage(id, store: store)
            } else {
                switch store.pageKind(id) {
                case .area, .folder: AreaPage(id: id, store: store).id(id)
                case .project, .document, nil: DocumentView(id: id, store: store).id(id)
                }
            }
        case .elsewhere:
            FilesPage(store: store)
        }
    }

    /// The bud a row's own page is: an area's or a project's, none for the others.
    private static func ownPage(_ item: SidebarItem) -> UUID? {
        switch item {
        case .area(let id), .project(let id): return id
        case .today, .inbox, .calendar, .archive: return nil
        }
    }

    /// The bar's title: the row's name, the folder's or the document's, or the page's with no row.
    private func title(_ route: Route) -> String {
        switch route {
        case .row(.today): return "Today"
        case .row(.inbox): return "Inbox"
        case .row(.calendar): return "Calendar"
        case .row(.archive): return "Archive"
        case .row(.area(let id)), .row(.project(let id)), .bud(let id): return store.tree.bud(id).map { AreaRow($0).name } ?? ""
        case .elsewhere:
            if let place = store.place { return place.rawValue }
            if let lens = store.lens { return lens.rawValue }
            if let id = store.savedView, let view = store.view(id) { return view.name }
            if let id = store.savedLens, let lens = store.saved(id) { return lens.name }
            return store.tree.title(of: store.center)
        }
    }
}

/// The rail on the iPhone: a sheet from the bottom, half up so the page above it still takes a
/// long press on a row, which drags it onto the hours. While a row is over them the hint beside
/// it says to hold and drag, with the hour it would take.
private struct PhoneRailSheet: View {
    @ObservedObject var store: BudStore
    @State private var carry: RailCarry?

    var body: some View {
        RailView(store: store, onCarry: { carry = $0 }, touchHint: true)
            .coordinateSpace(name: Rail.pageSpace)
            .overlay(alignment: .topLeading) {
                if let carry, let hint = carry.hint {
                    RailHint(text: hint, symbol: "hand.point.up.left")
                        .fixedSize()
                        .position(x: carry.point.x, y: carry.point.y + 40)
                        .allowsHitTesting(false)
                }
            }
            .presentationDetents([.medium, .large])
            .presentationBackgroundInteraction(.enabled(upThrough: .medium))
            .presentationDragIndicator(.visible)
            .presentationBackground(Theme.canvas)
    }
}
#endif
