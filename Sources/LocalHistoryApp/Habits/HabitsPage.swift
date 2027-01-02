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
    /// The habits tried for two weeks.
    @ObservedObject private var practices = PracticeStore.shared
    @State private var routineSheet: RoutineSheet?
    @State private var roundSheet: RoundSheet?
    @State private var questionSheet: QuestionSheet?
    @State private var showsAnswers = false
    @State private var adding = false
    @State private var sentence = ""
    @State private var editing: HabitDraft?
    /// What the last « Ajouter » did, until the next letter.
    @State private var said: String?
    private let timer = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    #if DEBUG
    /// Test gallery only: the field of « + Nouvelle habitude » open.
    static var galleryAdding = false
    static var gallerySentence = ""
    /// The habits stopped, unfolded.
    static var galleryStopped = false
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
        var begun = HabitsCenter.current.drafts.text(.new(under: nil)), isOpen = !begun.isEmpty
        #if DEBUG
        if !Self.gallerySentence.isEmpty { begun = Self.gallerySentence }
        isOpen = isOpen || Self.galleryAdding
        #endif
        _adding = State(initialValue: isOpen)
        _sentence = State(initialValue: begun)
    }

    var body: some View {
        GeometryReader { area in
            let narrow = area.size.width <= 840, margin: CGFloat = narrow ? 24 : 48
            ScrollViewReader { place in ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header
                    if let notice = center.notice { PageNotice(text: notice) }
                    if let notice = practices.notice { PageNotice(text: notice) }
                    if let notice = routines.notice { PageNotice(text: notice) }
                    if let notice = rounds.notice { PageNotice(text: notice) }
                    if let notice = checkin.notice { PageNotice(text: notice) }
                    if let notice = questionSets.notice { PageNotice(text: notice) }
                    if !center.isReadOnly {
                        if adding || isBlank {
                            field
                            if offersRoutine || !rounds.isReadOnly { orLonger.padding(.top, -8) }
                        }
                    }
                    if !isBlank { list(narrow: narrow) }
                    if !center.stoppedHabits.isEmpty { stopped }
                    if isBlank || adding, routines.routines.isEmpty, !routines.isReadOnly { RoutineStarters(center: routines) }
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
        .sheet(item: $editing) { draft in
            HabitEditor(draft: draft, center: center, onRound: rounds.isReadOnly ? nil : { rounds.refresh(); return rounds.saveThenWrite($0) }) { editing = nil }.goalongControls()
        }
        .sheet(item: $roundSheet) { sheet in RoundSheetView(sheet: sheet, center: rounds, habits: center) { roundSheet = nil }.goalongControls() }
        .onChange(of: sentence) { text in
            center.drafts.set(text, for: .new(under: nil))
            if !text.isEmpty { said = nil }
        }
        // The goals tell the habits their names and their sides: read even when the window reopens here.
        .onAppearWhenShown {
            _ = GoalsCenter.current; practices.reload(); center.refresh(); routines.refresh(); rounds.refresh()
            // Back from « Blocage »: the sheet left for it. Under a routine or questions, it waits.
            if routineSheet == nil, MomentStage.shared.moment == nil, let parked = routines.takeParked() { routineSheet = .resume(parked) }
        }
        .onReceiveWhileShown(timer) { _ in if runtimeStore.dashboardIsVisible { center.refresh(); routines.refresh(); rounds.refresh() } }
        .onChange(of: work.verdicts) { _ in center.refresh() }
        .onChange(of: runtimeStore.dashboardIsVisible) { if $0 { center.refresh(); rounds.refresh() } }
        .onReceive(NotificationCenter.default.publisher(for: .goalongRefreshPageRequested)) { _ in
            if navigationStore.selectedSection == .habits { center.refresh(force: true) }
        }
        .onDisappear { editing = nil; routineSheet = nil; roundSheet = nil; questionSheet = nil; showsAnswers = false }
        .accessibilityIdentifier("habits-page")
        .focusHold(from: model)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            Text("Habitudes").homeText(26, .medium, tracking: -0.6, HomeTheme.ink).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if !isBlank, !center.isReadOnly {
                Button { adding.toggle(); said = nil } label: {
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

    /// On an empty page, the card « Commence par une routine » is enough.
    private var offersRoutine: Bool { !routines.isReadOnly && !isBlank }
    private var orLonger: some View {
        HStack(spacing: 18) {
            Text("Ou").homeText(12, HomeTheme.muted).accessibilityHidden(true)
            if offersRoutine {
                Button("+ Une routine, en étapes") { adding = false; routineSheet = .new }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("habits-new-routine")
            }
            if !rounds.isReadOnly {
                Button("+ Une chose à refaire tous les quelques jours") { adding = false; roundSheet = .new(name: sentence, goalID: nil); sentence = "" }.buttonStyle(HomeLinkButtonStyle())
                    .accessibilityIdentifier("habits-new-round")
            }
        }.padding(.horizontal, 24)
    }

    /// « Sortir une app tous les 12 jours » is a thing done again and again, not a habit of the week.
    private var round: RoundPhrase.Found? { rounds.isReadOnly || lines.count > 1 ? nil : RoundPhrase.read(sentence) }
    /// One habit a line: a list pasted here adds them all.
    private var lines: [String] { GoalList.lines(sentence) }
    private static let sentenceLimit = 4_000

    private var field: some View {
        let lines = lines, found = lines.count == 1 && round == nil ? HabitPhrase.read(lines[0], today: center.rules.today) : nil
        return VStack(alignment: .leading, spacing: 14) {
            PageSentenceField(lead: "Je veux", placeholder: "écris une habitude avec tes mots…", button: found?.isDated == true ? "En faire un objectif" : "Ajouter",
                              text: $sentence, limit: Self.sentenceLimit, id: "habits-add", takesFocus: !isBlank, onSubmit: submit)
            if let found { understood(found) } else if lines.count > 1 {
                HomeLine()
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        let found = HabitPhrase.read(line, today: center.rules.today)
                        Text("\(found.name) · \(Self.summary(found))").homeText(13, HomeTheme.body).lineLimit(1).truncationMode(.tail)
                    }
                }.accessibilityElement(children: .contain).accessibilityIdentifier("habits-add-list")
            }
            if let said { Text(said).homeText(13, HomeTheme.body).accessibilityIdentifier("habit-added") }
        }
        .padding(.horizontal, 24).padding(.vertical, 20).homeCard(shadow: true)
    }

    /// Under the sentence: what Return adds. An aim with its date is a goal or a programme, said before anything is added.
    @ViewBuilder private func understood(_ found: HabitPhrase.Found) -> some View {
        let over = GoalText.over(found.name, Habit.nameLimit)
        HomeLine()
        if found.isDated {
            HStack(spacing: 14) {
                Text("C’est un but avec une date.").homeText(13, HomeTheme.body).accessibilityIdentifier("habit-dated")
                Spacer(minLength: 0)
                if center.canHaveProgram { Button("Un programme") { program(found.name) }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("habit-dated-program") }
                Button("Garder comme habitude") { edit(found) }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("habit-dated-habit")
            }.frame(minHeight: 24)
        } else if over > 0 {
            Text(GoalText.tooLong(over)).homeText(13, HomeTheme.error).accessibilityIdentifier("habit-too-long")
        } else {
            HStack(spacing: 14) {
                Text("\(found.name) · \(Self.summary(found))").homeText(13, HomeTheme.body).lineLimit(2).accessibilityIdentifier("habit-understood")
                Spacer(minLength: 0)
                Button("Régler…") { edit(found) }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("habit-details")
            }.frame(minHeight: 24)
        }
    }
    /// « 20 min par jour · Le soir · compté par toi ».
    static func summary(_ found: HabitPhrase.Found) -> String {
        guard let habit = HabitDraft(found).habit(today: HabitDay(number: 0)) else { return "Simple" }
        return HabitText.detail(habit) + (habit.isByPerson ? " · compté par toi" : "")
    }

    /// The sentence stays until the sheet has added it.
    private func edit(_ found: HabitPhrase.Found) { editing = HabitDraft(found) { sentence = ""; adding = true } }
    private func program(_ name: String) {
        var draft = HabitDraft(new: name) { sentence = ""; adding = true }
        draft.kind = .plan; draft.proposal = ProgramProposal(week: HabitProgram.rest)
        editing = draft
    }

    /// Return: every line that is understood is added, and the field stays open. What could not be added stays in it.
    private func submit() {
        if let round {
            if rounds.make(round) { sentence = ""; adding = false } else { roundSheet = .new(name: sentence, goalID: nil) }
            return
        }
        let lines = lines, today = center.rules.today
        if lines.count == 1, HabitPhrase.read(lines[0], today: today).isDated { return makeGoal(lines[0]) }
        var left: [String] = [], added: [String] = [], known = false
        for line in lines {
            let found = HabitPhrase.read(line, today: today)
            let isKnown = center.habits.contains { $0.name.compare(found.name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
            if isKnown { known = true }
            if !isKnown, !found.isDated, RoundPhrase.read(line) == nil, let habit = HabitDraft(found).habit(today: today), center.save(habit) { added.append(habit.name) } else { left.append(line) }
        }
        sentence = left.joined(separator: "\n"); adding = true
        said = added.isEmpty ? (known ? "Cette habitude est déjà dans ta liste." : nil)
            : added.count == 1 ? "Ajoutée : \(added[0])." : "\(FrenchCount.count(added.count, "habitude ajoutée", "habitudes ajoutées"))."
    }
    private func makeGoal(_ line: String) {
        let goals = GoalsCenter.current, title = line.prefix(1).uppercased() + line.dropFirst()
        guard GoalText.over(title) == 0 else { said = GoalText.tooLong(GoalText.over(title)); return }
        guard let id = goals.add(title, GoalPhrase.read(line, today: center.rules.today)) else { said = goals.notice ?? "Goalong n’a pas pu ajouter cet objectif. Réessaie."; return }
        sentence = ""; adding = false
        goals.open(id); model.selectSection(.goals)
    }

    // MARK: The list

    private func list(narrow: Bool) -> some View {
        let rules = center.rules, digest = center.digest, missed = rules.missedSession, advice = missed == nil ? rules.advice : nil, count = routines.rules.count, longer = rounds.rules.count
        let done = digest.done + count.done + longer.done, due = digest.due + count.due + longer.due, hasTop = !center.habits.isEmpty || !routines.routines.isEmpty, first = routines.rules.mornings, last = routines.rules.others
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Group {
                    if due == 0 { Text("Rien de prévu aujourd’hui") } else {
                        Text("\(done) sur \(due) \(FrenchCountWords.done(due)) aujourd’hui")
                    }
                }
                .homeText(17, .semibold, tracking: -0.2, HomeTheme.ink).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if hasTop { Text("Cette semaine").homeText(12, HomeTheme.muted) }
            }.frame(height: 24).padding(.bottom, 10)
            routineRows(first, narrow, after: false)
            ForEach(Array(center.habits.enumerated()), id: \.element.id) { index, habit in
                let trial = practices.trial(habit, today: rules.today), note = trial.flatMap { $0.isOver ? nil : $0.text }
                if index > 0 || !first.isEmpty { HomeLine() }
                HabitRow(habit: habit, center: center, narrow: narrow, note: note ?? center.goalNote(habit), onOpen: { editing = HabitDraft(habit) },
                         onClassify: { model.openSettingsPane(.work) })
                if let trial, trial.isOver, !center.isReadOnly { HabitTrialRow(habit: habit, trial: trial, center: center, store: practices) }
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

    private var stopped: some View {
        var isOpen = false
        #if DEBUG
        isOpen = Self.galleryStopped
        #endif
        return StoppedHabitsSection(center: center, isOpen: isOpen)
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
