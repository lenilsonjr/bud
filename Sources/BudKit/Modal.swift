import Foundation

/// What the window is showing over everything else. One at a time; nil is nothing.
enum Modal: Hashable, Identifiable {
    case add(parent: UUID)
    case capture
    case closeBranch(id: UUID)
    /// The Close branch dialog for a to-do dropped on the Archive: it files the to-do once closed.
    case archiveBranch(id: UUID)
    case settings
    /// Delete one branch from the Trash for good; with nil, empty the whole Trash.
    case deleteForever(id: UUID?)
    /// Settings › Devices: the ticket sheet, the join sheet, and the two dialogs.
    case showTicket
    case joinVault
    /// Scan the code a device without the vault shows, and send it the key.
    case addNearby
    case removeDevice(id: String)
    case rotateKey
    /// Settings › Start over: erase this device's vault, empty or with the sample world.
    case freshStart
    /// Settings › Sources: connect a mail account, or sign this device in to one.
    case connectMail(account: String?)
    case connectCalendar
    /// Change which calendars a connected account reads.
    case calendars(account: String)
    case connectLinear
    case connectGitHub
    case connectClickUp
    /// The keyboard shortcuts sheet: every command and its key, from the help button or its key.
    case shortcuts
    /// The bud menu's Move to…, Tag… and Choose an emoji…: one presenter for every row that
    /// carries the menu.
    case moveTo(id: UUID)
    case tag(id: UUID)
    case emoji(id: UUID)

    static let settingsID = UUID(uuidString: "00000000-0000-0000-0000-00000000000F")!
    static let emptyTrashID = UUID(uuidString: "00000000-0000-0000-0000-00000000000E")!
    static let showTicketID = UUID(uuidString: "00000000-0000-0000-0000-0000000000D1")!
    static let joinVaultID = UUID(uuidString: "00000000-0000-0000-0000-0000000000D2")!
    static let addNearbyID = UUID(uuidString: "00000000-0000-0000-0000-0000000000D5")!
    static let removeDeviceID = UUID(uuidString: "00000000-0000-0000-0000-0000000000D3")!
    static let rotateKeyID = UUID(uuidString: "00000000-0000-0000-0000-0000000000D4")!
    static let freshStartID = UUID(uuidString: "00000000-0000-0000-0000-0000000000F1")!
    static let connectMailID = UUID(uuidString: "00000000-0000-0000-0000-0000000000C1")!
    static let connectCalendarID = UUID(uuidString: "00000000-0000-0000-0000-0000000000C2")!
    static let connectLinearID = UUID(uuidString: "00000000-0000-0000-0000-0000000000C3")!
    static let calendarsID = UUID(uuidString: "00000000-0000-0000-0000-0000000000C4")!
    static let connectGitHubID = UUID(uuidString: "00000000-0000-0000-0000-0000000000C5")!
    static let connectClickUpID = UUID(uuidString: "00000000-0000-0000-0000-0000000000C6")!
    static let shortcutsID = UUID(uuidString: "00000000-0000-0000-0000-0000000000A1")!

    var id: UUID {
        switch self {
        case .add(let parent): return parent
        case .capture: return inboxID
        case .closeBranch(let id), .archiveBranch(let id): return id
        case .settings: return Self.settingsID
        case .deleteForever(let id): return id ?? Self.emptyTrashID
        case .showTicket: return Self.showTicketID
        case .joinVault: return Self.joinVaultID
        case .addNearby: return Self.addNearbyID
        case .removeDevice: return Self.removeDeviceID
        case .rotateKey: return Self.rotateKeyID
        case .freshStart: return Self.freshStartID
        case .connectMail: return Self.connectMailID
        case .connectCalendar: return Self.connectCalendarID
        case .calendars: return Self.calendarsID
        case .connectLinear: return Self.connectLinearID
        case .connectGitHub: return Self.connectGitHubID
        case .connectClickUp: return Self.connectClickUpID
        case .shortcuts: return Self.shortcutsID
        case .moveTo(let id), .tag(let id), .emoji(let id): return id
        }
    }

    /// How wide the card is: the shortcuts sheet lays its groups in two columns.
    var width: CGFloat {
        self == .shortcuts ? ModalMetrics.wide : ModalMetrics.width
    }

    /// Whether a compact width shows it as a sheet at half height rather than on the card: Tag…,
    /// whose list wants the room a card at the bottom edge would not give it.
    var sheetWhenCompact: Bool {
        if case .tag = self { return true }
        return false
    }

    /// An add on the canvas plants where it was asked, the hub included: only the capture button
    /// and the ⌥Space panel send a line to the Inbox.
    static func adding(under id: UUID) -> Modal {
        .add(parent: id)
    }
}

/// The measures of the card a modal sits on.
enum ModalMetrics {
    static let padding: CGFloat = 24
    static let width: CGFloat = 480
    static let wide: CGFloat = 720
    static let margin: CGFloat = 16
    static let appearScale: CGFloat = 0.96
    static let appearDuration: Double = 0.18

    /// The card's own width, 480 pt unless the modal asks for more, or the window width minus
    /// 32 when the window is narrower than that.
    static func cardWidth(window: CGFloat, card: CGFloat = width) -> CGFloat {
        max(0, min(card, window - 2 * margin))
    }

    /// The tallest a card may be: the window's height less a margin above and below, so a card
    /// taller than a phone scrolls inside and the scrim stays in reach to close it.
    static func cardHeight(window: CGFloat) -> CGFloat {
        max(0, window - 2 * margin)
    }
}

#if canImport(SwiftUI) && !os(tvOS)
import SwiftUI

/// The overlay the root view owns: a scrim over the whole window and the card in the middle, or
/// at the bottom edge above the safe area on a compact width. A click on the scrim closes it.
struct ModalHost: View {
    @ObservedObject var store: BudStore
    @Environment(\.compact) private var compact

    var body: some View {
        ZStack {
            if let modal = store.modal, !(compact && modal.sheetWhenCompact) {
                scrim
                GeometryReader { window in
                    card(for: modal, height: ModalMetrics.cardHeight(window: window.size.height))
                        .frame(width: ModalMetrics.cardWidth(window: window.size.width, card: modal.width))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: compact ? .bottom : .center)
                        .padding(.bottom, compact ? ModalMetrics.margin : 0)
                }
                .id(modal)
                .transition(.scale(scale: ModalMetrics.appearScale).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: ModalMetrics.appearDuration), value: store.modal)
        .sheet(isPresented: compactSheet) {
            if let modal = store.modal { compactCard(for: modal) }
        }
    }

    /// Whether the modal open now is one a compact width shows as a sheet.
    private var compactSheet: Binding<Bool> {
        Binding(
            get: { compact && store.modal?.sheetWhenCompact == true },
            set: { if !$0, store.modal?.sheetWhenCompact == true { store.modal = nil } })
    }

    @ViewBuilder private func compactCard(for modal: Modal) -> some View {
        if case .tag(let id) = modal, let bud = store.tree.bud(id) {
            tagPicker(bud)
                #if os(iOS)
                .presentationDetents([.medium])
                #endif
        }
    }

    /// Tag…, inset from the edge as its sheet had it.
    private func tagPicker(_ bud: Bud) -> some View {
        TagPicker(carried: bud.allTags, counts: store.tree.tagCounts()) { tag in
            store.addTag(bud.id, tag)
            store.modal = nil
        }
        .closing { store.modal = nil }
        .padding(10)
    }

    private var scrim: some View {
        Theme.scrim
            .ignoresSafeArea()
            .contentShape(Rectangle())
            .onTapGesture {
                // A key on its way cannot be called back: the card stays until the other device
                // answers.
                if store.modal == .addNearby && store.devices.requestPhase == .confirming { return }
                store.modal = nil
            }
            .transition(.opacity)
    }

    @ViewBuilder private func card(for modal: Modal, height: CGFloat) -> some View {
        Group {
            switch modal {
            case .add(let parent): AddSheet(store: store, mode: .enrich(under: parent))
            case .capture: AddSheet(store: store, mode: .capture)
            case .closeBranch(let id): CloseBranchDialog(store: store, id: id)
            case .archiveBranch(let id): CloseBranchDialog(store: store, id: id, archives: true)
            case .settings:
                SettingsView(flags: store.flags, devices: store.devices, onDone: { store.modal = nil }, present: { store.modal = $0 })
            case .deleteForever(let id): DeleteForeverDialog(store: store, id: id)
            case .showTicket: TicketSheet(devices: store.devices, close: { store.modal = .settings })
            case .joinVault: JoinSheet(devices: store.devices, close: { store.modal = .settings })
            case .addNearby: NearbySheet(devices: store.devices, close: { store.modal = .settings })
            case let .removeDevice(id):
                RemoveDeviceDialog(
                    devices: store.devices, id: id, close: { store.modal = .settings }, present: { store.modal = $0 })
            case .rotateKey: RotateKeyDialog(devices: store.devices, close: { store.modal = .settings })
            case .freshStart:
                FreshStartDialog(close: { store.modal = .settings }, perform: { store.freshStart(sample: $0) })
            case let .connectMail(account):
                ConnectMailSheet(sources: .shared, account: account, close: { store.modal = .settings })
            case .connectCalendar:
                ConnectCalendarSheet(sources: .shared, close: { store.modal = .settings })
            case let .calendars(account):
                ConnectCalendarSheet(sources: .shared, account: account, close: { store.modal = .settings })
            case .connectLinear:
                ConnectTokenSheet(sources: .shared, kind: .linear, close: { store.modal = .settings })
            case .connectGitHub:
                ConnectTokenSheet(sources: .shared, kind: .github, close: { store.modal = .settings })
            case .connectClickUp:
                ConnectTokenSheet(sources: .shared, kind: .clickup, close: { store.modal = .settings })
            case .shortcuts: ShortcutSheet(layout: store.keys, close: { store.modal = nil }, dayFace: store.dayFace)
            case .moveTo(let id):
                if let bud = store.tree.bud(id) {
                    MoveToPicker(store: store, bud: bud).closing { store.modal = nil }
                }
            case .tag(let id):
                if let bud = store.tree.bud(id) { tagPicker(bud) }
            case .emoji(let id):
                if let bud = store.tree.bud(id) {
                    let kind = store.pageKind(id)
                    AreaEmojiPicker(
                        current: AreaRow(bud).emoji, fallback: kind == .area || kind == .folder ? kind : nil,
                        choose: { picked in
                            store.pickEmoji(id, picked)
                            store.modal = nil
                        }, cancel: { store.modal = nil })
                }
            }
        }
        .modalCard(maxHeight: height)
    }
}

extension View {
    /// The raised card: fill, 1 pt stroke, 22 pt corners and 24 pt of padding. Sized to what it
    /// holds up to `maxHeight`; past that its content scrolls inside, so a card taller than the
    /// window keeps its buttons and the scrim in reach.
    func modalCard(maxHeight: CGFloat = .infinity) -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.sheet, style: .continuous)
        return MaybeScroll { padding(ModalMetrics.padding) }
            .frame(maxHeight: maxHeight)
            .fixedSize(horizontal: false, vertical: true)
            .background(Theme.raised, in: shape)
            .clipShape(shape)
            .overlay(shape.stroke(Theme.lineStrong, lineWidth: 1))
    }
}
#endif
