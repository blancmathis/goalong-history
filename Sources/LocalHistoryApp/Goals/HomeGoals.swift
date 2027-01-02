#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// « Objectifs » of Accueil: the goals where one acts, their steps, and the lists with a time a day.
struct HomeGoalsCard: View {
    @ObservedObject var center: GoalsCenter
    let period: HomePeriod
    let limits: [HomeLimit]
    let limitColumns: Int
    /// The « Moins de » that only speak: shown with the lists of Blocage.
    var less: [HomeLess] = []
    let onOpen: (UUID?) -> Void
    let onLimits: () -> Void
    var onLess: () -> Void = {}
    @State private var showsAll = false
    @State private var adding = false
    @State private var opened: UUID?
    static let shown = 4

    var body: some View {
        let rules = center.rules, goals = rules.acting
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Button { onOpen(nil) } label: { Text("Objectifs").homeText(14, .semibold, tracking: -0.1, HomeTheme.ink) }
                    .buttonStyle(HomeRowButtonStyle(radius: 6, spread: 6)).accessibilityAddTraits(.isHeader).accessibilityHint("Ouvre Objectifs").accessibilityIdentifier("home-goals-open")
                Text(period.caption).homeText(14, HomeTheme.muted)
                Spacer(minLength: 0)
                if goals.count > Self.shown {
                    Button(showsAll ? "Voir moins" : "Tout voir (\(goals.count))") { showsAll.toggle() }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("home-goals-all")
                }
                if !center.isReadOnly {
                    Button { adding.toggle() } label: {
                        HStack(spacing: 6) { HomeIcon(path: adding ? HomeIcons.close : HomeIcons.plus, size: 11, stroke: 2.2); Text(adding ? "Fermer" : "Ajouter") }
                    }.buttonStyle(HomeLinkButtonStyle()).padding(.leading, 12).accessibilityLabel(adding ? "Fermer" : "Ajouter un objectif").accessibilityIdentifier("home-goals-add")
                }
            }.frame(height: 24).padding(.bottom, 6)
            if adding { GoalAdd(center: center, takesFocus: true, onOpen: { onOpen($0) }, onClose: { adding = false }).padding(.vertical, 12) }
            let values = showsAll ? goals : Array(goals.prefix(Self.shown))
            ForEach(Array(values.enumerated()), id: \.element.id) { index, goal in
                if index > 0 { HomeLine() }
                row(goal, rules)
                if center.asking == goal.id { GoalAsk(goal: goal, center: center) { center.asking = nil }.padding(.leading, 60).padding(.bottom, 14) }
                if opened == goal.id { steps(goal, rules) }
            }
            if hasLimits {
                HomeLine().padding(.top, goals.isEmpty ? 8 : 0)
                HomeLimitsCard(values: limits, less: less, columns: limitColumns, bare: true, onOpen: onLimits, onLess: onLess).padding(.top, 16)
            }
        }
        .padding(.horizontal, 24).padding(.top, 18).padding(.bottom, hasLimits ? 20 : 10)
        .frame(maxWidth: .infinity, alignment: .leading).homeCard()
        .accessibilityElement(children: .contain).accessibilityIdentifier("home-goals")
    }

    private var hasLimits: Bool { !limits.isEmpty || !less.isEmpty }

    private func row(_ goal: Goal, _ rules: GoalRules) -> some View {
        let actions = rules.openActions(goal.id), isOpen = opened == goal.id
        return Button { opened = isOpen ? nil : goal.id } label: {
            HStack(spacing: 12) {
                HomeGoalRing(goal: goal, rules: rules)
                VStack(alignment: .leading, spacing: 4) {
                    Text(goal.title).homeText(14, .semibold, tracking: -0.1, HomeTheme.ink).lineLimit(1).truncationMode(.tail)
                    if let note = Self.note(goal, rules, period) { note.lineLimit(1) }
                }
                Spacer(minLength: 12)
                if actions > 0 { Text(FrenchCount.count(actions, "action", "actions")).homeText(12, HomeTheme.muted) }
                HomeIcon(path: HomeIcons.chevron, size: 14, stroke: 2).foregroundStyle(HomeTheme.muted).rotationEffect(.degrees(isOpen ? 90 : 0))
            }.monospacedDigit().frame(height: 72)
        }
        .buttonStyle(HomeRowButtonStyle(radius: 8, spread: 12)).accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton)
        .accessibilityAction { opened = isOpen ? nil : goal.id }
        .accessibilityLabel(goal.title).accessibilityValue(Self.spoken(goal, rules, period, actions))
        .accessibilityHint(isOpen ? "Ferme les actions" : "Ouvre les actions").accessibilityIdentifier("home-goal-\(goal.id.uuidString)")
    }

    private func steps(_ goal: Goal, _ rules: GoalRules) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(rules.actions(goal.id).filter { $0.done == nil || $0.done == rules.today }) { action in
                GoalActionRow(action: action, tone: rules.side(goal).tone, today: rules.today, onToggle: { center.toggleAction(action.id) }, onDelete: { center.deleteAction(action.id) })
            }
            GoalInlineAdd(title: "Ajouter une action", placeholder: "La prochaine chose à faire", id: "home-goal-add-action", center: center, goal: goal.id, startsOpen: rules.openActions(goal.id) == 0)
            Button { onOpen(goal.id) } label: { HStack(spacing: 5) { Text("Voir l’objectif"); HomeIcon(path: HomeIcons.arrow, size: 11, stroke: 2.2) } }
                .buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("home-goal-page")
        }
        .padding(.leading, 60).padding(.bottom, 14)
    }

    static func sign(_ points: Int) -> String { points < 0 ? "−\(-points)" : "+\(points)" }
    static func parts(_ goal: Goal, _ rules: GoalRules, _ period: HomePeriod) -> (parent: String?, gain: String?) {
        let days = period == .today ? "aujourd’hui" : "en \(FrenchCount.count(period.rawValue, "jour", "jours"))"
        return (rules.parent(goal).map { "Pour « \($0.title) »" },
                rules.gain(goal, days: period.rawValue).map { "\(sign($0)) \(FrenchCount.word(abs($0), "pt", "pts")) \(days)" })
    }
    /// « Pour « Atteindre 1 M€ de CA » · **+4 pts en 7 jours** ».
    static func note(_ goal: Goal, _ rules: GoalRules, _ period: HomePeriod) -> Text? {
        let (parent, gain) = parts(goal, rules, period)
        func grey(_ text: String) -> Text { Text(text).font(.system(size: 12)).foregroundColor(HomeTheme.muted) }
        let strong = gain.map { Text($0).font(.system(size: 12)).foregroundColor(HomeTheme.ink) }
        if let parent { return strong.map { grey(parent + " · ") + $0 } ?? grey(parent) }
        return strong ?? GoalText.rest(goal, today: rules.today).map(grey)
    }
    private static func spoken(_ goal: Goal, _ rules: GoalRules, _ period: HomePeriod, _ actions: Int) -> String {
        let (parent, gain) = parts(goal, rules, period)
        let state = rules.way(goal).map { "\($0.percent)\u{00A0}%" } ?? GoalText.figure(goal, rules).map { $0.got == "–" ? "pas encore de valeur" : $0.got + $0.rest }
        return [state, parent, gain, actions > 0 ? FrenchCount.count(actions, "action", "actions") : nil].compactMap { $0 }.joined(separator: ", ")
    }
}

/// 48 pt: how much of the way is done; the value itself for a goal without an end.
struct HomeGoalRing: View {
    let goal: Goal
    let rules: GoalRules

    var body: some View {
        let way = rules.way(goal)
        ZStack {
            if goal.kind == .finish {
                Circle().inset(by: 2).stroke(HomeTheme.track, lineWidth: 4)
                if let way, way.percent > 0 {
                    Circle().inset(by: 2).trim(from: 0, to: Double(way.percent) / 100)
                        .stroke(rules.side(goal).tone, style: StrokeStyle(lineWidth: 4, lineCap: .round)).rotationEffect(.degrees(-90))
                }
                Text(way.map { "\($0.percent)\u{00A0}%" } ?? "–").homeText(12, .semibold, HomeTheme.ink)
            } else {
                Text(GoalText.figure(goal, rules)?.got ?? "–").homeText(16, .semibold, tracking: -0.3, HomeTheme.ink).lineLimit(1).minimumScaleFactor(0.6)
            }
        }.frame(width: 48, height: 48).accessibilityHidden(true)
    }
}
#endif
