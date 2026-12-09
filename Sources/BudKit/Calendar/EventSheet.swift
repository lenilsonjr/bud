#if canImport(SwiftUI) && !os(tvOS)
import SwiftUI

/// The event sheet, opened by New event here on the calendar or by Edit on an event: the
/// calendar it goes to, its title, day, whether it is all day, its start and length or its last
/// day, its place and notes, in the order the event's details read them. Create writes it to
/// that calendar on its server; on an event being changed, Save writes over it and Delete takes
/// it out. A server that will not take a new one says why in a toast and the sheet stays.
struct EventSheet: View {
    @ObservedObject var store: BudStore
    @State var draft: NewEventDraft
    /// The calendars it can go to, the one last written to first.
    let calendars: [SourceStore.EventCalendar]
    /// The event being changed; nil for a new one.
    var editing: CalendarEvent? = nil
    let close: () -> Void
    @State private var creating = false
    /// The title takes the keyboard as the sheet opens.
    @FocusState private var naming: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 12) {
                GridRow {
                    label("Calendar")
                    if let editing {
                        Text(editing.calendarName.isEmpty ? "Calendar" : editing.calendarName)
                            .textRole(.body)
                            .foregroundStyle(Theme.text)
                    } else {
                        Picker("Calendar", selection: $draft.calendar) {
                            ForEach(calendars) { Text($0.name).tag(Optional($0.id)) }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                }
                GridRow {
                    label("Title")
                    field(TextField("", text: $draft.name), size: 20, typeface: .display, weight: 500)
                        .accessibilityLabel("Title")
                        .accessibilityIdentifier("new-event-title")
                        .focused($naming)
                        .onSubmit(save)
                }
                GridRow {
                    label("Day")
                    DatePicker("Day", selection: day, displayedComponents: .date)
                        .labelsHidden()
                        .fixedSize()
                }
                GridRow {
                    label("All day")
                    Toggle("All day", isOn: $draft.allDay)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .fixedSize()
                        .accessibilityIdentifier("new-event-all-day")
                }
                if draft.allDay {
                    GridRow {
                        label("Last day")
                        DatePicker("Last day", selection: lastDay, in: draft.slot.day..., displayedComponents: .date)
                            .labelsHidden()
                            .fixedSize()
                    }
                } else {
                    GridRow {
                        label("Start")
                        Picker("Start", selection: $draft.slot.start) {
                            ForEach(draft.starts, id: \.self) { Text(CalendarDays.time($0)).tag($0) }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                    GridRow {
                        label("Length")
                        Picker("Length", selection: $draft.slot.length) {
                            ForEach(draft.offeredLengths, id: \.self) { Text(TodoText.length($0)).tag($0) }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                }
                GridRow {
                    label("Location")
                    field(TextField("", text: $draft.location), size: 14, typeface: .text, weight: 400)
                        .accessibilityLabel("Location")
                        .accessibilityIdentifier("new-event-location")
                }
                GridRow {
                    label("Notes")
                    TextEditor(text: $draft.notes)
                        .scrollContentBackground(.hidden)
                        .textStyle(TextStyle(typeface: .text, size: 14, weight: 400))
                        .foregroundStyle(Theme.text)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 6)
                        .frame(height: 72)
                        .background(Theme.canvas, in: RoundedRectangle(cornerRadius: Radius.field, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: Radius.field, style: .continuous).stroke(Theme.leafLine, lineWidth: 1))
                        .accessibilityLabel("Notes")
                        .accessibilityIdentifier("new-event-notes")
                }
            }
            HStack(spacing: 10) {
                if let editing {
                    Button { delete(editing) } label: { BudButtonLabel(title: "Delete") }
                        .buttonStyle(.budSecondary)
                        .disabled(creating)
                        .accessibilityIdentifier("event-delete")
                }
                Spacer(minLength: 10)
                Button(action: close) { BudButtonLabel(title: "Cancel") }
                    .buttonStyle(.budSecondary)
                    .keyboardShortcut(.cancelAction)
                    .disabled(creating)
                Button(action: save) { BudButtonLabel(title: editing == nil ? "Create" : "Save") }
                    .buttonStyle(.budPrimary)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSave || creating)
            }
        }
        .padding(20)
        .frame(minWidth: 420)
        .background(Theme.surface)
        .textRole(.body)
        .tint(Theme.leaf)
        .accessibilityIdentifier(editing == nil ? "new-event-sheet" : "edit-event-sheet")
        .interactiveDismissDisabled(creating)
        .onChange(of: calendars) { _, offered in if editing == nil { draft.keep(in: offered) } }
        .defaultFocus($naming, true)
        .takesKeyboard($naming)
    }

    /// A one-line field on the canvas, as the title draws it.
    private func field(_ text: TextField<Text>, size: CGFloat, typeface: Typeface, weight: Int) -> some View {
        text
            .textFieldStyle(.plain)
            .textStyle(TextStyle(typeface: typeface, size: size, weight: weight))
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 10)
            .frame(height: 36)
            .background(Theme.canvas, in: RoundedRectangle(cornerRadius: Radius.field, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.field, style: .continuous).stroke(Theme.leafLine, lineWidth: 1))
    }

    private func label(_ title: String) -> some View {
        Text(title)
            .textRole(.label)
            .foregroundStyle(Theme.text3)
            .gridColumnAlignment(.trailing)
            .accessibilityHidden(true)
    }

    private var day: Binding<Date> {
        Binding(get: { draft.slot.day }, set: { draft.setDay($0, calendar: store.calendar) })
    }

    private var lastDay: Binding<Date> {
        Binding(get: { max(draft.lastDay, draft.slot.day) }, set: { draft.lastDay = store.calendar.startOfDay(for: $0) })
    }

    private var canSave: Bool {
        editing == nil ? draft.canCreate(in: calendars) : draft.canSave
    }

    /// Writes the event, new or changed; the sheet closes once the server has it.
    private func save() {
        guard canSave, !creating else { return }
        if let editing { return change(editing) }
        guard let target = calendars.first(where: { $0.id == draft.calendar }) else { return }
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

    /// Writes over the event being changed, keeping its uid.
    private func change(_ event: CalendarEvent) {
        creating = true
        let written = draft.event(uid: event.uid, calendar: store.calendar)
        Task { @MainActor in
            if await store.updateEvent(written, of: event) {
                close()
            } else {
                creating = false
            }
        }
    }

    /// Takes the event out at once; Undo in the toast puts it back.
    private func delete(_ event: CalendarEvent) {
        close()
        Task { @MainActor in await store.deleteEvent(event) }
    }
}
#endif
