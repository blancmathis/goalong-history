#if os(macOS)
import AppKit
import SwiftUI

/// What the ask coordinator needs from its window.
@MainActor protocol BlockListAskPresenting: AnyObject {
    func show(message: String)
    func close()
}

/// T-cli-ask: the native « Demande de modification » window. The same NSAlert and secure field as the app's
/// password stops (`RuleStopGrant`), but not modal: the CLI keeps polling and an expiry closes it. Over a full-screen
/// app Goalong is not activated (convention `5fddb7c1`): a quiet banner comes first, the window opens on its click.
@MainActor final class BlockListAskWindow: NSObject, BlockListAskPresenting {
    private let alert = NSAlert()
    private let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 380, height: 24))
    private let note = BlockListAskWindow.makeNote()
    private var banner: NSPanel?
    private let prompt: BlockListAsk.Prompt
    private let onAccept: @MainActor (String) -> Void
    private let onDecline: @MainActor () -> Void
    private var closed = false

    init(prompt: BlockListAsk.Prompt, onAccept: @escaping @MainActor (String) -> Void, onDecline: @escaping @MainActor () -> Void) {
        self.prompt = prompt; self.onAccept = onAccept; self.onDecline = onDecline
        super.init()
        alert.messageText = "Demande de modification"
        alert.informativeText = prompt.text
        // The field, « Verr. Maj activé » while Caps Lock is on, then the refusal (a wrong password, a wait).
        alert.accessoryView = BlockingPasswordHelp.accessory(field, note: note)
        let accept = alert.addButton(withTitle: "Accepter")
        accept.target = self; accept.action = #selector(acceptPressed)
        let decline = alert.addButton(withTitle: "Refuser")
        decline.keyEquivalent = "\u{1b}"; decline.target = self; decline.action = #selector(declinePressed)
        alert.window.initialFirstResponder = field
        alert.window.collectionBehavior.insert([.fullScreenAuxiliary, .moveToActiveSpace])
        alert.window.level = .floating
        alert.layout()
    }

    /// The line under the field: hidden until a refusal.
    static func makeNote(_ text: String = "") -> NSTextField {
        let note = NSTextField(wrappingLabelWithString: text)
        note.textColor = .systemRed; note.font = .systemFont(ofSize: 11); note.preferredMaxLayoutWidth = 380
        note.isHidden = text.isEmpty
        return note
    }

    func present() {
        if MenuBarPanelDismissal.showsFullScreenWindow(NSWorkspace.shared.frontmostApplication) { showBanner() } else { showWindow() }
    }

    func show(message: String) {
        note.stringValue = message; note.isHidden = false
        alert.layout()
        alert.window.makeFirstResponder(field)
    }

    func close() {
        guard !closed else { return }
        closed = true
        field.stringValue = ""
        alert.window.orderOut(nil)
        banner?.orderOut(nil); banner = nil
    }

    private func showWindow() {
        guard !closed else { return }
        banner?.orderOut(nil); banner = nil
        NSApplication.shared.activate(ignoringOtherApps: true)
        alert.window.center()
        alert.window.makeKeyAndOrderFront(nil)
        alert.window.makeFirstResponder(field)
    }

    private func showBanner() {
        guard let screen = NSScreen.main else { return showWindow() }
        let size = NSSize(width: 400, height: BlockListAskBanner.height)
        let frame = NSRect(x: screen.visibleFrame.midX - size.width / 2, y: screen.visibleFrame.maxY - size.height - 12,
                           width: size.width, height: size.height)
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar; panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.contentView = NSHostingView(rootView: BlockListAskBanner(listName: prompt.listName, requester: prompt.requester) { [weak self] in self?.showWindow() })
        panel.orderFrontRegardless()
        banner = panel
    }

    @objc private func acceptPressed() {
        let typed = field.stringValue
        field.stringValue = ""
        onAccept(typed)
    }

    @objc private func declinePressed() { onDecline() }
}

/// The quiet banner shown over a full-screen app: no activation, no keyboard; « Voir » opens the window.
struct BlockListAskBanner: View {
    let listName: String
    var requester = "Un agent"
    let open: () -> Void
    static let height: CGFloat = 64

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "lock.badge.clock").font(.system(size: 20, weight: .medium)).foregroundStyle(LHTheme.secondaryText)
                .frame(width: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text("Demande de modification").font(.system(size: 14, weight: .semibold)).lineLimit(1)
                Text("\(requester) demande de modifier « \(listName) ».")
                    .font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText).lineLimit(1).minimumScaleFactor(0.85)
            }
            Spacer(minLength: 8)
            Button("Voir", action: open)
        }
        .padding(.horizontal, 16).frame(width: 400, height: Self.height)
        .background(GoalongSurface(corner: 14, fill: LHTheme.elevatedBackground, highlighted: true))
        .foregroundStyle(LHTheme.text)
        .accessibilityIdentifier("block-list-ask-banner")
    }
}
#endif
