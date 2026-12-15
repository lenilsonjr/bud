#if canImport(SwiftUI) && os(macOS)
import SwiftUI

/// The face of the ⌥Space panel: one line, where it lands (the Inbox unless Today or Note is
/// picked), where it came from, Return to capture and Esc to close. The AppKit panel around it lives in the app.
public struct CapturePanelView: View {
    @Environment(\.keys) private var keys
    let from: String?
    let onCapture: (CaptureRelay.Line) -> Void
    let onClose: () -> Void
    @State private var text = ""
    @State private var landing: CaptureRelay.Landing = .inbox
    @FocusState private var typing: Bool

    public static let size = CGSize(width: 520, height: 150)

    public init(from: String?, onCapture: @escaping (CaptureRelay.Line) -> Void, onClose: @escaping () -> Void) {
        self.from = from
        self.onCapture = onCapture
        self.onClose = onClose
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "leaf.fill")
                    .foregroundStyle(Theme.leaf)
                TextField("Capture a thought", text: $text)
                    .textFieldStyle(.plain)
                    .textRole(.heading)
                    .foregroundStyle(Theme.text)
                    .focused($typing)
                    .onSubmit(capture)
                Keycap(keys.key(for: .close))
            }
            .padding(.horizontal, 12)
            .frame(height: 44)
            .background(Theme.canvas, in: RoundedRectangle(cornerRadius: Radius.field, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.field, style: .continuous).stroke(typing ? Theme.leafLine : Theme.lineStrong, lineWidth: 1))
            HStack(spacing: 12) {
                Segmented(selection: $landing, options: CaptureRelay.Landing.allCases) { $0.title }
                Spacer()
                if let origin = CaptureRelay.Line.origin(from) {
                    Text(origin)
                        .textRole(.caption)
                        .foregroundStyle(Theme.text3)
                        .lineLimit(1)
                }
            }
        }
        .padding(16)
        .frame(width: Self.size.width, height: Self.size.height)
        .background(Theme.raised, in: RoundedRectangle(cornerRadius: Radius.sheet, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.sheet, style: .continuous).stroke(Theme.line, lineWidth: 1))
        .shadow(color: Theme.shadowStrong, radius: 24, y: 12)
        .textRole(.body)
        .foregroundStyle(Theme.text)
        .tint(Theme.leaf)
        .onAppear { text = ""; landing = .inbox; typing = true }
        .onExitCommand(perform: onClose)
    }

    private func capture() {
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return }
        onCapture(CaptureRelay.Line(text: line, landing: landing, from: from))
        text = ""
        onClose()
    }
}
#endif
