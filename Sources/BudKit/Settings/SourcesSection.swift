#if canImport(SwiftUI) && !os(tvOS)
import SwiftUI

/// The SOURCES section of Settings: each connected account with what it reads, a lock where this
/// device has no token, and the Connect buttons.
struct SourcesSection: View {
    @ObservedObject var sources: SourceStore
    let present: (Modal) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("SOURCES")
                .textRole(.eyebrow)
                .foregroundStyle(Theme.text3)
            ForEach(sources.accounts) { account in
                row(account)
            }
            // One row where the card is wide, three then two where it is not, then two a row as
            // on the Settings card and a phone, one a row where even two do not fit, so no label
            // is cut short.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    mailButton
                    calendarButton
                    linearButton
                    gitHubButton
                    clickUpButton
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        mailButton
                        calendarButton
                        linearButton
                    }
                    HStack(spacing: 8) {
                        gitHubButton
                        clickUpButton
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        mailButton
                        calendarButton
                    }
                    HStack(spacing: 8) {
                        linearButton
                        gitHubButton
                    }
                    clickUpButton
                }
                VStack(alignment: .leading, spacing: 8) {
                    mailButton
                    calendarButton
                    linearButton
                    gitHubButton
                    clickUpButton
                }
            }
            .buttonStyle(.budSecondary)
        }
    }

    private var mailButton: some View {
        Button { present(.connectMail(account: nil)) } label: {
            BudButtonLabel(title: "Connect mail…", systemImage: "envelope")
        }
    }

    private var calendarButton: some View {
        Button { present(.connectCalendar) } label: {
            BudButtonLabel(title: "Connect calendar…", systemImage: "calendar")
        }
    }

    private var linearButton: some View {
        Button { present(.connectLinear) } label: {
            BudButtonLabel(title: "Connect Linear…", systemImage: SoilView.symbol(.linear))
        }
    }

    private var gitHubButton: some View {
        Button { present(.connectGitHub) } label: {
            BudButtonLabel(title: "Connect GitHub…", systemImage: SoilView.symbol(.github))
        }
    }

    private var clickUpButton: some View {
        Button { present(.connectClickUp) } label: {
            BudButtonLabel(title: "Connect ClickUp…", systemImage: SoilView.symbol(.clickup))
        }
    }

    private func row(_ account: SourceAccount) -> some View {
        HStack(spacing: 8) {
            Image(systemName: SoilView.symbol(account.kind))
                .foregroundStyle(Theme.text2)
            VStack(alignment: .leading, spacing: 2) {
                Text(account.name).textRole(.label)
                Text(sources.problems[account.id] ?? SourcesText.status(account))
                    .textRole(.caption)
                    .foregroundStyle(sources.problems[account.id] == nil ? Theme.text3 : Theme.rose)
            }
            Spacer()
            if account.locked {
                Button("Sign in") { present(.connectMail(account: account.id)) }
                    .buttonStyle(.budGhost)
            } else if account.kind == .calendar {
                Button("Calendars…") { present(.calendars(account: account.id)) }
                    .buttonStyle(.budGhost)
            }
            Button("Disconnect") { sources.disconnect(account.id) }
                .buttonStyle(.budGhost)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("source-\(account.id)")
    }
}

/// Connect mail over JMAP: the session address and an API token, then the mailbox the soil shows.
/// With an account, only the token: signing this device in to an account another one connected.
struct ConnectMailSheet: View {
    @ObservedObject var sources: SourceStore
    let account: String?
    let close: () -> Void

    @State private var name = ""
    @State private var session = SourcesText.defaultSession
    @State private var token = ""
    @State private var boxes: [JMAPMail.Mailbox] = []
    @State private var picked: String?
    @State private var busy = false
    @State private var problem: String?

    var body: some View {
        DialogBody(title: account == nil ? "Connect mail" : "Sign in on this device", text: SourcesText.connectBody) {
            VStack(alignment: .leading, spacing: 10) {
                if boxes.isEmpty {
                    if account == nil {
                        TextField("Name, as in Work mail", text: $name)
                        TextField("Session address", text: $session)
                            .textRole(.mono)
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            .keyboardType(.URL)
                            #endif
                            .autocorrectionDisabled()
                    }
                    SecureField(account == nil ? "API token" : "Token or app password", text: $token)
                        .accessibilityIdentifier("source-token")
                } else {
                    Text("Show this mailbox below the soil").textRole(.label).foregroundStyle(Theme.text2)
                    DialogList {
                        ForEach(boxes) { box in
                            DialogChoice(on: picked == box.id, title: box.name, caption: box.role == "inbox" ? "Your Inbox" : "") {
                                picked = box.id
                            }
                        }
                    }
                }
                if let problem {
                    Text(problem).textRole(.caption).foregroundStyle(Theme.rose)
                }
            }
            .textFieldStyle(.roundedBorder)
        } actions: {
            Button(action: close) { BudButtonLabel(title: "Cancel") }
                .buttonStyle(.budSecondary)
                .keyboardShortcut(.cancelAction)
            Button(action: next) { BudButtonLabel(title: busy ? "Checking…" : nextTitle) }
                .buttonStyle(.budPrimary)
                .keyboardShortcut(.defaultAction)
                .disabled(busy || token.isEmpty || (boxes.isEmpty == false && picked == nil))
        }
    }

    private var nextTitle: String {
        if account != nil { return "Sign in" }
        return boxes.isEmpty ? "Continue" : "Connect"
    }

    private func next() {
        if let account {
            // The read behind the sign-in takes a while; the sheet does not wait for it.
            let key = token
            Task { await sources.signIn(account, token: key) }
            close()
            return
        }
        guard let url = URL(string: session.trimmingCharacters(in: .whitespaces)), url.scheme == "https" else {
            problem = SourcesText.badAddress
            return
        }
        if let picked {
            // Connecting reads the account over the network; the sheet closes at once and the
            // account's row shows meanwhile, so a second press cannot add it again.
            let (name, key) = (name, token)
            Task { await sources.connectMail(name: name, session: url, token: key, mailbox: picked) }
            close()
            return
        }
        busy = true
        problem = nil
        Task {
            do {
                let found = try await sources.mailboxes(session: url, token: token)
                boxes = found
                picked = found.first?.id
            } catch {
                problem = SourcesText.problem(error)
            }
            busy = false
        }
    }
}
/// Connect a calendar account over CalDAV: the server, a user name and an app password, then the
/// calendars the soil shows. With an account, only the calendars: changing what a connected one reads.
struct ConnectCalendarSheet: View {
    @ObservedObject var sources: SourceStore
    var account: String?
    let close: () -> Void

    @State private var server = SourcesText.servers[0].url
    @State private var other = ""
    @State private var name = ""
    @State private var user = ""
    @State private var password = ""
    @State private var calendars: [CalDAV.Calendar] = []
    @State private var picked: Set<URL> = []
    @State private var busy = false
    @State private var problem: String?

    var body: some View {
        DialogBody(title: account == nil ? "Connect a calendar" : "Calendars", text: SourcesText.calendarBody) {
            VStack(alignment: .leading, spacing: 10) {
                if let account, calendars.isEmpty {
                    Text(problem == nil ? "Asking the server for its calendars…" : "")
                        .textRole(.caption).foregroundStyle(Theme.text3)
                        .onAppear { load(account) }
                } else if calendars.isEmpty {
                    ForEach(SourcesText.servers, id: \.url) { choice in
                        DialogChoice(on: server == choice.url, title: choice.name, caption: choice.caption) { server = choice.url }
                    }
                    DialogChoice(on: server.isEmpty, title: "Another server", caption: "Any CalDAV address") { server = "" }
                    if server.isEmpty {
                        TextField("https://", text: $other)
                            .textRole(.mono)
                            .autocorrectionDisabled()
                    }
                    TextField("Name, as in Home", text: $name)
                    TextField("User name or email", text: $user)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                    SecureField("App password", text: $password)
                } else {
                    HStack {
                        Text("Show these calendars below the soil").textRole(.label).foregroundStyle(Theme.text2)
                        Spacer()
                        Button(chosen.count == calendars.count ? "None" : "All") {
                            picked = chosen.count == calendars.count ? [] : Set(calendars.map(\.url))
                        }
                        .buttonStyle(.budGhost)
                    }
                    DialogList {
                        ForEach(calendars) { calendar in
                            DialogChoice(on: picked.contains(calendar.url), title: calendar.name, caption: "") {
                                if picked.contains(calendar.url) { picked.remove(calendar.url) } else { picked.insert(calendar.url) }
                            }
                        }
                    }
                }
                if let problem {
                    Text(problem).textRole(.caption).foregroundStyle(Theme.rose)
                }
            }
            .textFieldStyle(.roundedBorder)
        } actions: {
            Button(action: close) { BudButtonLabel(title: "Cancel") }
                .buttonStyle(.budSecondary)
                .keyboardShortcut(.cancelAction)
            Button(action: next) { BudButtonLabel(title: busy ? "Checking…" : nextTitle) }
                .buttonStyle(.budPrimary)
                .keyboardShortcut(.defaultAction)
                .disabled(busy || (account == nil ? user.isEmpty || password.isEmpty : calendars.isEmpty) || (!calendars.isEmpty && chosen.isEmpty))
        }
    }

    private var nextTitle: String {
        if account != nil { return "Save" }
        return calendars.isEmpty ? "Continue" : "Connect"
    }

    /// The chosen calendars, in the server's order.
    private var chosen: [CalDAV.Calendar] { calendars.filter { picked.contains($0.url) } }

    /// Changing a connected account: its calendars come with the password this device keeps.
    private func load(_ account: String) {
        busy = true
        Task {
            do {
                let found = try await sources.calendars(of: account)
                calendars = found
                // The ones it reads that the server still lists; the first when none is left.
                let reading = Set(sources.calendarPicks(of: account).map(\.url)).intersection(found.map(\.url))
                picked = reading.isEmpty ? Set(found.prefix(1).map(\.url)) : reading
                if found.isEmpty { problem = SourcesText.noCalendars }
            } catch {
                problem = SourcesText.problem(error)
            }
            busy = false
        }
    }

    private func next() {
        if let account {
            // Saving reads the calendars over the network; the sheet does not wait for it.
            let chosen = chosen
            Task { await sources.setCalendars(account, chosen) }
            close()
            return
        }
        let address = (server.isEmpty ? other : server).trimmingCharacters(in: .whitespaces)
        guard let url = URL(string: address), url.scheme == "https" else {
            problem = SourcesText.badAddress
            return
        }
        if !calendars.isEmpty {
            // Connecting reads the calendars over the network; the sheet closes at once and the
            // account's row shows meanwhile, so a second press cannot add it again.
            let (name, user, password, chosen) = (name, user, password, chosen)
            Task { await sources.connectCalendar(name: name, server: url, user: user, password: password, calendars: chosen) }
            close()
            return
        }
        busy = true
        problem = nil
        Task {
            do {
                let found = try await sources.calendars(server: url, user: user, password: password)
                calendars = found
                picked = Set(found.prefix(1).map(\.url))
                if found.isEmpty { problem = SourcesText.noCalendars }
            } catch {
                problem = SourcesText.problem(error)
            }
            busy = false
        }
    }
}

/// Connect an account a token alone reads, Linear, GitHub or ClickUp: a name and the token, checked
/// before the account is added.
struct ConnectTokenSheet: View {
    @ObservedObject var sources: SourceStore
    let kind: SourceKind
    let close: () -> Void

    @State private var name = ""
    @State private var token = ""
    @State private var busy = false
    @State private var problem: String?
    /// The check of the token, cancelled with the sheet so a retry cannot add the account twice.
    @State private var checking: Task<Void, Never>?

    var body: some View {
        let words = SourcesText.tokenSheet(kind)
        DialogBody(title: words.title, text: words.body) {
            VStack(alignment: .leading, spacing: 10) {
                TextField("Name, as in Work", text: $name)
                SecureField(words.field, text: $token)
                    .accessibilityIdentifier("source-token")
                if let problem {
                    Text(problem).textRole(.caption).foregroundStyle(Theme.rose)
                }
            }
            .textFieldStyle(.roundedBorder)
        } actions: {
            Button(action: close) { BudButtonLabel(title: "Cancel") }
                .buttonStyle(.budSecondary)
                .keyboardShortcut(.cancelAction)
            Button(action: connect) { BudButtonLabel(title: busy ? "Checking…" : "Connect") }
                .buttonStyle(.budPrimary)
                .keyboardShortcut(.defaultAction)
                .disabled(busy || token.isEmpty)
        }
        .onDisappear { checking?.cancel() }
    }

    private func connect() {
        busy = true
        problem = nil
        let key = token.trimmingCharacters(in: .whitespacesAndNewlines)
        let (kind, name) = (kind, name)
        checking = Task {
            do {
                // The account is named after what the token reads unless a name was given.
                let reads = try await sources.check(kind, token: key)
                // Cancelled while checking: the sheet is gone and must not add the account.
                guard !Task.isCancelled else { return }
                // Connecting reads the account over the network; the sheet closes at once.
                Task { await sources.connect(kind, name: name.isEmpty ? reads : name, token: key) }
                close()
            } catch {
                problem = SourcesText.problem(error)
                busy = false
            }
        }
    }
}
#endif

/// The words of Settings › Sources, kept pure so a test reads them on any platform.
public enum SourcesText {
    public static let connectBody = "Bud reads your newest mail over JMAP. Make an API token with read access to mail in your provider's settings."
    public static let defaultSession = "https://api.fastmail.com/jmap/session"
    public static let badAddress = "The address starts with https://."
    public static let calendarBody = "Bud reads the calendars you pick over CalDAV. Use an app password, not your account password."
    public static let linearBody = "Bud shows the open issues assigned to you. Make a personal API key in Linear under Settings › Security & access."
    public static let githubBody = "Bud shows pull requests waiting for your review, issues assigned to you and your open pull requests. Make a fine-grained personal access token on GitHub under Settings › Developer settings, with read access to issues and pull requests."
    public static let clickupBody = "Bud shows the open tasks assigned to you. Make a personal API token in ClickUp under Settings › Apps."
    public static let noCalendars = "No calendar with events was found there."

    /// The words of the sheet that connects an account with a token alone.
    public static func tokenSheet(_ kind: SourceKind) -> (title: String, body: String, field: String) {
        switch kind {
        case .github: return ("Connect GitHub", githubBody, "Personal access token")
        case .linear: return ("Connect Linear", linearBody, "Personal API key")
        case .clickup: return ("Connect ClickUp", clickupBody, "Personal API token")
        // Mail and calendars ask for more than a token and have sheets of their own.
        case .mail, .calendar: return ("Connect \(kind.name)", "", "Token")
        }
    }
    /// The servers most people use, ready to pick.
    public static let servers: [(name: String, caption: String, url: String)] = [
        ("iCloud", "Make an app password at account.apple.com", "https://caldav.icloud.com/"),
        ("Fastmail", "Make an app password in Settings › Privacy & Security", "https://caldav.fastmail.com/dav/"),
    ]

    public static func status(_ account: SourceAccount) -> String {
        if account.locked { return "Connected on another device" }
        let count = account.items.count
        let items = count == 1 ? "1 item" : "\(count) items"
        if account.calendars > 1 { return "\(account.calendars) calendars · \(items)" }
        return items
    }

    public static func problem(_ error: Error) -> String {
        switch error as? SourceError {
        case .unauthorized: return "The token was refused."
        case .unreadable: return "That address did not answer as expected."
        default: return "Couldn't reach that address."
        }
    }
}
