#if canImport(SwiftUI) && !os(tvOS)
import SwiftUI

/// Today: the day's page. For now its date and name only; the list, the journal and the day's
/// calendar come in their own change.
struct DayPage: View {
    @ObservedObject var store: BudStore

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(store.now, format: .dateTime.day().month(.wide).year())
                .textRole(.eyebrow)
                .foregroundStyle(Theme.text3)
            Text(store.now, format: .dateTime.weekday(.wide))
                .textRole(.title)
                .foregroundStyle(Theme.text)
        }
        .padding(.horizontal, 48)
        .padding(.top, 40)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
#endif
