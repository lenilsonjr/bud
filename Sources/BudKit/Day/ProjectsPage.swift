#if canImport(SwiftUI) && !os(tvOS)
import SwiftUI

/// Projects: every open to-do with to-dos inside, across the areas. For now its title only; the
/// list comes in its own change.
struct ProjectsPage: View {
    @ObservedObject var store: BudStore

    var body: some View {
        Text("Projects")
            .textRole(.title)
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 48)
            .padding(.top, 40)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
#endif
