#if canImport(SwiftUI)
import Foundation

/// The links a widget opens the app with, followed in the store. A link to a bud the tree has
/// not read yet, as on a cold launch, waits for the reload that brings it; the Inbox's add line
/// is asked of the Inbox page, which takes the ask once it is up.
extension BudStore {
    public func follow(_ link: DeepLink) {
        modal = nil
        searching = false
        pendingLink = nil
        switch link {
        case .today: show(.today)
        case .inbox: show(.inbox)
        case .inboxAdd:
            show(.inbox)
            wantsInboxLine = true
        case .bud(let id):
            if link.waits(in: tree) { pendingLink = link } else { _ = open(.bud(id)) }
        }
    }

    /// Opens the bud a link waits for, once the tree holds it.
    func followPendingLink() {
        guard let link = pendingLink, !link.waits(in: tree) else { return }
        follow(link)
    }
}
#endif
