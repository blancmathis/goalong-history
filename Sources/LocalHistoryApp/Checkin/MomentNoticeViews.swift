#if os(macOS)
import AppKit
import LocalHistoryCore
import SwiftUI

/// « Routine du matin · 7 étapes · 13 min », [Commencer] [Plus tard]. Before a block: « Dans 1 h, le Mac se ferme », [OK].
struct MomentNoticeBanner: View {
    let notice: MomentNotice
    let canWait: Bool
    let act: (MomentNoticeAnswer) -> Void
    static let size = CGSize(width: 340, height: 116)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 12) {
                HomeOtto(width: 28).foregroundStyle(HomeTheme.ink).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(notice.title).homeText(14, .semibold, tracking: -0.1, HomeTheme.ink).lineLimit(1).truncationMode(.tail)
                    Text(notice.detail).homeText(12, HomeTheme.muted).monospacedDigit().lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                if notice.isClosing {
                    Button("OK") { act(.gone) }.buttonStyle(HomeMainButtonStyle()).accessibilityIdentifier("moment-notice-ok")
                } else {
                // The second time, or when its hour is nearly over, there is no later.
                Button(canWait ? "Plus tard" : "Fermer") { act(canWait ? .later : .gone) }.buttonStyle(HomeSecondaryButtonStyle(tall: true))
                    .help(canWait ? "Encore une fois, dans 15 minutes" : "").accessibilityIdentifier("moment-notice-later")
                Button("Commencer") { act(.start) }.buttonStyle(HomeMainButtonStyle()).accessibilityIdentifier("moment-notice-start")
                }
            }
        }
        .padding(.horizontal, 16).frame(width: Self.size.width, height: Self.size.height).homeCard()
        .accessibilityElement(children: .contain).accessibilityIdentifier("moment-notice")
    }
}

/// The banner on screen: top right, no activation, no keyboard, under the screens of Blocage. It leaves by itself.
@MainActor final class MomentNoticePanel: MomentNoticePresenting {
    static let seconds: TimeInterval = 30
    private var panel: NSPanel?
    private var leave: DispatchWorkItem?
    private var act: ((MomentNoticeAnswer) -> Void)?

    static func make(_ notice: MomentNotice, canWait: Bool, act: @escaping (MomentNoticeAnswer) -> Void) -> NSPanel {
        let panel = Quiet(contentRect: NSRect(origin: .zero, size: MomentNoticeBanner.size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .floating; panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false; panel.isReleasedWhenClosed = false
        panel.contentView = Host(rootView: AnyView(MomentNoticeBanner(notice: notice, canWait: canWait, act: act)
            .environment(\.locale, GoalongUIFormat.locale).goalongControls()))
        return panel
    }

    func show(_ notice: MomentNotice, canWait: Bool, act: @escaping (MomentNoticeAnswer) -> Void) {
        close()
        guard let screen = NSScreen.main else { return act(.gone) }
        self.act = act
        let panel = Self.make(notice, canWait: canWait) { answer in act(answer) }, area = screen.visibleFrame
        (panel.contentView as? Host)?.onHover = { [weak self] over in if over { self?.leave?.cancel() } else { self?.wait() } }
        panel.setFrameOrigin(NSPoint(x: area.maxX - MomentNoticeBanner.size.width - 16, y: area.maxY - MomentNoticeBanner.size.height - 16))
        panel.orderFrontRegardless()
        self.panel = panel
        NSAccessibility.post(element: NSApplication.shared, notification: .announcementRequested,
                             userInfo: [.announcement: "\(notice.title), \(notice.detail)", .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        wait()
    }
    func close() {
        leave?.cancel(); leave = nil; act = nil
        panel?.close(); panel = nil
    }
    /// The pointer over it holds it.
    private func wait() {
        leave?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.act?(.gone) } }
        leave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.seconds, execute: work)
    }

    private final class Quiet: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }
    private final class Host: NSHostingView<AnyView> {
        var onHover: ((Bool) -> Void)?
        /// One click is enough while another app is in front.
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            for area in trackingAreas where area.owner === self && area.userInfo?["notice"] != nil { removeTrackingArea(area) }
            addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self, userInfo: ["notice": true]))
        }
        override func mouseEntered(with event: NSEvent) { if event.trackingArea?.userInfo?["notice"] != nil { onHover?(true) } else { super.mouseEntered(with: event) } }
        override func mouseExited(with event: NSEvent) { if event.trackingArea?.userInfo?["notice"] != nil { onHover?(false) } else { super.mouseExited(with: event) } }
    }
}

/// « Me prévenir à l’heure », in a sheet.
struct MomentNoticeSwitch: View {
    @Binding var isOn: Bool
    let help: String

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Me prévenir à l’heure").homeText(13, .medium, HomeTheme.active)
                Text(help).homeText(12, HomeTheme.muted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Toggle("Me prévenir à l’heure", isOn: $isOn).labelsHidden().toggleStyle(.goalongSwitchOnly).fixedSize().accessibilityIdentifier("moment-notice-switch")
        }
    }
    static func help(_ routine: Routine) -> String {
        routine.start == .time ? "Une petite bannière, en haut à droite." : "Une petite bannière, la première fois que tu ouvres ton Mac après 05:00."
    }
}

/// The same setting on a line of « Mes questions ».
struct MomentNoticeBell: View {
    let id: String
    let title: String
    @ObservedObject var center: MomentNoticeCenter

    var body: some View {
        let on = center.notifies(id)
        Button { center.set(id, notifies: !on) } label: { Image(systemName: on ? "bell" : "bell.slash").font(.system(size: 12, weight: .medium)) }
            .buttonStyle(HomeIconButtonStyle()).help(on ? "Goalong te prévient à l’heure" : "Goalong ne te prévient pas")
            .accessibilityLabel("Me prévenir à l’heure : \(title)").accessibilityValue(on ? "Activé" : "Désactivé").accessibilityIdentifier("checkin-notice-\(id)")
    }
}
#endif
