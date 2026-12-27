#if os(macOS)
import SwiftUI

/// Otto at one moment of a breath: the shape of the line, the air in the loops, the thin strokes around, the light.
/// Same curves as the mock-up (T-juice/pages/moves.js, « breathing »). Units: the box of the logo, 60 wide.
struct BreatheFrame: Equatable {
    struct Air: Equatable { let curve: [CGPoint]; let head: Double; let width: Double }
    struct Light: Equatable { let from: Double; let to: Double; let width: Double }

    /// The right loop: a start, then four curves. The left loop is its mirror.
    var points: [CGPoint]
    /// 0 = no air, 1 = full.
    var fill = 0.0
    var air: [Air] = []
    var light: Light?

    static let rest = BreatheFrame(points: Pose.logo)

    enum Pose {
        static let logo = points([0, 0, 3.39, -6.38, 10, -10.56, 16, -10.56, 22.5, -10.56, 26, -6, 26, 0, 26, 6, 22.5, 10.56, 16, 10.56, 10, 10.56, 3.39, 6.38, 0, 0])
        static let empty = points([0, 0, 3.29, -6.18, 8.6, -8.6, 14.6, -8.6, 21.1, -8.6, 26.6, -5, 26.6, 0, 26.6, 5, 22.5, 9.6, 16, 9.6, 10, 9.6, 3.29, 6.18, 0, 0])
        static let full = points([0, 0, 4.21, -8.63, 7.4, -15.6, 14.6, -15.6, 22.2, -15.6, 27.6, -8.6, 27.6, 0, 27.6, 8.6, 22.2, 15.6, 14.6, 15.6, 7.4, 15.6, 4.21, 8.63, 0, 0])

        fileprivate static func points(_ values: [Double]) -> [CGPoint] {
            stride(from: 0, to: values.count, by: 2).map { CGPoint(x: values[$0], y: values[$0 + 1]) }
        }
    }
    private static let entering = [[-15, -40, -9, -33, -2.6, -28, -1.2, -10], [0, -43, 0, -34, 0, -24, 0, -9], [15, -40, 9, -33, 2.6, -28, 1.2, -10]].map(Pose.points)
    private static let leaving = [[-1.2, 9, -2.6, 19, -7, 25, -14, 29], [0, 9, 0, 18, 0, 25, 0, 31], [1.2, 9, 2.6, 19, 7, 25, 14, 29]].map(Pose.points)

    /// `still`: less motion asked. One picture for each step, full or empty: the word and the number say the rest.
    static func at(_ beat: BreatheBeat, still: Bool = false) -> BreatheFrame {
        if beat.ended { return rest }
        let u = still ? 1 : beat.progress, s = still ? beat.duration : beat.elapsed, d = beat.duration
        let level: Double, fill: Double
        switch beat.step {
        case .inhale: (level, fill) = (wave(u), u)
        case .hold: (level, fill) = (1, 1)
        case .exhale: (level, fill) = (1 - wave(u), 1 - u)
        case .rest: (level, fill) = (0, 0)
        }
        let holds = beat.step == .hold || beat.step == .rest
        let held = holds && !still ? gate(s, 0, d, 0.6, 0.6) : 0
        let scale = mix(0.94, 1.2, level) + 0.008 * sin(s * 2 * .pi / 2.4) * held, lift = 1.6 - 3.4 * level
        var frame = BreatheFrame(points: zip(Pose.empty, Pose.full).map { a, b in
            CGPoint(x: mix(a.x, b.x, level) * scale, y: mix(a.y, b.y, level) * scale + lift)
        }, fill: fill < 0.03 ? 0 : fill * 0.985)
        guard !still else { return frame }
        if !holds {
            let strength = gate(s, 0.05, d - 0.15, 0.5, 0.8), speed = beat.step == .inhale ? 0.62 : 0.42
            frame.air = zip(beat.step == .inhale ? entering : leaving, [0, 0.36, 0.68]).map { curve, shift in
                let head = (s * speed + shift).truncatingRemainder(dividingBy: 1) * 1.5
                return Air(curve: curve, head: head, width: 1.8 * strength * sin(.pi * clamp(head / 1.5)))
            }
        } else if d >= 1.5 {
            // The light makes one lap of the line: the lap is the time to hold.
            let head = beat.progress, tail = min(head, 0.2) * gate(s, 0, d, 0.01, 0.35)
            frame.light = Light(from: head - tail, to: head, width: min(1, s * 3) * gate(s, 0, d, 0.01, 0.3))
        }
        return frame
    }

    /// The way in from the logo and back to it.
    func blended(from other: BreatheFrame, _ amount: Double) -> BreatheFrame {
        guard amount < 1 else { return self }
        let u = Self.smooth(amount)
        var frame = self
        frame.points = zip(other.points, points).map { a, b in CGPoint(x: Self.mix(a.x, b.x, u), y: Self.mix(a.y, b.y, u)) }
        frame.fill = Self.mix(other.fill, fill, u)
        return frame
    }

    func path(mirrored: Bool) -> Path {
        let side: CGFloat = mirrored ? -1 : 1, p = points.map { CGPoint(x: $0.x * side, y: $0.y) }
        return Path { path in
            path.move(to: p[0])
            for index in stride(from: 1, to: p.count, by: 3) { path.addCurve(to: p[index + 2], control1: p[index], control2: p[index + 1]) }
        }
    }
    /// One stroke: the right loop, then the left one.
    var line: Path {
        var path = self.path(mirrored: false)
        path.addPath(self.path(mirrored: true)); return path
    }

    static func mix(_ a: Double, _ b: Double, _ u: Double) -> Double { a + (b - a) * u }
    static func clamp(_ value: Double) -> Double { min(1, max(0, value)) }
    static func smooth(_ value: Double) -> Double { let u = clamp(value); return u * u * (3 - 2 * u) }
    private static func wave(_ u: Double) -> Double { mix(u, 0.5 - 0.5 * cos(.pi * u), 0.85) }
    /// Opens after `from`, closes before `to`.
    private static func gate(_ s: Double, _ from: Double, _ to: Double, _ opens: Double, _ closes: Double) -> Double {
        smooth((s - from) / opens) * (1 - smooth((s - (to - closes)) / closes))
    }
}

/// Otto drawn on a square of 300 points (or `size`), his middle at 44 %.
struct BreatheDrawing: View {
    let frame: BreatheFrame
    var size: CGFloat = BreatheOrb.side
    /// The lime of a stroke in the mock-up, the same on both grounds.
    private static let lime = Color(nsColor: LHTheme.rgb(0xB9EC2F))

    var body: some View {
        Canvas { context, area in
            let unit = size / BreatheOrb.side * 200 / 68
            context.translateBy(x: area.width / 2, y: size * BreatheOrb.middle); context.scaleBy(x: unit, y: unit)
            for air in frame.air where air.width >= 0.06 {
                let from = BreatheFrame.clamp(air.head - 0.42), to = BreatheFrame.clamp(air.head)
                guard to - from >= 0.02 else { continue }
                let curve = Path { path in path.move(to: air.curve[0]); path.addCurve(to: air.curve[3], control1: air.curve[1], control2: air.curve[2]) }
                context.stroke(curve.trimmedPath(from: from, to: to), with: .color(HomeTheme.ink.opacity(0.42)),
                               style: StrokeStyle(lineWidth: air.width, lineCap: .round, lineJoin: .round))
            }
            if frame.fill > 0 {
                for mirrored in [false, true] {
                    // The air grows from the crossing, which moves with the line.
                    let middle = frame.points[0].y
                    let grown = CGAffineTransform(translationX: 0, y: -middle).concatenating(CGAffineTransform(scaleX: frame.fill, y: frame.fill))
                        .concatenating(CGAffineTransform(translationX: 0, y: middle))
                    context.fill(frame.path(mirrored: mirrored).applying(grown), with: .color(Self.lime))
                }
            }
            let line = frame.line
            context.stroke(line, with: .color(HomeTheme.ink), style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
            if let light = frame.light, light.width > 0.03, light.to - light.from > 0.002 {
                context.stroke(line.trimmedPath(from: light.from, to: light.to), with: .color(Self.lime),
                               style: StrokeStyle(lineWidth: 6 * 0.56 * light.width, lineCap: .round, lineJoin: .round))
            }
        }
        .frame(width: size, height: size).accessibilityHidden(true)
    }
}

/// Otto, the word and the number of a run. Nothing moves while no run is on.
struct BreatheOrb: View {
    @ObservedObject var session: BreatheSession
    var size: CGFloat = side
    @Environment(\.goalongReduceMotion) private var reduceMotion
    static let side: CGFloat = 300
    /// 52 above Otto, then half of his 159.
    static let middle: CGFloat = 131.4 / 300

    var body: some View {
        // Four looks a second are enough for a number; the drawing needs every frame.
        TimelineView(.animation(minimumInterval: reduceMotion ? 0.25 : 1 / 60, paused: !session.moves)) { _ in
            let beat = session.beat, scale = size / Self.side
            ZStack(alignment: .top) {
                BreatheDrawing(frame: session.frame(still: reduceMotion), size: size)
                if let beat {
                    VStack(spacing: 1) {
                        Text(beat.step.word).homeText(max(15, 19 * scale), .semibold, tracking: -0.2, HomeTheme.ink).frame(height: 26 * scale)
                        Text("\(beat.secondsLeft)").homeText(max(16, 22 * scale), .medium, HomeTheme.muted).monospacedDigit().frame(height: 30 * scale)
                    }
                    .padding(.top, 234.8 * scale)
                }
            }
            .frame(width: size, height: size, alignment: .top)
            .onChange(of: beat?.index) { _ in
                if let beat = session.beat, !beat.ended { BreatheVoice.say(beat) }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(session.isRunning ? "Respiration en cours, \(session.plan.pattern.title)" : "Otto")
        .accessibilityAddTraits(.isImage).accessibilityIdentifier("breathe-orb")
    }
}

/// VoiceOver hears each step once, never each second.
enum BreatheVoice {
    static func words(_ beat: BreatheBeat) -> String { "\(beat.step.word), \(Int(beat.duration)) secondes" }
    static func say(_ beat: BreatheBeat) {
        guard NSWorkspace.shared.isVoiceOverEnabled else { return }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: words(beat), .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }
}
#endif
