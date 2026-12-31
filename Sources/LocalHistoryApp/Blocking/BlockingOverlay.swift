#if os(macOS)
import AppKit

/// One window on the screen, front to back, as the window server lists it (no title: no permission needed).
struct BlockingScreenWindow: Equatable {
    var number: Int
    var pid: Int32
    var layer: Int
    /// AppKit coordinates.
    var frame: CGRect
    var alpha: Double = 1

    @MainActor static func read() -> [Self] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.compactMap { value in
            guard let number = value[kCGWindowNumber as String] as? Int, let pid = value[kCGWindowOwnerPID as String] as? Int32,
                  let bounds = value[kCGWindowBounds as String] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: bounds) else { return nil }
            return Self(number: number, pid: pid, layer: value[kCGWindowLayer as String] as? Int ?? 0,
                        frame: StandardBlockingBackend.appKitFrame(frame), alpha: value[kCGWindowAlpha as String] as? Double ?? 1)
        }
    }
}

/// A block screen sits on the window it blocks, not on the whole screen (Mathis, 2026-12-31, D72). Each panel is just above
/// its window at the same level: it moves with it, and an allowed app in front hides both.
@MainActor final class BlockingOverlay {
    let pid: Int32
    /// Only this window (a browser window); nil: every window of the app.
    let only: Int?
    private(set) var panels: [Int: NSPanel] = [:]
    /// The panel over the window of the app that is most in front.
    private(set) var front: NSPanel?
    private let area: (CGRect) -> CGRect
    private let make: (CGRect) -> NSPanel
    private let read: () -> [BlockingScreenWindow]
    private var timer: Timer?
    private var movedAt = Date.distantPast
    private var token: NSObjectProtocol?

    init(pid: Int32, only: Int? = nil, area: @escaping (CGRect) -> CGRect = { $0 },
         read: @escaping () -> [BlockingScreenWindow] = BlockingScreenWindow.read, make: @escaping (CGRect) -> NSPanel) {
        self.pid = pid; self.only = only; self.area = area; self.read = read; self.make = make
    }

    /// The windows to cover: real ones, not a tooltip or a menu.
    static func targets(_ windows: [BlockingScreenWindow], pid: Int32, only: Int?) -> [BlockingScreenWindow] {
        windows.filter {
            $0.pid == pid && (only == nil || $0.number == only) && $0.alpha > 0 && (0..<NSWindow.Level.mainMenu.rawValue).contains($0.layer)
                && $0.frame.width >= 120 && $0.frame.height >= 80
        }
    }
    /// The browser window the page was read in: its frame, else the one in front.
    static func window(of target: BlockingObservation, in windows: [BlockingScreenWindow]) -> BlockingScreenWindow? {
        let all = targets(windows, pid: target.pid, only: nil).filter { $0.layer == 0 }
        guard let frame = target.windowFrame.map(StandardBlockingBackend.appKitFrame) else { return all.first }
        return all.first { max(abs($0.frame.minX - frame.minX), abs($0.frame.minY - frame.minY), abs($0.frame.width - frame.width), abs($0.frame.height - frame.height)) <= 4 } ?? all.first
    }

    func start() {
        // An app that comes forward raises its windows over the panels: put them back at once, not at the next tick.
        token = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        tick()
    }
    func stop() {
        timer?.invalidate(); timer = nil
        if let token { NSWorkspace.shared.notificationCenter.removeObserver(token) }
        token = nil; front = nil
        for panel in panels.values { panel.close() }
        panels.removeAll()
    }

    /// Stops following; the panel belongs to someone else (the veil, which fades out).
    func release() { panels.removeAll(); stop() }

    func tick() {
        let windows = read(), targets = Self.targets(windows, pid: pid, only: only)
        // Minimised, hidden or on another Space: the panel waits with what is typed in it.
        for (number, panel) in panels where panel.isVisible && !targets.contains(where: { $0.number == number }) { panel.orderOut(nil) }
        var moved = false
        for target in targets {
            let frame = area(target.frame), panel: NSPanel
            if let known = panels[target.number] { panel = known } else { panel = make(frame); panels[target.number] = panel }
            if panel.frame != frame { panel.setFrame(frame, display: true); moved = true }
            if panel.level.rawValue != target.layer { panel.level = NSWindow.Level(rawValue: target.layer) }
            if !panel.isVisible || !Self.isJustAbove(panel.windowNumber, target.number, in: windows) { panel.order(.above, relativeTo: target.number) }
        }
        front = targets.first.flatMap { panels[$0.number] }
        if moved { movedAt = Date() } // wall: a window being dragged
        if token != nil { schedule(moving: Date().throttleElapsed(since: movedAt) < 0.5, empty: targets.isEmpty) } // wall: a window being dragged
    }
    static func isJustAbove(_ panel: Int, _ window: Int, in windows: [BlockingScreenWindow]) -> Bool {
        guard let above = windows.firstIndex(where: { $0.number == panel }), let below = windows.firstIndex(where: { $0.number == window }) else { return false }
        return above == below - 1
    }
    /// 60 times a second while the window moves, 10 when it rests, 4 when nothing shows. One reading takes 0.3 ms.
    private func schedule(moving: Bool, empty: Bool) {
        let every = moving ? 1.0 / 60 : empty ? 0.25 : 0.1
        guard timer?.timeInterval != every || timer?.isValid != true else { return }
        timer?.invalidate()
        let timer = Timer(timeInterval: every, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        timer.tolerance = every / 10
        RunLoop.main.add(timer, forMode: .common); self.timer = timer
    }
}

/// Where the page of a browser window is: the tabs and the address stay free, so the member can go elsewhere (D72).
struct BlockingPageInset: Equatable {
    var top: CGFloat
    var left: CGFloat = 0

    /// From the frame of the page read in the window, both from the top left. Nil: not believable (a scrolled document, a side panel).
    static func measured(page: CGRect, window: CGRect) -> Self? {
        let top = page.minY - window.minY, left = page.minX - window.minX
        guard (28...240).contains(top), page.width >= window.width * 0.4 else { return nil }
        return Self(top: top, left: (0...(window.width * 0.45)).contains(left) ? left : 0)
    }
    /// Nothing read: the height of the bars. A window as large as the screen may have none: the whole of it.
    static func usual(_ bundleIdentifier: String, window: CGRect, screens: [CGRect]) -> Self {
        Self(top: screens.contains(window) ? 0 : bundleIdentifier.hasPrefix("com.apple.Safari") ? 52 : 86)
    }
    func area(of window: CGRect) -> CGRect {
        let top = min(self.top, window.height / 2), left = min(self.left, window.width / 2)
        return CGRect(x: window.minX + left, y: window.minY, width: window.width - left, height: window.height - top)
    }
}
#endif
