#if os(macOS)
import AppKit
import LocalHistoryCore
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
        // The field, « Verr. Maj activé » while Caps Lock is on, then the refusal (a wrong password, a wait).
        let entry = BlockingPasswordHelp.accessory(field, note: note)
        if prompt.sections.isEmpty {
            alert.informativeText = prompt.text
            alert.accessoryView = entry
        } else {
            // Several lists: their lines scroll; the count, the field and the two buttons never leave the screen.
            alert.informativeText = prompt.headline + "\n\n" + prompt.footer
            // Under 300 pt of frame NSAlert keeps the narrow layout of the one-list window (measured on macOS 26).
            let room = (NSScreen.main?.visibleFrame.height ?? 800) - 440
            alert.accessoryView = Self.planAccessory(prompt, entry: entry, maxHeight: min(260, max(140, room)))
        }
        let accept = alert.addButton(withTitle: "Accepter")
        accept.target = self; accept.action = #selector(acceptPressed)
        let decline = alert.addButton(withTitle: "Refuser")
        decline.keyEquivalent = "\u{1b}"; decline.target = self; decline.action = #selector(declinePressed)
        alert.window.initialFirstResponder = field
        if #available(macOS 14.0, *) { field.contentType = .newPassword }
        alert.window.collectionBehavior.insert([.fullScreenAuxiliary, .moveToActiveSpace])
        alert.window.level = .floating
        alert.layout()
    }

    /// The lists of a plan in a frame that scrolls (a scroller stays in sight when there is more), above the password.
    static func planAccessory(_ prompt: BlockListAsk.Prompt, entry: NSView, maxHeight: CGFloat) -> NSView {
        let width: CGFloat = 380
        let text = NSTextView(frame: NSRect(x: 0, y: 0, width: width, height: 10))
        text.isEditable = false; text.isSelectable = true; text.drawsBackground = false
        text.textContainerInset = NSSize(width: 6, height: 10)
        text.isVerticallyResizable = true; text.isHorizontallyResizable = false
        text.minSize = .zero; text.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        text.autoresizingMask = .width
        text.textContainer?.widthTracksTextView = true
        text.textStorage?.setAttributedString(planText(prompt))
        text.setAccessibilityLabel("Changements demandés")
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: width, height: maxHeight))
        scroll.borderType = .noBorder; scroll.autohidesScrollers = false
        scroll.drawsBackground = true; scroll.backgroundColor = .textBackgroundColor
        scroll.wantsLayer = true; scroll.layer?.cornerRadius = 8; scroll.layer?.masksToBounds = true
        scroll.documentView = text
        func fit(_ width: CGFloat) {
            guard let container = text.textContainer, let layout = text.layoutManager else { return }
            text.setFrameSize(NSSize(width: width, height: text.frame.height))
            layout.ensureLayout(for: container)
            text.setFrameSize(NSSize(width: width, height: ceil(layout.usedRect(for: container).height) + 20))
        }
        // The frame shrinks to a short text, never past `maxHeight`. Past it the scroller is always in sight: what
        // becomes weaker comes last.
        fit(width)
        if text.frame.height > maxHeight {
            scroll.hasVerticalScroller = true; scroll.scrollerStyle = .legacy
            scroll.tile()
            fit(scroll.contentSize.width)
        }
        let height = min(maxHeight, ceil(text.frame.height))
        let stack = NSStackView(views: [scroll, entry])
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 14
        stack.frame = NSRect(x: 0, y: 0, width: width, height: height + 14 + entry.frame.height)
        NSLayoutConstraint.activate([scroll.widthAnchor.constraint(equalToConstant: width), scroll.heightAnchor.constraint(equalToConstant: height),
                                     entry.widthAnchor.constraint(equalToConstant: width), entry.heightAnchor.constraint(equalToConstant: entry.frame.height)])
        return stack
    }
    private static func planText(_ prompt: BlockListAsk.Prompt) -> NSAttributedString {
        let result = NSMutableAttributedString()
        func add(_ line: String, bold: Bool, before: CGFloat) {
            let style = NSMutableParagraphStyle()
            style.paragraphSpacingBefore = result.length == 0 ? 0 : before
            if !bold { style.headIndent = 10; style.tabStops = [NSTextTab(textAlignment: .left, location: 10)] }
            result.append(NSAttributedString(string: (result.length == 0 ? "" : "\n") + (bold ? line : "•\t" + line), attributes: [
                .font: NSFont.systemFont(ofSize: 12, weight: bold ? .semibold : .regular),
                .foregroundColor: NSColor.labelColor, .paragraphStyle: style]))
        }
        for part in prompt.sections {
            add(part.name, bold: true, before: 12)
            for line in part.lines { add(line, bold: false, before: 3) }
        }
        if !prompt.weakerLines.isEmpty {
            add("Plus faible", bold: true, before: 16)
            for line in prompt.weakerLines { add(line, bold: false, before: 3) }
        }
        return result
    }

    /// Renders and tests only: the alert as laid out, never put on screen.
    var renderWindow: NSWindow { alert.window }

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
        // Over a block screen too: the question stayed under it, and waited for an answer nobody could give.
        ProofWindow.keepInSight(alert.window)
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
        panel.contentView = NSHostingView(rootView: BlockListAskBanner(listName: prompt.listName, requester: prompt.requester, lists: max(1, prompt.sections.count)) { [weak self] in self?.showWindow() })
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
    /// More than one: a plan, named by its count.
    var lists = 1
    let open: () -> Void
    static let height: CGFloat = 64

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "lock.badge.clock").font(.system(size: 20, weight: .medium)).foregroundStyle(LHTheme.secondaryText)
                .frame(width: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text("Demande de modification").font(.system(size: 14, weight: .semibold)).lineLimit(1)
                Text(lists > 1 ? "\(requester) demande de modifier \(FrenchCount.count(lists, "liste", "listes"))." : "\(requester) demande de modifier « \(listName) ».")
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
