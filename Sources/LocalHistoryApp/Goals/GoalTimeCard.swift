#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// The words of the time of a goal.
enum GoalTimeText {
    static func period(_ goal: Goal, days: [HabitDay], today: HabitDay) -> String {
        guard let first = days.first, first != today.monday else { return "Cette semaine" }
        return "Semaine du \(GoalText.day(first, today: today))"
    }
    /// « lundi, mardi et jeudi »
    static func names(_ days: [HabitDay]) -> String {
        let names = days.map { $0.text("EEEE") }
        guard names.count > 1, let last = names.last else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " et " + last
    }
    /// The days that are missing: said, never counted as zero.
    static func missing(_ summary: GoalTimeSummary, isCurrent: Bool) -> String? {
        if summary.week == nil { return isCurrent ? "Goalong n’a encore rien mesuré cette semaine." : "Goalong n’a pas de mesure de cette semaine-là." }
        var lines: [String] = []
        if !summary.unmeasured.isEmpty { lines.append("Pas de mesure \(names(summary.unmeasured)).") }
        if !summary.partial.isEmpty { lines.append("Lu en partie \(names(summary.partial)) : il peut en manquer.") }
        return lines.isEmpty ? nil : lines.joined(separator: " ")
    }
    /// « 20 h 55 en 7 jours · 2 jours sans mesure », at the head of a side.
    static func total(_ summary: GoalTimeSummary) -> String {
        guard let time = summary.week else { return "Pas de mesure en 7 jours" }
        let said = "\(DashboardFormatters.duration(seconds: time)) en 7 jours"
        return summary.unmeasured.isEmpty ? said : "\(said) · \(FrenchCount.count(summary.unmeasured.count, "jour sans mesure", "jours sans mesure"))"
    }
    static func name(_ source: GoalTimeSource) -> String { source.task ?? JournalText.name(application: source.application, host: source.host) }
}

/// On the page of a goal: its time today and this week, then where it comes from. Read here, chosen in Journal › Jour.
struct GoalTimeCard: View {
    private static let limit = 4
    let goal: Goal
    let rules: GoalRules
    @ObservedObject var time: GoalTimeCenter
    let narrow: Bool
    /// Counts the refreshes of the page.
    let tick: Int
    let onJournal: () -> Void
    @ObservedObject private var work = GoalongWorkStore.shared
    @StateObject private var model: GoalTimeModel
    @State private var revision = 0
    @State private var showsAll = false

    init(goal: Goal, rules: GoalRules, time: GoalTimeCenter, reader: GoalongAnalyticsReader, narrow: Bool, tick: Int, onJournal: @escaping () -> Void) {
        self.goal = goal; self.rules = rules; self.time = time; self.narrow = narrow; self.tick = tick; self.onJournal = onJournal
        _model = StateObject(wrappedValue: GoalTimeModel(reader: reader))
    }

    private struct Request: Equatable { let days: [HabitDay], goals: Set<UUID>, tick: Int, revision: Int }
    private var family: Set<UUID> { rules.family(goal.id) }
    private var days: [HabitDay] { rules.timeDays(goal) }
    private var isLinked: Bool { !family.isDisjoint(with: time.rules.goals) }
    private var isCurrent: Bool { days.first == rules.today.monday }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Temps").homeText(17, .semibold, tracking: -0.2, HomeTheme.ink).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if isLinked, family.count > 1 { Text("Avec ses sous-objectifs").homeText(12, HomeTheme.muted) }
            }.frame(height: 24).padding(.bottom, 10)
            if let notice = time.notice { line(notice).padding(.bottom, 10) }
            if !isLinked { empty }
            else if model.suspended { line("Tout est suspendu. Ce temps revient dès que tu reprends ; rien n’est effacé.") }
            else if model.failed, model.summary == nil { failure }
            else { figures(model.summary) }
        }
        .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 18)
        .frame(maxWidth: .infinity, alignment: .leading).homeCard(shadow: true)
        .onChange(of: work.verdicts) { _ in revision += 1 }
        .onChange(of: time.rules) { _ in revision += 1 }
        .onReceive(NotificationCenter.default.publisher(for: .goalongGlobalPauseDidChange)) { _ in revision += 1 }
        .taskWhenShown(id: Request(days: days, goals: family, tick: tick, revision: revision)) {
            guard isLinked else { return }
            await model.load(days, goals: family, today: rules.today, verdicts: work.verdicts, rules: time.rules)
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("goal-time")
    }

    private func line(_ text: String) -> some View {
        Text(text).homeText(13, HomeTheme.muted).fixedSize(horizontal: false, vertical: true)
    }

    /// Nothing was chosen yet: how to, in one sentence.
    private var empty: some View {
        HStack(alignment: .center, spacing: 16) {
            line(goal.status == .active ? "Dans Journal, ouvre « Compte pour » sur un temps de travail, puis choisis cet objectif."
                 : "Aucun temps n’a été compté pour cet objectif.")
            Spacer(minLength: 0)
            if goal.status == .active {
                Button("Ouvrir le Journal", action: onJournal).buttonStyle(HomeSecondaryButtonStyle(tall: true)).accessibilityIdentifier("goal-time-journal")
            }
        }.padding(.bottom, 4)
    }
    private var failure: some View {
        HStack(alignment: .center, spacing: 16) {
            line("Ce temps n’a pas pu être lu.")
            Spacer(minLength: 0)
            Button("Réessayer") { revision += 1 }.buttonStyle(HomeSecondaryButtonStyle(tall: true)).accessibilityIdentifier("goal-time-retry")
        }
    }

    @ViewBuilder private func figures(_ summary: GoalTimeSummary?) -> some View {
        HStack(alignment: .top, spacing: narrow ? 40 : 64) {
            if days.contains(rules.today) { figure("Aujourd’hui", summary?.today, none: summary == nil ? "–" : "Pas encore de mesure", id: "goal-time-today") }
            figure(GoalTimeText.period(goal, days: days, today: rules.today), summary?.week, none: summary == nil ? "–" : "Pas de mesure", id: "goal-time-week")
            Spacer(minLength: 0)
        }
        if let summary {
            if let missing = GoalTimeText.missing(summary, isCurrent: isCurrent) {
                Text(missing).homeText(12, HomeTheme.muted).fixedSize(horizontal: false, vertical: true).padding(.top, 8).accessibilityIdentifier("goal-time-missing")
            }
            if !summary.places.isEmpty {
                HomeLine().padding(.top, 16).padding(.bottom, 12)
                if narrow {
                    VStack(alignment: .leading, spacing: 14) { places(summary); tasks(summary) }
                } else {
                    HStack(alignment: .top, spacing: 48) { places(summary); tasks(summary) }
                }
                let most = max(summary.places.count, summary.tasks.count)
                if most > Self.limit {
                    Button(showsAll ? "Voir moins" : "Tout voir") { showsAll.toggle() }.buttonStyle(HomeLinkButtonStyle())
                        .padding(.top, 6).accessibilityIdentifier("goal-time-all")
                }
            }
        }
    }

    private func figure(_ title: String, _ seconds: TimeInterval?, none: String, id: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).homeText(12, .medium, HomeTheme.muted)
            Group {
                if let seconds { Text(DashboardFormatters.duration(seconds: seconds)).homeText(32, .medium, tracking: -1, HomeTheme.strong) }
                else { Text(none).homeText(16, HomeTheme.muted) }
            }.frame(height: 40)
        }
        .monospacedDigit().lineLimit(1).accessibilityElement(children: .combine).accessibilityIdentifier(id)
    }

    private func places(_ summary: GoalTimeSummary) -> some View { sources("Apps et sites", summary.places) }
    @ViewBuilder private func tasks(_ summary: GoalTimeSummary) -> some View {
        if !summary.tasks.isEmpty { sources("Tâches", summary.tasks) }
    }
    private func sources(_ title: String, _ values: [GoalTimeSource]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).homeText(12, .medium, HomeTheme.muted).frame(height: 24).accessibilityAddTraits(.isHeader)
            ForEach(showsAll ? values : Array(values.prefix(Self.limit))) { source in
                HStack(spacing: 8) {
                    if source.task == nil { JournalPlaceIcon(application: source.application, bundleIdentifier: source.bundleIdentifier, host: source.host) }
                    Text(GoalTimeText.name(source)).homeText(13, HomeTheme.active).lineLimit(1).truncationMode(.middle).help(GoalTimeText.name(source))
                    Spacer(minLength: 12)
                    Text(DashboardFormatters.duration(seconds: source.seconds)).homeText(13, HomeTheme.body).lineLimit(1).fixedSize()
                }
                .monospacedDigit().frame(height: 30).accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
#endif
