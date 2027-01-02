#if os(macOS)
import Foundation

/// A workout being followed: a pure state, moved by the time it is given. Nothing here reads a clock or writes a file.
struct WorkoutPlayer: Equatable {
    /// low: the last three seconds, the start of a rest. high: the start of a set, the end.
    enum Cue: Equatable { case low, high }

    static let enoughSeconds = 600.0
    /// From here a workout can be kept, even when it does not count as done.
    static let keptSeconds = 60.0

    let workoutID: UUID
    let name: String
    let segments: [WorkoutSegment]
    private(set) var index = 0
    private(set) var isPaused = false
    private(set) var isOver = false
    /// Sets really finished: their timer reached zero, or the member said « Fait ».
    private(set) var completed: Set<Int> = []
    /// The set before this rest was finished, not skipped: Otto takes three seconds more to get his breath back.
    private(set) var afterDone = false
    private var spentBefore = 0.0, elapsedBefore = 0.0
    private var spentMark: Double, segmentMark: Double
    private var said = 0

    /// Nil: a workout without a step.
    init?(_ workout: Workout, now: Double) {
        let all = workout.segments
        guard !all.isEmpty else { return nil }
        (workoutID, name, segments, spentMark, segmentMark) = (workout.id, workout.name, all, now, now)
    }

    var current: WorkoutSegment { segments[index] }
    var next: WorkoutSegment? { index + 1 < segments.count ? segments[index + 1] : nil }
    private var isRunning: Bool { !isPaused && !isOver }

    /// Seconds passed in this set or rest.
    func elapsed(_ now: Double) -> Double { elapsedBefore + (isRunning ? max(0, now - segmentMark) : 0) }
    /// Seconds of the whole workout, pauses left out.
    func spent(_ now: Double) -> Double { spentBefore + (isRunning ? max(0, now - spentMark) : 0) }
    /// What the timer shows; nil without a timer.
    func left(_ now: Double) -> Int? { current.timer.map { max(0, Int((Double($0) - elapsed(now)).rounded(.up))) } }
    func fraction(of item: Int, now: Double) -> Double {
        if item < index || completed.contains(item) { return 1 }
        // Stopped before the end: the bar stays where the workout stopped.
        guard item == index, let timer = current.timer, timer > 0 else { return 0 }
        return min(1, elapsed(now) / Double(timer))
    }

    var stepsTotal: Int { (segments.map(\.step).max() ?? -1) + 1 }
    var stepsDone: Int {
        (0..<stepsTotal).filter { step in segments.indices.allSatisfy { segments[$0].step != step || segments[$0].isRest || completed.contains($0) } }.count
    }
    /// What was done of each step, in order.
    var steps: [TrainingRunStep] {
        (0..<stepsTotal).compactMap { step in
            let mine = segments.indices.filter { segments[$0].step == step && !segments[$0].isRest }
            guard let first = mine.first, let goal = segments[first].goal else { return nil }
            return TrainingRunStep(name: segments[first].name, goal: goal, sets: mine.count, setsDone: mine.filter(completed.contains).count)
        }
    }
    /// Ten minutes, or every step finished. Skipping everything counts for nothing.
    func counts(_ now: Double) -> Bool { spent(now) >= Self.enoughSeconds || stepsDone == stepsTotal }

    // MARK: Time

    /// Ends the timers that reached zero, to the tenth: the next one starts when the last one ended.
    mutating func advance(to now: Double) -> [Cue] {
        var cues: [Cue] = []
        while isRunning, let timer = current.timer, elapsed(now) >= Double(timer) {
            cues += move(finished: true, now: now - (elapsed(now) - Double(timer)))
        }
        if isRunning, let left = left(now), left <= 3, left > 0, left != said { said = left; cues.append(.low) }
        return cues
    }

    mutating func pause(_ now: Double) {
        guard isRunning else { return }
        (spentBefore, elapsedBefore) = (spent(now), elapsed(now)); isPaused = true
    }

    mutating func resume(_ now: Double) {
        guard isPaused, !isOver else { return }
        (spentMark, segmentMark) = (now, now); isPaused = false
    }

    // MARK: Steps

    /// « Fait » on a set without a timer.
    mutating func done(_ now: Double) -> [Cue] { current.timer == nil && !isOver ? move(finished: true, now: now) : [] }
    /// Skips: the set does not count.
    mutating func skip(_ now: Double) -> [Cue] { isOver ? [] : move(finished: false, now: now) }

    mutating func back(_ now: Double) -> [Cue] {
        guard index > 0, !isOver else { return [] }
        enter(index - 1, finished: false, now: now)
        return [current.isRest ? .low : .high]
    }

    mutating func finish(_ now: Double) {
        guard !isOver else { return }
        (spentBefore, elapsedBefore) = (spent(now), elapsed(now)); isOver = true
    }

    private mutating func move(finished: Bool, now: Double) -> [Cue] {
        if finished, !current.isRest { completed.insert(index) }
        guard index + 1 < segments.count else { finish(now); return [.high] }
        enter(index + 1, finished: finished && !current.isRest, now: now)
        return [current.isRest ? .low : .high]
    }

    private mutating func enter(_ item: Int, finished: Bool, now: Double) {
        (index, afterDone, elapsedBefore, segmentMark, said) = (item, finished, 0, now, 0)
    }

    // MARK: Breathing

    /// What a rest says: nothing while Otto gets his breath back, then « Inspire » / « Expire », then « Prépare-toi ».
    func breath(_ now: Double) -> RestBreath.Moment? {
        guard current.isRest, isRunning else { return nil }
        return RestBreath.moment(rest: current.rest, elapsed: elapsed(now), lead: afterDone ? 5 : 2)
    }
}

/// The breaths of a rest between two sets: short at first, then slower. Whole seconds, and the sum is exact.
enum RestBreath {
    struct Moment: Equatable {
        let isIn: Bool
        let left: Int
        /// 0 empty, 1 full: the size of Otto.
        let fullness: Double
        /// How long this way in or out lasts.
        let seconds: Double
        /// The same drawing as « Respirer ».
        var beat: BreatheBeat {
            BreatheBeat(index: isIn ? 0 : 2, step: isIn ? .inhale : .exhale, duration: seconds, elapsed: (isIn ? fullness : 1 - fullness) * seconds, ended: false)
        }
    }

    static func breaths(_ seconds: Int) -> [(inSeconds: Int, outSeconds: Int)] {
        var all: [Int] = [], sum = 0, length = 7
        while sum < seconds, all.isEmpty || Double(seconds - sum) >= Double(length) / 2 { all.append(length); sum += length; length = min(10, length + 1) }
        var index = all.count - 1
        while sum != seconds, !all.isEmpty {
            let change = (seconds - sum).signum()
            all[index] += change; sum += change; index = (index == 0 ? all.count : index) - 1
        }
        return all.map { let inside = max(1, Int((Double($0) * 0.4).rounded())); return (inside, $0 - inside) }
    }

    /// The guide needs eleven seconds after the lead, and stops three seconds before the next set.
    static func moment(rest: Int, elapsed: Double, lead: Int) -> Moment? {
        guard rest - lead >= 11, elapsed >= Double(lead), elapsed < Double(rest - 3) else { return nil }
        var at = elapsed - Double(lead)
        for breath in breaths(rest - lead - 3) {
            let (inside, outside) = (Double(breath.inSeconds), Double(breath.outSeconds))
            if at < inside { return .init(isIn: true, left: Int((inside - at).rounded(.up)), fullness: at / inside, seconds: inside) }
            at -= inside
            if at < outside { return .init(isIn: false, left: Int((outside - at).rounded(.up)), fullness: 1 - at / outside, seconds: outside) }
            at -= outside
        }
        return nil
    }
}
#endif
