#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// A routine in progress: over the window, or in the panel of the menu bar (`compact`).
struct RoutinePlayerView: View {
    @ObservedObject var player: RoutinePlayer
    var compact = false
    let onClose: () -> Void
    @State private var chosen: String?
    @FocusState private var writes: Bool
    @State private var refused = false
    @ObservedObject private var training = TrainingLive.shared
    @Environment(\.goalongReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            if let routine = player.routine {
                if let ending = player.ending { self.ending(ending) } else {
                    head(routine)
                    Spacer(minLength: 16)
                    Group {
                        if let by = player.flash { tick(by) } else if let step = player.step { middle(step) }
                    }
                    .frame(maxWidth: .infinity).layoutPriority(1)
                    Spacer(minLength: 16)
                    foot.opacity(player.flash == nil ? 1 : 0).allowsHitTesting(player.flash == nil)
                }
            }
        }
        .padding(.horizontal, 28).padding(.top, compact ? 24 : 34).padding(.bottom, compact ? 24 : 40)
        .frame(maxWidth: compact ? .infinity : 620, maxHeight: .infinity).frame(maxWidth: .infinity)
        .frame(height: compact ? 520 : nil)
        .background {
            if !compact { Button("Fermer", action: onClose).keyboardShortcut(.cancelAction).opacity(0).allowsHitTesting(false).accessibilityHidden(true) }
        }
        .onChange(of: player.results.count) { _ in chosen = nil; refused = false }
        .onReceive(training.$player.map { $0 != nil }.removeDuplicates()) { open in if !open { checkTraining() } }
        .accessibilityElement(children: .contain).accessibilityIdentifier("routine-player")
    }

    // MARK: Head

    private func head(_ routine: Routine) -> some View {
        VStack(spacing: 12) {
            HStack(spacing: compact ? 3 : 5) {
                ForEach(Array(routine.steps.enumerated()), id: \.element.id) { index, _ in
                    Capsule().fill(bar(index)).frame(height: 4)
                }
            }.accessibilityHidden(true)
            HStack(spacing: 8) {
                if player.canGoBack {
                    Button(action: player.back) { HomeIcon(path: HomeIcons.chevronLeft, size: 13, stroke: 2) }
                        .buttonStyle(HomeIconButtonStyle()).help("Étape d’avant").accessibilityLabel("Étape d’avant").accessibilityIdentifier("routine-back")
                }
                Text("\(RoutineText.title(routine)) · \(player.results.count + 1) sur \(routine.steps.count)").homeText(13, HomeTheme.muted).monospacedDigit().lineLimit(1)
                Spacer(minLength: 0)
                Button(action: onClose) { HomeIcon(path: HomeIcons.close, size: 13, stroke: 2) }
                    .buttonStyle(HomeIconButtonStyle()).help("Fermer, garder ma place").accessibilityLabel("Fermer, garder ma place")
                    .accessibilityIdentifier("routine-close")
            }
            if !player.already.isEmpty, player.flash == nil {
                Text("Déjà fait aujourd’hui : \(player.already.joined(separator: ", "))").homeText(13, HomeTheme.soft).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("routine-already")
            }
        }
    }
    private func bar(_ index: Int) -> Color {
        if index < player.results.count { return player.results[index].by == nil ? HomeTheme.lineMark : HomeTheme.lime }
        return index == player.results.count ? HomeTheme.ink : HomeTheme.rest
    }

    // MARK: Middle

    private func title(_ text: String, _ under: String? = nil) -> some View {
        VStack(spacing: 10) {
            Text(text).homeText(compact ? 21 : 26, .semibold, tracking: -0.3, HomeTheme.strong).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader).accessibilityIdentifier("routine-step")
            if let under { Text(under).homeText(13, HomeTheme.soft).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true) }
        }
    }
    @ViewBuilder private var clock: some View {
        if player.left > 0 {
            Text(TrainingText.clock(player.left)).homeText(13, HomeTheme.muted).monospacedDigit().padding(.bottom, 8)
                .accessibilityLabel("Il reste \(RoutineText.length(player.left))")
        }
    }

    @ViewBuilder private func middle(_ step: Routine.Step) -> some View {
        switch step.kind {
        case .own: own(step)
        case .breathe: RoutineBreath(player: player, step: step, side: compact ? 200 : 280)
        case .notes: notes
        case .tomorrow: tomorrow
        case .morning, .evening: if player.questions != nil { questions }
        case .training: trainingStep
        case .first: first
        }
    }

    private func own(_ step: Routine.Step) -> some View {
        let side: CGFloat = compact ? 170 : 196
        return VStack(spacing: 0) {
            if player.left > 0 {
                ZStack {
                    Circle().stroke(HomeTheme.track, lineWidth: 8)
                    Circle().trim(from: 0, to: CGFloat(player.left) / CGFloat(max(step.seconds, player.left)))
                        .stroke(HomeTheme.lime, style: StrokeStyle(lineWidth: 8, lineCap: .round)).rotationEffect(.degrees(-90))
                        .animation(reduceMotion || player.isPaused ? nil : .linear(duration: 1), value: player.left)
                    Text(TrainingText.clock(player.left)).homeText(compact ? 36 : 44, .semibold, tracking: -1.2, HomeTheme.strong).monospacedDigit()
                }
                .frame(width: side - 8, height: side - 8).padding(4)
                .accessibilityElement(children: .ignore).accessibilityLabel("Il reste \(RoutineText.length(player.left))")
                .padding(.bottom, 26)
                title(step.name, step.help)
            } else { title("\(step.name) : c’est fait ?", step.help) }
            if let next = player.next { Text("Ensuite : \(next.name)").homeText(13, HomeTheme.muted).padding(.top, 16) }
        }
    }

    private func tick(_ by: RoutineRun.By) -> some View {
        VStack(spacing: 18) {
            ZStack {
                Circle().fill(HomeTheme.lime)
                HomeIcon(path: HomeIcons.check, size: 30, stroke: 2.6).foregroundStyle(HomeTheme.onBrand)
            }.frame(width: 64, height: 64)
            Text(by == .goalong ? "Vu par Goalong" : "Fait").homeText(17, .semibold, HomeTheme.ink)
        }
        .accessibilityElement(children: .combine)
    }

    private var notes: some View {
        VStack(spacing: 0) {
            clock
            title("Qu’est-ce qui te trotte encore dans la tête ?", "Une ligne pour chaque chose. Tu les retrouves ensuite sur l’Accueil, dans tes notes.")
            HStack(spacing: 8) {
                BlocageField(label: "Une ligne", placeholder: "Une ligne", text: $player.draft, size: 14, height: 42, radius: 8).focused($writes).onSubmit(keepLine)
                    .takesKeyboardWhenShown($writes).accessibilityIdentifier("routine-line")
                Button("Garder", action: keepLine).buttonStyle(HomeSecondaryButtonStyle()).disabled(player.draft.trimmingCharacters(in: .whitespaces).isEmpty)
            }.frame(maxWidth: 480).padding(.top, 20).padding(.bottom, 8)
            let kept = QuickNotes.current.texts(on: player.runDay.start()).filter { !player.lines.contains($0) }
            RoutineScroll(cap: compact ? 120 : 220) {
                VStack(spacing: 0) {
                    ForEach(Array(player.lines.enumerated()), id: \.offset) { index, text in
                        HStack(spacing: 8) {
                            Text(text).homeText(14, HomeTheme.body).fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                            Button { player.removeLine(at: index) } label: { HomeIcon(path: HomeIcons.close, size: 11, stroke: 2) }
                                .buttonStyle(HomeIconButtonStyle()).help("Enlever").accessibilityLabel("Enlever « \(text) »")
                        }.frame(minHeight: 36)
                        HomeLine()
                    }
                    ForEach(kept, id: \.self) { text in
                        Text(text).homeText(14, HomeTheme.soft).frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                        HomeLine()
                    }
                }
            }.frame(maxWidth: 480)
        }
    }
    private func keepLine() { player.keepDraft(); writes = true }

    private var tomorrow: some View {
        let choices = Self.choices(open: TomorrowPlan.open(), notes: QuickNotes.current.waiting.map(\.text))
        return VStack(spacing: 0) {
            clock
            title("Par quoi tu commences ?", "Demain matin, ce sera la première chose.")
            VStack(spacing: 8) {
                ForEach(choices, id: \.self) { name in
                    let on = chosen == name && player.draft.isEmpty, shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
                    Button { chosen = name; player.draft = "" } label: {
                        Text(name).homeText(14, .medium, HomeTheme.ink).lineLimit(2).frame(maxWidth: .infinity, minHeight: 42, alignment: .leading).padding(.horizontal, 14)
                            .background(shape.fill(on ? HomeTheme.lime.opacity(0.2) : HomeTheme.card))
                            .overlay(shape.strokeBorder(on ? HomeTheme.ink : HomeTheme.border, lineWidth: on ? 1.5 : 1)).contentShape(shape)
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
                }
                BlocageField(label: "Première chose de demain", placeholder: choices.isEmpty ? "Écris une chose" : "Autre chose", text: $player.draft, size: 14, height: 42, radius: 8)
                    .focused($writes).onSubmit(keepFirst).takesKeyboardWhenShown($writes).accessibilityIdentifier("routine-tomorrow")
            }.padding(.top, 20)
            if refused { BlocageHelp("Goalong n’a pas pu l’enregistrer. Réessaie.", error: true).padding(.top, 10) }
        }
        .frame(maxWidth: 480)
    }
    /// The plan of the day first, then what was kept for tonight; never twice the same words.
    static func choices(open: [String], notes: [String]) -> [String] {
        var names = open
        for note in notes where !names.contains(where: { $0.compare(note, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }) { names.append(note) }
        return Array(names.prefix(max(open.count, 5)))
    }
    private var firstChoice: String? {
        let text = player.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? chosen : text
    }
    private func keepFirst() {
        guard let firstChoice else { return }
        let count = player.results.count, day = player.runDay
        player.setFirst(firstChoice)
        refused = player.flash == nil && player.results.count == count
        if !refused { QuickNotes.current.choose(firstChoice, for: day + 1) }
    }

    private var questions: some View {
        let run = Binding<CheckinRun> { player.questions ?? CheckinRun(.morning) } set: { player.questions = $0 }
        return VStack(spacing: 0) {
            clock
            title(run.wrappedValue.question.title).padding(.bottom, 24)
            CheckinAnswerView(run: run, onChoose: {
                let index = run.wrappedValue.index
                DispatchQueue.main.asyncAfter(deadline: .now() + CheckinAnswerView.pause) { if player.questions?.index == index { player.answer { $0.next() } } }
            }, onSubmit: { if run.wrappedValue.canGoOn { player.answer { $0.next() } } })
        }
        .frame(maxWidth: 480)
    }

    // MARK: Training, first task

    private var workout: Workout? { TrainingStore.shared.todaysWorkout(now: GoalongToday.now) }
    private var trainingIsDone: Bool { TrainingStore.shared.state(weekday: TrainingStore.weekday(GoalongToday.now), now: GoalongToday.now) == .done }
    @ViewBuilder private var trainingStep: some View {
        if let workout {
            title(workout.name, trainingIsDone ? "C’est déjà fait aujourd’hui." : "Ta routine t’attend : elle reprend juste après.")
        } else { title("Pas d’entraînement aujourd’hui", "Rien n’est prévu ce jour dans Entraînement.") }
    }
    /// The workout closed: seen by Goalong when it counts as done.
    private func checkTraining() {
        guard player.routine != nil, player.ending == nil, player.step?.kind == .training, player.isPaused, player.flash == nil else { return }
        player.togglePause()
        if trainingIsDone { player.done(.goalong) }
    }

    @ViewBuilder private var first: some View {
        if let task = player.firstTask { title(task.title, task.isChosen ? "Tu l’as choisie hier soir." : "C’est le premier créneau de ta journée.") } else {
            title("Lance ta première tâche", "Rien n’est encore prévu aujourd’hui.")
        }
        if refused { BlocageHelp("La séance n’a pas pu démarrer. Lance-la depuis Accueil, ou passe cette étape.", error: true).padding(.top, 14) }
    }

    // MARK: Foot

    private var foot: some View {
        HStack(spacing: 22) {
            if let run = player.questions, run.index > 0 { quiet("Retour") { player.questions?.back() } }
            main
            if player.step?.kind == .own, player.left == 0 { quiet("+ 1 min", player.addMinute) }
            if let run = player.questions { quiet(run.questions.count > 1 ? "Passer celle-ci" : "Passer") { player.answer { $0.skip() } } } else { quiet("Passer", player.skip) }
            if player.left > 0 || player.isPaused { quiet(player.isPaused ? "Reprendre" : "Pause", player.togglePause) }
        }
    }
    private func quiet(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(title, action: action).buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("routine-\(title)")
    }
    private func black(_ title: String, enabled: Bool = true, isDefault: Bool = true, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(title).frame(minWidth: 92) }.buttonStyle(HomeMainButtonStyle()).disabled(!enabled)
            .modifier(RoutineDefault(on: isDefault)).accessibilityIdentifier("routine-main")
    }
    @ViewBuilder private var main: some View {
        switch player.step?.kind {
        case .notes: black(player.lines.isEmpty && player.draft.isEmpty ? "Rien en tête" : "C’est tout", isDefault: false) { player.done(.goalong) }
        case .tomorrow: black("Mettre en premier", enabled: firstChoice != nil, isDefault: false, keepFirst)
        case .morning, .evening:
            if let run = player.questions, run.isWritten { black("Suivant", enabled: run.canGoOn, isDefault: false) { player.answer { $0.next() } } }
        case .training:
            if let workout, !trainingIsDone {
                black("Démarrer") { player.pause(); training.start(workout) }
            } else { black("Suivant") { player.done(.goalong) } }
        case .first:
            if player.firstSlot != nil { black("Démarrer") { refused = !player.startFirstTask() } } else { black("C’est parti") { player.done(.you) } }
        default: black("Fait") { player.done(.you) }
        }
    }

    // MARK: End

    private func ending(_ value: RoutinePlayer.Ending) -> some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            HomeOtto(width: compact ? 44 : 60).foregroundStyle(HomeTheme.ink).padding(.bottom, 22)
            title(value.run.done >= value.run.total ? "\(RoutineText.title(value.routine)) : fait" : "\(value.run.done) sur \(value.run.total) \(FrenchCountWords.done(value.run.done))",
                  value.words)
            RoutineScroll(cap: compact ? 220 : 380) {
                VStack(spacing: 0) {
                    ForEach(value.run.steps) { step in
                        HStack(spacing: 12) {
                            HabitCircle(fraction: 0, done: step.by != nil, size: 16, quiet: true)
                            Text(step.name).homeText(13, step.by == nil ? HomeTheme.muted : HomeTheme.active).lineLimit(1)
                            Spacer(minLength: 8)
                            Text(RoutineText.by(step.by)).homeText(12, HomeTheme.muted)
                        }.frame(height: 36).accessibilityElement(children: .combine)
                        if step.id != value.run.steps.last?.id { HomeLine() }
                    }
                }
            }
            .frame(maxWidth: 420).padding(.top, 24)
            Spacer(minLength: 0)
            HStack(spacing: 22) {
                black("Fermer", onClose)
                if player.canGoBack { Button("Étape d’avant", action: player.back).buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("routine-back") }
            }.padding(.top, 20)
        }
    }
}

/// As high as its content, up to `cap`: what is above and below stays in the middle of the window.
private struct RoutineScroll<Content: View>: View {
    let cap: CGFloat
    @ViewBuilder let content: () -> Content
    @State private var height: CGFloat = 0

    var body: some View {
        ScrollView {
            content().background(GeometryReader { area in
                Color.clear.onAppear { height = area.size.height }.onChange(of: area.size.height) { height = $0 }  // own layout
            })
        }
        .frame(maxHeight: min(height, cap)).layoutPriority(1)
    }
}

private struct RoutineDefault: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View { if on { content.keyboardShortcut(.defaultAction) } else { content } }
}

/// « Respirer » inside a routine: the same drawing as the page, for the time of the step.
private struct RoutineBreath: View {
    @ObservedObject var player: RoutinePlayer
    let step: Routine.Step
    let side: CGFloat
    @StateObject private var session: BreatheSession

    init(player: RoutinePlayer, step: Routine.Step, side: CGFloat) {
        self.player = player; self.step = step; self.side = side
        _session = StateObject(wrappedValue: BreatheSession(plan: BreathePlan(pattern: .calm, minutes: max(1, (step.seconds + 59) / 60))))
    }

    var body: some View {
        VStack(spacing: 0) {
            BreatheOrb(session: session, size: side)
            if player.left > 0 { Text(TrainingText.clock(player.left)).homeText(13, HomeTheme.muted).monospacedDigit().padding(.top, 10) }
            if let next = player.next { Text("Ensuite : \(next.name)").homeText(13, HomeTheme.muted).padding(.top, 10) }
        }
        .onAppearWhenShown { if !player.isPaused { session.start() } }
        .onChange(of: player.isPaused) { if $0 { session.stop() } else { session.start() } }
        .onDisappear { session.stop() }
    }
}
#endif
