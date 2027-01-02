#if os(macOS)
import Ambiance
import SwiftUI

/// The loudness of the sounds of the app, ten values per second from 0 to 1 (SoundWaveData). A drawing made in advance:
/// the sound that plays is not measured.
enum SoundWave {
    static let values: [String: [Double]] = SoundWaveData.text.mapValues { text in
        text.utf8.map { Double($0 >= 97 ? Int($0) - 87 : Int($0) - 48) / 35 }
    }
}

/// The drawing of a tile: forty bars of the sound. Slow sounds show a longer stretch.
struct SoundWaveStill: View {
    let id: String
    let kind: AmbianceSource.Kind
    static let bars = 40

    static func heights(_ id: String, kind: AmbianceSource.Kind, height: Double = 28) -> [Double] {
        let values = SoundWave.values[id] ?? [], pace = kind == .focus ? 1 : 8
        return (0..<bars).map { index in
            let loud = values.isEmpty ? 8.0 / 35 : values[(200 + index * pace) % values.count]
            return max(2, pow(loud, 1.5) * height)
        }
    }

    var body: some View {
        SoundWaveStillShape(heights: Self.heights(id, kind: kind)).stroke(style: StrokeStyle(lineWidth: 2, lineCap: .round)).accessibilityHidden(true)
    }
}

/// Drawn in a box of 160 × 28. It fills the width: the first bar is above the name, in a wide tile too.
private struct SoundWaveStillShape: Shape {
    let heights: [Double]
    func path(in rect: CGRect) -> Path {
        let across = rect.width / 160, scale = min(1, across)
        var path = Path()
        for (index, height) in heights.enumerated() {
            let x = rect.minX + (Double(index) * 4 + 1.5) * across, half = max(0.05, (height - 2) / 2) * scale
            path.move(to: CGPoint(x: x, y: rect.midY - half)); path.addLine(to: CGPoint(x: x, y: rect.midY + half))
        }
        return path
    }
}

/// The wave of the big player. It moves only while the sound plays and the page is on screen (a TimelineView of a hidden
/// page waits); it stays still when motion is reduced. It has no end: there is no progress to show.
struct SoundWaveLine: View {
    let id: String
    let playing: Bool
    let tone: Color
    @Environment(\.goalongReduceMotion) private var reduceMotion
    /// The Mac’s uptime when the wave last started: a clock change does not move it.
    @State private var since = ProcessInfo.processInfo.systemUptime
    /// Seconds played before the last pause.
    @State private var played: TimeInterval = 0
    private static var uptime: TimeInterval { ProcessInfo.processInfo.systemUptime }

    var body: some View {
        let moves = playing && !reduceMotion
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !moves)) { _ in
            SoundWaveDrawing(values: SoundWave.values[id] ?? [], at: (played + (moves ? max(0, Self.uptime - since) : 0)) * 10,
                             lift: playing ? 1 : 0.35, playing: playing, tone: tone)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.45), value: playing)
        }
        .onChange(of: moves) { moving in
            if moving { since = Self.uptime } else { played += max(0, Self.uptime - since) }
        }
        .onChange(of: id) { _ in played = 0; since = Self.uptime }
        .accessibilityHidden(true)
    }
}

private struct SoundWaveDrawing: View, Animatable {
    let values: [Double]
    let at: Double
    var lift: Double
    let playing: Bool
    let tone: Color
    var animatableData: Double {
        get { lift }
        set { lift = newValue }
    }

    var body: some View {
        Canvas { context, size in
            let gap = 6.0, middle = size.width / 2, soft = min(60, size.width / 4)
            guard soft > 0 else { return }
            for index in (Int((at - middle / gap).rounded(.down)) - 1)...Int((at + middle / gap).rounded(.up)) {
                let x = middle + (Double(index) - at) * gap, edge = min(1, x / soft, (size.width - x) / soft)
                guard edge > 0 else { continue }
                let count = values.count, loud = count > 0 ? values[(index % count + count) % count] : 0.3
                let tall = max(1, pow(loud, 1.6) * (size.height - 6) * lift)
                var line = Path()
                line.move(to: CGPoint(x: x, y: (size.height - tall) / 2)); line.addLine(to: CGPoint(x: x, y: (size.height + tall) / 2))
                context.opacity = edge
                context.stroke(line, with: .color(playing && x <= middle ? tone : HomeTheme.sliderTrack), style: StrokeStyle(lineWidth: 3, lineCap: .round))
            }
        }
    }
}
#endif
