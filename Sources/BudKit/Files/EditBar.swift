import Foundation

/// What the bar above the iPhone's keyboard does to the source: each action is one replacement
/// in the text, worked out here so the text view can make it and keep it on its undo stack.
/// Offsets are UTF-16, the way a text view counts its selection.
public enum EditAction: String, CaseIterable, Sendable {
    /// Toggles "## " at the start of the line.
    case heading
    /// Wraps the selection in `**`; with nothing selected, the caret lands between them.
    case bold
    /// Toggles "- " at the start of the line; a task line becomes a plain item.
    case list
    /// Starts the line with "- [ ] "; on a task line, toggles `[x]`.
    case task
    /// Types `[[` at the caret, around the selection when there is one, so the picker opens.
    case link

    /// One replacement: `range` of the text becomes `text`, and the selection is then `selection`.
    public struct Edit: Equatable, Sendable {
        public var range: Range<Int>
        public var text: String
        public var selection: Range<Int>
    }

    /// The edit this action makes to `source` with `selection` selected.
    public func edit(_ source: String, selection: Range<Int>) -> Edit {
        let units = Array(source.utf16)
        let lower = min(max(0, selection.lowerBound), units.count)
        let upper = min(max(lower, selection.upperBound), units.count)
        let picked = lower..<upper
        switch self {
        case .bold:
            let inner = Self.string(units[picked])
            return Edit(range: picked, text: "**\(inner)**", selection: (lower + 2)..<(upper + 2))
        case .link:
            let inner = Self.string(units[picked])
            let end = lower + 2 + inner.utf16.count
            return Edit(range: picked, text: "[[\(inner)", selection: end..<end)
        case .heading, .list, .task:
            return lineEdit(units, picked)
        }
    }

    /// An edit to the marks at the start of the selection's line, after its indent.
    private func lineEdit(_ units: [UTF16.CodeUnit], _ picked: Range<Int>) -> Edit {
        let newline = UTF16.CodeUnit(UInt8(ascii: "\n"))
        var start = picked.lowerBound
        while start > 0, units[start - 1] != newline { start -= 1 }
        var end = start
        while end < units.count, units[end] != newline { end += 1 }
        let line = Self.string(units[start..<end])
        let lead = line.prefix { $0 == " " || $0 == "\t" }
        let indent = lead.utf16.count
        let body = String(line.dropFirst(lead.count))
        let (old, new) = marks(body)
        let at = start + indent
        let delta = new.utf16.count - old
        func moved(_ offset: Int) -> Int {
            if offset <= at { return offset }
            if offset < at + old { return at + new.utf16.count }
            return offset + delta
        }
        return Edit(range: at..<(at + old), text: new, selection: moved(picked.lowerBound)..<moved(picked.upperBound))
    }

    /// How many UTF-16 units of marks the line starts with that this action replaces, and what
    /// replaces them.
    private func marks(_ body: String) -> (Int, String) {
        let heading = Self.headingMark(body)
        let task = Self.taskMark(body)
        let item = body.hasPrefix("- ") || body.hasPrefix("* ") || body.hasPrefix("+ ") ? 2 : 0
        switch self {
        case .heading:
            if body.hasPrefix("## ") { return (3, "") }
            return (heading, "## ")
        case .list:
            if let task { return (task.count, "- ") }
            if item > 0 { return (item, "") }
            return (heading, "- ")
        case .task:
            if let task { return (task.count, task.done ? "- [ ] " : "- [x] ") }
            if item > 0 { return (item, "- [ ] ") }
            return (heading, "- [ ] ")
        case .bold, .link:
            return (0, "")
        }
    }

    /// The length of a heading mark, "# " to "###### ", the line starts with; 0 for none.
    private static func headingMark(_ body: String) -> Int {
        let hashes = body.prefix { $0 == "#" }.count
        guard (1...6).contains(hashes), body.dropFirst(hashes).first == " " else { return 0 }
        return hashes + 1
    }

    /// The task mark the line starts with, "- [ ] " or "- [x] ", and whether it is checked.
    private static func taskMark(_ body: String) -> (count: Int, done: Bool)? {
        let chars = Array(body.prefix(6))
        guard chars.count == 6, "-*+".contains(chars[0]), chars[1] == " ", chars[2] == "[", chars[4] == "]", chars[5] == " "
        else { return nil }
        switch chars[3] {
        case " ": return (6, false)
        case "x", "X": return (6, true)
        default: return nil
        }
    }

    private static func string<C: Collection>(_ units: C) -> String where C.Element == UTF16.CodeUnit {
        String(decoding: Array(units), as: UTF16.self)
    }
}

#if os(iOS)
import SwiftUI
import UIKit

/// Hands the bar's actions to the source editor's text view, which makes each one through
/// `replace` so Undo takes it back.
@MainActor final class SourceEditHandle {
    weak var view: UITextView?

    func perform(_ action: EditAction) {
        guard let view else { return }
        let text: String = view.text
        let selected = view.selectedRange
        let edit = action.edit(text, selection: selected.location..<(selected.location + selected.length))
        guard let start = view.position(from: view.beginningOfDocument, offset: edit.range.lowerBound),
              let end = view.position(from: start, offset: edit.range.count),
              let span = view.textRange(from: start, to: end) else { return }
        view.replace(span, withText: edit.text)
        view.selectedRange = NSRange(location: edit.selection.lowerBound, length: edit.selection.count)
        // A replace made in code may not tell the delegate: the page hears of it either way.
        if (view.text as String) != text, let delegate = view.delegate {
            delegate.textViewDidChange?(view)
        }
    }
}

/// The bar above the iPhone's keyboard while the body is edited: heading, bold, list, task and
/// link act on the line or the selection, Done ends the edit.
struct EditBar: View {
    let perform: (EditAction) -> Void
    let done: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            ForEach(EditAction.allCases, id: \.self) { action in
                Button { perform(action) } label: {
                    Self.label(action)
                        .frame(width: 44, height: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.text)
                .accessibilityLabel(Self.name(action))
                .accessibilityIdentifier("edit-bar-\(action.rawValue)")
            }
            Spacer()
            Button("Done", action: done)
                .textRole(.heading)
                .foregroundStyle(Theme.leaf)
                .buttonStyle(.plain)
                .accessibilityIdentifier("body-done")
        }
    }

    @ViewBuilder static func label(_ action: EditAction) -> some View {
        switch action {
        case .heading: Text("H").textRole(.heading)
        case .bold: Image(systemName: "bold").textRole(.heading)
        case .list: Image(systemName: "list.bullet").textRole(.heading)
        case .task: Image(systemName: "checkmark.square").textRole(.heading)
        case .link: Image(systemName: "link").textRole(.heading)
        }
    }

    static func name(_ action: EditAction) -> String {
        switch action {
        case .heading: return "Heading"
        case .bold: return "Bold"
        case .list: return "List"
        case .task: return "To-do"
        case .link: return "Link"
        }
    }
}
#endif
