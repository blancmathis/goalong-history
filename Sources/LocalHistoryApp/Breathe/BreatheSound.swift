#if os(macOS)
import AppKit
import AppleScreenTime
import SwiftUI

/// The sound of a breath (T-portage D3): air, and under it one note that climbs with the lungs and comes down with them.
/// Made here from numbers like the beeps of « Entraînement »: no file, no network. Off until the person turns it on.
@MainActor final class BreatheSound: ObservableObject {
    static let shared = BreatheSound()
    static let key = "goalong.breathe.sound"

    struct Step: Hashable { let isOut: Bool; let seconds: Double }

    @Published private(set) var isOn: Bool
    private let defaults: UserDefaults
    private let uptime: () -> TimeInterval
    /// Plays a sound from a moment of it; replaced in tests.
    private let speaker: BreatheSpeaking
    private var waves: [Step: Data] = [:]
    private var making: Set<Step> = []
    /// The run that speaks, and its step: known even with the sound off, so a click joins the breath under way.
    private var owner: ObjectIdentifier?
    private var step: (value: Step, startedAt: TimeInterval)?

    init(defaults: UserDefaults = GoalongDefaults.standard, speaker: BreatheSpeaking? = nil,
         uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        (self.defaults, self.uptime) = (defaults, uptime)
        self.speaker = speaker ?? BreatheSpeaker()
        isOn = defaults.bool(forKey: Self.key)
    }

    func toggle() {
        isOn.toggle()
        defaults.set(isOn, forKey: Self.key)
        if isOn { play() } else { speaker.stop() }
    }

    /// Nil: a breath that is held. It is silent.
    static func step(_ beat: BreatheBeat) -> Step? {
        guard !beat.ended, beat.step == .inhale || beat.step == .exhale else { return nil }
        return Step(isOut: beat.step == .exhale, seconds: beat.duration)
    }

    func follow(_ beat: BreatheBeat, of run: AnyObject) {
        owner = ObjectIdentifier(run)
        speaker.stop()
        step = Self.step(beat).map { ($0, uptime() - beat.elapsed) }
        play()
    }
    /// A run that ended never cuts the one that took its place.
    func stop(_ run: AnyObject) {
        guard owner == ObjectIdentifier(run) else { return }
        (owner, step) = (nil, nil)
        speaker.stop()
    }

    private func play() {
        guard isOn, let step else { return }
        let value = step.value
        if let wave = waves[value] {
            let late = uptime() - step.startedAt
            if late < value.seconds { speaker.play(wave, from: late) }
        } else if making.insert(value).inserted {
            Task {
                let wave = await Task.detached(priority: .userInitiated) { TrainingBeep.wav(Self.samples(value), rate: Self.rate) }.value
                waves[value] = wave; making.remove(value)
                if self.step?.value == value { play() }
            }
        }
    }

    nonisolated static let rate = 22_050
    /// The voice « breath » of the mock-up (T-juice/pages/voice.js), with its level.
    nonisolated static func samples(_ step: Step) -> [Double] {
        let count = Int(step.seconds * Double(rate)), low = 329.63, high = 493.88
        guard count > 1 else { return [] }
        func mix(_ a: Double, _ b: Double, _ u: Double) -> Double { a + (b - a) * u }
        // The same noise each time: a breath sounds like the one before.
        var seed: UInt32 = 2_654_435_761
        func noise() -> Double {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            return Double(seed >> 8) / Double(1 << 23) - 1
        }
        var first = (low: 0.0, band: 0.0), second = (low: 0.0, band: 0.0), angle = 0.0
        func filter(_ state: inout (low: Double, band: Double), _ value: Double, _ k: Double) -> Double {
            state.band += k * (value - state.low - state.band / 0.75)
            state.low += k * state.band
            return state.band
        }
        var all = [Double](repeating: 0, count: count), top = 1e-9
        for index in 0..<count {
            let u = Double(index) / Double(count), s = u * u * (3 - 2 * u)
            let wind = step.isOut ? mix(1_000, 430, s) : mix(480, 1_150, s), note = step.isOut ? mix(high, low, s) : mix(low, high, s)
            let swell = pow(max(0, sin(.pi * pow(u, step.isOut ? 0.72 : 1.12))), 0.9), k = 2 * sin(.pi * wind / Double(rate))
            angle += 2 * .pi * note / Double(rate)
            let air = filter(&second, filter(&first, noise(), k), k)
            all[index] = (1.5 * air + 0.17 * (sin(angle) + 0.25 * sin(2 * angle))) * swell
            top = max(top, abs(all[index]))
        }
        return all.map { $0 * 0.085 / top }
    }
}

@MainActor protocol BreatheSpeaking: AnyObject {
    func play(_ wave: Data, from seconds: Double)
    func stop()
}
@MainActor private final class BreatheSpeaker: BreatheSpeaking {
    private var sound: NSSound?
    func play(_ wave: Data, from seconds: Double) {
        stop()
        sound = NSSound(data: wave)
        if seconds > 0.03 { sound?.currentTime = seconds }
        sound?.play()
    }
    func stop() { sound?.stop(); sound = nil }
}

/// The speaker at the top right of the run.
struct BreatheSoundButton: View {
    @ObservedObject var sound: BreatheSound = .shared
    private static let on = HomePathData.path("M4 9.5v5h3.5L12 18.5v-13L7.5 9.5H4zM15.5 9a4.2 4.2 0 0 1 0 6M18 6.5a7.8 7.8 0 0 1 0 11")
    private static let off = HomePathData.path("M4 9.5v5h3.5L12 18.5v-13L7.5 9.5H4zM16 9.5l5 5M21 9.5l-5 5")

    var body: some View {
        Button { sound.toggle() } label: { HomeIcon(path: sound.isOn ? Self.on : Self.off, size: 18, stroke: 1.7) }
            .buttonStyle(HomeIconButtonStyle()).help(sound.isOn ? "Sons activés" : "Sons coupés")
            .accessibilityLabel("Sons").accessibilityValue(sound.isOn ? "Activés" : "Coupés").accessibilityIdentifier("breathe-sound")
    }
}
#endif
