import SwiftUI

/// The one screen: a tap opens the keyboard, dictation and scribble; what comes back is sent.
/// Colours come from `WatchTheme`; the type is the watch's system font, which Bud's own faces
/// do not reach here.
/// Below, the lines sent from this watch, newest first, each marked once the iPhone has it.
struct CaptureFace: View {
    @ObservedObject var session: WatchSession

    var body: some View {
        List {
            Section {
                TextFieldLink(prompt: Text("Add to the Inbox")) {
                    Label("Add to the Inbox", systemImage: "plus")
                        .foregroundStyle(WatchTheme.text)
                } onSubmit: { text in
                    session.send(text)
                }
                if session.needsPhoneApp {
                    Text("Open Bud on your iPhone once")
                        .font(.footnote)
                        .foregroundStyle(WatchTheme.text2)
                }
            }
            if !session.sent.entries.isEmpty {
                Section {
                    ForEach(session.sent.entries) { entry in
                        HStack(alignment: .firstTextBaseline) {
                            Text(entry.line.text)
                                .foregroundStyle(WatchTheme.text)
                            Spacer(minLength: 4)
                            if entry.taken {
                                Image(systemName: "checkmark")
                                    .font(.footnote)
                                    .foregroundStyle(WatchTheme.leaf)
                                    .accessibilityLabel("On your iPhone")
                            }
                        }
                    }
                }
            }
        }
    }
}
