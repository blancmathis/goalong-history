#if os(macOS)
import AppKit
import Combine
import LocalHistoryCore
import SwiftUI

/// Starts « Respirer » when a rule asks. One timer to the next moment, nothing when there is no rule. It never catches up
/// a moment lost while the Mac slept or was locked, never takes the keyboard, and touches no block and no session.
@MainActor final class BreatheRuntime: ObservableObject {
    static let shared = BreatheRuntime()
    let store: BreatheRuleStore
    /// The rule whose run is on screen.
    @Published private(set) var running: BreatheRule?
    @Published private(set) var session: FocusSession?
    /// The run started on the page: it goes on when the person looks at another page.
    let pageRun = BreatheSession()
    private let clock: () -> Date
    private let calendar: Calendar
    /// The new interface, an unlocked Mac, and no workout being followed.
    private let canShow: @MainActor () -> Bool
    private let presenter: BreathePresenting
    private var lastCheck: Date
    private var timer: Timer?
    private var watched: Set<AnyCancellable> = []
    /// A session that was already running at launch does not start a breath.
    static let startGrace: TimeInterval = 10

    init(store: BreatheRuleStore? = nil, clock: @escaping () -> Date = Date.init, calendar: Calendar = .autoupdatingCurrent,
         canShow: @escaping @MainActor () -> Bool = { BreatheRuntime.isFree },
         presenter: BreathePresenting? = nil) {
        self.store = store ?? BreatheRuleStore()
        (self.clock, self.calendar, self.canShow) = (clock, calendar, canShow)
        self.presenter = presenter ?? BreathePresenter()
        lastCheck = clock()
    }

    private static var isFree: Bool {
        if TrainingLive.shared.isOpen { return false }
        return GoalongNewInterface.current && ForegroundSessionAvailability.isAvailable()
    }

    /// From the app at launch, once.
    func start(sessions: AnyPublisher<FocusSession?, Never>? = nil) {
        guard watched.isEmpty else { return }
        let sessions = sessions ?? ConcentrationRuntime.shared.$controller
            .map { $0?.$currentSession.eraseToAnyPublisher() ?? Just<FocusSession?>(nil).eraseToAnyPublisher() }
            .switchToLatest().eraseToAnyPublisher()
        sessions.removeDuplicates().sink { [weak self] value in self?.follow(value) }.store(in: &watched)
        // `@Published` speaks before the value is there.
        store.$rules.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in self?.plan() }.store(in: &watched)
        let changes = [NotificationCenter.default.publisher(for: .NSSystemClockDidChange), NotificationCenter.default.publisher(for: .NSCalendarDayChanged),
                       NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange), NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)]
        Publishers.MergeMany(changes).receive(on: DispatchQueue.main).sink { [weak self] _ in self?.clockChanged() }.store(in: &watched)
        plan()
    }

    /// The session changed: what it finished counts before it goes.
    func follow(_ next: FocusSession?) {
        check()
        let previous = session
        session = next
        if let next, next.id != previous?.id, next.endedAt == nil, abs(clock().timeIntervalSince(next.startedAt)) <= Self.startGrace,
           let rule = store.rules.first(where: { $0.moment == .session }) { show(rule) }
        plan()
    }

    /// Starts the rule whose moment has come.
    func check() {
        let now = clock()
        defer { lastCheck = now }
        guard now > lastCheck else { return }
        if let rule = BreatheMoments.due(store.rules, session: session, since: lastCheck, now: now, calendar: calendar) { show(rule) }
    }

    private func clockChanged() { check(); plan() }

    private func plan() {
        timer?.invalidate(); timer = nil
        let now = clock()
        guard let next = store.rules.compactMap({ BreatheMoments.next($0, session: session, after: now, calendar: calendar) }).min() else { return }
        let timer = Timer(timeInterval: max(0.05, next.timeIntervalSince(now) + 0.05), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.clockChanged() }
        }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func show(_ rule: BreatheRule) {
        guard running == nil, canShow() else { return }
        pageRun.stop()
        let session = BreatheSession(plan: rule.plan)
        session.onEnd = { [weak self] in self?.close() }
        running = rule
        presenter.show(session) { [weak self] in session.stop(); self?.close() }
        session.start()
    }

    private func close() { running = nil; presenter.close() }
}

@MainActor protocol BreathePresenting: AnyObject {
    func show(_ session: BreatheSession, skip: @escaping () -> Void)
    func close()
}

/// Over the whole Goalong window when it is on screen; else a small panel at the top right, over the other apps.
@MainActor final class BreathePresenter: BreathePresenting {
    private var panel: NSPanel?
    private var cover: NSView?
    private weak var focused: NSResponder?

    func show(_ session: BreatheSession, skip: @escaping () -> Void) {
        close()
        if let window = NSApplication.shared.windows.first(where: { $0.contentView is DashboardWindowContent }), let content = window.contentView,
           window.isVisible, !window.isMiniaturized, window.isOnActiveSpace, window.occlusionState.contains(.visible), window.attachedSheet == nil {
            cover(content, in: window, session, skip)
        } else {
            corner(session, skip)
        }
    }

    func close() {
        panel?.orderOut(nil); panel = nil
        guard let cover else { return }
        self.cover = nil
        if let window = cover.window, window.firstResponder === cover { window.makeFirstResponder(focused) }
        focused = nil
        cover.removeFromSuperview()
    }

    /// In the window itself, over its pages: it moves and resizes with it. Nothing under it can be clicked or typed in.
    private func cover(_ content: NSView, in window: NSWindow, _ session: BreatheSession, _ skip: @escaping () -> Void) {
        let host = Self.host(BreatheCover(session: session, skip: skip))
        host.frame = content.bounds; host.autoresizingMask = [.width, .height]
        host.setAccessibilityModal(true)
        content.addSubview(host, positioned: .above, relativeTo: nil)
        cover = host
        focused = window.firstResponder
        window.makeFirstResponder(host)
    }

    private func corner(_ session: BreatheSession, _ skip: @escaping () -> Void) {
        guard let area = NSScreen.main?.visibleFrame else { return }
        let size = BreatheCorner.size
        let frame = NSRect(x: area.maxX - size.width - 16, y: area.maxY - size.height - 16, width: size.width, height: size.height)
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .floating; panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false; panel.isReleasedWhenClosed = false; panel.animationBehavior = .none
        panel.contentView = Self.host(BreatheCorner(session: session, skip: skip))
        self.panel = panel
        panel.orderFrontRegardless()
    }

    private static func host<Content: View>(_ content: Content) -> NSView {
        let host = Host(rootView: AnyView(content.goalongControls()))
        host.sizingOptions = []
        return host
    }

    /// The first click is « Passer », even over another app.
    private final class Host: NSHostingView<AnyView> {
        override var acceptsFirstResponder: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }
}

/// « Carrée · 2:54 » under Otto.
private struct BreatheRunLine: View {
    @ObservedObject var session: BreatheSession
    var body: some View {
        TimelineView(.animation(minimumInterval: 0.25, paused: !session.isRunning)) { _ in
            Text("\(session.plan.pattern.title) · \(session.timeLeft)").homeText(13, HomeTheme.muted).monospacedDigit()
        }
    }
}

/// The run of a rule over the window of Goalong.
struct BreatheCover: View {
    let session: BreatheSession
    let skip: () -> Void

    var body: some View {
        VStack(spacing: 22) {
            BreatheOrb(session: session)
            BreatheRunLine(session: session)
            Button("Passer", action: skip).buttonStyle(HomeSecondaryButtonStyle(tall: true)).keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("breathe-skip")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(HomeTheme.canvas.opacity(0.97)).contentShape(Rectangle())
        .overlay(alignment: .topTrailing) { BreatheSoundButton().padding(.top, 22).padding(.trailing, 24) }
        .accessibilityElement(children: .contain).accessibilityIdentifier("breathe-cover")
    }
}

/// The run of a rule while another app is in front.
struct BreatheCorner: View {
    let session: BreatheSession
    let skip: () -> Void
    static let size = CGSize(width: 260, height: 290)

    var body: some View {
        VStack(spacing: 12) {
            BreatheOrb(session: session, size: 190)
            BreatheRunLine(session: session)
            Button("Passer", action: skip).buttonStyle(HomeSecondaryButtonStyle()).accessibilityIdentifier("breathe-skip")
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(HomeTheme.card))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(HomeTheme.border, lineWidth: 1))
        .overlay(alignment: .topTrailing) { BreatheSoundButton().padding(8) }
        .accessibilityElement(children: .contain).accessibilityIdentifier("breathe-corner")
    }
}

/// What another page may call. Nil or unused, it shows nothing. « Entraînement » (lot C5) has its own rest; this is for a
/// link « Respirer » beside it.
struct BreatheLinks {
    var open: (() -> Void)?

    @MainActor static func dashboard(_ model: DashboardViewModel) -> BreatheLinks {
        BreatheLinks { [weak model] in model?.selectSection(.breathe) }
    }
}
#endif
