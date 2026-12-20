import XCTest
@testable import BudKit

#if canImport(SwiftUI)
import SwiftUI

/// The screens of the catalog: each one's surface, state, the windows and appearances it is
/// taken in, and how to put the store into that state. The Mac's catalog and the iOS app's both
/// read this one table, so the two sets of pictures line up name for name and size for size.
enum Catalog {
    /// A window the catalog renders in: its name in the file, its size in points, whether it is
    /// a compact width, and whether the sidebars follow the window's shape as they do on iOS.
    /// The iOS catalog also gives it the safe area of the device it is named for, whatever the
    /// simulator's own: the status bar and the home indicator on the phone and the iPad, none on
    /// the Mac or in a Stage Manager window, which the catalog takes without its controls. The
    /// Mac's renderer has no safe area and reads none of it.
    struct Window {
        let name: String
        let size: CGSize
        let compact: Bool
        let followsWindow: Bool
        var safeArea = EdgeInsets()

        /// The phone's status bar and home indicator.
        static let phoneSafeArea = EdgeInsets(top: 59, leading: 0, bottom: 34, trailing: 0)
        /// The iPad's status bar and home indicator, either way up.
        static let padSafeArea = EdgeInsets(top: 24, leading: 0, bottom: 20, trailing: 0)

        static let mac = Window(name: "mac", size: CGSize(width: 1400, height: 900), compact: false, followsWindow: false)
        static let phone = Window(name: "phone", size: CGSize(width: 393, height: 852), compact: true, followsWindow: true, safeArea: phoneSafeArea)
        static let padPortrait = Window(name: "ipad-portrait", size: CGSize(width: 834, height: 1210), compact: false, followsWindow: true, safeArea: padSafeArea)
        static let padLandscape = Window(name: "ipad-landscape", size: CGSize(width: 1210, height: 834), compact: false, followsWindow: true, safeArea: padSafeArea)
        static let stageNarrow = Window(name: "stage-320x700", size: CGSize(width: 320, height: 700), compact: true, followsWindow: true)
        static let stageMedium = Window(name: "stage-600x800", size: CGSize(width: 600, height: 800), compact: true, followsWindow: true)
        static let stageWide = Window(name: "stage-1024x768", size: CGSize(width: 1024, height: 768), compact: false, followsWindow: true)

        /// The iPad both ways and the three Stage Manager windows, for the two screens that must
        /// hold up in all of them.
        static let pads: [Window] = [padPortrait, padLandscape, stageNarrow, stageMedium, stageWide]
    }

    /// One picture to take: the window and the appearance.
    struct Shot {
        let window: Window
        let scheme: ColorScheme

        var name: String { "\(window.name)-\(scheme == .dark ? "dark" : "light")" }

        static func both(_ windows: [Window]) -> [Shot] {
            windows.flatMap { [Shot(window: $0, scheme: .light), Shot(window: $0, scheme: .dark)] }
        }

        static func light(_ windows: [Window]) -> [Shot] {
            windows.map { Shot(window: $0, scheme: .light) }
        }
    }

    /// One screen: the surface it belongs to, its state, the shots to take, and how to put the
    /// store into that state.
    struct Screen {
        let surface: String
        let state: String
        let shots: [Shot]
        /// Whether the screen is taken in the views from before the sidebar, as most are, or on
        /// the sidebar's face.
        var classic = true
        let prepare: @MainActor (BudStore) throws -> Void

        /// The file name of one shot, without the extension: `surface.state-window-scheme`.
        func name(_ shot: Shot) -> String { "\(surface).\(state)-\(shot.name)" }
    }

    /// The phone palette is a sheet, which a still picture cannot show over the window: its
    /// content on its own, at the phone's width, under these names in the modal surface.
    static let phonePalette: [(scheme: ColorScheme, name: String)] = [ColorScheme.light, .dark].map {
        ($0, "palette-phone-\($0 == .dark ? "dark" : "light")")
    }

    /// The phone palette's size: the phone's width and half its height.
    static let phonePaletteSize = CGSize(width: Window.phone.size.width, height: Window.phone.size.height / 2)

    /// The phone palette's sheet over `store`, at its size, as both catalogs draw it.
    @MainActor
    static func phonePaletteSheet(_ store: BudStore) -> some View {
        CommandPalette(store: store, inSheet: true) { store.searching = false }
            .frame(width: phonePaletteSize.width, height: phonePaletteSize.height)
            .background(Theme.raised)
            .environment(\.compact, true)
    }

    #if os(macOS)
    /// The ⌥Space panel is a window of its own, which the main window's pictures cannot show: its
    /// face alone, captured over Safari, under these names in the modal surface.
    static let capturePanel: [(scheme: ColorScheme, name: String)] = [ColorScheme.light, .dark].map {
        ($0, "capture-panel-mac-\($0 == .dark ? "dark" : "light")")
    }

    /// The ⌥Space panel's face on the desktop, with room around it for its shadow.
    @MainActor
    static func capturePanelFace() -> some View {
        CapturePanelView(from: "Safari", onCapture: { _ in }, onClose: {})
            .padding(40)
            .background(Theme.canvas)
    }
    #endif

    @MainActor
    static var screens: [Screen] {
        [
            Screen(surface: "canvas", state: "hub", shots: Shot.both([.mac, .phone]) + Shot.light(Window.pads)) { _ in },
            Screen(surface: "canvas", state: "thread", shots: Shot.both([.mac]) + Shot.light([.phone])) { store in
                let thread = try newsletter(in: store)
                let deep = try XCTUnwrap(store.tree.children(of: thread.id).first)
                // One done to-do, so the picture shows the struck title and the filled check.
                if let leaf = store.tree.children(of: deep.id).first(where: { $0.isTodo }) { store.toggle(leaf.id) }
                store.center = thread.id
            },
            Screen(surface: "canvas", state: "lens", shots: Shot.both([.mac]) + Shot.light([.phone])) { store in
                for bud in store.tree.walk(under: rootID).filter({ $0.state == .open }).prefix(3) { store.addTag(bud.id, "home") }
                store.canvasFacets = [.openTodos, .tag("home")]
            },
            Screen(surface: "files", state: "page", shots: Shot.both([.mac, .phone]) + Shot.light(Window.pads)) { store in
                let name = try XCTUnwrap(store.tree.walk(under: rootID).first { $0.text == "Pick a name" })
                store.setBody(name.id, "## What matters\n\nShort, warm, and easy to say out loud. Nothing with **club** in it.\n\n- Ask two readers\n- Check the domain is free")
                store.addTag(name.id, "brand")
                if let done = store.tree.children(of: name.id).first(where: { $0.isTodo }) { store.toggle(done.id) }
                store.openAsFile(name.id)
            },
            // A note with the Markdown a vault holds: a table, to-dos one inside another, code,
            // a quote and a rule.
            Screen(surface: "document", state: "markdown", shots: Shot.both([.mac]) + Shot.light([.phone])) { store in
                let outline = try XCTUnwrap(store.tree.walk(under: rootID).first { $0.text == "First issue outline" })
                store.setBody(outline.id, Self.markdownNote)
                store.openAsFile(outline.id)
            },
            Screen(surface: "files", state: "sidebars-hidden", shots: Shot.light([.mac])) { store in
                store.openAsFile(try newsletter(in: store).id)
                store.sidebar.toggle(.left, in: Window.mac.size)
                store.sidebar.toggle(.right, in: Window.mac.size)
            },
            Screen(surface: "files", state: "sidebar-shown", shots: Shot.light([.phone])) { store in
                store.openAsFile(try newsletter(in: store).id)
                store.sidebar.toggle(.left, in: Window.phone.size)
            },
            Screen(surface: "files", state: "today", shots: Shot.both([.mac])) { store in
                store.open(.today)
            },
            Screen(surface: "files", state: "everything", shots: Shot.light([.mac])) { store in
                let thread = try newsletter(in: store)
                store.everythingOpen = [thread.id]
                store.go(.destination(.everything), inFiles: true)
            },
            Screen(surface: "files", state: "todos", shots: Shot.light([.mac])) { store in
                store.open(.todos)
            },
            Screen(surface: "files", state: "saved-view", shots: Shot.light([.mac])) { store in
                let open = store.tree.walk(under: rootID).filter { $0.state == .open && $0.parent != rootID }
                for bud in open.prefix(3) { store.addTag(bud.id, "waiting") }
                store.saveView("Waiting on others", filters: [.open, .tag("waiting")])
                store.toasts.dismiss()
            },
            Screen(surface: "files", state: "inbox", shots: Shot.light([.mac, .phone])) { store in
                store.openInbox()
            },
            Screen(surface: "files", state: "warehouse", shots: Shot.light([.mac])) { store in
                let thread = try newsletter(in: store)
                let template = try XCTUnwrap(store.add("Weekly review", todo: true, under: thread.id))
                for step in ["Clear the inbox", "Look at next week", "Pick three things"] {
                    store.add(step, todo: true, under: template.id)
                }
                store.keepAsTemplate(template.id)
                store.toasts.dismiss()
                store.openWarehouse()
            },
            Screen(surface: "files", state: "triggers", shots: Shot.light([.mac])) { store in
                let thread = try newsletter(in: store)
                let template = try XCTUnwrap(store.add("Weekly review", todo: true, under: thread.id))
                store.add("Clear the inbox", todo: true, under: template.id)
                store.keepAsTemplate(template.id)
                let made = store.now.addingTimeInterval(-8 * 86_400)
                var trigger = Trigger(
                    name: "Monday review", template: "Weekly review", into: nil, intoName: "Everything",
                    rule: .init(every: .week, hour: 9, weekday: 2), created: made)
                trigger = trigger.fired(made.addingTimeInterval(86_400), device: "mac", deviceName: "Mac")
                store.save(trigger)
                store.toasts.dismiss()
                store.openTriggers()
            },
            Screen(surface: "files", state: "trash", shots: Shot.light([.mac])) { store in
                let roadmap = try XCTUnwrap(store.tree.children(of: rootID).first { $0.text == "Q4 roadmap" })
                store.trash(roadmap.id)
                store.toasts.dismiss()
                store.openTrash()
            },
            Screen(surface: "files", state: "archive", shots: Shot.light([.mac])) { store in
                let roadmap = try XCTUnwrap(store.tree.children(of: rootID).first { $0.text == "Q4 roadmap" })
                store.close(roadmap.id, cascade: true)
                store.toasts.dismiss()
                store.openArchive()
            },
            // The Calendar's Day view with the whole day chosen in Settings, opened at the now
            // line's hour.
            Screen(surface: "calendar", state: "day-whole", shots: Shot.both([.mac]) + Shot.light([.phone])) { store in
                store.flags.dayHours = .whole
                store.surface = .calendar
                store.calendarState = CalendarState(range: .day)
            },
            // The week on a phone: the seven days across the width over the chosen day's hours.
            Screen(surface: "calendar", state: "week", shots: Shot.light([.phone])) { store in
                store.surface = .calendar
                store.calendarState = CalendarState(range: .week)
            },
            // The month on a phone: seven narrow columns, each cell's buds as dots or a count.
            Screen(surface: "calendar", state: "month", shots: Shot.light([.phone])) { store in
                store.surface = .calendar
                store.calendarState = CalendarState(range: .month)
            },
            Screen(surface: "modal", state: "capture", shots: Shot.both([.mac]) + Shot.light([.phone])) { store in
                store.modal = .capture
            },
            Screen(surface: "modal", state: "add", shots: Shot.light([.mac, .phone])) { store in
                store.modal = .add(parent: try newsletter(in: store).id)
            },
            Screen(surface: "modal", state: "settings", shots: Shot.both([.mac, .phone])) { store in
                store.modal = .settings
            },
            Screen(surface: "modal", state: "palette", shots: Shot.both([.mac])) { store in
                store.searching = true
            },
            Screen(surface: "modal", state: "close-branch", shots: Shot.both([.mac]) + Shot.light([.phone])) { store in
                store.modal = .closeBranch(id: try newsletter(in: store).id)
            },
            Screen(surface: "modal", state: "delete-forever", shots: Shot.light([.mac])) { store in
                let roadmap = try XCTUnwrap(store.tree.children(of: rootID).first { $0.text == "Q4 roadmap" })
                store.trash(roadmap.id)
                store.toasts.dismiss()
                store.openTrash()
                store.modal = .deleteForever(id: roadmap.id)
            },
            Screen(surface: "modal", state: "fresh-start", shots: Shot.light([.mac])) { store in
                store.modal = .freshStart
            },
            Screen(surface: "modal", state: "shortcuts", shots: Shot.both([.mac])) { store in
                store.modal = .shortcuts
            },
            // The sheet on the sidebar's face, with the keys of Today's list.
            Screen(surface: "day", state: "shortcuts", shots: Shot.both([.mac]), classic: false) { store in
                store.dayFace = true
                try sidebarWorld(store)
                store.show(.today)
                store.modal = .shortcuts
            },
            // The sidebar's face on the Mac: the calendar's month under the page bar, the
            // Threads column beside its title, and the rail open at its width. Side project is
            // folded on the sidebar.
            Screen(surface: "day", state: "calendar-month", shots: Shot.both([.mac]), classic: false) { store in
                store.dayFace = true
                try sidebarWorld(store, folded: true)
                store.show(.calendar)
                store.calendarState = CalendarState(range: .month)
                store.railOpen = true
            },
            // The Inbox on the sidebar's face: a captured note, a to-do and a to-do with to-dos
            // inside, newest first.
            Screen(surface: "day", state: "inbox", shots: Shot.both([.mac]), classic: false) { store in
                try sidebarWorld(store)
                try inbox(store)
            },
            // A project's row open on the sidebar, under its area and lit, its page beside it.
            Screen(surface: "day", state: "project", shots: Shot.both([.mac]), classic: false) { store in
                store.dayFace = true
                try sidebarWorld(store)
                let language = try XCTUnwrap(store.tree.walk(under: rootID).first { $0.text == "Learn a language" })
                store.show(.project(language.id))
            },
        ]
    }

    /// The sample vault laid out as the sidebar reads one: Routines an area holding Health reset
    /// and Learn a language, Side project an area holding the newsletter, folded when `folded`
    /// says, Q4 roadmap a project in no area, and Gift ideas a loose note, which has no row.
    @MainActor
    static func sidebarWorld(_ store: BudStore, folded: Bool = false) throws {
        func top(_ title: String) throws -> UUID {
            try XCTUnwrap(store.tree.children(of: rootID).first { $0.text == title }).id
        }
        let routines = try top("Routines"), side = try top("Side project")
        XCTAssertTrue(store.move(try top("Health reset"), under: routines))
        XCTAssertTrue(store.move(try top("Learn a language"), under: routines))
        XCTAssertTrue(store.move(try top("Launch the newsletter"), under: side))
        store.foldedAreas = folded ? [side] : []
        store.toasts.dismiss()
    }

    /// The sample vault's Inbox with three rows: the printer capture made a to-do with one
    /// inside, the recipe capture as it came, and a to-do typed on the Inbox page. The Inbox
    /// row is open.
    @MainActor
    static func inbox(_ store: BudStore) throws {
        store.dayFace = true
        let printer = try XCTUnwrap(store.tree.inbox().first { $0.text == "Ask the printer about paper samples" })
        store.makeTodo(printer.id)
        store.add("Ask for the heavier stock", todo: true, under: printer.id)
        store.addToInbox("Call the framer about the cover print")
        store.toasts.dismiss()
        store.show(.inbox)
        XCTAssertEqual(store.inboxList.count, 3)
    }

    /// The note the `document.markdown` screen reads.
    static let markdownNote = """
        ## Issue plan

        | Issue | Theme | Pages | Sent |
        |:---|:---:|---:|---|
        | May | Seeds | 4 | yes |
        | June | **Pruning** | 6 | no |
        | July | [[Pick a name]] | 5 | |

        - [ ] Draft the seed story
        - [x] Book the photographer
          - [ ] Send the shot list

        ```
        Subject: The first issue
        From: The garden club
        ```

        > Water in the morning, not at noon.

        ---

        The next issue goes out on the first Monday.
        """

    // MARK: The widgets

    /// One widget picture: its name after `widget.`, its size in points on the iPhone 15, and its
    /// face over the snapshot of the sample day.
    struct WidgetPicture {
        let name: String
        let size: CGSize
        /// The Home Screen's widgets keep a margin inside their ground; the Lock Screen's none.
        let margin: CGFloat
        let face: @MainActor (WidgetSnapshot, Date, Calendar) -> AnyView

        /// The picture's file name without the extension, `widget.today-small-light`: the
        /// comparing library keeps no dot inside a picture's own name.
        func name(_ scheme: ColorScheme) -> String { "widget.\(name)-\(scheme == .dark ? "dark" : "light")" }

        /// The face at its size on the widget's ground, white in light, as the Home Screen draws it.
        @MainActor
        func view(_ snapshot: WidgetSnapshot, at date: Date, calendar: Calendar) -> some View {
            face(snapshot, date, calendar)
                .padding(margin)
                .frame(width: size.width, height: size.height)
                .background(Theme.surface)
                .clipShape(RoundedRectangle(cornerRadius: margin > 0 ? Radius.xl : Radius.md, style: .continuous))
        }
    }

    static let widgets: [WidgetPicture] = {
        let small = CGSize(width: 170, height: 170), medium = CGSize(width: 364, height: 170)
        let large = CGSize(width: 364, height: 382), rectangular = CGSize(width: 172, height: 76)
        func list(_ list: WidgetList, _ name: String, _ size: CGSize, _ face: WidgetSize) -> WidgetPicture {
            WidgetPicture(name: name, size: size, margin: 16) { snapshot, date, calendar in
                AnyView(ListWidgetFace(list, snapshot: snapshot, size: face, date: date, calendar: calendar))
            }
        }
        return [
            list(.today, "today-small", small, .small),
            list(.today, "today-medium", medium, .medium),
            list(.today, "today-large", large, .large),
            list(.inbox, "inbox-medium", medium, .medium),
            WidgetPicture(name: "capture-small", size: small, margin: 0) { _, _, _ in
                AnyView(CaptureWidgetFace(size: .small))
            },
            WidgetPicture(name: "lock-rectangular", size: rectangular, margin: 0) { snapshot, date, calendar in
                AnyView(LockTodayFace(snapshot: snapshot, size: .rectangular, date: date, calendar: calendar).padding(8))
            },
        ]
    }()

    /// The sample vault's day for the widgets: the seed's walk and four more on Today, one done
    /// and one with to-dos inside, so the medium widget runs out of room, and the Inbox as its
    /// picture has it.
    @MainActor
    static func widgetDay(_ store: BudStore) throws -> WidgetSnapshot {
        try inbox(store)
        let walk = store.tree.walk(under: rootID)
        for title in ["Pick a name", "Verify the address", "Ten minutes a day", "Review the onboarding flow"] {
            let bud = try XCTUnwrap(walk.first { $0.text == title })
            store.setWhen(bud.id, store.today)
        }
        store.toggle(try XCTUnwrap(walk.first { $0.text == "Ten minutes a day" }).id)
        store.toasts.dismiss()
        let snapshot = WidgetSnapshot.make(from: store.tree, on: store.now, calendar: store.calendar)
        XCTAssertEqual(snapshot.today.count, 5)
        return snapshot
    }

    @MainActor
    static func newsletter(in store: BudStore) throws -> Bud {
        try XCTUnwrap(store.tree.children(of: rootID).first { $0.text == "Launch the newsletter" })
    }

    // MARK: The manifest

    /// What became of a screen, as the manifest records it. `planned` is written before any
    /// picture is taken and stays when the run dies before reaching the screen. `taken` is a
    /// picture with no reference to hold it against, which is every picture the iOS app takes;
    /// `skipped` is one the simulator's screen cannot hold, with the reason after it.
    enum Outcome: String {
        case planned, matched, mismatched, recorded, taken, skipped, failed
    }

    /// One line of `manifest.txt` in `out`: the screen, its outcome and any reason in brackets,
    /// appended, so the last line for a name is its answer and a run that dies leaves every
    /// earlier line in place.
    static func note(_ name: String, _ outcome: Outcome, because reason: String? = nil, in out: URL) throws {
        let file = out.appendingPathComponent("manifest.txt")
        let said = reason.map { " (\($0))" } ?? ""
        let line = Data("\(name) \(outcome.rawValue)\(said)\n".utf8)
        guard let handle = try? FileHandle(forWritingTo: file) else { return try line.write(to: file) }
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: line)
    }
}
#endif
