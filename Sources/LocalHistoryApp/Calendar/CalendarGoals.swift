#if os(macOS)
import SwiftUI

/// Which side a block of the plan is on: lime for a goal, blue for health, grey for the rest and for the agendas of macOS.
/// The plan keeps no link to a goal: a block is of a goal when it carries its name, the name of one of its actions, or its project.
struct CalendarSides: Equatable {
    private var names: [String: GoalSide] = [:]

    init() {}
    init(goals: GoalRules, workouts: [String]) {
        for name in workouts { names[Self.key(name)] = .health }
        for goal in goals.book.goals where goal.status == .active {
            let side = goals.side(goal)
            for action in goals.actions(goal.id) { names[Self.key(action.title)] = side }
            names[Self.key(goal.title)] = side
        }
        names[""] = nil
    }

    func side(_ block: CalendarBlock) -> GoalSide? {
        guard block.kind == .own else { return nil }
        return names[Self.key(block.title)] ?? block.project.flatMap { names[Self.key($0)] }
    }
    func tone(_ block: CalendarBlock) -> Color { side(block)?.tone ?? HomeTheme.rest }
    /// The colour, said to VoiceOver.
    func spoken(_ block: CalendarBlock) -> String {
        switch side(block) {
        case .time?: return ", pour un objectif"
        case .health?: return ", santé"
        case nil: return ""
        }
    }

    private static func key(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}

private struct CalendarSidesKey: EnvironmentKey { static let defaultValue = CalendarSides() }
extension EnvironmentValues {
    var calendarSides: CalendarSides {
        get { self[CalendarSidesKey.self] }
        set { self[CalendarSidesKey.self] = newValue }
    }
}

struct CalendarDot: View {
    let block: CalendarBlock
    var size: CGFloat = 7
    @Environment(\.calendarSides) private var sides
    var body: some View { Circle().fill(sides.tone(block)).frame(width: size, height: size).accessibilityHidden(true) }
}

/// A goal with a date, from the day shown on.
struct CalendarDeadline: Identifiable, Equatable {
    let id: UUID
    let title: String
    let side: GoalSide
    /// « 8 oct. ».
    let date: String
    /// « Encore 12 jours ».
    let rest: String

    static func make(_ rules: GoalRules, from day: HabitDay) -> [CalendarDeadline] {
        var dated: [(goal: Goal, due: HabitDay)] = []
        for goal in rules.book.goals where goal.status == .active {
            if let due = goal.due, due >= day { dated.append((goal: goal, due: due)) }
        }
        dated.sort { a, b in a.due == b.due ? a.goal.title < b.goal.title : a.due < b.due }
        return dated.map { value -> CalendarDeadline in
            let date: String = GoalText.day(value.due, today: rules.today, short: true)
            let rest: String = GoalText.rest(value.goal, today: rules.today) ?? ""
            return CalendarDeadline(id: value.goal.id, title: value.goal.title, side: rules.side(value.goal), date: date, rest: rest)
        }
    }
}

/// « Échéances », under the day: the three nearest, the others on demand.
struct CalendarDeadlinesCard: View {
    let values: [CalendarDeadline]
    let onOpen: ((UUID) -> Void)?
    @State private var showsAll = false
    static let shown = 3

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Échéances").homeText(15, .semibold, HomeTheme.ink).padding(.bottom, 6).accessibilityAddTraits(.isHeader)
            ForEach(showsAll ? values : Array(values.prefix(Self.shown))) { value in
                HomeLine()
                Button { onOpen?(value.id) } label: {
                    HStack(spacing: 0) {
                        Circle().fill(value.side.tone).frame(width: 7, height: 7).padding(.trailing, 10)
                        Text(value.title).homeText(13, HomeTheme.ink).lineLimit(1).truncationMode(.tail)
                        Spacer(minLength: 16)
                        Text(value.rest).homeText(12, HomeTheme.soft).monospacedDigit().lineLimit(1).fixedSize()
                        Text(value.date).homeText(12, HomeTheme.soft).monospacedDigit().lineLimit(1).frame(width: 96, alignment: .trailing)
                    }
                    .frame(minHeight: 40).contentShape(Rectangle())
                }
                .buttonStyle(HomeRowButtonStyle(radius: 6, spread: 6)).disabled(onOpen == nil)
                .accessibilityElement(children: .ignore).accessibilityAction { onOpen?(value.id) }
                .accessibilityLabel([value.title, value.date, value.rest].filter { !$0.isEmpty }.joined(separator: ", "))
                .accessibilityHint("Ouvre l’objectif").accessibilityAddTraits(.isButton).accessibilityIdentifier("calendar-deadline")
            }
            if values.count > Self.shown {
                HomeLine()
                Button(showsAll ? "Voir moins" : "Tout voir (\(values.count))") { showsAll.toggle() }.buttonStyle(HomeLinkButtonStyle())
                    .frame(minHeight: 40).accessibilityIdentifier("calendar-deadlines-all")
            }
        }
        .padding(.top, 20).padding(.horizontal, 24).padding(.bottom, 12).frame(maxWidth: .infinity, alignment: .leading).homeCard(shadow: true)
        .accessibilityElement(children: .contain).accessibilityIdentifier("calendar-deadlines")
    }
}
#endif
