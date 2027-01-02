#if os(macOS)
import AppKit
import SwiftUI

/// One line to type in, like the other fields. A text pasted over several lines goes to `onLines` with its line breaks:
/// SwiftUI's own field turns them into spaces.
struct PageLinesField: NSViewRepresentable {
    @Binding var text: String
    let label: String
    let id: String
    /// Nil: Return belongs to the main button of the sheet.
    var onSubmit: (() -> Void)?
    /// Called when the person leaves the field; Return leaves it too.
    var onEnd: (() -> Void)?
    /// Set: the field takes the keyboard as soon as it is in its window, then calls it once.
    var onKeyboard: (() -> Void)?
    var font = NSFont.systemFont(ofSize: 13)
    let onLines: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> NSTextField {
        let field = Field(frame: .zero)
        field.isBordered = false; field.drawsBackground = false; field.focusRingType = .none
        field.isEditable = true; field.isSelectable = true
        field.font = font; field.textColor = NSColor(HomeTheme.ink)
        field.usesSingleLineMode = true; field.cell?.isScrollable = true; field.lineBreakMode = .byClipping
        field.delegate = context.coordinator
        field.setContentHuggingPriority(.defaultLow, for: .horizontal); field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setAccessibilityLabel(label); field.setAccessibilityIdentifier(id)
        // VoiceOver reads the cell, not the field around it.
        field.cell?.setAccessibilityLabel(label); field.cell?.setAccessibilityIdentifier(id)
        field.editor.onLines = { [weak coordinator = context.coordinator] in coordinator?.parent.onLines($0) }
        return field
    }
    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
        (field as? Field)?.onKeyboard = onKeyboard
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: PageLinesField
        init(_ parent: PageLinesField) { self.parent = parent }
        func controlTextDidChange(_ note: Notification) {
            guard let field = note.object as? NSTextField, field.stringValue != parent.text else { return }
            parent.text = field.stringValue
            // A text too long is cut by the page.
            if field.stringValue != parent.text { field.stringValue = parent.text }
        }
        func controlTextDidEndEditing(_ note: Notification) { parent.onEnd?() }
        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.insertNewline(_:)) else { return false }
            if let submit = parent.onSubmit { submit(); return true }
            guard parent.onEnd != nil else { return false }
            control.window?.makeFirstResponder(nil)
            return true
        }
    }

    private final class Field: NSTextField {
        /// Its own editor, kept here: a cell is copied by AppKit and must hold nothing.
        let editor = Editor(frame: .zero)
        var onKeyboard: (() -> Void)? { didSet { takeKeyboard() } }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); takeKeyboard() }
        /// One turn later: during the update of the page, the field is not where it will be.
        private func takeKeyboard() {
            guard onKeyboard != nil, window != nil else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, let done = self.onKeyboard, let window = self.window else { return }
                self.onKeyboard = nil
                if window.makeFirstResponder(self) { done() }
            }
        }
        override class var cellClass: AnyClass? { get { Cell.self } set {} }
        override init(frame: NSRect) {
            super.init(frame: frame)
            editor.isFieldEditor = true; editor.allowsUndo = true
            // Black like in every other field; its own editor takes the blue of macOS by default.
            editor.insertionPointColor = NSColor(LHTheme.accent)
        }
        required init?(coder: NSCoder) { nil }
    }
    private final class Cell: NSTextFieldCell {
        override func fieldEditor(for controlView: NSView) -> NSTextView? { (controlView as? Field)?.editor }
    }
    private final class Editor: NSTextView {
        var onLines: ((String) -> Void)?
        /// The text AppKit is about to insert. Goalong never reads the clipboard itself (audit_privacy_boundaries.sh).
        override func shouldChangeText(inRanges ranges: [NSValue], replacementStrings: [String]?) -> Bool {
            if let onLines, let text = replacementStrings?.joined().trimmingCharacters(in: .whitespacesAndNewlines), text.contains(where: \.isNewline) {
                onLines(text)
                return false
            }
            return super.shouldChangeText(inRanges: ranges, replacementStrings: replacementStrings)
        }
    }
}
#endif
