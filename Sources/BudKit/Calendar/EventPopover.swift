#if canImport(SwiftUI) && !os(tvOS)
import SwiftUI
#if os(macOS)
import AppKit
#endif

/// An event's details, from a click on its block: where it comes from, its title, when it is,
/// its place, its link, who is invited and its description, then Edit when it can be changed
/// from here and a button that opens Calendar. One that cannot be changed here shows a lock.
struct EventPopover: View {
    let details: EventDetails
    let event: CalendarEvent
    /// Whether it can be changed from here; one that cannot shows a lock.
    var editable = false
    /// Opens the event sheet on it; nil when it cannot be changed, or no sheet can open here.
    var edit: (() -> Void)? = nil
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Circle().fill(CalendarTint.of(event.color)?.inkColor ?? Theme.lineStrong).frame(width: 8, height: 8)
                Text(details.source)
                    .textRole(.label)
                    .foregroundStyle(Theme.text3)
                Spacer(minLength: 8)
                if !editable {
                    Image(systemName: "lock")
                        .foregroundStyle(Theme.text3)
                        .accessibilityLabel("Read only")
                }
            }
            Text(details.title)
                .textRole(.heading)
                .foregroundStyle(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 8) {
                line("calendar.badge.clock", details.when)
                if let location = details.location { line("mappin.and.ellipse", location) }
                if let link = details.link, let url = details.url {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        icon("video")
                        Button(link) { openURL(url) }
                            .buttonStyle(.plain)
                            .textRole(.body)
                            .foregroundStyle(Theme.leaf)
                            .lineLimit(1)
                    }
                }
                if let people = details.people { line("person.2", people) }
                if let notes = details.notes { line("doc.plaintext", notes) }
            }
            Theme.line.frame(height: 1)
            HStack(spacing: 10) {
                Spacer(minLength: 0)
                if let edit {
                    Button(action: edit) { BudButtonLabel(title: "Edit") }
                        .buttonStyle(.budSecondary)
                        .accessibilityIdentifier("event-edit")
                }
                Button(action: openCalendar) {
                    Label("Open in Calendar", systemImage: "arrow.up.right")
                        .labelStyle(TrailingIcon())
                }
                .buttonStyle(.budSecondary)
            }
        }
        .padding(16)
        .frame(width: 320, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("event-details")
    }

    private func line(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            icon(symbol)
            Text(text)
                .textRole(.body)
                .foregroundStyle(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func icon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .foregroundStyle(Theme.text3)
            .frame(width: 18)
            .accessibilityHidden(true)
    }

    /// The system calendar: on the Mac the Calendar app, which takes no event or day from
    /// another app; on iPhone and iPad the Calendar app at the event's start.
    private func openCalendar() {
        #if os(macOS)
        if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iCal") {
            NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
        }
        #else
        if let url = EventDetails.calendarURL(for: event) { openURL(url) }
        #endif
    }
}

/// A label with its icon after the title, as Open in Calendar draws its arrow.
private struct TrailingIcon: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.title
            configuration.icon.imageScale(.small)
        }
    }
}

/// A click on an event's block opens its details; a block that is no event, or a picture with no
/// store, has none.
private struct EventDetailsPopover: ViewModifier {
    let eventID: String?
    let store: BudStore?
    @State private var open = false
    /// The event Edit asked for, opened in the sheet once the popover has gone.
    @State private var editing: CalendarEvent?
    @Environment(\.newTodoOpener) private var opener

    func body(content: Content) -> some View {
        if let eventID, let store, let event = store.calendarEventsByID[eventID] {
            content
                .contentShape(Rectangle())
                .onTapGesture { open = true }
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { open = true }
                .popover(isPresented: $open, arrowEdge: .leading) {
                    let editable = store.canEditEvent(event)
                    // Edit closes the popover; the sheet opens once it has gone.
                    let edit: (() -> Void)? = editable && opener != nil ? {
                        editing = event
                        open = false
                    } : nil
                    EventPopover(details: EventDetails(event, calendar: store.calendar), event: event, editable: editable, edit: edit)
                        .background(Theme.raised)
                        #if os(iOS)
                        .presentationCompactAdaptation(.popover)
                        #endif
                }
                .onChange(of: open) { _, now in
                    guard !now, let event = editing else { return }
                    editing = nil
                    opener?.edit(event)
                }
        } else {
            content
        }
    }
}

/// The menu of an event that can be changed from here: Edit…, Duplicate and Delete, from a
/// right-click or a long press. Deleting asks nothing; the toast's Undo puts it back. An event
/// that repeats, or whose account this device cannot write to, has none; nor does a picture.
private struct EventMenu: ViewModifier {
    let eventID: String?
    let store: BudStore?
    @Environment(\.newTodoOpener) private var opener
    @Environment(\.stillPicture) private var still

    func body(content: Content) -> some View {
        if !still, let eventID, let store, let event = store.calendarEventsByID[eventID], store.canEditEvent(event) {
            content.contextMenu {
                if let opener {
                    Button("Edit\u{2026}", systemImage: "pencil") { opener.edit(event) }
                }
                Button("Duplicate", systemImage: "plus.square.on.square") {
                    Task { @MainActor in await store.duplicateEvent(event) }
                }
                Button("Delete", systemImage: "trash", role: .destructive) {
                    Task { @MainActor in await store.deleteEvent(event) }
                }
            }
        } else {
            content
        }
    }
}

extension View {
    /// Opens the event's details on a click, when `eventID` names one the store has read.
    func eventDetails(_ eventID: String?, store: BudStore?) -> some View {
        modifier(EventDetailsPopover(eventID: eventID, store: store))
    }

    /// Gives an event's block, row or bar its menu, when `eventID` names one the store has read
    /// that can be changed from here.
    func eventMenu(_ eventID: String?, store: BudStore?) -> some View {
        modifier(EventMenu(eventID: eventID, store: store))
    }
}
#endif
