#if os(macOS)
import AppKit
import Combine
import LocalHistoryCore
import SwiftUI

/// The workout being followed. It lives in the app, not in a view: closing the window or changing page keeps it.
/// It is not a focus session: nothing here writes to Concentration/ or Blocking/.
@MainActor final class TrainingLive: ObservableObject {
    static let shared = TrainingLive()

    struct Ending: Equatable {
        var run: TrainingRun
        /// Today's planned workout, done for the first time today: « Garder » ticks the day.
        let ticked: Bool
        /// Today's planned workout, stopped too early to count.
        var isShort = false
        /// A minute, or every step done. Less: there is nothing to keep.
        var canKeep = true
    }

    @Published private(set) var player: WorkoutPlayer?
    @Published private(set) var ending: Ending?
    /// The time the view shows, moved ten times a second while the workout plays.
    @Published private(set) var now = 0.0
    /// Between two ticks of the timer, for a drawing that moves; a frozen workout stays where it is.
    var instant: Double { timer == nil ? now : max(now, clock()) }

    let store: TrainingStore
    private let clock: () -> Double
    private let wall: () -> Date
    private let beep: (WorkoutPlayer.Cue) -> Void
    private let links: () -> TrainingLinks
    private var startedAt = Date.distantPast
    private var timer: Timer?
    private var awake: NSObjectProtocol?
    private var watched: [(NotificationCenter, NSObjectProtocol)] = []

    init(store: TrainingStore? = nil, clock: (() -> Double)? = nil, wall: @escaping () -> Date = { GoalongToday.now },
         beep: ((WorkoutPlayer.Cue) -> Void)? = nil, links: (() -> TrainingLinks)? = nil) {
        let base = ContinuousClock.now
        self.store = store ?? .shared
        self.clock = clock ?? {
            let passed = base.duration(to: .now).components
            return Double(passed.seconds) + Double(passed.attoseconds) / 1e18
        }
        self.wall = wall
        self.beep = beep ?? { TrainingBeep.play($0) }
        self.links = links ?? { TrainingLinks.shared }
    }

    var isOpen: Bool { player != nil }

    // MARK: Actions

    func start(_ workout: Workout) {
        guard player == nil, let new = WorkoutPlayer(workout, now: clock()) else { return }
        (startedAt, ending, now, player) = (wall(), nil, clock(), new)
        sound([.high])
        watch(); follow()
    }

    func togglePause() {
        change { player, now in
            if player.isPaused { player.resume(now) } else { player.pause(now) }
            return []
        }
    }
    func pause() { change { player, now in player.pause(now); return [] } }
    func done() { change { player, now in player.done(now) } }
    func skip() { change { player, now in player.skip(now) } }
    func back() { change { player, now in player.back(now) } }
    /// « Terminer »: the summary always comes; it says what counts, and asks whether to keep it.
    func end() { change { player, now in player.finish(now); return [] } }

    func setEffort(_ value: Int) {
        guard var ending, (1...5).contains(value) else { return }
        ending.run.effort = value
        if store.record(ending.run) { self.ending = ending }
    }

    /// « Garder »: the run is in the file since the end; the day is ticked now. Not written: the summary stays and says it.
    func keep() {
        guard player?.isOver == true else { return }
        guard let ending, ending.canKeep else { shut(); return }
        guard store.runs.contains(ending.run) || store.record(ending.run) else { return }
        if ending.ticked { links().plannedWorkoutDone?(ending.run.workoutName, startedAt) }
        shut()
    }

    /// « Ne pas garder »: the run leaves the file, and « Annuler » brings it back with its tick.
    func discard() {
        guard player?.isOver == true, let ending else { return }
        let day = startedAt, links = links
        guard store.remove(ending.run, text: "Séance « \(ending.run.workoutName) » pas gardée.", also: {
            if ending.ticked { links().plannedWorkoutDone?(ending.run.workoutName, day) }
        }) else { return }
        shut()
    }

    /// Escape: pauses; once it is over, it keeps. A workout is never lost by one key.
    func escape() { if player?.isOver == true { keep() } else { pause() } }

    // MARK: Time

    func tick() { change { player, now in player.advance(to: now) } }

    private func change(_ edit: (inout WorkoutPlayer, Double) -> [WorkoutPlayer.Cue]) {
        guard var next = player, !next.isOver else { return }
        let time = clock()
        var cues = next.advance(to: time)
        // A timer that just ended has already moved: the click was for the step it left.
        if !next.isOver { cues += edit(&next, time) }
        now = time
        if next != player { player = next }
        if next.isOver { finish(next, at: time) } else { sound(cues); follow() }
    }

    private func finish(_ player: WorkoutPlayer, at time: Double) {
        follow()
        let day = GoalongSystemSourceFiles.dayKey(startedAt)
        let planned = store.todaysWorkout(now: startedAt)?.id == player.workoutID
        let before = store.runs.contains { $0.finished && $0.day == day && $0.workoutID == player.workoutID }
        let counts = player.counts(time), run = self.run(player, at: time, finished: counts), isDue = planned && !before
        ending = .init(run: run, ticked: isDue && counts, isShort: isDue && !counts, canKeep: counts || player.spent(time) >= WorkoutPlayer.keptSeconds)
        // Written at once: a Mac that stops on the summary loses nothing.
        if ending?.canKeep == true { store.record(run) }
        sound([.high])
    }

    private func run(_ player: WorkoutPlayer, at time: Double, finished: Bool) -> TrainingRun {
        TrainingRun(workoutID: player.workoutID, workoutName: player.name, startedAt: startedAt, day: GoalongSystemSourceFiles.dayKey(startedAt),
                    activeSeconds: Int(player.spent(time)), finished: finished, stepsDone: player.stepsDone, stepsTotal: player.stepsTotal, steps: player.steps)
    }

    /// Goalong quits: what is done is kept, and the day is ticked only by the rule of ten minutes or every step.
    func quit() {
        guard let player else { return }
        // On the summary, nothing said « Ne pas garder ».
        if player.isOver { keep(); shut(); return }
        let time = clock()
        if player.stepsDone > 0 || player.counts(time) || player.spent(time) >= WorkoutPlayer.keptSeconds { store.record(run(player, at: time, finished: player.counts(time))) }
        shut()
    }

    private func shut() {
        player = nil; ending = nil
        follow()
        for (center, token) in watched { center.removeObserver(token) }
        watched = []
    }

    /// The timer runs and the display stays on only while the workout plays.
    private func follow() {
        let plays = player.map { !$0.isPaused && !$0.isOver } ?? false
        if plays, timer == nil {
            let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
            timer.tolerance = 0.02
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
            awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleDisplaySleepDisabled], reason: "Séance d’entraînement en direct")
        } else if !plays {
            timer?.invalidate(); timer = nil
            if let awake { ProcessInfo.processInfo.endActivity(awake) }
            awake = nil
        }
    }

    private func watch() {
        let mac = NSWorkspace.shared.notificationCenter, app = NotificationCenter.default
        watched = [
            (mac, mac.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.pause() } }),
            (app, app.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.quit() } }),
        ]
    }

    private func sound(_ cues: [WorkoutPlayer.Cue]) {
        guard let cue = cues.last, !store.book.silent else { return }
        beep(cue)
    }

    #if DEBUG
    /// Gallery: a workout frozen at a moment, without timer, sound or file.
    func show(_ player: WorkoutPlayer?, now: Double, ending: Ending? = nil) { (self.player, self.now, self.ending) = (player, now, ending) }
    #endif
}

/// Two short sounds made here: 520 Hz for 0.14 s, 880 Hz for 0.45 s.
@MainActor enum TrainingBeep {
    private static let low = NSSound(data: wave(hertz: 520, seconds: 0.14)), high = NSSound(data: wave(hertz: 880, seconds: 0.45))

    static func play(_ cue: WorkoutPlayer.Cue) {
        let sound = cue == .low ? low : high
        sound?.stop(); sound?.play()
    }

    /// A 16-bit mono WAV that fades out.
    nonisolated static func wave(hertz: Double, seconds: Double) -> Data {
        let rate = 44_100
        return wav((0..<Int(Double(rate) * seconds)).map { item in
            let time = Double(item) / Double(rate)
            return sin(2 * .pi * hertz * time) * 0.16 * pow(0.001 / 0.16, time / seconds) * min(1, time / 0.004)
        }, rate: rate)
    }

    /// Samples from -1 to 1 as a 16-bit mono WAV.
    nonisolated static func wav(_ samples: [Double], rate: Int) -> Data {
        let count = samples.count
        var data = Data()
        func text(_ value: String) { data.append(contentsOf: value.utf8) }
        func number<Value: FixedWidthInteger>(_ value: Value) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        text("RIFF"); number(UInt32(36 + count * 2)); text("WAVEfmt "); number(UInt32(16)); number(UInt16(1)); number(UInt16(1))
        number(UInt32(rate)); number(UInt32(rate * 2)); number(UInt16(2)); number(UInt16(16)); text("data"); number(UInt32(count * 2))
        for sample in samples { number(Int16(max(-1, min(1, sample)) * Double(Int16.max))) }
        return data
    }
}

/// The live workout over the whole window, menu included: the pages have their own hosting views, so it needs a layer
/// above them (DashboardWindowContent). Hidden, it takes no click and builds nothing.
@MainActor final class TrainingLiveLayer: NSHostingView<AnyView> {
    private var watch: AnyCancellable?

    static func make(_ live: TrainingLive? = nil) -> TrainingLiveLayer {
        let live = live ?? .shared
        let layer = TrainingLiveLayer(rootView: AnyView(WorkoutLiveView(live: live).environment(\.locale, GoalongUIFormat.locale)
            .tint(LHTheme.accent).accentColor(LHTheme.accent).goalongControls()))
        layer.sizingOptions = []
        layer.isHidden = !live.isOpen
        layer.watch = live.$player.map { $0 != nil }.removeDuplicates().sink { [weak layer] open in layer?.set(open: open) }
        return layer
    }

    private func set(open: Bool) {
        isHidden = !open
        // VoiceOver stays in the workout; the pages behind come back at the end.
        for other in superview?.subviews ?? [] where other !== self { other.setAccessibilityHidden(open) }
        guard let window else { return }
        if open { window.makeFirstResponder(self) } else if window.firstResponder === self { window.makeFirstResponder(nil) }
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        if !isHidden { set(open: true) }
    }
}
#endif
