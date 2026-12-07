#if canImport(SwiftUI) && !os(tvOS)
import SwiftUI

/// The new event sheet, opened by New event here on the calendar: the calendar it goes to, its
/// title, day, start and length, in the order the event's details read them, and Create, which
/// writes it to that calendar on its server. A server that will not take it says why in a toast
/// and the sheet stays.
struct EventSheet: View {
    @ObservedObject var store: BudStore
    @State var draft: NewEventDraft
    /// The calendars it can go to, the one last written to first.
    let calendars: [SourceStore.EventCalendar]
    let close: () -> Void
    @State private var creating = false
    /// The title takes the keyboard as the sheet opens.
    @FocusState private var naming: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 12) {
                GridRow {
                    label("Calendar")
                    Picker("Calendar", selection: $draft.calendar) {
                        ForEach(calendars) { Text($0.name).tag(Optional($0.id)) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                GridRow {
                    label("Title")
                    TextField("", text: $draft.name)
                        .textFieldStyle(.plain)
                        .textStyle(TextStyle(typeface: .display, size: 20, weight: 500))
                        .foregroundStyle(Theme.text)
                        .padding(.horizontal, 10)
                        .frame(height: 36)
                        .background(Theme.canvas, in: RoundedRectangle(cornerRadius: Radius.field, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: Radius.field, style: .continuous).stroke(Theme.leafLine, lineWidth: 1))
                        .accessibilityLabel("Title")
                        .accessibilityIdentifier("new-event-title")
                        .focused($naming)
                        .onSubmit(create)
                }
                GridRow {
                    label("Day")
                    DatePicker("Day", selection: day, displayedComponents: .date)
                        .labelsHidden()
                        .fixedSize()
                }
                GridRow {
                    label("Start")
                    Picker("Start", selection: $draft.slot.start) {
                        ForEach(Array(stride(from: 0, to: 24 * 60, by: HourSlot.step)), id: \.self) { Text(CalendarDays.time($0)).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                GridRow {
                    label("Length")
                    Picker("Length", selection: $draft.slot.length) {
                        ForEach(NewEventDraft.lengths, id: \.self) { Text(TodoText.length($0)).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            }
            HStack(spacing: 10) {
                Spacer(minLength: 10)
                Button(action: close) { BudButtonLabel(title: "Cancel") }
                    .buttonStyle(.budSecondary)
                    .keyboardShortcut(.cancelAction)
                    .disabled(creating)
                Button(action: create) { BudButtonLabel(title: "Create") }
                    .buttonStyle(.budPrimary)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!draft.canCreate(in: calendars) || creating)
            }
        }
        .padding(20)
        .frame(minWidth: 420)
        .background(Theme.surface)
        .textRole(.body)
        .tint(Theme.leaf)
        .accessibilityIdentifier("new-event-sheet")
        .interactiveDismissDisabled(creating)
        .onChange(of: calendars) { _, offered in draft.keep(in: offered) }
        .defaultFocus($naming, true)
        .takesKeyboard($naming)
    }

    private func label(_ title: String) -> some View {
        Text(title)
            .textRole(.label)
            .foregroundStyle(Theme.text3)
            .gridColumnAlignment(.trailing)
            .accessibilityHidden(true)
    }

    private var day: Binding<Date> {
        Binding(get: { draft.slot.day }, set: { draft.slot.day = store.calendar.startOfDay(for: $0) })
    }

    /// Writes the event; the sheet closes once the server has it.
    private func create() {
        guard draft.canCreate(in: calendars), !creating, let target = calendars.first(where: { $0.id == draft.calendar }) else { return }
        creating = true
        let event = draft.event(calendar: store.calendar)
        Task { @MainActor in
            do {
                try await store.createEvent(event, in: target)
                close()
            } catch {
                store.toasts.show(Undoable(message: NewEventDraft.failure(error), systemImage: "exclamationmark.triangle"))
                creating = false
            }
        }
    }
}
#endif
