#if canImport(SwiftUI) && !os(tvOS)
import SwiftUI

/// Settings: Appearance, the day's hours, the vault folder, Devices and Start over. A Try section returns whenever two layouts need
/// comparing on a device before one is kept. On the Mac it is the Settings window (⌘,); on iPhone and
/// iPad it is a modal from the gear in the top bar, with Done to close it.
public struct SettingsView: View {
    @ObservedObject private var flags: Flags
    @ObservedObject private var devices: DeviceStore
    private let onDone: (() -> Void)?
    /// Opens a sheet or dialog over the window; nil in the Mac Settings window, which has no modal
    /// of its own and shows them as sheets.
    private let present: ((Modal) -> Void)?
    @State private var local: Modal?

    private static let title = TextStyle(typeface: .display, size: 24, weight: 500)

    @MainActor public init() {
        self.init(flags: .shared, devices: .shared, onDone: nil, present: nil)
    }

    init(flags: Flags, devices: DeviceStore, onDone: (() -> Void)?, present: ((Modal) -> Void)?) {
        self.flags = flags
        self.devices = devices
        self.onDone = onDone
        self.present = present
    }

    public var body: some View {
        Group {
            if let onDone {
                // A modal on iPhone and iPad: as wide as the card allows, and scrolled by the
                // card once it is taller than the window.
                VStack(alignment: .leading, spacing: 20) {
                    heading
                    sections
                    HStack {
                        Spacer()
                        Button(action: onDone) { BudButtonLabel(title: "Done") }
                            .buttonStyle(.budPrimary)
                            .keyboardShortcut(.defaultAction)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 20) {
                    heading
                    sections
                }
                .frame(minWidth: 360, alignment: .leading)
                .padding(24)
            }
        }
        .textRole(.body)
        .foregroundStyle(Theme.text)
        .tint(Theme.leaf)
        .sheet(item: $local) { modal in
            Group {
                switch modal {
                case .showTicket: TicketSheet(devices: devices, close: { local = nil })
                case .joinVault: JoinSheet(devices: devices, close: { local = nil })
                case .addNearby: NearbySheet(devices: devices, close: { local = nil })
                case let .removeDevice(id):
                    RemoveDeviceDialog(devices: devices, id: id, close: { local = nil }, present: { local = $0 })
                case .rotateKey: RotateKeyDialog(devices: devices, close: { local = nil })
                case .freshStart:
                    // The Mac's Settings window has no store; the root view performs the request on its own.
                    FreshStartDialog(close: { local = nil }, perform: { sample in
                        NotificationCenter.default.post(name: BudStore.freshStartRequested, object: nil, userInfo: ["sample": sample])
                        local = nil
                    })
                case let .connectMail(account):
                    ConnectMailSheet(sources: .shared, account: account, close: { local = nil })
                case .connectCalendar: ConnectCalendarSheet(sources: .shared, close: { local = nil })
                case let .calendars(account): ConnectCalendarSheet(sources: .shared, account: account, close: { local = nil })
                case .connectLinear: ConnectTokenSheet(sources: .shared, kind: .linear, close: { local = nil })
                case .connectGitHub: ConnectTokenSheet(sources: .shared, kind: .github, close: { local = nil })
                case .connectClickUp: ConnectTokenSheet(sources: .shared, kind: .clickup, close: { local = nil })
                default: EmptyView()
                }
            }
            .frame(width: ModalMetrics.width - 2 * ModalMetrics.padding)
            .padding(ModalMetrics.padding)
            .background(Theme.raised)
        }
    }

    private var heading: some View {
        Text("Settings")
            .textStyle(Self.title)
            .foregroundStyle(Theme.text)
    }

    private var sections: some View {
        VStack(alignment: .leading, spacing: 20) {
            section("Appearance") {
                Segmented(selection: $flags.appearance, options: Appearance.allCases) { $0.rawValue }
            }
            section("Day") { dayHours }
            #if os(iOS)
            section("Views") {
                Segmented(selection: $flags.classic, options: [false, true]) { $0 ? "Classic" : "Day" }
            }
            #endif
            section("Vault") {
                Text(vaultPath)
                    .textRole(.mono)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .foregroundStyle(Theme.text3)
                    .textSelection(.enabled)
            }
            DevicesSection(devices: devices, present: { modal in
                if let present { present(modal) } else { local = modal }
            })
            SourcesSection(sources: .shared, present: { modal in
                if let present { present(modal) } else { local = modal }
            })
            section("Start over") {
                Button {
                    if let present { present(.freshStart) } else { local = .freshStart }
                } label: {
                    BudButtonLabel(title: "Start over…", systemImage: "arrow.counterclockwise")
                }
                .buttonStyle(.budDestructive)
            }
        }
    }

    /// The hours the day and week grids show: the first and last hour as menus, and the two
    /// presets, neither lit for any other pair. The presets go under the menus where the row
    /// has no room for them.
    private var dayHours: some View {
        let menus = HStack(spacing: 8) {
            Text("Hours")
                .foregroundStyle(Theme.text)
            HourMenu(
                label: "First hour", hour: Binding(get: { flags.dayHours.first }, set: { flags.dayHours = flags.dayHours.starting(at: $0) }),
                hours: Array(0...23))
            Text("to")
                .foregroundStyle(Theme.text3)
            HourMenu(
                label: "Last hour", hour: Binding(get: { flags.dayHours.last }, set: { flags.dayHours = flags.dayHours.ending(at: $0) }),
                hours: Array(1...24))
        }
        let presets = Segmented(
            selection: Binding<DayHours.Preset?>(get: { flags.dayHours.preset }, set: { if let preset = $0 { flags.dayHours = preset.hours } }),
            options: DayHours.Preset.allCases.map { Optional($0) }
        ) { $0?.label ?? "" }
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                menus
                Spacer(minLength: 0)
                presets
            }
            VStack(alignment: .leading, spacing: 8) {
                menus
                presets
            }
        }
    }

    private var vaultPath: String {
        BudStore.defaultFile?.deletingLastPathComponent().path ?? "Not saved on this device"
    }

    private func section(_ name: String, @ViewBuilder control: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(name.uppercased())
                .textRole(.eyebrow)
                .foregroundStyle(Theme.text3)
            control()
        }
    }
}

/// One hour of the day's hours: "07:00" in the grids' clock with a chevron, a menu of `hours`
/// on a click. A still picture draws the label alone, as the menu's own control does not render.
private struct HourMenu: View {
    @Environment(\.stillPicture) private var still
    let label: String
    @Binding var hour: Int
    let hours: [Int]

    var body: some View {
        if still {
            face
        } else {
            Menu {
                ForEach(hours, id: \.self) { choice in
                    Button {
                        hour = choice
                    } label: {
                        if choice == hour { Label(CalendarDays.time(choice * 60), systemImage: "checkmark") } else { Text(CalendarDays.time(choice * 60)) }
                    }
                }
            } label: {
                face
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(label)
            .accessibilityValue(CalendarDays.time(hour * 60))
        }
    }

    private var face: some View {
        HStack(spacing: 5) {
            Text(CalendarDays.time(hour * 60))
                .textRole(.label)
                .monospacedDigit()
                .foregroundStyle(Theme.text)
            Image(systemName: "chevron.up.chevron.down")
                .textRole(.caption)
                .foregroundStyle(Theme.text3)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Theme.sidebar, in: RoundedRectangle(cornerRadius: Radius.segmented, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.segmented, style: .continuous).stroke(Theme.line, lineWidth: 1))
        .contentShape(Rectangle())
    }
}

#endif
