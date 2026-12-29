#if os(macOS)
import SwiftUI

/// « Petit à petit » in the sheet of a screen rule (T-portage T1): the light, the red, how fast, and the evening drawn.
extension BlockRuleEditor {
    /// The ramp in force in the form: a rule « tout le temps » has no evening.
    var shownRamp: ScreenRamp? { trigger == .schedule ? draft.ramp : nil }
    private var ruleMinutes: Int { draft.newRange.durationMinutes }

    /// « D’un coup » or « Petit à petit ».
    var rampChoice: some View {
        HStack(spacing: 6) {
            BlocageChip(title: "D’un coup", selected: draft.ramp == nil) { setGradual(false) }.accessibilityIdentifier("block-rule-at-once")
            BlocageChip(title: "Petit à petit", selected: draft.ramp != nil) { setGradual(true) }.accessibilityIdentifier("block-rule-gradual")
        }
        .accessibilityElement(children: .contain).accessibilityLabel("Comment l’écran change")
    }

    private func setGradual(_ on: Bool) {
        guard on != (draft.ramp != nil) else { return }
        if on {
            screen?.atOnce = ScreenRuleEdit.Levels(red: draft.red, intensity: draft.intensity, brightness: draft.brightness)
            if let kept = screen?.gradual {
                (draft.red, draft.intensity, draft.brightness, draft.ramp) = (kept.red, kept.intensity, kept.brightness, kept.ramp)
            } else {
                draft.ramp = ScreenRamp()
                // A new rule gets both; a saved one keeps what it does until the person adds the other.
                if rule == nil {
                    draft.red = true
                    if draft.brightness == nil, braise?.canControlBrightness != false { draft.brightness = 0.4 }
                }
            }
        } else {
            screen?.gradual = ScreenRuleEdit.Levels(red: draft.red, intensity: draft.intensity, brightness: draft.brightness, ramp: draft.ramp)
            draft.ramp = nil
            if let levels = screen?.atOnce { (draft.red, draft.intensity, draft.brightness) = (levels.red, levels.intensity, levels.brightness) }
            screen?.action = draft.red ? .red : .brightness
        }
        braise?.endPreview()
    }

    @ViewBuilder func rampCard(_ value: ScreenRamp) -> some View {
        let ramp = value.fitted(ruleMinutes), start = draft.startMinute
        VStack(alignment: .leading, spacing: 10) {
            trackRow("Lumière", dot: HomeTheme.ink, level: draft.brightness, track: ramp.light, id: "light",
                     canStop: draft.red, canSet: braise?.canControlBrightness != false,
                     setLevel: { level in draft.brightness = level; if let level { braise?.showPreview(brightness: level, holding: false) } },
                     setTrack: { draft.ramp?.light = $0 })
            trackRow("Rouge", dot: HomeTheme.error, level: draft.red ? draft.intensity : nil, track: ramp.red, id: "red",
                     canStop: draft.brightness != nil, canSet: true,
                     setLevel: { level in
                         draft.red = level != nil
                         if let level { draft.intensity = level; braise?.showPreview(red: level, holding: false) }
                     },
                     setTrack: { draft.ramp?.red = $0 })
            HStack(spacing: 6) {
                rampLabel("Rythme", dot: nil)
                ForEach(ScreenPace.allCases, id: \.self) { pace in
                    BlocageChip(title: pace.title, selected: ramp.pace == pace) { draft.ramp?.pace = pace }
                        .accessibilityIdentifier("block-rule-pace-\(pace.rawValue)")
                }
            }
            ScreenRampChart(ramp: ramp, start: start, minutes: ruleMinutes, red: draft.red ? draft.intensity : nil, light: draft.brightness)
                .padding(.top, 4)
            BlocageHelp("La lumière part du niveau de l’écran et ne remonte pas avant la fin. À la fin, tout revient en douceur.")
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(HomeTheme.card))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(HomeTheme.border, lineWidth: 1))
        .accessibilityElement(children: .contain).accessibilityIdentifier("block-rule-ramp")
    }

    private func rampLabel(_ title: String, dot: Color?) -> some View {
        HStack(spacing: 7) {
            Circle().fill(dot ?? .clear).frame(width: 7, height: 7).accessibilityHidden(true)
            Text(title).homeText(13, .medium, HomeTheme.ink)
        }
        .frame(width: 78, alignment: .leading)
    }

    /// « Rouge · à 80 % · de 21:30 · à 23:00 ». `canStop`: the other one stays, so this one may change nothing.
    private func trackRow(_ title: String, dot: Color, level: Double?, track: ScreenRamp.Track, id: String, canStop: Bool, canSet: Bool,
                          setLevel: @escaping (Double?) -> Void, setTrack: @escaping (ScreenRamp.Track) -> Void) -> some View {
        HStack(spacing: 6) {
            rampLabel(title, dot: dot)
            BlocageMenu(title: level.map { "à " + ScreenRuleAction.red.percent($0) } ?? "Ne change pas", label: "\(title), niveau à la fin", placeholder: level == nil) {
                ForEach(ScreenRuleAction.red.levels, id: \.self) { value in Button(ScreenRuleAction.red.percent(value)) { setLevel(value) } }
                if canStop { Divider(); Button("Ne change pas") { setLevel(nil) } }
            }
            .disabled(!canSet && level == nil).accessibilityIdentifier("block-rule-ramp-\(id)-level")
            if level != nil {
                Text("de").homeText(13, HomeTheme.muted)
                timeMenu(track.start, options: ScreenRamp.starts(track, in: ruleMinutes), label: "\(title), début", id: "\(id)-start") {
                    setTrack(.init(start: $0, end: max(track.end, min(ruleMinutes, $0 + ScreenRamp.minimumMinutes))))
                }
                Text("à").homeText(13, HomeTheme.muted)
                timeMenu(track.end, options: ScreenRamp.ends(track, in: ruleMinutes), label: "\(title), niveau atteint", id: "\(id)-end") {
                    setTrack(.init(start: track.start, end: $0))
                }
            }
        }
        .frame(height: 33)
    }

    private func timeMenu(_ offset: Int, options: [Int], label: String, id: String, set: @escaping (Int) -> Void) -> some View {
        func hour(_ offset: Int) -> String { BlocageWords.hour((draft.startMinute + offset) % 1_440) }
        return BlocageMenu(title: hour(offset), label: label) {
            ForEach(options, id: \.self) { value in Button(hour(value)) { set(value) } }
        }
        .accessibilityIdentifier("block-rule-ramp-\(id)")
    }
}

extension ScreenRamp {
    /// The hours offered, every 15 minutes (30 after 3 h), with the current one. A choice is always a valid way.
    private static func offers(_ current: Int, from first: Int, to last: Int) -> [Int] {
        let values = Array(stride(from: 0, through: 180, by: 15)) + Array(stride(from: 210, through: 1_440, by: 30)) + [current, last]
        return Set(values.filter { $0 >= first && $0 <= last }).sorted()
    }
    static func starts(_ track: Track, in minutes: Int) -> [Int] { offers(track.start, from: 0, to: max(0, minutes - minimumMinutes)) }
    static func ends(_ track: Track, in minutes: Int) -> [Int] { offers(track.end, from: min(minutes, track.start + minimumMinutes), to: minutes) }
}

/// The evening of a gradual rule: the light going down, the red coming up, and under them the colour of the screen. A
/// drawing: it reads no screen, so the light begins at 100 %.
struct ScreenRampChart: View {
    let ramp: ScreenRamp
    /// The rule's start, in minutes of the day, and its length.
    let start: Int
    let minutes: Int
    /// The final levels, nil = this one does not change.
    let red: Double?
    let light: Double?

    /// Where the drawing stops: a little after both ways have ended, never after the rule.
    var shownMinutes: Int {
        let last = max(red == nil ? 0 : ramp.red.end, light == nil ? 0 : ramp.light.end)
        return max(1, min(minutes, (last * 4 / 3 + 29) / 30 * 30))
    }
    private func part(_ track: ScreenRamp.Track, _ minute: Double) -> Double {
        if minute >= Double(track.end) { return 1 }
        guard minute > Double(track.start) else { return 0 }
        return ramp.pace.eased((minute - Double(track.start)) / Double(track.end - track.start))
    }
    func redLevel(_ minute: Double) -> Double { (red ?? 0) * part(ramp.red, minute) }
    func lightLevel(_ minute: Double) -> Double { light.map { 1 - (1 - $0) * part(ramp.light, minute) } ?? 1 }

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                VStack(spacing: 0) { ForEach(0..<3, id: \.self) { line in HomeLine(); if line < 2 { Spacer(minLength: 0) } } }
                if light != nil { curve(lightLevel).stroke(HomeTheme.ink, style: Self.line) }
                if red != nil { curve(redLevel).stroke(HomeTheme.error, style: Self.line) }
            }
            .frame(height: 84)
            LinearGradient(stops: (0...24).map { step in
                let at = Double(step) / 24, tint = ScreenPreview.tint(red: redLevel(at * Double(shownMinutes)), brightness: lightLevel(at * Double(shownMinutes)))
                return .init(color: Color(.sRGB, red: tint.red, green: tint.green, blue: tint.blue, opacity: 1), location: at)
            }, startPoint: .leading, endPoint: .trailing)
            .frame(height: 16)
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(HomeTheme.border, lineWidth: 1))
            HStack {
                Text(BlocageWords.hour(start)); Spacer(minLength: 0); Text(BlocageWords.hour((start + shownMinutes) % 1_440))
            }
            .homeText(11, HomeTheme.muted).monospacedDigit()
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("La soirée").accessibilityValue(spoken)
        .accessibilityIdentifier("block-rule-ramp-chart")
    }

    private static let line = StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
    private func curve(_ level: @escaping (Double) -> Double) -> ScreenRampCurve { ScreenRampCurve(minutes: Double(shownMinutes), level: level) }

    private var spoken: String {
        func words(_ name: String, _ level: Double, _ track: ScreenRamp.Track) -> String {
            let from = BlocageWords.hour((start + track.start) % 1_440), to = BlocageWords.hour((start + track.end) % 1_440)
            return "\(name) \(ScreenRuleAction.red.percent(level)), de \(from) à \(to)"
        }
        return [light.map { words("La lumière descend à", $0, ramp.light) }, red.map { words("Le rouge monte à", $0, ramp.red) }]
            .compactMap { $0 }.joined(separator: ". ")
    }
}

private struct ScreenRampCurve: Shape {
    let minutes: Double
    let level: (Double) -> Double
    func path(in rect: CGRect) -> Path {
        Path { path in
            for step in 0...96 {
                let at = Double(step) / 96
                let point = CGPoint(x: rect.minX + rect.width * at, y: rect.maxY - rect.height * level(at * minutes))
                if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
        }
    }
}
#endif
