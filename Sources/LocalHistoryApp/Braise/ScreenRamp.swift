#if os(macOS)
import Foundation

/// How a gradual rule moves between its start and its end.
enum ScreenPace: String, Codable, CaseIterable {
    case soft, steady, fast

    var title: String {
        switch self { case .soft: return "Doux au début"; case .steady: return "Régulier"; case .fast: return "Vite au début" }
    }
    /// The part of the way done (0…1) once `time` (0…1) has passed. At every instant soft ≤ steady ≤ fast.
    func eased(_ time: Double) -> Double {
        let t = min(1, max(0, time))
        switch self { case .soft: return t * t; case .steady: return t; case .fast: return 1 - (1 - t) * (1 - t) }
    }
    /// The time (0…1) at which `part` (0…1) of the way is done.
    func time(for part: Double) -> Double {
        let y = min(1, max(0, part))
        switch self { case .soft: return y.squareRoot(); case .steady: return y; case .fast: return 1 - (1 - y).squareRoot() }
    }
    var strength: Int { switch self { case .soft: return 0; case .steady: return 1; case .fast: return 2 } }
}

/// « Petit à petit » (T-portage T1): the light goes down and the red comes up inside one rule of the screen. Minutes count
/// from the rule's start, so a rule moved keeps its shape. Stored in `ranges.json` beside the levels, which stay the final
/// ones: an older Goalong does not read it and applies the rule at once.
struct ScreenRamp: Codable, Equatable {
    struct Track: Codable, Equatable {
        var start = 0
        var end = ScreenRamp.defaultMinutes
    }
    var light = Track()
    var red = Track()
    var pace = ScreenPace.steady

    /// Everything is reached 1 h 30 after the start.
    static let defaultMinutes = 90
    /// Shorter than this, the steps would show.
    static let minimumMinutes = 15

    init(light: Track = Track(), red: Track = Track(), pace: ScreenPace = .steady) { self.light = light; self.red = red; self.pace = pace }

    private enum CodingKeys: String, CodingKey { case light, red, pace }
    /// A pace a newer Goalong wrote reads as « Régulier »: the file never becomes unreadable for it.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        light = try c.decode(Track.self, forKey: .light); red = try c.decode(Track.self, forKey: .red)
        pace = (try? c.decode(String.self, forKey: .pace)).flatMap(ScreenPace.init) ?? .steady
    }

    /// Both ways inside a rule of `duration` minutes: its final levels are always reached before it ends.
    func fitted(_ duration: Int) -> ScreenRamp {
        func fit(_ track: Track) -> Track {
            let end = min(max(track.end, min(Self.minimumMinutes, duration)), max(0, duration))
            return Track(start: min(max(0, track.start), max(0, end - Self.minimumMinutes)), end: end)
        }
        return ScreenRamp(light: fit(light), red: fit(red), pace: pace)
    }

    // MARK: One evening

    /// The ramp of one window, in dates.
    struct Run: Equatable {
        var redStart: Date
        var redEnd: Date
        var lightStart: Date
        var lightEnd: Date
        var pace: ScreenPace

        private func part(_ start: Date, _ end: Date, _ now: Date) -> Double {
            if now >= end { return 1 }
            guard now > start else { return 0 }
            return pace.eased(now.timeIntervalSince(start) / end.timeIntervalSince(start))
        }
        /// The red at `now`: from 0 to `full`, never down. Rounded up: never less red than the curve the person accepted.
        func red(full: Double, at now: Date) -> Double {
            let part = part(redStart, redEnd, now)
            return part >= 1 ? full : min(full, (full * part / ScreenRamp.quantum - 1e-6).rounded(.up) * ScreenRamp.quantum)
        }
        /// The highest light at `now`: from `base`, the screen's level at the start, to `full`. Never up: a screen that
        /// was already darker than `full` stays under `full`. Rounded down: never more light than the curve. Nil = not begun.
        func light(base: Double, full: Double, at now: Date) -> Double? {
            guard now >= lightStart else { return nil }
            let part = part(lightStart, lightEnd, now), top = max(base, full)
            return part >= 1 ? full : min(1, max(full, ((top - (top - full) * part) / ScreenRamp.quantum + 1e-6).rounded(.down) * ScreenRamp.quantum))
        }
        /// The strictest of two ramps: earlier in all. Nil = no ramp, the final levels at once, the strictest of all.
        static func strictest(_ a: Run?, _ b: Run?) -> Run? {
            guard let a, let b else { return nil }
            return Run(redStart: min(a.redStart, b.redStart), redEnd: min(a.redEnd, b.redEnd),
                       lightStart: min(a.lightStart, b.lightStart), lightEnd: min(a.lightEnd, b.lightEnd),
                       pace: a.pace.strength >= b.pace.strength ? a.pace : b.pace)
        }
        /// `other` is ahead of this one by more than `seconds` somewhere.
        func isBehind(_ other: Run, by seconds: Double) -> Bool {
            other.pace.strength > pace.strength || [(redStart, other.redStart), (redEnd, other.redEnd), (lightStart, other.lightStart), (lightEnd, other.lightEnd)]
                .contains { $0.0.timeIntervalSince($0.1) > seconds }
        }
    }
    /// The smallest change on screen: under it nothing is written.
    static let quantum = 0.005

    /// Civil time, as the rule's own hours: on a night of clock change « 23:00 » is still 23:00.
    func run(of range: BlockProgramRange, start: Date, end: Date, calendar: Calendar) -> Run {
        let duration = range.durationMinutes, value = fitted(duration), day = calendar.startOfDay(for: start)
        func date(_ offset: Int) -> Date {
            if offset <= 0 { return start }
            if offset >= duration { return end }
            let minute = range.startMinute + offset
            guard let on = calendar.date(byAdding: .day, value: minute / 1_440, to: day),
                  let date = calendar.date(bySettingHour: minute % 1_440 / 60, minute: minute % 60, second: 0, of: on, matchingPolicy: .nextTime,
                                           repeatedTimePolicy: .first, direction: .forward) else { return start }
            return min(end, max(start, date))
        }
        return Run(redStart: date(value.red.start), redEnd: date(value.red.end),
                   lightStart: date(value.light.start), lightEnd: date(value.light.end), pace: value.pace)
    }

    /// The ramp of a protected window, in seconds before its end. The end of a hold follows the continuous clock, so a
    /// clock set back does not take the evening back.
    struct Lead: Codable, Equatable {
        var redStart: Double
        var redEnd: Double
        var lightStart: Double
        var lightEnd: Double
        var pace: String

        init(_ run: Run, end: Date) {
            (redStart, redEnd) = (end.timeIntervalSince(run.redStart), end.timeIntervalSince(run.redEnd))
            (lightStart, lightEnd) = (end.timeIntervalSince(run.lightStart), end.timeIntervalSince(run.lightEnd))
            pace = run.pace.rawValue
        }
        func run(end: Date) -> Run {
            Run(redStart: end.addingTimeInterval(-redStart), redEnd: end.addingTimeInterval(-redEnd),
                lightStart: end.addingTimeInterval(-lightStart), lightEnd: end.addingTimeInterval(-lightEnd), pace: ScreenPace(rawValue: pace) ?? .fast)
        }
    }

    /// What a gradual window leaves for its evening: the light it began from, kept if Goalong or the Mac restarts (the
    /// limit never goes back up), and what comes back when it ends.
    struct Evening: Codable, Equatable {
        /// End of the window.
        var until: Date
        /// The screen's real level when the light began to go down.
        var light: Double?
        /// The level of each screen at that time, by display number: each one goes back to its own.
        var screens: [String: Double]?
        /// The final levels.
        var red: Double
        var brightness: Double?
    }
    /// The end of a gradual rule: the colours and the light come back in this time.
    static let returnSeconds: TimeInterval = 90
}

extension RedScreenProgram {
    func ramp(of id: UUID) -> ScreenRamp? { ramps?[id] }

    /// Minutes after the start of `range` from which its red is at least `level`. Nil = never.
    func redDelay(_ range: BlockProgramRange, to level: Double) -> Int? {
        let full = intensity(of: range.id)
        guard full >= level else { return nil }
        guard let ramp = ramp(of: range.id)?.fitted(range.durationMinutes), full > 0, level > 0 else { return 0 }
        return Self.delay(ramp.red, ramp.pace, part: level / full)
    }
    /// Minutes after the start of `range` from which its light is at most `level`, for a screen that began at 100 %: a
    /// darker start only keeps the same order between two ramps. Nil = never.
    func lightDelay(_ range: BlockProgramRange, to level: Double) -> Int? {
        guard let full = brightness(of: range.id), full <= level else { return nil }
        guard let ramp = ramp(of: range.id)?.fitted(range.durationMinutes) else { return 0 }
        return Self.delay(ramp.light, ramp.pace, part: full < 1 ? (1 - level) / (1 - full) : 1)
    }
    private static func delay(_ track: ScreenRamp.Track, _ pace: ScreenPace, part: Double) -> Int {
        track.start + Int((Double(track.end - track.start) * pace.time(for: part) - 1e-6).rounded(.up))
    }
}

extension RedScreenRules {
    /// The windows with their levels of `now`. `screen` = the light a ramp begins from when its evening has none yet.
    static func instant(_ windows: [RedScreenWindow], _ value: RedScreenProgram, at now: Date, screen: Double?) -> [RedScreenWindow] {
        windows.map { window in
            guard let run = window.ramp else { return window }
            var next = window
            next.fullIntensity = window.intensity; next.fullBrightness = window.brightness
            next.intensity = run.red(full: window.intensity, at: now)
            next.brightness = window.brightness.flatMap { run.light(base: value.evenings?[window.rangeID]?.light ?? screen ?? 1, full: $0, at: now) }
            return next
        }
    }

    /// The minutes of the week each level of `old` covers must stay covered in `new`, ramps included. Only the ranges
    /// that change are read: the others cover their own minutes. Nil = nothing is lost.
    static func levelWeakening(_ current: RedScreenProgram, _ old: BlockProgram, to next: RedScreenProgram, _ new: BlockProgram) -> String? {
        let changed = old.ranges.filter { range in
            !new.ranges.contains(range) || current.intensity(of: range.id) != next.intensity(of: range.id)
                || current.brightness(of: range.id) != next.brightness(of: range.id) || current.ramp(of: range.id) != next.ramp(of: range.id)
        }
        guard !changed.isEmpty else { return nil }
        let slower = changed.contains { range in
            next.ramp(of: range.id) != nil && next.ramp(of: range.id) != current.ramp(of: range.id)
                && next.intensity(of: range.id) >= current.intensity(of: range.id)
                && (current.brightness(of: range.id).map { (next.brightness(of: range.id) ?? 2) <= $0 + BrightnessLockRules.tolerance } ?? true)
        }
        /// The levels to check: the final one, and the way to it. The two smallest see a way that begins later.
        func levels(_ range: BlockProgramRange, from start: Double, to full: Double) -> [Double] {
            guard current.ramp(of: range.id) != nil else { return [full] }
            var parts: [Double] = [0.001, 0.01]
            for step in 1..<20 { parts.append(Double(step) / 20) }
            let way: [Double] = parts.map { (part: Double) -> Double in start + (full - start) * part }
            return [full] + way
        }
        func loses(_ before: (BlockProgramRange) -> Int?, _ after: (BlockProgramRange) -> Int?) -> Bool {
            let kept = coverage(new.ranges, from: after)
            return zip(coverage(changed, from: before), kept).contains { $0 && !$1 }
        }
        for level in Set(changed.flatMap { levels($0, from: 0, to: current.intensity(of: $0.id)) }).sorted() where level > 0 {
            if loses({ current.redDelay($0, to: level) }, { next.redDelay($0, to: level) }) {
                return slower ? slowerText : "l’intensité d’une plage peut seulement monter."
            }
        }
        // Brightness (T-048 D2): darker is stricter. Every minute held at or below a level keeps that cover.
        let lights = changed.flatMap { range in current.brightness(of: range.id).map { levels(range, from: 1, to: $0) } ?? [] }
        for level in Set(lights).sorted() {
            if loses({ current.lightDelay($0, to: level) }, { next.lightDelay($0, to: level + BrightnessLockRules.tolerance) }) {
                return slower ? slowerText : "la luminosité d’une plage peut seulement baisser."
            }
        }
        return nil
    }
    static let slowerText = "la transition d’une plage peut seulement aller plus vite."

    /// The minutes of the week (as `BlockingController.programCoverage`), each range from its delay to its end.
    private static func coverage(_ ranges: [BlockProgramRange], from delay: (BlockProgramRange) -> Int?) -> [Bool] {
        var minutes = [Bool](repeating: false, count: 7 * 1_440)
        for range in ranges {
            guard let first = delay(range), first < range.durationMinutes else { continue }
            for day in range.weekdays where (1...7).contains(day) {
                let base = (day - 1) * 1_440 + range.startMinute
                for offset in max(0, first)..<range.durationMinutes { minutes[(base + offset) % minutes.count] = true }
            }
        }
        return minutes
    }
}
#endif
