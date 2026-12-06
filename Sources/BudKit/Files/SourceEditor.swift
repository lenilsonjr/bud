#if canImport(SwiftUI) && !os(tvOS)
import SwiftUI
import CoreText
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The body's editor: the Markdown stays in the text, its marks drawn quietly and the words they
/// mark drawn as what they are, the way `SourcePass` says. Nothing is hidden or rewritten; the
/// string is the file. A TextKit 1 text view, restyled on every edit by its storage's delegate
/// one line at a time, so the selection and the undo stack never see it.
struct SourceEditor {
    @Binding var text: String
    /// Whether the text view has the keyboard; set from the page to take or give it up.
    @Binding var focused: Bool
    /// Tells a wiki link to a bud from one that names none.
    let tree: Tree
    /// Moves whenever the tree changes, so the tree is read again only then.
    let treeVersion: Int
    /// Moves when the page asks for the keyboard back, as after a pick from the `[[` picker.
    var focusRequest = 0
    /// A key pressed with no modifier, before the text view acts on it; true when the page used it.
    let onKey: (KeyEquivalent) -> Bool
    #if os(iOS)
    /// The bar above the keyboard's way into the text view.
    var editHandle: SourceEditHandle?
    #endif

    /// The read mode's shortest page, so switching does not move what is under the body.
    static let minHeight: CGFloat = 80

    @MainActor final class Coordinator: NSObject {
        var parent: SourceEditor
        let styler = SourceStyler()
        var linkKey: Int?
        var treeVersion: Int?
        /// The focus the page asked for last, so only a change of it moves the keyboard.
        var asked = false
        var focusRequest = 0
        /// The text last read from the view or written into it: the page's text is usually this
        /// very string, which compares at once.
        var lastText = ""
        /// Set while the page's text is written into the view, so the view does not write it back.
        var updating = false

        init(_ parent: SourceEditor) { self.parent = parent }

        /// The view's text made the page's by replacing only what differs, through the text
        /// view so the change can be undone, with the caret after it when it was there.
        func write(_ new: String, into storage: NSTextStorage, selected: NSRange, replace: (NSRange, String) -> Void, select: (NSRange) -> Void) {
            let old = storage.mutableString
            let fresh = new as NSString
            let (oldLength, newLength) = (old.length, fresh.length)
            var prefix = 0
            while prefix < min(oldLength, newLength), old.character(at: prefix) == fresh.character(at: prefix) { prefix += 1 }
            // Never cut a surrogate pair in two.
            if prefix > 0, prefix < oldLength, UTF16.isTrailSurrogate(old.character(at: prefix)) { prefix -= 1 }
            var suffix = 0
            while suffix < min(oldLength, newLength) - prefix,
                  old.character(at: oldLength - 1 - suffix) == fresh.character(at: newLength - 1 - suffix) { suffix += 1 }
            if suffix > 0, UTF16.isTrailSurrogate(old.character(at: oldLength - suffix)) { suffix -= 1 }
            let range = NSRange(location: prefix, length: oldLength - prefix - suffix)
            let inserted = fresh.substring(with: NSRange(location: prefix, length: newLength - prefix - suffix))
            updating = true
            replace(range, inserted)
            updating = false
            lastText = new
            let delta = newLength - oldLength
            let caret: Int
            if selected.location <= range.location {
                caret = selected.location
            } else if selected.location >= range.location + range.length {
                caret = selected.location + delta
            } else {
                caret = range.location + (inserted as NSString).length
            }
            select(NSRange(location: min(max(0, caret), newLength), length: 0))
        }

        /// The tree read again when it changed, and the links drawn again when a bud was
        /// planted, renamed or moved.
        func follow(_ tree: Tree, version: Int, in storage: NSTextStorage) {
            guard version != treeVersion else { return }
            treeVersion = version
            let key = SourceLinks.key(tree)
            guard key != linkKey else { return }
            let first = linkKey == nil
            linkKey = key
            styler.links = SourceLinks(tree)
            if !first { styler.repaintAll(storage) }
        }

        /// Whether the page's text differs from the view's, cheapest test first.
        func differs(_ text: String, from storage: NSTextStorage) -> Bool {
            if text == lastText { return false }
            if text.utf16.count != storage.length { return true }
            return storage.string != text
        }

        /// The focus told to the page after the event that moved it, never inside a view update.
        func focusChanged(_ now: Bool) {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.parent.focused != now else { return }
                self.parent.focused = now
            }
        }
    }

    /// A TextKit 1 stack whose container follows the view's width and grows with the text.
    @MainActor fileprivate static func stack() -> (NSTextStorage, NSTextContainer) {
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        return (storage, container)
    }
}

// MARK: styling

#if os(macOS)
typealias SourceFont = NSFont
typealias SourceColor = NSColor
typealias SourceEditActions = NSTextStorageEditActions
#else
typealias SourceFont = UIFont
typealias SourceColor = UIColor
typealias SourceEditActions = NSTextStorage.EditActions
#endif

/// Turns `SourcePass` runs into the text storage's attributes after each edit. Only attributes
/// change, never characters, so the selection stays where it was and undo records only typing.
final class SourceStyler: NSObject, NSTextStorageDelegate {
    var pass = SourcePass()
    var links: SourceLinks?
    /// Whether an input method is composing; the marked text keeps its look until it is committed.
    var composing: () -> Bool = { false }
    /// What was typed while composing and is still to be drawn.
    private var pending: NSRange?
    private var looks: [SourceLook: [NSAttributedString.Key: Any]] = [:]

    /// What typed text starts as, before its line is drawn again.
    var base: [NSAttributedString.Key: Any] { attributes(SourceLook()) }

    @objc(textStorage:willProcessEditing:range:changeInLength:)
    func textStorage(_ textStorage: NSTextStorage, willProcessEditing editedMask: SourceEditActions, range editedRange: NSRange, changeInLength delta: Int) {
        guard editedMask.contains(.editedCharacters) else { return }
        let text = textStorage.mutableString
        let drawn = pass.edit(text, edited: editedRange, delta: delta)
        if composing() {
            // The commit's own edit may still see the marked text: drawn after it, by `settle`.
            pending = pending.map { NSUnionRange($0, editedRange) } ?? editedRange
            return
        }
        paint(textStorage, pass.runs(drawn, in: text, links: links))
    }

    /// Draws what was typed while composing, once the input method has committed it.
    func settle(_ storage: NSTextStorage) {
        guard let range = pending, !composing() else { return }
        pending = nil
        let text = storage.mutableString
        storage.beginEditing()
        paint(storage, pass.runs(pass.lines(covering: range), in: text, links: links))
        storage.endEditing()
    }

    /// Every line drawn again from what was read: the tree changed, or the type size did.
    func repaintAll(_ storage: NSTextStorage) {
        looks = [:]
        storage.beginEditing()
        paint(storage, pass.runs(Array(pass.lines.indices), in: storage.mutableString, links: links))
        storage.endEditing()
    }

    private func paint(_ storage: NSTextStorage, _ runs: [SourcePass.Run]) {
        for run in runs {
            storage.setAttributes(attributes(run.look), range: NSRange(location: run.range.lowerBound, length: run.range.count))
        }
    }

    func attributes(_ look: SourceLook) -> [NSAttributedString.Key: Any] {
        if let known = looks[look] { return known }
        let paragraph = NSMutableParagraphStyle()
        // The read mode's paragraphs: 1.55 line height on the body size.
        paragraph.lineSpacing = TextRole.body.style.size * 0.55
        var out: [NSAttributedString.Key: Any] = [
            .font: Self.font(look.role, bold: look.bold),
            .foregroundColor: SourceColor(Self.tone(look.ink)),
            .paragraphStyle: paragraph,
        ]
        if look.italic { out[.obliqueness] = 0.18 }
        if look.codeFill { out[.backgroundColor] = SourceColor(Palette.line) }
        looks[look] = out
        return out
    }

    static func tone(_ ink: SourceLook.Ink) -> Tone {
        switch ink {
        case .text: return Palette.text
        case .text2: return Palette.text2
        case .text3: return Palette.text3
        case .amethyst: return Palette.amethyst
        case .leaf: return Palette.leaf
        }
    }

    /// A step of the type scale as a platform font, bold a step or two heavier on the weight
    /// axis of the bundled variable faces.
    static func font(_ role: TextRole, bold: Bool) -> SourceFont {
        _ = FontLoader.registered
        let style = role.style
        let weight = bold ? min(900, max(700, style.weight + 200)) : style.weight
        let variation = SourceFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String)
        let wght = NSNumber(value: 0x7767_6874)
        let descriptor = SourceFontDescriptor(fontAttributes: [
            .family: style.typeface.family,
            variation: [wght: NSNumber(value: weight)],
        ])
        #if os(macOS)
        return NSFont(descriptor: descriptor, size: style.size) ?? NSFont(name: style.typeface.family, size: style.size) ?? .systemFont(ofSize: style.size)
        #else
        // Text drawn with `Font.custom` grows with the reader's text size; so does this.
        return UIFontMetrics(forTextStyle: .body).scaledFont(for: UIFont(descriptor: descriptor, size: style.size))
        #endif
    }
}

#if os(macOS)
typealias SourceFontDescriptor = NSFontDescriptor
#else
typealias SourceFontDescriptor = UIFontDescriptor
#endif

// MARK: macOS

#if os(macOS)
extension SourceEditor: NSViewRepresentable {
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> SourceTextView {
        let (storage, container) = Self.stack()
        let view = SourceTextView(frame: .zero, textContainer: container)
        view.stack = storage
        let coordinator = context.coordinator
        coordinator.follow(tree, version: treeVersion, in: storage)
        coordinator.focusRequest = focusRequest
        coordinator.lastText = text
        coordinator.styler.composing = { [weak view] in view?.hasMarkedText() ?? false }
        storage.delegate = coordinator.styler
        view.delegate = coordinator
        view.isRichText = false
        view.importsGraphics = false
        view.usesFontPanel = false
        view.allowsUndo = true
        view.drawsBackground = false
        view.isVerticallyResizable = false
        view.isHorizontallyResizable = false
        view.textContainerInset = .zero
        // Markdown is the file: quotes, dashes and links stay as they are typed.
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticLinkDetectionEnabled = false
        view.insertionPointColor = NSColor(Palette.text)
        view.typingAttributes = coordinator.styler.base
        storage.setAttributedString(NSAttributedString(string: text, attributes: coordinator.styler.base))
        view.onKey = onKey
        view.onFocus = { [weak coordinator] now in coordinator?.focusChanged(now) }
        return view
    }

    func updateNSView(_ view: SourceTextView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        view.onKey = onKey
        guard let storage = view.textStorage else { return }
        coordinator.follow(tree, version: treeVersion, in: storage)
        if coordinator.differs(text, from: storage) {
            coordinator.write(text, into: storage, selected: view.selectedRange(), replace: { range, inserted in
                if view.shouldChangeText(in: range, replacementString: inserted) {
                    storage.replaceCharacters(in: range, with: inserted)
                    view.didChangeText()
                } else {
                    storage.replaceCharacters(in: range, with: inserted)
                }
            }, select: { view.setSelectedRange($0) })
            view.invalidateIntrinsicContentSize()
        }
        view.wantsFocus = focused
        let isFirst = view.window?.firstResponder === view
        if focusRequest != coordinator.focusRequest {
            coordinator.focusRequest = focusRequest
            if focused, !isFirst { DispatchQueue.main.async { _ = view.window?.makeFirstResponder(view) } }
        }
        defer { coordinator.asked = focused }
        guard focused != coordinator.asked else { return }
        if focused, !isFirst {
            DispatchQueue.main.async { _ = view.window?.makeFirstResponder(view) }
        } else if !focused, isFirst {
            DispatchQueue.main.async { _ = view.window?.makeFirstResponder(nil) }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView view: SourceTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        return CGSize(width: width, height: max(Self.minHeight, view.fittingHeight(for: width)))
    }
}

extension SourceEditor.Coordinator: NSTextViewDelegate {
    func textDidChange(_ notification: Notification) {
        guard let view = notification.object as? SourceTextView else { return }
        if let storage = view.textStorage { styler.settle(storage) }
        guard !updating else { return }
        let text = view.string
        lastText = text
        parent.text = text
        view.invalidateIntrinsicContentSize()
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        guard let view = notification.object as? SourceTextView, let storage = view.textStorage else { return }
        styler.settle(storage)
    }
}

/// The Mac text view: hands bare keys to the page before acting on them, says when it takes or
/// gives up the keyboard, and measures its height for the page.
final class SourceTextView: NSTextView {
    /// The storage at the top of the stack: a text view made on a container does not keep it.
    var stack: NSTextStorage?
    var onKey: (KeyEquivalent) -> Bool = { _ in false }
    var onFocus: (Bool) -> Void = { _ in }
    /// Whether the page wants the keyboard here, for when the view reaches its window.
    var wantsFocus = false

    override func keyDown(with event: NSEvent) {
        if !hasMarkedText(), let key = Key(event), key.modifiers.isEmpty, onKey(key.equivalent) { return }
        super.keyDown(with: event)
    }

    override func becomeFirstResponder() -> Bool {
        let took = super.becomeFirstResponder()
        if took { onFocus(true) }
        return took
    }

    override func resignFirstResponder() -> Bool {
        let gave = super.resignFirstResponder()
        if gave { onFocus(false) }
        return gave
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard wantsFocus, let window else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, window.firstResponder !== self else { return }
            _ = window.makeFirstResponder(self)
        }
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: max(SourceEditor.minHeight, fittingHeight(for: bounds.width)))
    }

    /// The height the text takes at `width`.
    func fittingHeight(for width: CGFloat) -> CGFloat {
        guard width > 0, let container = textContainer, let layout = layoutManager else { return 0 }
        if container.size.width != width {
            container.size = NSSize(width: width, height: CGFloat.greatestFiniteMagnitude)
        }
        layout.ensureLayout(for: container)
        return ceil(layout.usedRect(for: container).height + textContainerInset.height * 2)
    }
}
#endif

// MARK: iOS

#if os(iOS)
extension SourceEditor {
    /// The editor with the bar above the keyboard wired into its text view.
    func editing(with handle: SourceEditHandle) -> SourceEditor {
        var editor = self
        editor.editHandle = handle
        return editor
    }
}

extension SourceEditor: UIViewRepresentable {
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> SourceUITextView {
        let (storage, container) = Self.stack()
        let view = SourceUITextView(frame: .zero, textContainer: container)
        view.stack = storage
        let coordinator = context.coordinator
        coordinator.follow(tree, version: treeVersion, in: storage)
        coordinator.focusRequest = focusRequest
        coordinator.lastText = text
        coordinator.styler.composing = { [weak view] in view?.markedTextRange != nil }
        storage.delegate = coordinator.styler
        view.delegate = coordinator
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.allowsEditingTextAttributes = false
        // Markdown is the file: quotes and dashes stay as they are typed.
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.smartInsertDeleteType = .no
        view.dataDetectorTypes = []
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.typingAttributes = coordinator.styler.base
        storage.setAttributedString(NSAttributedString(string: text, attributes: coordinator.styler.base))
        view.onKey = onKey
        editHandle?.view = view
        _ = view.registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: SourceUITextView, _: UITraitCollection) in
            // A new text size: every font is made again at it.
            coordinator.styler.repaintAll(view.textStorage)
            view.invalidateIntrinsicContentSize()
        }
        return view
    }

    func updateUIView(_ view: SourceUITextView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        view.onKey = onKey
        editHandle?.view = view
        let storage = view.textStorage
        coordinator.follow(tree, version: treeVersion, in: storage)
        if coordinator.differs(text, from: storage) {
            coordinator.write(text, into: storage, selected: view.selectedRange, replace: { range, inserted in
                if let start = view.position(from: view.beginningOfDocument, offset: range.location),
                   let end = view.position(from: start, offset: range.length),
                   let span = view.textRange(from: start, to: end) {
                    view.replace(span, withText: inserted)
                } else {
                    storage.replaceCharacters(in: range, with: inserted)
                }
            }, select: { view.selectedRange = $0 })
            view.invalidateIntrinsicContentSize()
        }
        view.wantsFocus = focused
        if focusRequest != coordinator.focusRequest {
            coordinator.focusRequest = focusRequest
            if focused, !view.isFirstResponder { DispatchQueue.main.async { _ = view.becomeFirstResponder() } }
        }
        defer { coordinator.asked = focused }
        guard focused != coordinator.asked else { return }
        if focused, !view.isFirstResponder {
            DispatchQueue.main.async { _ = view.becomeFirstResponder() }
        } else if !focused, view.isFirstResponder {
            DispatchQueue.main.async { _ = view.resignFirstResponder() }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView view: SourceUITextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        let fit = view.sizeThatFits(CGSize(width: width, height: CGFloat.greatestFiniteMagnitude))
        return CGSize(width: width, height: max(Self.minHeight, ceil(fit.height)))
    }
}

extension SourceEditor.Coordinator: UITextViewDelegate {
    func textViewDidChange(_ view: UITextView) {
        styler.settle(view.textStorage)
        guard !updating else { return }
        let text: String = view.text
        lastText = text
        parent.text = text
        view.invalidateIntrinsicContentSize()
    }

    func textViewDidChangeSelection(_ view: UITextView) {
        styler.settle(view.textStorage)
    }

    func textViewDidBeginEditing(_ view: UITextView) { focusChanged(true) }

    func textViewDidEndEditing(_ view: UITextView) { focusChanged(false) }

    func textView(_ view: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        // A Return or Tab the page used on a hardware keyboard types nothing.
        guard let view = view as? SourceUITextView, let swallowed = view.swallow else { return true }
        return text != swallowed
    }
}

/// The iOS text view: on a hardware keyboard, hands bare keys to the page before acting on them.
final class SourceUITextView: UITextView {
    /// The storage at the top of the stack: a text view made on a container does not keep it.
    var stack: NSTextStorage?
    var onKey: (KeyEquivalent) -> Bool = { _ in false }
    var wantsFocus = false
    /// The text a key the page used would have typed, kept from reaching the text.
    var swallow: String?
    private var handled: Set<UIPress> = []

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard wantsFocus, window != nil else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.isFirstResponder else { return }
            _ = self.becomeFirstResponder()
        }
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var rest: Set<UIPress> = []
        for press in presses {
            if markedTextRange == nil, let key = press.key, let equivalent = Self.equivalent(key), onKey(equivalent) {
                handled.insert(press)
                swallow = equivalent == .return ? "\n" : equivalent == .tab ? "\t" : nil
            } else {
                rest.insert(press)
            }
        }
        if !rest.isEmpty { super.pressesBegan(rest, with: event) }
    }

    override func pressesChanged(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let rest = presses.subtracting(handled)
        if !rest.isEmpty { super.pressesChanged(rest, with: event) }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let rest = presses.subtracting(handled)
        release(presses)
        if !rest.isEmpty { super.pressesEnded(rest, with: event) }
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let rest = presses.subtracting(handled)
        release(presses)
        if !rest.isEmpty { super.pressesCancelled(rest, with: event) }
    }

    /// A key the page used is up: what it would have typed may reach the text again.
    private func release(_ presses: Set<UIPress>) {
        guard !handled.isDisjoint(with: presses) else { return }
        handled.subtract(presses)
        if handled.isEmpty { swallow = nil }
    }

    /// A hardware key with no modifier as the page names it.
    static func equivalent(_ key: UIKey) -> KeyEquivalent? {
        guard key.modifierFlags.intersection([.command, .control, .alternate, .shift]).isEmpty else { return nil }
        switch key.keyCode {
        case .keyboardUpArrow: return .upArrow
        case .keyboardDownArrow: return .downArrow
        case .keyboardLeftArrow: return .leftArrow
        case .keyboardRightArrow: return .rightArrow
        case .keyboardReturnOrEnter: return .return
        case .keyboardTab: return .tab
        case .keyboardEscape: return .escape
        default:
            let typed = key.charactersIgnoringModifiers
            guard typed.count == 1, let character = typed.lowercased().first else { return nil }
            return KeyEquivalent(character)
        }
    }
}
#endif
#endif
