#if os(macOS)
import SwiftUI

/// The last action of a page, that one click takes back.
struct PageUndo: Identifiable {
    let id = UUID()
    let text: String
    let restore: () -> Void
}

/// « … supprimé. Annuler »: the one look of this line, on every page.
struct PageDoneBar: View {
    let text: String
    var identifier = "page-undo"
    /// Nil: nothing to take back.
    let onUndo: (() -> Void)?
    var body: some View {
        HStack(spacing: 14) {
            Text(text).homeText(13, HomeTheme.onInk).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            if let onUndo {
                Button(action: onUndo) {
                    Text("Annuler").homeText(13, .semibold, HomeTheme.onInk).underline().frame(height: 24).contentShape(Rectangle())
                }
                .buttonStyle(.plain).keyboardShortcut("z", modifiers: .command).accessibilityIdentifier(identifier)
            }
        }
        .frame(minHeight: 24).padding(.horizontal, 16).padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(HomeTheme.ink))
        .padding(.horizontal, 24).padding(.bottom, 20)
        .accessibilityElement(children: .contain)
    }
}

/// At the bottom of the page for eight seconds: what was done, and « Annuler ».
struct PageUndoBar: View {
    @Binding var undo: PageUndo?
    static let seconds: UInt64 = 8
    @Environment(\.goalongReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if let value = undo {
                PageDoneBar(text: value.text) { value.restore(); undo = nil }.transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: undo?.id)
        .taskWhenShown(id: undo?.id) {
            guard undo != nil else { return }
            try? await Task.sleep(nanoseconds: Self.seconds * 1_000_000_000)
            if !Task.isCancelled { undo = nil }
        }
    }
}
#endif
