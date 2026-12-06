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
                            // The bar's trailing group: Capture, then Settings; the rail's
                            // toggle goes after Settings, at the end.
                            ToolbarItemGroup(placement: .topBarTrailing) {
                                Button { store.perform(.capture) } label: {
                                    Image(systemName: "plus").foregroundStyle(Theme.text)
                                }
                                .accessibilityLabel("Capture")
                                Button { store.openSettings() } label: {
                                    Image(systemName: "gearshape").foregroundStyle(Theme.text)
                                }
                                .accessibilityLabel("Settings")
                            }
                        }
                }
        }
        .onChange(of: store.navigations) { _, _ in atRows = false }
    }

    /// What is pushed over the rows for what the store has open.
    static func path(_ store: BudStore) -> [Route] {
        var path: [Route]
        switch store.opened {
        case nil:
            path = [.elsewhere]
        case .area(let area)?:
            path = [.row(.area(area))]
            if let page = store.page, page != area {
                path += AreaListing.crumbs(page, in: store.tree).drop { $0 != area }.dropFirst().map(Route.bud)
            }
        case .archive?:
            path = [.row(.archive)] + (store.page.map { [Route.bud($0)] } ?? [])
        case let item?:
            path = [.row(item)]
        }
        if let project = store.project, store.tree.bud(project) != nil, path.last != .bud(project) {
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
        case .elsewhere: break
        }
    }

    /// The top page as the Mac draws it; a page under it, seen while going back, by its route.
    @ViewBuilder private func destination(_ route: Route) -> some View {
        if route == Self.path(store).last {
            DayFace(store: store).page
        } else {
            switch route {
            case .row(.area(let id)):
                AreaPage(id: id, store: store).id(id)
            case .bud(let id):
                switch store.pageKind(id) {
                case .area, .folder: AreaPage(id: id, store: store).id(id)
                case .project, .document, nil: DocumentView(id: id, store: store).id(id)
                }
            default:
                DayFace(store: store).page
            }
        }
    }

    /// The bar's title: the row's name, the folder's or the document's, or the page's with no row.
    private func title(_ route: Route) -> String {
        switch route {
        case .row(.today): return "Today"
        case .row(.calendar): return "Calendar"
        case .row(.projects): return "Projects"
        case .row(.archive): return "Archive"
        case .row(.area(let id)), .bud(let id): return store.tree.bud(id).map { AreaRow($0).name } ?? ""
        case .elsewhere:
            if let place = store.place { return place.rawValue }
            if let lens = store.lens { return lens.rawValue }
            if let id = store.savedView, let view = store.view(id) { return view.name }
            if let id = store.savedLens, let lens = store.saved(id) { return lens.name }
            return store.tree.title(of: store.center)
        }
    }
}
#endif
