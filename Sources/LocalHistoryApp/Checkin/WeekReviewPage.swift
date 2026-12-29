#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// « Bilan de la semaine », over the window: what was measured or noted, then one question and one choice, both optional.
/// Every figure opens the page it comes from. Without AI, and nothing leaves the Mac.
struct WeekReviewPage: View {
    let onClose: () -> Void
    let onOpen: (DashboardSection, Date?) -> Void
    @ObservedObject private var center: WeekReviewCenter
    @ObservedObject private var checkin: CheckinCenter
    @ObservedObject private var goals: GoalsCenter
    @ObservedObject private var goalTime: GoalTimeCenter
    @ObservedObject private var habits: HabitsCenter
    @ObservedObject private var rounds: RoundsCenter
    @ObservedObject private var notes: QuickNotes
    @ObservedObject private var verdicts = GoalongWorkStore.shared
    @StateObject private var reading: WeekReviewReading
    @State private var week: HabitDay
    @State private var answer: String
    @State private var goal: UUID?
    @State private var refused = false
    @State private var showsAllEvenings = false
    @State private var retry = 0

    static let shownRows = 3
    private struct Request: Equatable { let week: HabitDay; let retry: Int; let verdicts: GoalongWorkVerdicts; let rules: GoalTimeRules }

    init(week: HabitDay, reading: WeekReviewReading? = nil, onClose: @escaping () -> Void, onOpen: @escaping (DashboardSection, Date?) -> Void) {
        self.onClose = onClose; self.onOpen = onOpen
        let center = WeekReviewCenter.current, goals = GoalsCenter.current, entry = center.book.entry(week.monday)
        _center = ObservedObject(wrappedValue: center)
        _checkin = ObservedObject(wrappedValue: .current)
        _goals = ObservedObject(wrappedValue: goals)
        _goalTime = ObservedObject(wrappedValue: goals.time)
        _habits = ObservedObject(wrappedValue: .current)
        _rounds = ObservedObject(wrappedValue: .current)
        _notes = ObservedObject(wrappedValue: .current)
        _reading = StateObject(wrappedValue: reading ?? WeekReviewReading())
        _week = State(initialValue: week.monday)
        _answer = State(initialValue: entry?.answer ?? "")
        _goal = State(initialValue: entry?.goal)
    }

    var body: some View {
        GeometryReader { area in
            let isNarrow = area.size.width < 760
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    if let notice = center.notice { BlocageHelp(notice, error: true) }
                    workCard
                    if isNarrow { goalsCard(fills: false); habitsCard(fills: false) } else {
                        HStack(alignment: .top, spacing: 14) { goalsCard(fills: true); habitsCard(fills: true) }.fixedSize(horizontal: false, vertical: true)
                    }
                    eveningsCard
                    nextCard(isNarrow: isNarrow)
                }
                .frame(maxWidth: 904).padding(24)
                .frame(maxWidth: .infinity, minHeight: area.size.height)
            }
        }
        .background(HomeTheme.canvas)
        .background { Button("Retour") { leave(onClose) }.keyboardShortcut(.cancelAction).opacity(0).allowsHitTesting(false).accessibilityHidden(true) }
        .onAppearWhenShown { goals.refresh(); habits.refresh() }
        .taskWhenShown(id: Request(week: week, retry: retry, verdicts: verdicts.verdicts, rules: goalTime.rules)) {
            await reading.load(week, now: center.now, verdicts: verdicts.verdicts, rules: goalTime.rules)
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("week-review")
    }

    // MARK: Leaving

    /// What was typed is kept on every way out. Refused by the disk, it is said once; a second click leaves.
    private func leave(_ action: () -> Void) {
        if refused || center.keep(answer, goal: goal, week: week) { refused = false; action() } else { refused = true }
    }
    private func finish() { if center.keep(answer, goal: goal, week: week) { onClose() } else { refused = true } }
    private func open(_ section: DashboardSection, _ day: HabitDay? = nil) { leave { onOpen(section, day?.start()) } }
    private func openGoal(_ id: UUID?) { leave { goals.open(id); onOpen(.goals, nil) } }
    private func step(_ weeks: Int) {
        leave {
            week = week + 7 * weeks
            let entry = center.book.entry(week)
            answer = entry?.answer ?? ""; goal = entry?.goal
            showsAllEvenings = false
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 10) {
            Text(WeekReviewText.title).homeText(20, .semibold, tracking: -0.3, HomeTheme.ink).lineLimit(1).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            JournalIconButton(path: HomeIcons.chevronLeft, help: "Semaine précédente") { step(-1) }.accessibilityIdentifier("week-review-previous")
            Text(WeekReviewText.dates(week)).homeText(13, .medium, HomeTheme.ink).monospacedDigit().lineLimit(1).fixedSize()
                .accessibilityIdentifier("week-review-dates")
            JournalIconButton(path: HomeIcons.chevron, help: "Semaine suivante") { step(1) }
                .disabled(week >= center.today.monday).accessibilityIdentifier("week-review-following")
            Button("Retour") { leave(onClose) }.buttonStyle(HomeLinkButtonStyle()).padding(.leading, 8).accessibilityIdentifier("week-review-back")
        }
        .frame(height: 31).padding(.horizontal, 2)
    }

    // MARK: Work

    private var workCard: some View {
        let work = reading.work
        return Button { reading.state == .failed ? again() : open(.overview) } label: {
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Travail").homeText(14, .semibold, tracking: -0.1, HomeTheme.ink)
                    if let work {
                        Text(WeekReviewText.total(work)).homeText(27, .semibold, tracking: -0.3, HomeTheme.strong).monospacedDigit()
                        ForEach([work.change.map(WeekReviewText.change), WeekReviewText.gaps(work)].compactMap { $0 }, id: \.self) { line in
                            Text(line).homeText(12, HomeTheme.muted).fixedSize(horizontal: false, vertical: true)
                        }
                    } else {
                        Text(waiting).homeText(13, HomeTheme.muted).fixedSize(horizontal: false, vertical: true).padding(.vertical, 8)
                    }
                }
                Spacer(minLength: 0)
                chevron
            }
            .padding(.horizontal, 24).padding(.vertical, 16).frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(HomeRowButtonStyle(radius: 10)).homeCard()
        .accessibilityHint(reading.state == .failed ? "Lire de nouveau" : "Ouvrir les tendances").accessibilityIdentifier("week-review-work")
    }
    private var waiting: String {
        switch reading.state {
        case .reading, .ready: return "Lecture de la semaine…"
        case .suspended: return "Tout est suspendu. Ton temps revient dès que tu reprends ; rien n’est effacé."
        case .failed: return "La lecture a échoué. Tes enregistrements n’ont pas changé. Clique pour réessayer."
        }
    }
    private func again() { retry += 1 }

    // MARK: Goals and habits

    private func goalsCard(fills: Bool) -> some View {
        let rows = WeekGoal.all(goals.book, rounds: rounds.rounds, time: reading.time, week: week)
        let chosen = goals.book.goal(center.book.entry(week - 7)?.goal)
        return card("Objectifs avancés", id: "week-review-goals", fills: fills) {
            if let chosen {
                row("Ton choix : \(chosen.title)", rows.contains { $0.id == chosen.id } ? "a avancé" : "rien de noté", id: "week-review-chosen") { openGoal(chosen.id) }
                if !rows.isEmpty { HomeLine() }
            }
            ForEach(Array(rows.prefix(Self.shownRows).enumerated()), id: \.element.id) { index, value in
                if index > 0 { HomeLine() }
                row(value.title, value.facts.prefix(2).joined(separator: " · "), spoken: value.facts.joined(separator: ", "), id: "week-review-goal-\(index)") { openGoal(value.id) }
            }
            if rows.count > Self.shownRows { more(rows.count - Self.shownRows, "objectifs") { openGoal(nil) } }
            if rows.isEmpty, chosen == nil {
                row(goals.book.goals.isEmpty ? "Aucun objectif pour l’instant" : "Rien de noté cette semaine", "", id: "week-review-goals-none") { openGoal(nil) }
            }
        }
    }

    private func habitsCard(fills: Bool) -> some View {
        let rows = WeekHabit.all(habits.rules, week: week)
        return card("Habitudes", id: "week-review-habits", fills: fills) {
            ForEach(Array(rows.prefix(Self.shownRows).enumerated()), id: \.element.id) { index, value in
                if index > 0 { HomeLine() }
                row(value.name, WeekReviewText.habit(value), id: "week-review-habit-\(index)") { open(.habits) }
            }
            if rows.count > Self.shownRows { more(rows.count - Self.shownRows, "habitudes") { open(.habits) } }
            if rows.isEmpty { row(habits.habits.isEmpty ? "Aucune habitude pour l’instant" : "Rien de demandé cette semaine", "", id: "week-review-habits-none") { open(.habits) } }
        }
    }

    // MARK: Evenings

    private var eveningsCard: some View {
        let all = WeekEvening.all(checkin.book.records, week: week), rows = showsAllEvenings ? all : Array(all.suffix(Self.shownRows)), later = notes.later.count
        return card("Tes soirs", id: "week-review-evenings") {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, value in
                if index > 0 { HomeLine() }
                evening(value)
            }
            if all.isEmpty { Text("Rien de noté le soir cette semaine.").homeText(13, HomeTheme.muted).frame(minHeight: 36) }
            if all.count > rows.count {
                Button("Voir les \(all.count) soirs") { showsAllEvenings = true }.buttonStyle(HomeLinkButtonStyle()).padding(.vertical, 4)
                    .accessibilityIdentifier("week-review-evenings-all")
            }
            if later > 0 {
                HomeLine()
                // « Plus tard » of the evening comes back here; the sheet of the notes sorts them.
                row(WeekReviewText.later(later), "", id: "week-review-later") { leave { onOpen(.home, nil); notes.sheetIsOpen = true } }
            }
        }
    }
    private func evening(_ value: WeekEvening) -> some View {
        let name = value.day.text("EEEE"), day: String = name.prefix(1).uppercased() + name.dropFirst()
        return Button { open(.history, value.day) } label: {
            HStack(spacing: 12) {
                Text(day).homeText(13, .medium, HomeTheme.active).frame(width: 84, alignment: .leading)
                Text(value.text ?? "").homeText(13, HomeTheme.body).lineLimit(1)
                Spacer(minLength: 8)
                if let score = value.score { Text("Journée \(score)/5").homeText(12, HomeTheme.muted).monospacedDigit().lineLimit(1).fixedSize() }
                chevron
            }
            .frame(minHeight: 36)
        }
        .buttonStyle(HomeRowButtonStyle(spread: 10)).help(value.text ?? "").accessibilityHint("Ouvrir ce jour dans le Journal")
        .accessibilityIdentifier("week-review-evening-\(value.day.key)")
    }

    // MARK: Next week

    /// The goals where one acts, the greatest effort first; the one already chosen stays.
    private var choices: [Goal] {
        var values = Array(goals.rules.acting.prefix(Self.shownRows))
        if let kept = goals.book.goal(goal), !values.contains(where: { $0.id == kept.id }) { values.append(kept) }
        return values
    }
    static func short(_ title: String) -> String { title.count > 28 ? title.prefix(27).trimmingCharacters(in: .whitespaces) + "…" : title }

    private func nextCard(isNarrow: Bool) -> some View {
        let choices = choices
        return VStack(alignment: .leading, spacing: 12) {
            Text(WeekReviewText.question).homeText(14, .semibold, tracking: -0.1, HomeTheme.ink).accessibilityAddTraits(.isHeader)
            BlocageField(label: WeekReviewText.question, placeholder: "Une ligne, si tu veux…", text: words).disabled(center.isReadOnly)
                .accessibilityIdentifier("week-review-answer")
            if !choices.isEmpty {
                Text(WeekReviewText.next).homeText(13, .medium, HomeTheme.active).padding(.top, 4)
                let layout = isNarrow ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
                layout {
                    ForEach(choices) { value in
                        // A second click takes the choice back.
                        BlocageChip(title: Self.short(value.title), selected: goal == value.id) { refused = false; goal = goal == value.id ? nil : value.id }
                            .help(value.title).accessibilityLabel(value.title)
                    }
                }
                .disabled(center.isReadOnly).accessibilityElement(children: .contain).accessibilityLabel(WeekReviewText.next).accessibilityIdentifier("week-review-choices")
            }
            if refused { BlocageHelp("Goalong n’a pas pu enregistrer ton bilan. Réessaie.", error: true) }
            HStack {
                Spacer(minLength: 0)
                Button("Terminer", action: finish).buttonStyle(HomeMainButtonStyle()).keyboardShortcut(.defaultAction).accessibilityIdentifier("week-review-end")
            }
        }
        .padding(.horizontal, 24).padding(.vertical, 16).frame(maxWidth: .infinity, alignment: .leading).homeCard()
    }
    private var words: Binding<String> {
        Binding { answer } set: { refused = false; answer = String($0.prefix(CheckinAnswer.limit)) }
    }

    // MARK: Parts

    private var chevron: some View { HomeIcon(path: HomeIcons.chevron, size: 12, stroke: 2).foregroundStyle(HomeTheme.soft).accessibilityHidden(true) }

    private func card<Content: View>(_ title: String, id: String, fills: Bool = false, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).homeText(14, .semibold, tracking: -0.1, HomeTheme.ink).frame(height: 20).padding(.bottom, 4).accessibilityAddTraits(.isHeader)
            content()
        }
        .padding(.horizontal, 24).padding(.top, 16).padding(.bottom, 10).frame(maxWidth: .infinity, maxHeight: fills ? .infinity : nil, alignment: .topLeading).homeCard()
        .accessibilityElement(children: .contain).accessibilityIdentifier(id)
    }
    private func row(_ title: String, _ detail: String, spoken: String? = nil, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Text(title).homeText(13, .medium, HomeTheme.active).lineLimit(1)
                Spacer(minLength: 8)
                if !detail.isEmpty { Text(detail).homeText(12, HomeTheme.muted).monospacedDigit().lineLimit(1).fixedSize() }
                chevron
            }
            .frame(minHeight: 36)
        }
        .buttonStyle(HomeRowButtonStyle(spread: 10)).help(title)
        .accessibilityLabel(detail.isEmpty ? title : "\(title), \(spoken ?? detail)").accessibilityIdentifier(id)
    }
    private func more(_ count: Int, _ what: String, action: @escaping () -> Void) -> some View {
        Button(WeekReviewText.more(count), action: action).buttonStyle(HomeLinkButtonStyle()).padding(.vertical, 4)
            .accessibilityLabel("\(WeekReviewText.more(count)), ouvrir \(what == "objectifs" ? "Objectifs" : "Habitudes")")
    }
}

/// In the Journal, under a day: the review of its week.
struct JournalWeekRow: View {
    let day: HabitDay
    let go: (DashboardSection, Date?) -> Void

    var body: some View {
        let dates = WeekReviewText.dates(day.monday)
        Button { MomentStage.shared.review(day, go: go) } label: {
            HStack(spacing: 12) {
                Text(WeekReviewText.title).homeText(13, .medium, HomeTheme.active).lineLimit(1)
                Spacer(minLength: 12)
                Text(dates).homeText(12, HomeTheme.muted).monospacedDigit().lineLimit(1)
                HomeIcon(path: HomeIcons.chevron, size: 12, stroke: 2).foregroundStyle(HomeTheme.soft).accessibilityHidden(true)
            }
            .padding(.vertical, 14)
        }
        .buttonStyle(HomeRowButtonStyle(spread: 10))
        .padding(.horizontal, 24).padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading).homeCard()
        .accessibilityLabel("\(WeekReviewText.title), \(dates)").accessibilityIdentifier("journal-week-review")
    }
}
#endif
