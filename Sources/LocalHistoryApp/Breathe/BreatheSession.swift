#if os(macOS)
import Foundation

/// One run of « Respirer », on the page or opened by a rule. Its time is the Mac's running time: a change of the clock
/// changes nothing. It writes nothing and makes no sound.
@MainActor final class BreatheSession: ObservableObject {
    @Published private(set) var plan: BreathePlan
    @Published private(set) var isRunning = false
    @Published private(set) var isDone = false
    /// True while the drawing changes: a run, then the short way back to the logo.
    @Published private(set) var moves = false
    var onEnd: (() -> Void)?

    static let blend = 0.45
    private let uptime: () -> TimeInterval
    private let runsTimers: Bool
    private var startedAt: TimeInterval = 0
    private var stopped: (frame: BreatheFrame, at: TimeInterval)?
    private var timer: Timer?

    init(plan: BreathePlan = BreathePlan(pattern: .calm, minutes: 1), runsTimers: Bool = true,
         uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        (self.plan, self.runsTimers, self.uptime) = (plan, runsTimers, uptime)
    }

    /// Seconds since the start of the run.
    var elapsed: Double { isRunning ? max(0, uptime() - startedAt) : 0 }
    /// Nil while no run is on. The last instant before the timer still shows the last step.
    var beat: BreatheBeat? { isRunning ? plan.beat(at: min(elapsed, plan.total - 0.001)) : nil }
    var timeLeft: String { plan.timeLeft(at: elapsed) }

    /// Another choice: « C’est fait. » is about the run before.
    func choose(pattern: BreathePattern? = nil, minutes: Int? = nil) {
        guard !isRunning else { return }
        plan = BreathePlan(pattern: pattern ?? plan.pattern, minutes: minutes ?? plan.minutes)
        isDone = false
    }

    func start() {
        guard !isRunning else { return }
        startedAt = uptime(); stopped = nil
        isDone = false; isRunning = true; moves = true
        wait(plan.total) { [weak self] in self?.finish() }
    }

    func stop() { end(done: false) }

    func finish() {
        guard isRunning else { return }
        end(done: true); onEnd?()
    }

    private func end(done: Bool) {
        guard isRunning else { return }
        stopped = (frame(still: false), uptime())
        isRunning = false; isDone = done
        wait(Self.blend) { [weak self] in self?.moves = false; self?.stopped = nil }
    }

    /// `still`: less motion asked.
    func frame(still: Bool) -> BreatheFrame {
        if let beat {
            let frame = BreatheFrame.at(beat, still: still)
            return still ? frame : frame.blended(from: .rest, elapsed / Self.blend)
        }
        guard !still, let stopped else { return .rest }
        return BreatheFrame.rest.blended(from: stopped.frame, (uptime() - stopped.at) / Self.blend)
    }

    private func wait(_ seconds: Double, then action: @escaping @MainActor () -> Void) {
        timer?.invalidate(); timer = nil
        guard runsTimers else { return }
        let timer = Timer(timeInterval: seconds, repeats: false) { _ in MainActor.assumeIsolated { action() } }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
}
#endif
