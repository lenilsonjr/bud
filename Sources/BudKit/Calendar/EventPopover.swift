#if canImport(SwiftUI) && !os(tvOS)
import SwiftUI
#if os(macOS)
import AppKit
#endif

/// An event's details, from a click on its block: where it comes from with a lock, its title,
/// when it is, its link, who is invited and its description, then a quiet line that it changes
/// in Calendar and a button that opens Calendar. Nothing here edits the event.
struct EventPopover: View {
    let details: EventDetails
    let event: CalendarEvent
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Circle().fill(Theme.lineStrong).frame(width: 8, height: 8)
                Text(details.source)
                    .textRole(.label)
                    .foregroundStyle(Theme.text3)
                Spacer(minLength: 8)
                Image(systemName: "lock")
                    .foregroundStyle(Theme.text3)
                    .accessibilityLabel("Read only")
            }
            Text(details.title)
                .textRole(.heading)
                .foregroundStyle(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 8) {
                line("calendar.badge.clock", details.when)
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
            HStack(spacing: 8) {
                Text("Change it in Calendar.")
                    .textRole(.caption)
                    .foregroundStyle(Theme.text3)
                Spacer(minLength: 8)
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

    func body(content: Content) -> some View {
        if let eventID, let store, let event = store.calendarEvents.first(where: { $0.id == eventID }) {
            content
                .contentShape(Rectangle())
                .onTapGesture { open = true }
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { open = true }
                .popover(isPresented: $open, arrowEdge: .leading) {
                    EventPopover(details: EventDetails(event, calendar: store.calendar), event: event)
                        .background(Theme.raised)
                        #if os(iOS)
                        .presentationCompactAdaptation(.popover)
                        #endif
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
}
#endif
