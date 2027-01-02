#if os(macOS)
import Combine
import LocalHistoryCore
import SwiftUI

/// « Bilan de la semaine » and « Bilan du mois », in the Journal: what was measured or noted, the notes kept for later, then one note
/// and one choice for the next week, both optional. Every figure opens the page it comes from. Without AI, and nothing leaves the Mac.
struct WeekReviewPage: View {
    enum Span: String, CaseIterable, Identifiable {
        case week, month
        var id: Self { self }
        var title: String { self == .week ? "Semaine" : "Mois" }
    }
    enum Fold: String, CaseIterable, Identifiable {
        case goals, habits, evenings
        var id: Self { self }
        var title: String { switch self { case .goals: return "Objectifs avancés"; case .habits: return "Habitudes"; case .evenings: return "Soirs" } }
    }

    let plan: ConcentrationController?
    /// Every request to open a page of the window: the review closes, and what was typed is kept.
    let requests: PassthroughSubject<DashboardSection, Never>
    let onClose: () -> Void
    let onOpen: (DashboardSection, Date?) -> Void
    @ObservedObject private var center: WeekReviewCenter
    @ObservedObject private var checkin: CheckinCenter
    @ObservedObject private var goals: GoalsCenter
    @ObservedObject private var goalTime: GoalTimeCenter
    @ObservedObject private var habits: HabitsCenter
    @ObservedObject private var routines: RoutinesCenter
    @ObservedObject private var rounds: RoundsCenter
    @ObservedObject private var notes: QuickNotes
    @ObservedObject private var verdicts = GoalongWorkStore.shared
    @StateObject private var reading: WeekReviewReading
    @State private var span: Span
    @State private var week: HabitDay
    /// Its first day.
    @State private var month: HabitDay
    @State private var answer: String
    @State private var goal: UUID?
    @State private var refused = false
    @State private var isDone = false
    @State private var unfolded: Set<Fold>
    @State private var retry = 0
    @State private var classifying = false
    @AccessibilityFocusState private var focusesDone: Bool

    static let shownChoices = 3
    private struct Request: Equatable { let span: Span; let start: HabitDay; let retry: Int; let verdicts: GoalongWorkVerdicts; let rules: GoalTimeRules }

    init(place: WeekReviewRoute.Place, reading: @autoclosure @escaping () -> WeekReviewReading, plan: ConcentrationController? = nil, unfolded: Set<Fold> = [],
         requests: PassthroughSubject<DashboardSection, Never> = .init(), onClose: @escaping () -> Void, onOpen: @escaping (DashboardSection, Date?) -> Void) {
        self.plan = plan; self.requests = requests; self.onClose = onClose; self.onOpen = onOpen
        let center = WeekReviewCenter.current, goals = GoalsCenter.current
        let span: Span, week: HabitDay, month: HabitDay
        switch place {
        case .week(let day): (span, week, month) = (.week, day.monday, WeekReviewRules.first(of: day))
        case .month(let day): (span, week, month) = (.month, WeekReviewRules.week(center.today), WeekReviewRules.first(of: day))
        }
        let entry = center.book.entry(week)
        _center = ObservedObject(wrappedValue: center)
        _checkin = ObservedObject(wrappedValue: .current)
        _goals = ObservedObject(wrappedValue: goals)
        _goalTime = ObservedObject(wrappedValue: goals.time)
        _habits = ObservedObject(wrappedValue: .current)
        _routines = ObservedObject(wrappedValue: .current)
        _rounds = ObservedObject(wrappedValue: .current)
        _notes = ObservedObject(wrappedValue: .current)
        _reading = StateObject(wrappedValue: reading())
        _span = State(initialValue: span)
        _week = State(initialValue: week)
        _month = State(initialValue: month)
        _answer = State(initialValue: entry?.answer ?? "")
        _goal = State(initialValue: entry?.goal)
        _unfolded = State(initialValue: unfolded)
    }

    private var isCurrent: Bool { week >= center.today.monday }
    private var after: WeekAfter { WeekAfter(week, today: center.today) }

    var body: some View {
        GeometryReader { area in
            let layout = HomeLayout(width: area.size.width), isTight = area.size.width - 2 * layout.margin < 700
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header(isTight: isTight)
                    if let notice = center.notice { BlocageHelp(notice, error: true) }
                    if span == .week {
                        weekCard(isTight: isTight)
                        WeekReviewLater(notes: notes, plan: plan)
                        if after == .over { planned } else { nextCard }
                        detailCard
                    } else {
                        WeekReviewMonth(first: month, reading: reading, goals: goals.rules, rounds: rounds.rounds, evenings: checkin.book.records,
                                        onGoal: openGoal, onRetry: again)
                        WeekReviewLater(notes: notes, plan: plan)
                    }
                }
                .frame(maxWidth: JournalMetrics.pageWidth)
                .padding(.horizontal, layout.margin).padding(.top, layout.isNarrow ? 24 : 32).padding(.bottom, layout.isNarrow ? 36 : 56)
                .frame(maxWidth: .infinity)
            }
        }
        .background(HomeTheme.canvas)
        .background { Button("Tendances") { leave(onClose) }.keyboardShortcut(.cancelAction).opacity(0).allowsHitTesting(false).accessibilityHidden(true) }
        .onAppearWhenShown { goals.refresh(); habits.refresh(); routines.refresh() }
        .taskWhenShown(id: Request(span: span, start: span == .week ? week : month, retry: retry, verdicts: verdicts.verdicts, rules: goalTime.rules)) {
            if span == .week { await reading.load(week, now: center.now, verdicts: verdicts.verdicts, rules: goalTime.rules) } else {
                await reading.load(month: month, now: center.now, verdicts: verdicts.verdicts, rules: goalTime.rules)
            }
        }
        .sheet(isPresented: $classifying) {
            JournalClassifySheet(days: reading.measured) { classifying = false }.goalongControls().goalongDismissOnOutsideClick()
        }
        // The menu is there: a page can be asked without a button of this one.
        // Hidden, the page stays alive and its closing would come after the next opening (40): it only listens while shown.
        .onReceiveWhileShown(requests) { _ in if center.keep(answer, goal: goal, week: week) { onClose() } else { refused = true } }
        .onReceive(NotificationCenter.default.publisher(for: .goalongGlobalPauseDidChange)) { _ in retry += 1 }
        .accessibilityElement(children: .contain).accessibilityIdentifier("week-review")
    }

    // MARK: Leaving

    /// What was typed is kept on every way out. Refused by the disk, it is said once; a second click leaves.
    private func leave(_ action: () -> Void) {
        if refused || center.keep(answer, goal: goal, week: week) { refused = false; action() } else { refused = true }
    }
    private func finish() {
        guard center.keep(answer, goal: goal, week: week) else { refused = true; return }
        refused = false; isDone = true; focusesDone = true
    }
    private func open(_ section: DashboardSection, _ day: HabitDay? = nil) { leave { onOpen(section, day?.start()) } }
    private func openGoal(_ id: UUID?) { leave { goals.open(id); onOpen(.goals, nil) } }
    private func again() { reading.forget(); retry += 1 }

    private func show(week next: HabitDay) {
        let entry = center.book.entry(next)
        week = next; answer = entry?.answer ?? ""; goal = entry?.goal; isDone = false
    }
    private func step(_ count: Int) {
        leave {
            if span == .week { show(week: week + 7 * count) } else { month = WeekReviewRules.first(of: count > 0 ? month + 31 : month - 1) }
        }
    }
    /// The month of this week, or the last week of this month.
    private func turn(to next: Span) {
        leave {
            if next == .month { month = WeekReviewRules.first(of: min(week + 6, center.today)) } else {
                let last = WeekReviewRules.next(month) - 1
                show(week: last >= center.today ? WeekReviewRules.week(center.today) : last.monday)
            }
            span = next
        }
    }

    // MARK: Header

    @ViewBuilder private func header(isTight: Bool) -> some View {
        if isTight {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) { title; Spacer(minLength: 0); back }.frame(height: HomeLayout.titleHeight)
                HStack(spacing: 12) { dates; Spacer(minLength: 0); spans }.frame(height: HomeLayout.titleHeight)
            }
        } else {
            HStack(spacing: 14) { title; dates; Spacer(minLength: 8); spans; back }.frame(height: HomeLayout.titleHeight)
        }
    }
    private var title: some View {
        Text(span == .week ? WeekReviewText.title : WeekReviewText.monthTitle).homeText(26, .medium, tracking: -0.6, HomeTheme.ink)
            .lineLimit(1).fixedSize().accessibilityAddTraits(.isHeader)
    }
    private var dates: some View {
        let isWeek = span == .week
        return HStack(spacing: 4) {
            Circle().fill(HomeTheme.lime).frame(width: 6, height: 6).padding(.trailing, 4).accessibilityHidden(true)
            Text(isWeek ? WeekReviewText.shortDates(week) : WeekReviewText.month(month, today: center.today)).homeText(13, HomeTheme.muted).monospacedDigit()
                .lineLimit(1).fixedSize().padding(.trailing, 4)
                .accessibilityLabel(isWeek ? WeekReviewText.dates(week) : month.text("MMMM yyyy")).accessibilityIdentifier("week-review-dates")
            JournalIconButton(path: HomeIcons.chevronLeft, help: isWeek ? "Semaine précédente" : "Mois précédent") { step(-1) }.accessibilityIdentifier("week-review-previous")
            JournalIconButton(path: HomeIcons.chevron, help: isWeek ? "Semaine suivante" : "Mois suivant") { step(1) }
                .disabled(isWeek ? isCurrent : month >= WeekReviewRules.first(of: center.today)).accessibilityIdentifier("week-review-following")
        }
    }
    private var spans: some View {
        JournalSegments(label: "Bilan", values: Span.allCases, selected: span, title: \.title, onSelect: turn(to:)).accessibilityIdentifier("week-review-span")
    }
    private var back: some View {
        Button("← Tendances") { leave(onClose) }.buttonStyle(HomeLinkButtonStyle()).accessibilityLabel("Revenir aux tendances").accessibilityIdentifier("week-review-back")
    }

    // MARK: The week

    private func weekCard(isTight: Bool) -> some View {
        let before = center.book.entry(week - 7), chosen = goals.book.goal(before?.goal)
        let tiles = WeekGoalBars.pick(goals.rules, days: reading.days, week: week, first: chosen?.id)
        return WeekReviewCard(id: "week-review-week") {
            Text("Ta semaine").homeText(13, .medium, HomeTheme.ink).padding(.bottom, 10).accessibilityAddTraits(.isHeader)
            if let work = reading.work { sentence(work) } else { WeekReviewWaiting(state: reading.state, ready: nil, onRetry: again) }
            if let words = before?.answer { Text("Ta note : \(words)").homeText(13, HomeTheme.muted).fixedSize(horizontal: false, vertical: true).padding(.top, 8) }
            if !tiles.isEmpty {
                let columns = isTight ? AnyLayout(VStackLayout(spacing: 16)) : AnyLayout(HStackLayout(alignment: .top, spacing: 16))
                columns { ForEach(tiles) { tile in WeekGoalTile(goal: tile, isFilling: reading.isFilling) { openGoal(tile.id) } } }
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 20)
            } else if goals.book.goals.isEmpty {
                WeekReviewRow(title: "Aucun objectif pour l’instant", id: "week-review-goals-none") { openGoal(nil) }.padding(.top, 8)
            }
            if let chosen {
                let hasMoved = moved.contains { $0.id == chosen.id }
                WeekReviewRow(title: "Ton choix : \(chosen.title)", detail: hasMoved ? "a avancé" : "rien de noté", id: "week-review-chosen") { openGoal(chosen.id) }.padding(.top, 12)
            }
        }
    }
    private func sentence(_ work: WeekWork) -> some View {
        let change = WeekGoalChange.greatest(goals.book, days: reading.days, week: week, today: center.today)
        let words = WeekSentence(work: work, change: change, isCurrent: isCurrent)
        let total = work.seconds.map(WeekReviewText.duration).flatMap { $0 == words.strong ? nil : "Travail : \($0)" }
        let line = [total, WeekReviewText.toClassify(work), WeekReviewText.gaps(work)].compactMap { $0 }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 8) {
            (Text(words.before) + Text(words.strong).fontWeight(.semibold).foregroundColor(HomeTheme.ink) + Text(words.after))
                .homeText(15, HomeTheme.body).lineSpacing(5).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 660, alignment: .leading)
                .accessibilityIdentifier("week-review-sentence")
            if !line.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(line).homeText(12, HomeTheme.muted).monospacedDigit().fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("week-review-line")
                    if WeekReviewText.toClassify(work) != nil, !reading.measured.isEmpty {
                        Button("Classer") { classifying = true }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("week-review-classify")
                    }
                }
            }
        }
    }

    // MARK: Next week

    /// The goals where one acts, the greatest effort first; the one already chosen stays.
    private var choices: [Goal] {
        var values = Array(goals.rules.acting.prefix(Self.shownChoices))
        if let kept = goals.book.goal(goal), !values.contains(where: { $0.id == kept.id }) { values.append(kept) }
        return values
    }
    /// Whole, on a line of its own if it needs one; only a very long title is cut.
    static func short(_ title: String) -> String { title.count > 64 ? title.prefix(63).trimmingCharacters(in: .whitespaces) + "…" : title }

    private var nextCard: some View {
        WeekReviewCard(title: after.title, id: "week-review-next") {
            if isDone { done } else { form }
        }
    }
    /// That week is over: what was chosen for it is read, nothing is asked.
    @ViewBuilder private var planned: some View {
        let entry = center.book.entry(week), first = goals.book.goal(entry?.goal).map { "D’abord : \($0.title)" }
        let words = [entry?.answer, first].compactMap { $0 }
        if !words.isEmpty {
            WeekReviewCard(title: after.title, id: "week-review-planned") {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(words, id: \.self) { Text($0).homeText(13, HomeTheme.body).fixedSize(horizontal: false, vertical: true) }
                }
            }
        }
    }
    @ViewBuilder private var form: some View {
        let choices = choices
        VStack(alignment: .leading, spacing: 12) {
            if !choices.isEmpty {
                Text(after.question).homeText(13, HomeTheme.body)
                BlockingFlow(spacing: 8) {
                    ForEach(choices) { value in
                        // A second click takes the choice back.
                        BlocageChip(title: Self.short(value.title), selected: goal == value.id) { refused = false; goal = goal == value.id ? nil : value.id }
                            .help(value.title).accessibilityLabel(value.title)
                    }
                }
                .accessibilityElement(children: .contain).accessibilityLabel(after.question).accessibilityIdentifier("week-review-choices")
            }
            HStack(spacing: 14) {
                BlocageField(label: after.note, placeholder: after.note, text: words).onSubmit(finish).accessibilityIdentifier("week-review-answer")
                Button("Terminer le bilan", action: finish).buttonStyle(HomeMainButtonStyle()).accessibilityIdentifier("week-review-end")
            }
            .padding(.top, 4)
            if refused { BlocageHelp("Goalong n’a pas pu enregistrer ton bilan. Réessaie.", error: true) }
        }
        .disabled(center.isReadOnly)
    }
    private var done: some View {
        let entry = center.book.entry(week), first = goals.book.goal(entry?.goal).map { "D’abord : \($0.title)" }
        return HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Bilan terminé · \(WeekReviewText.shortDates(week))").homeText(12, HomeTheme.muted).monospacedDigit()
                Text([entry?.answer, first].compactMap { $0 }.first ?? after.ready).homeText(14, HomeTheme.ink).fixedSize(horizontal: false, vertical: true)
                if entry?.answer != nil, let first { Text(first).homeText(13, HomeTheme.muted).fixedSize(horizontal: false, vertical: true) }
            }
            .accessibilityElement(children: .combine).accessibilityFocused($focusesDone)
            Spacer(minLength: 0)
            Button("Modifier") { isDone = false }.buttonStyle(HomeLinkButtonStyle()).accessibilityLabel("Modifier le bilan").accessibilityIdentifier("week-review-edit")
        }
    }
    private var words: Binding<String> {
        Binding { answer } set: { refused = false; answer = String($0.prefix(CheckinAnswer.limit)) }
    }

    // MARK: The detail, folded

    private var moved: [WeekGoal] {
        WeekGoal.all(goals.book, rounds: rounds.rounds, time: WeekGoalDay.total(reading.days, in: week...(week + 6)), week: week)
    }

    private var detailCard: some View {
        let moved = moved, kept = WeekHabit.all(habits.rules, routines.rules, week: week), evenings = WeekEvening.all(checkin.book.records, week: week)
        return WeekReviewCard(id: "week-review-detail") {
            fold(.goals, moved.count) {
                lines(moved) { index, value in
                    WeekReviewRow(title: value.title, detail: value.facts.prefix(2).joined(separator: " · "), spoken: value.facts.joined(separator: ", "),
                                  id: "week-review-goal-\(index)") { openGoal(value.id) }
                }
                if moved.isEmpty { WeekReviewRow(title: "Rien de noté cette semaine", id: "week-review-moved-none") { openGoal(nil) } }
            }
            HomeLine()
            fold(.habits, kept.count) {
                lines(kept) { index, value in
                    WeekReviewRow(title: value.name, detail: WeekReviewText.habit(value), id: "week-review-habit-\(index)") { open(.habits) }
                }
                if kept.isEmpty {
                    WeekReviewRow(title: habits.habits.isEmpty && routines.routines.isEmpty ? "Aucune habitude pour l’instant" : "Rien de demandé cette semaine", id: "week-review-habits-none") { open(.habits) }
                }
            }
            HomeLine()
            fold(.evenings, evenings.count) {
                lines(evenings) { _, value in evening(value) }
                if evenings.isEmpty { Text("Rien de noté le soir cette semaine.").homeText(13, HomeTheme.muted).frame(minHeight: 40) }
            }
        }
    }
    private func lines<Row: Identifiable, Line: View>(_ rows: [Row], @ViewBuilder line: @escaping (Int, Row) -> Line) -> some View {
        ForEach(Array(rows.enumerated()), id: \.element.id) { index, value in
            if index > 0 { HomeLine() }
            line(index, value)
        }
    }
    @ViewBuilder private func fold<Content: View>(_ fold: Fold, _ count: Int, @ViewBuilder _ content: () -> Content) -> some View {
        let isOpen = unfolded.contains(fold)
        Button { unfolded.formSymmetricDifference([fold]) } label: {
            HStack(spacing: 12) {
                Text(fold.title).homeText(13, .medium, HomeTheme.active)
                Spacer(minLength: 8)
                Text(count == 0 ? "rien" : GoalongUIFormat.number(count)).homeText(12, HomeTheme.muted).monospacedDigit()
                HomeIcon(path: HomeIcons.chevron, size: 12, stroke: 2).foregroundStyle(HomeTheme.soft).rotationEffect(.degrees(isOpen ? 90 : 0))
            }
            .frame(minHeight: 44)
        }
        .buttonStyle(HomeRowButtonStyle(spread: 10))
        .accessibilityLabel("\(fold.title), \(count == 0 ? "rien" : GoalongUIFormat.number(count))").accessibilityValue(isOpen ? "Déplié" : "Replié")
        .accessibilityIdentifier("week-review-fold-\(fold.rawValue)")
        if isOpen { VStack(alignment: .leading, spacing: 0) { content() }.padding(.leading, 16).padding(.bottom, 8) }
    }
    private func evening(_ value: WeekEvening) -> some View {
        let name = value.day.text("EEEE"), day: String = name.prefix(1).uppercased() + name.dropFirst()
        return Button { open(.history, value.day) } label: {
            HStack(spacing: 12) {
                Text(day).homeText(13, .medium, HomeTheme.active).frame(width: 84, alignment: .leading)
                Text(value.text ?? "").homeText(13, HomeTheme.body).lineLimit(1)
                Spacer(minLength: 8)
                if let score = value.score { Text("Journée \(score)/5").homeText(12, HomeTheme.muted).monospacedDigit().lineLimit(1).fixedSize() }
                HomeIcon(path: HomeIcons.chevron, size: 12, stroke: 2).foregroundStyle(HomeTheme.soft).accessibilityHidden(true)
            }
            .frame(minHeight: 40)
        }
        .buttonStyle(HomeRowButtonStyle(spread: 10)).help(value.text ?? "").accessibilityHint("Ouvrir ce jour dans le Journal")
        .accessibilityIdentifier("week-review-evening-\(value.day.key)")
    }
}
#endif
