#if os(macOS)
import Foundation

/// The three patterns of « Respirer ».
enum BreathePattern: String, Codable, CaseIterable, Identifiable {
    case calm, box, sleep
    var id: String { rawValue }

    var title: String {
        switch self {
        case .calm: return "Calme"
        case .box: return "Carrée"
        case .sleep: return "Sommeil"
        }
    }
    /// Seconds in, held, out, held.
    var beats: [Double] {
        switch self {
        case .calm: return [4, 0, 6, 0]
        case .box: return [4, 4, 4, 4]
        case .sleep: return [4, 7, 8, 0]
        }
    }
    var line: String {
        switch self {
        case .calm: return "Inspire 4 secondes, expire 6 secondes. Inspire par le nez, expire par la bouche."
        case .box: return "Inspire, retiens, expire, retiens : 4 secondes chacun. Inspire par le nez, expire par la bouche."
        case .sleep: return "Inspire 4 secondes, retiens 7 secondes, expire 8 secondes. Inspire par le nez, expire par la bouche."
        }
    }
}

enum BreatheStep: Int {
    case inhale, hold, exhale, rest

    var word: String {
        switch self {
        case .inhale: return "Inspire"
        case .hold, .rest: return "Retiens"
        case .exhale: return "Expire"
        }
    }
}

/// Where a run is at one moment.
struct BreatheBeat: Equatable {
    /// The number of the step since the start: it changes when the word changes.
    let index: Int
    let step: BreatheStep
    let duration: Double
    let elapsed: Double
    let ended: Bool

    var progress: Double { duration > 0 ? min(1, max(0, elapsed / duration)) : 1 }
    /// The number under the word: it starts at the length of the step and never says 0.
    var secondsLeft: Int { max(1, Int((duration - elapsed).rounded(.up))) }
}

/// A run: whole breaths only, so it stops at the end of one. « 1 min » is 60 s of Calme, 64 s of Carrée, 57 s of Sommeil.
struct BreathePlan: Equatable {
    let pattern: BreathePattern
    let minutes: Int
    static let minuteChoices = [1, 3, 5]

    var breath: Double { pattern.beats.reduce(0, +) }
    var breaths: Int { max(1, Int((Double(minutes) * 60 / breath).rounded())) }
    var total: Double { Double(breaths) * breath }

    func beat(at time: Double) -> BreatheBeat {
        guard time < total else { return BreatheBeat(index: breaths * 4, step: .rest, duration: 1, elapsed: 1, ended: true) }
        let time = max(0, time), number = Int(time / breath)
        var from = Double(number) * breath
        for (step, duration) in pattern.beats.enumerated() where duration > 0 {
            if time < from + duration {
                return BreatheBeat(index: number * 4 + step, step: BreatheStep(rawValue: step) ?? .rest, duration: duration, elapsed: time - from, ended: false)
            }
            from += duration
        }
        // Rounding at the very end of a breath: the next one has started.
        return BreatheBeat(index: (number + 1) * 4, step: .inhale, duration: pattern.beats[0], elapsed: 0, ended: false)
    }

    /// « 0:57 »: what is left, rounded up.
    func timeLeft(at time: Double) -> String {
        let seconds = Int(max(0, min(total, total - time)).rounded(.up))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}
#endif
