#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// « Habitudes »: what the person wants to do again and again, today and over the week.
struct HabitsPage: View {
    let model: DashboardViewModel
    @ObservedObject private var runtimeStore: DashboardRuntimeState
    @ObservedObject private var navigationStore: DashboardNavigation
    @ObservedObject private var center: HabitsCenter
    @ObservedObject private var routines: RoutinesCenter
    @ObservedObject private var rounds: RoundsCenter
    @ObservedObject private var checkin: CheckinCenter
    @ObservedObject private var questionSets: QuestionSetCenter
    @ObservedObject private var work = GoalongWorkStore.shared
    @State private var routineSheet: RoutineSheet?
    @State private var roundSheet: RoundSheet?
    @State private var questionSheet: QuestionSheet?
    @State private var showsAnswers = false
    /// Chosen in the sheet of a new habit: it opens once that one is closed.
    @State private var nextRound: RoundSheet?
    @State private var adding = false
    @State private var sentence = ""
    @State private var editing: HabitDraft?
    private let timer = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    #if DEBUG
    /// Test gallery only: the field of « + Nouvelle habitude » open.
    static var galleryAdding = false
    static var gallerySentence = ""
    #endif

    init(model: DashboardViewModel) {
        self.model = model
        _runtimeStore = ObservedObject(wrappedValue: model.runtimeStore)
        _navigationStore = ObservedObject(wrappedValue: model.navigationStore)
        _center = ObservedObject(wrappedValue: HabitsCenter.current)
        _routines = ObservedObject(wrappedValue: RoutinesCenter.current)
        _rounds = ObservedObject(wrappedValue: RoundsCenter.current)
        _checkin = ObservedObject(wrappedValue: CheckinCenter.current)
        _questionSets = ObservedObject(wrappedValue: QuestionSetCenter.current)
        #if DEBUG
        _adding = State(initialValue: Self.galleryAdding)
        _sentence = State(initialValue: Self.gallerySentence)
        #endif
    }

    var body: some View {
        GeometryReader { area in
            let narrow = area.size.width <= 840, margin: CGFloat = narrow ? 24 : 48
            ScrollViewReader { place in ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header
                    if let notice = center.notice { PageNotice(text: notice) }
                    if let notice = routines.notice { PageNotice(text: notice) }
                    if let notice = rounds.notice { PageNotice(text: notice) }
                    if let notice = checkin.notice { PageNotice(text: notice) }
                    if let notice = questionSets.notice { PageNotice(text: notice) }
                    if !center.isReadOnly {
                        if adding || isBlank {
                            field
                            if !routines.isReadOnly || !rounds.isReadOnly { orLonger.padding(.top, -8) }
                        }
                        if isBlank {
                            Text("Tes habitudes s’affichent ici. Écris la première ci-dessus, avec tes mots.")
                                .homeText(13, HomeTheme.soft).frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 24).padding(.vertical, 22).homeCard()
                                .accessibilityIdentifier("habits-empty")
                        }
                    }
                    if !isBlank { list(narrow: narrow) }
                    if isBlank, !routines.isReadOnly { RoutineStarters(center: routines) }
                    if !checkin.isReadOnly {
                        CheckinQuestionsCard(center: checkin, routines: routines, sets: questionSets, onAsk: { MomentStage.shared.ask($0, go: model.openPage) },
                                             onAskSet: { MomentStage.shared.ask($0, go: model.openPage) }, onSheet: { questionSheet = $0 },
                                             onAnswers: { showsAnswers = true })
                    }
                }
                .frame(maxWidth: 1_024)
                .padding(.horizontal, margin).padding(.top, narrow ? 24 : 32).padding(.bottom, narrow ? 36 : 48)
                .frame(maxWidth: .infinity)
            }
            // The one just made is at the bottom of the list: its first step comes into view, one turn later (its line is not laid out yet).
            .onChange(of: rounds.writing) { id in
                guard let id else { return }
                DispatchQueue.main.async { place.scrollTo(RoundRow.writingID(id), anchor: .center) }
            } }
        }
        .background(HomeTheme.canvas)
        .overlay(alignment: .bottom) { if questionSets.undo != nil { PageUndoBar(undo: $questionSets.undo) } else if rounds.undo != nil { PageUndoBar(undo: $rounds.undo) } else if routines.undo != nil { PageUndoBar(undo: $routines.undo) } else { PageUndoBar(undo: $center.undo) } }
        .sheet(item: $routineSheet) { sheet in RoutineSheetView(sheet: sheet, center: routines) { routineSheet = nil }.goalongControls() }
        .sheet(item: $questionSheet) { sheet in QuestionSetEditor(sheet: sheet, center: questionSets) { questionSheet = nil }.goalongControls() }
        .sheet(isPresented: $showsAnswers) {
            AnswersSheet(checkin: checkin, sets: questionSets, today: HabitDay(GoalongToday.now)) { showsAnswers = false }.goalongControls().goalongDismissOnOutsideClick()
        }
        .sheet(item: $editing, onDismiss: { if let next = nextRound { nextRound = nil; roundSheet = next } }) { draft in
            HabitEditor(draft: draft, center: center, onRound: rounds.isReadOnly ? nil : { name, goal in
                nextRound = .new(name: name, goalID: goal); sentence = ""; adding = false
            }) { editing = nil }.goalongControls()
        }
        .sheet(item: $roundSheet) { sheet in RoundSheetView(sheet: sheet, center: rounds, habits: center) { roundSheet = nil }.goalongControls() }
        // The goals tell the habits their names and their sides: read even when the window reopens here.
        .onAppearWhenShown {
            _ = GoalsCenter.current; center.refresh(); routines.refresh(); rounds.refresh()
            // Back from « Blocage »: the sheet left for it. Under a routine or questions, it waits.
            if routineSheet == nil, MomentStage.shared.moment == nil, let parked = routines.takeParked() { routineSheet = .resume(parked) }
        }
        .onReceiveWhileShown(timer) { _ in if runtimeStore.dashboardIsVisible { center.refresh(); routines.refresh(); rounds.refresh() } }
        .onChange(of: work.verdicts) { _ in center.refresh() }
        .onChange(of: runtimeStore.dashboardIsVisible) { if $0 { center.refresh(); rounds.refresh() } }
        .onReceive(NotificationCenter.default.publisher(for: .goalongRefreshPageRequested)) { _ in
            if navigationStore.selectedSection == .habits { center.refresh(force: true) }
        }
        .onDisappear { editing = nil; routineSheet = nil; roundSheet = nil; questionSheet = nil; showsAnswers = false; nextRound = nil }
        .accessibilityIdentifier("habits-page")
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            Text("Habitudes").homeText(26, .medium, tracking: -0.6, HomeTheme.ink).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if !isBlank, !center.isReadOnly {
                Button { adding.toggle(); sentence = "" } label: {
                    HStack(spacing: 7) {
                        HomeIcon(path: adding ? HomeIcons.close : HomeIcons.plus, size: 12, stroke: 2.2)
                        Text(adding ? "Fermer" : "Nouvelle habitude")
                    }
                }
                .buttonStyle(HomeSecondaryButtonStyle(tall: true)).accessibilityIdentifier("habits-new")
            }
        }.frame(height: 34)
    }

    private var isBlank: Bool { center.habits.isEmpty && routines.routines.isEmpty && rounds.rounds.isEmpty }
    private func play(_ id: UUID, _ again: Bool) { MomentStage.shared.play(id, again: again, go: model.openPage) }

    private var orLonger: some View {
        HStack(spacing: 18) {
            Text("Ou").homeText(12, HomeTheme.muted).accessibilityHidden(true)
            if !routines.isReadOnly {
                Button("+ Une routine, en étapes") { adding = false; routineSheet = .new }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("habits-new-routine")
            }
            if !rounds.isReadOnly {
                Button("+ Une chose à refaire tous les quelques jours") { adding = false; roundSheet = .new(name: sentence, goalID: nil); sentence = "" }.buttonStyle(HomeLinkButtonStyle())
                    .accessibilityIdentifier("habits-new-round")
            }
        }.padding(.horizontal, 24)
    }

    /// « Sortir une app tous les 12 jours » is a thing done again and again, not a habit of the week.
    private var round: RoundPhrase.Found? { rounds.isReadOnly ? nil : RoundPhrase.read(sentence) }
    private var field: some View {
        PageSentenceField(lead: round == nil ? "Chaque semaine, je" : "Je veux", placeholder: "écris une habitude avec tes mots…", button: round == nil ? "Ajouter une habitude" : "Ajouter",
                          text: $sentence, limit: Habit.nameLimit, id: "habits-add", takesFocus: !isBlank) {
            if let round {
                if !rounds.make(round) { roundSheet = .new(name: sentence, goalID: nil) }
                sentence = ""; adding = false
                return
            }
            let name = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
            editing = HabitDraft(new: name.prefix(1).uppercased() + name.dropFirst()) {
                sentence = ""; adding = false
            }
        }
        .padding(.horizontal, 24).padding(.vertical, 20).homeCard(shadow: true)
    }

    // MARK: The list

    private func list(narrow: Bool) -> some View {
        let rules = center.rules, digest = center.digest, missed = rules.missedSession, advice = missed == nil ? rules.advice : nil, count = routines.rules.count, longer = rounds.rules.count
        let done = digest.done + count.done + longer.done, due = digest.due + count.due + longer.due, hasTop = !center.habits.isEmpty || !routines.routines.isEmpty, first = routines.rules.mornings, last = routines.rules.others
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Group {
                    if due == 0 { Text("Rien de prévu aujourd’hui") } else {
                        Text("\(done) sur \(due) \(FrenchCountWords.done(done)) aujourd’hui")
                    }
                }
                .homeText(17, .semibold, tracking: -0.2, HomeTheme.ink).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if hasTop { Text("Cette semaine").homeText(12, HomeTheme.muted) }
            }.frame(height: 24).padding(.bottom, 10)
            routineRows(first, narrow, after: false)
            ForEach(Array(center.habits.enumerated()), id: \.element.id) { index, habit in
                if index > 0 || !first.isEmpty { HomeLine() }
                HabitRow(habit: habit, center: center, narrow: narrow, note: center.goalNote(habit), onOpen: { editing = HabitDraft(habit) },
                         onClassify: { model.openSettingsPane(.work) })
                if let missed, missed.habit.id == habit.id { MissedSessionRow(missed: missed, center: center) }
                if let advice, advice.habit.id == habit.id { adviceRow(advice.habit, advice.minutes) }
            }
            routineRows(last, narrow, after: !first.isEmpty || !center.habits.isEmpty)
            if !rounds.rounds.isEmpty { RoundsSection(center: rounds, habits: center, narrow: narrow, hasTop: hasTop) { roundSheet = $0 } }
        }
        .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .leading).homeCard(shadow: true)
        .accessibilityElement(children: .contain).accessibilityIdentifier("habits-list")
    }

    /// The routines of the morning come before the habits, the others after them: the order of the day.
    private func routineRows(_ values: [Routine], _ narrow: Bool, after: Bool) -> some View {
        ForEach(Array(values.enumerated()), id: \.element.id) { index, routine in
            if index > 0 || after { HomeLine() }
            RoutineRow(routine: routine, center: routines, narrow: narrow, onPlay: play, onSheet: { routineSheet = $0 })
        }
    }

    private func adviceRow(_ habit: Habit, _ minutes: Int) -> some View {
        let time = HabitText.minutes(Double(minutes))
        return HStack(spacing: 12) {
            HomeOtto(width: 28).foregroundStyle(HomeTheme.ink)
            Text("Tu atteins \(time) la plupart des jours. On part de là ?").homeText(13, HomeTheme.body)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button("Fixer à \(time)") { center.lower(habit.id, to: minutes) }.buttonStyle(HomeSecondaryButtonStyle())
                .accessibilityIdentifier("habit-advice-accept")
            Button { center.refuseAdvice(habit.id) } label: { HomeIcon(path: HomeIcons.close, size: 12, stroke: 2) }
                .buttonStyle(HomeIconButtonStyle()).help("Pas maintenant").accessibilityLabel("Pas maintenant")
                .accessibilityIdentifier("habit-advice-refuse")
        }
        .padding(.leading, 38).padding(.bottom, 14).accessibilityElement(children: .contain)
    }
}

enum FrenchCountWords {
    /// « 1 sur 7 faite », « 2 sur 7 faites ».
    static func done(_ count: Int) -> String { FrenchCount.word(count, "faite", "faites") }
}

extension HabitsCenter {
    func tone(_ habit: Habit) -> Color { (isHealth(habit) ? GoalSide.health : .time).tone }
    /// « pour « Lancer la v2 » »: the goals it serves.
    func goalNote(_ habit: Habit) -> String? {
        let names = goalChoices.filter { habit.goalIDs.contains($0.id) }.map { "« \($0.name) »" }
        return names.isEmpty ? nil : "pour \(names.joined(separator: ", "))"
    }
}
#endif
