import SwiftUI

/// The one screen. A pill at the top opens the text entry (keyboard, dictation and scribble);
/// what comes back is sent. While the iPhone has no Bud app, a hint sits under the pill. Below,
/// the lines sent from this watch, newest first, each over a hairline and marked at the
/// trailing edge once the iPhone has it. Colours come from `WatchTheme`; the type is the
/// watch's system font, which Bud's own faces do not reach here.
struct CaptureFace: View {
    @ObservedObject var session: WatchSession

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                TextFieldLink(prompt: Text("Add to the Inbox")) {
                    HStack(spacing: 8) {
                        Image(systemName: "plus")
                            .foregroundStyle(WatchTheme.leaf)
                        Text("Add to the Inbox")
                            .foregroundStyle(WatchTheme.text)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(WatchTheme.raised, in: Capsule())
                } onSubmit: { text in
                    session.send(text)
                }
                .buttonStyle(.plain)

                if session.needsPhoneApp {
                    Text("Open Bud on your iPhone once")
                        .foregroundStyle(WatchTheme.leaf)
                        .padding(.horizontal, 10)
                        .padding(.top, 10)
                }

                ForEach(Array(session.sent.entries.enumerated()), id: \.element.id) { index, entry in
                    row(entry, last: index == session.sent.entries.count - 1)
                }
            }
        }
        .background(Color.black)
    }

    private func row(_ entry: SentWatchLines.Entry, last: Bool) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(entry.line.text)
                    .foregroundStyle(WatchTheme.text)
                Spacer(minLength: 6)
                if entry.taken {
                    Image(systemName: "checkmark")
                        .font(.footnote)
                        .foregroundStyle(WatchTheme.leaf)
                        .accessibilityLabel("On your iPhone")
                }
            }
            .padding(.vertical, 8)
            if !last {
                Rectangle()
                    .fill(WatchTheme.line)
                    .frame(height: 1)
            }
        }
        .padding(.horizontal, 10)
    }
}
