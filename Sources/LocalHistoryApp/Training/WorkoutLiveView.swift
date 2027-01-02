#if os(macOS)
import AppKit
import SwiftUI

/// The live workout, read at arm's length: one name, one big time, what comes next.
@MainActor struct WorkoutLiveView: View {
    @ObservedObject var live: TrainingLive
    @ObservedObject private var store: TrainingStore
    @Environment(\.goalongReduceMotion) private var reduceMotion

    init(live: TrainingLive) {
        _live = ObservedObject(wrappedValue: live)
        _store = ObservedObject(wrappedValue: live.store)
    }

    var body: some View {
        if let player = live.player {
            let rest = player.current.isRest && !player.isOver
            GeometryReader { area in
                VStack(spacing: 0) {
                    head(player)
                    bar(player).padding(.horizontal, 32).padding(.top, 18)
                    Group {
                        if let ending = live.ending { over(ending, area: area.size) } else { center(player, area: area.size) }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity).padding(.horizontal, 32)
                    foot(player).padding(.bottom, 40)
                }
            }
            .background((rest ? HomeTheme.canvas : HomeTheme.card).ignoresSafeArea())
            .contentShape(Rectangle())
            .background { keys(player) }
            .onChange(of: player.index) { _ in say(live.player) }
            .accessibilityElement(children: .contain).accessibilityAddTraits(.isModal).accessibilityLabel(player.name)
            .accessibilityIdentifier("training-live")
        }
    }

    // MARK: Top

    private func head(_ player: WorkoutPlayer) -> some View {
        HStack(spacing: 8) {
            Text(player.name).homeText(13, HomeTheme.muted).lineLimit(1)
            Spacer(minLength: 20)
            Button { store.setSilent(!store.book.silent) } label: { HomeIcon(path: store.book.silent ? TrainingIcons.soundOff : TrainingIcons.sound, size: 16) }
                .buttonStyle(HomeIconButtonStyle()).help(store.book.silent ? "Activer les sons" : "Couper les sons")
                .accessibilityLabel("Sons").accessibilityValue(store.book.silent ? "Coupés" : "Activés").accessibilityIdentifier("training-live-sound")
            if !player.isOver {
                Button("Terminer") { live.end() }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("training-live-end")
            }
        }
        .frame(height: 26).padding(.horizontal, 32).padding(.top, 24)
    }

    private func bar(_ player: WorkoutPlayer) -> some View {
        WorkoutBar(segments: player.segments, height: 6) { player.fraction(of: $0, now: live.now) }
    }

    // MARK: Middle

    private func center(_ player: WorkoutPlayer, area: CGSize) -> some View {
        let breath = player.breath(live.now), guided = breath != nil
        let time = guided ? min(96, max(56, area.width * 0.09)) : min(190, max(90, area.width * 0.2))
        let otto = guided ? min(260, max(150, area.height * 0.3)) : min(190, max(120, area.height * 0.24))
        return ViewThatFits(in: .vertical) {
            texts(player, breath: breath, time: time, otto: otto)
            texts(player, breath: breath, time: time, otto: nil)
            texts(player, breath: breath, time: 90, otto: nil)
        }
    }

    private func texts(_ player: WorkoutPlayer, breath: RestBreath.Moment?, time: CGFloat, otto: CGFloat?) -> some View {
        let current = player.current, left = player.left(live.now)
        return VStack(spacing: 10) {
            if let otto {
                if let breath {
                    // Otto breathes as in « Respirer »: the time of the drawing runs between two ticks.
                    TimelineView(.animation(minimumInterval: reduceMotion ? 0.25 : 1 / 60)) { _ in
                        BreatheDrawing(frame: .at((player.breath(live.instant) ?? breath).beat, still: reduceMotion), size: otto * 1.5)
                    }
                    // The drawing is a square with air all around: only Otto and his breath count in the column.
                    .offset(y: otto * -0.15).frame(height: otto * 0.95, alignment: .top)
                } else {
                    HomeOtto(width: otto).foregroundStyle(HomeTheme.ink)
                        .opacity(player.isPaused ? 0.4 : 1).padding(.bottom, 16)
                }
            }
            Text(current.of > 1 && !current.isRest ? "Série \(current.set) sur \(current.of)" : " ").homeText(14, HomeTheme.muted).frame(minHeight: 20)
            title(player, breath: breath, left: left).lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.6)
                .accessibilityAddTraits(.isHeader)
            bigText(big(current, left: left), size: time)
                .foregroundStyle(current.isRest ? HomeTheme.muted : HomeTheme.ink).lineLimit(1).minimumScaleFactor(0.4).padding(.vertical, -time * 0.09)
                .accessibilityLabel(left == nil ? "À faire" : "Temps restant")
                .accessibilityValue(left.map { TrainingText.clock($0) } ?? current.goal.map { TrainingText.goal($0) } ?? "")
            if current.goal?.kind == .metres {
                Text(TrainingText.clock(Int(player.elapsed(live.now)))).homeText(22, .medium, HomeTheme.muted).monospacedDigit().accessibilityLabel("Temps écoulé")
            }
            if left == nil {
                Button("Fait") { live.done() }.buttonStyle(TrainingDoneButtonStyle()).padding(.top, 10).accessibilityIdentifier("training-live-done")
            }
            Text(player.next.map { "Ensuite : " + TrainingText.inSentence(TrainingText.segment($0)) } ?? "Dernière étape").homeText(15, HomeTheme.muted).lineLimit(1)
                .frame(minHeight: 22).padding(.top, 10)
        }
        .padding(.vertical, 12)
    }

    private func title(_ player: WorkoutPlayer, breath: RestBreath.Moment?, left: Int?) -> some View {
        Group {
            if let breath {
                Text(breath.isIn ? "Inspire" : "Expire") + Text(" \(breath.left)").foregroundColor(HomeTheme.muted)
            } else if player.current.isRest, !player.isPaused, let left, left <= 3 {
                Text("Prépare-toi")
            } else { Text(player.current.name) }
        }
        .font(.system(size: 34, weight: .semibold)).monospacedDigit().kerning(-0.6).foregroundStyle(HomeTheme.ink)
    }

    /// Tight digits; the last one keeps its own width, else its right edge is cut.
    private func bigText(_ text: String, size: CGFloat) -> some View {
        (Text(String(text.dropLast())).kerning(-size * 0.05) + Text(String(text.suffix(1)))).font(.system(size: size, weight: .semibold)).monospacedDigit()
    }

    private func big(_ segment: WorkoutSegment, left: Int?) -> String {
        if let left { return TrainingText.clock(left) }
        guard let goal = segment.goal else { return "" }
        return goal.kind == .reps ? "× \(goal.amount)" : TrainingText.goal(goal)
    }

    private func over(_ ending: TrainingLive.Ending, area: CGSize) -> some View {
        let run = ending.run
        let words = [run.workoutName, TrainingText.spent(run.activeSeconds), TrainingHistoryText.steps(run)]
        return VStack(spacing: 10) {
            HomeOtto(width: min(190, max(120, area.height * 0.24))).foregroundStyle(HomeTheme.ink).padding(.bottom, 16)
            Text(run.finished ? "Fait" : "Arrêtée").homeText(34, .semibold, tracking: -1, HomeTheme.ink).accessibilityAddTraits(.isHeader)
            Text(words.joined(separator: " · ")).homeText(15, HomeTheme.muted).multilineTextAlignment(.center).frame(minHeight: 22).padding(.top, 10)
            if let verdict = Self.verdict(ending) {
                Text(verdict).homeText(13, HomeTheme.muted).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("training-live-verdict")
            }
            if let notice = store.notice { Text(notice).homeText(13, HomeTheme.error) }
            if ending.canKeep {
                VStack(spacing: 10) {
                    Text("C’était dur ?").homeText(13, HomeTheme.muted)
                    TrainingEffortPills(effort: run.effort) { live.setEffort($0) }
                }
                .padding(.top, 26).accessibilityElement(children: .contain).accessibilityLabel("C’était dur ?")
            }
        }
    }

    /// What counts, said before it is kept.
    static func verdict(_ ending: TrainingLive.Ending) -> String? {
        if !ending.canKeep { return "Moins d’une minute : il n’y a rien à garder." }
        if ending.ticked { return "Si tu la gardes, la séance du jour est cochée." }
        if ending.isShort { return "Moins de 10 min, et il reste des étapes : la séance du jour n’est pas cochée." }
        return ending.run.finished ? nil : "Moins de 10 min, et il reste des étapes : elle ne compte pas comme faite."
    }

    // MARK: Bottom

    @ViewBuilder private func foot(_ player: WorkoutPlayer) -> some View {
        if player.isOver {
            if live.ending?.canKeep == true {
                HStack(spacing: 8) {
                    Button("Ne pas garder") { live.discard() }.buttonStyle(HomeSecondaryButtonStyle(tall: true)).accessibilityIdentifier("training-live-discard")
                    Button("Garder") { live.keep() }.buttonStyle(HomeMainButtonStyle()).keyboardShortcut(.defaultAction).accessibilityIdentifier("training-live-keep")
                }
            } else {
                Button("Fermer") { live.keep() }.buttonStyle(HomeMainButtonStyle()).keyboardShortcut(.defaultAction).accessibilityIdentifier("training-live-close")
            }
        } else {
            HStack(spacing: 14) {
                Button { live.back() } label: { HomeIcon(path: TrainingIcons.previous, size: 20, stroke: 1.8) }
                    .buttonStyle(TrainingRoundButtonStyle()).disabled(player.index == 0).help("Étape précédente").accessibilityLabel("Étape précédente")
                Button { live.togglePause() } label: {
                    if player.isPaused { TrainingIcons.play.fill().frame(width: 22, height: 22) } else {
                        HStack(spacing: 4) { ForEach(0..<2, id: \.self) { _ in RoundedRectangle(cornerRadius: 1).frame(width: 4, height: 14) } }
                    }
                }
                .buttonStyle(TrainingRoundButtonStyle(main: true)).help(player.isPaused ? "Reprendre (Espace)" : "Pause (Espace)")
                .accessibilityLabel(player.isPaused ? "Reprendre" : "Pause").accessibilityIdentifier("training-live-pause")
                Button { live.skip() } label: { HomeIcon(path: TrainingIcons.following, size: 20, stroke: 1.8) }
                    .buttonStyle(TrainingRoundButtonStyle()).help("Étape suivante").accessibilityLabel("Étape suivante").accessibilityIdentifier("training-live-skip")
            }
        }
    }

    /// Space pauses, Escape pauses then keeps at the end, Return is « Fait ». On the summary, 1 to 5 say the effort.
    private func keys(_ player: WorkoutPlayer) -> some View {
        ZStack {
            if !player.isOver { Button("") { live.togglePause() }.keyboardShortcut(.space, modifiers: []) }
            if !player.isOver, player.current.timer == nil { Button("") { live.done() }.keyboardShortcut(.return, modifiers: []) }
            if live.ending?.canKeep == true {
                ForEach(1...5, id: \.self) { value in
                    Button("") { live.setEffort(value) }.keyboardShortcut(KeyEquivalent(Character("\(value)")), modifiers: [])
                }
            }
            Button("") { live.escape() }.keyboardShortcut(.escape, modifiers: [])
        }
        .buttonStyle(.plain).opacity(0).accessibilityHidden(true)
    }

    private func say(_ player: WorkoutPlayer?) {
        guard let player, !player.isOver else { return }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: TrainingText.segment(player.current), .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }
}

/// Every set and rest, as wide as it lasts: blue for the sets, grey for the rests.
struct WorkoutBar: View {
    let segments: [WorkoutSegment]
    var height: CGFloat = 10
    /// Nil: the whole bar in its colours (the card). Else how much of each part is done.
    var filled: ((Int) -> Double)?

    var body: some View {
        GeometryReader { area in
            let total = segments.reduce(0) { $0 + $1.weight }
            // Very many parts: no gap, and the bar still fits.
            let gap: CGFloat = CGFloat(segments.count) * 4 < area.size.width ? 2 : 0
            let room = max(0, area.size.width - gap * CGFloat(segments.count - 1))
            HStack(spacing: gap) {
                ForEach(segments.indices, id: \.self) { index in
                    let color = segments[index].isRest ? HomeTheme.rest : HomeTheme.health
                    let width = room * CGFloat(segments[index].weight / max(1, total))
                    ZStack(alignment: .leading) {
                        Rectangle().fill(filled == nil ? color : HomeTheme.track)
                        if let filled { Rectangle().fill(color).frame(width: width * CGFloat(filled(index))) }
                    }
                    .frame(width: width).clipShape(RoundedRectangle(cornerRadius: min(2, width / 2)))
                }
            }
        }
        .frame(height: height).accessibilityHidden(true)
    }
}

enum TrainingIcons {
    static let sound = HomePathData.path("M4 9.5v5h3.5l4.5 4v-13l-4.5 4zM15.500 9a4 4 0 0 1 0 6M18 6.500a8 8 0 0 1 0 11")
    static let soundOff = HomePathData.path("M4 9.5v5h3.5l4.5 4v-13l-4.5 4zM16 9.500l5 5M21 9.500l-5 5")
    static let previous = HomePathData.path("M18 6v12l-9-6zM6 6v12")
    static let following = HomePathData.path("M6 6v12l9-6zM18 6v12")
    static let play = HomePathData.path("M7 4l13 8-13 8z").applying(CGAffineTransform(scaleX: 22 / 24, y: 22 / 24))
}

private struct TrainingRoundButtonStyle: ButtonStyle {
    var main = false
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.foregroundStyle(main ? HomeTheme.onInk : HomeTheme.body)
            .frame(width: main ? 64 : 44, height: main ? 64 : 44)
            .background(Circle().fill(main ? (configuration.isPressed ? HomeTheme.inkPress : HomeTheme.ink) : configuration.isPressed ? HomeTheme.chip : .clear))
            .contentShape(Circle()).opacity(isEnabled ? 1 : 0.35)
    }
}

/// « Fait », big enough for a tired hand.
private struct TrainingDoneButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.homeText(15, .medium, HomeTheme.onInk).padding(.horizontal, 26).frame(height: 44)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(configuration.isPressed ? HomeTheme.inkPress : HomeTheme.ink)).contentShape(Rectangle())
    }
}

/// 1 to 5, and which side is hard.
struct TrainingEffortPills: View {
    let effort: Int?
    let onPick: (Int) -> Void
    var body: some View {
        HStack(spacing: 6) {
            Text("Facile").homeText(12, HomeTheme.muted).padding(.trailing, 4).accessibilityHidden(true)
            ForEach(1...5, id: \.self) { value in
                Button("\(value)") { onPick(value) }.buttonStyle(TrainingPillStyle(selected: effort == value, width: 38))
                    .accessibilityLabel("Effort \(value) sur 5" + (value == 1 ? ", facile" : value == 5 ? ", très dur" : ""))
                    .accessibilityAddTraits(effort == value ? .isSelected : [])
            }
            Text("Très dur").homeText(12, HomeTheme.muted).padding(.leading, 4).accessibilityHidden(true)
        }
        .lineLimit(1).fixedSize()
    }
}

/// A day, or an effort from 1 to 5.
struct TrainingPillStyle: ButtonStyle {
    let selected: Bool
    var width: CGFloat?
    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        return configuration.label.homeText(11, selected ? .semibold : .medium, selected ? HomeTheme.strong : HomeTheme.muted)
            .padding(.horizontal, width == nil ? 10 : 0).frame(width: width, height: 25)
            .background(shape.fill(selected ? HomeTheme.card : HomeTheme.well))
            .overlay(shape.strokeBorder(selected ? HomeTheme.ink : HomeTheme.hairline, lineWidth: 1)).contentShape(shape)
    }
}
#endif
