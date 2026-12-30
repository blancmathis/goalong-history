#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// The goals as the rows of the Journal show them.
struct JournalGoals {
    let time: GoalTimeRules
    /// Ended goals too: their past time keeps their name.
    let names: [UUID: String]
    let verdicts: GoalongWorkVerdicts

    init(_ goals: GoalBook, time: GoalTimeRules, verdicts: GoalongWorkVerdicts) {
        self.time = time; self.verdicts = verdicts
        names = time.goals.isEmpty ? [:] : Dictionary(goals.goals.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
    }
    func name(_ block: GoalongDayBlocks.Block) -> String? {
        guard !names.isEmpty, block.kind == .work else { return nil }
        return time.goal(of: JournalCount.own(block, verdicts)).flatMap { names[$0] }
    }
    func name(_ visit: GoalongDayBlocks.Visit) -> String? {
        guard !names.isEmpty else { return nil }
        return time.goal(of: visit).flatMap { names[$0] }
    }
}

extension GoalRules {
    struct Choice: Equatable, Identifiable {
        let goal: Goal, depth: Int
        var id: UUID { goal.id }
    }
    /// The active goals of one side, each small goal under its big one.
    func choices(_ side: GoalSide) -> [Choice] {
        var found: [Choice] = []
        func add(_ goals: [Goal], _ depth: Int) {
            for goal in goals {
                found.append(Choice(goal: goal, depth: depth))
                add(children(goal.id), depth + 1)
            }
        }
        add(sorted(tops.filter { self.side($0) == side }), 0)
        return found
    }
}

extension JournalCount {
    /// « Toujours »: said of the site or the application of the row, or of its task.
    enum GoalHabit: CaseIterable { case place, task }

    func goalTarget(_ habit: GoalHabit) -> (scope: GoalTimeLink.Scope, target: String)? {
        switch habit {
        case .place:
            guard let place else { return nil }
            return (place.scope == .site ? GoalTimeLink.Scope.site : .application, place.target)
        case .task:
            guard let task else { return nil }
            return (GoalTimeLink.Scope.task, GoalTimeLink.target(task: task))
        }
    }
    /// The habits that already answer with this goal.
    func goalHabits(_ goal: UUID?, _ rules: GoalTimeRules) -> Set<GoalHabit> {
        guard let goal else { return [] }
        return Set(GoalHabit.allCases.filter { habit in goalTarget(habit).map { rules.rule($0.scope, $0.target) == goal } ?? false })
    }

    /// The answer of the person for this row, and with `always` for the site, the application or the task, every day.
    /// « Aucun objectif » (nil) is said of these windows only: a habit is taken back by its own box.
    @MainActor @discardableResult func apply(goal: UUID?, always: Set<GoalHabit>, day: Date, center: GoalTimeCenter) -> Bool {
        let start = HabitDay(day).start(), now = center.now
        return center.change { book in
            var changed: Set<String> = []
            if let goal {
                for habit in always {
                    guard let rule = goalTarget(habit) else { continue }
                    book.set(rule.scope, rule.target, goal: goal, shown: start, now: now)
                    changed.formUnion((habit == .place ? place?.windows ?? [] : taskWindows).map(\.key))
                }
                // The rule answers for the others; an answer given to one window is stronger, so it is given again.
                changed.formIntersection(book.links.filter { $0.scope == .window }.map(\.target))
            }
            let rules = GoalTimeRules(book)
            changed.formUnion(visits.filter { rules.goal(of: $0) != goal }.compactMap(\.contextKey))
            for key in changed.sorted() { book.set(.window, key, goal: goal, shown: start, now: now) }
        }
    }
    /// « Toujours » taken back: the windows of the menu keep their goal.
    @MainActor func stopGoal(_ habit: GoalHabit, day: Date, center: GoalTimeCenter) {
        guard let rule = goalTarget(habit) else { return }
        let start = HabitDay(day).start(), now = center.now, goal = center.rules.goal(of: visits)
        center.change { book in
            book.set(rule.scope, rule.target, goal: nil, shown: start, now: now)
            guard let goal else { return }
            let rules = GoalTimeRules(book)
            for key in Set(visits.filter { rules.goal(of: $0) != goal }.compactMap(\.contextKey)).sorted() {
                book.set(.window, key, goal: goal, shown: start, now: now)
            }
        }
    }
}

// MARK: Parts of the two menus

/// One choice of a menu: its point (or « + »), its name, a tick when it is the current one.
struct JournalMenuRow: View {
    let title: String
    /// Nil: something to add.
    let color: Color?
    let isOn: Bool
    let isPointed: Bool
    var indent: CGFloat = 0
    let onPoint: () -> Void
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                if let color { Circle().fill(color).frame(width: 8, height: 8) }
                else { HomeIcon(path: HomeIcons.plus, size: 10, stroke: 2).frame(width: 8, height: 8).foregroundStyle(HomeTheme.muted) }
                Text(title).homeText(13, isOn ? .medium : .regular, HomeTheme.ink).lineLimit(1).truncationMode(.tail).help(title)
                Spacer(minLength: 4)
                if isOn { HomeIcon(path: HomeIcons.check, size: 13, stroke: 2).foregroundStyle(HomeTheme.ink) }
            }
            .padding(.leading, 10 + indent).padding(.trailing, 10).frame(height: 28).modifier(JournalMenuPoint(isPointed: isPointed))
        }
        .buttonStyle(.plain).onHover { if $0 { onPoint() } }
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// « Toujours pour … »: a box to tick.
struct JournalMenuCheck: View {
    let title: String
    let note: String?
    let isOn: Bool
    let isPointed: Bool
    let onPoint: () -> Void
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                RoundedRectangle(cornerRadius: 3.5, style: .continuous).fill(isOn ? HomeTheme.ink : .clear)
                    .overlay(RoundedRectangle(cornerRadius: 3.5, style: .continuous).strokeBorder(isOn ? HomeTheme.ink : HomeTheme.lineMark, lineWidth: 1))
                    .overlay { if isOn { HomeIcon(path: HomeIcons.check, size: 10, stroke: 2.6).foregroundStyle(HomeTheme.onInk) } }
                    .frame(width: 14, height: 14)
                // The note goes under the name: beside it, it cut the name of the application.
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).homeText(12, HomeTheme.ink).lineLimit(1).truncationMode(.middle)
                    if let note { Text(note).homeText(11, HomeTheme.muted).lineLimit(1) }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).frame(height: note == nil ? 30 : 44).modifier(JournalMenuPoint(isPointed: isPointed))
        }
        .buttonStyle(.plain).onHover { if $0 { onPoint() } }
        .help(title + ". Vaut aussi pour les autres jours.")
        .accessibilityLabel([title, note].compactMap { $0 }.joined(separator: ", ")).accessibilityValue(isOn ? "activé" : "désactivé")
    }
}

struct JournalMenuPoint: ViewModifier {
    let isPointed: Bool
    func body(content: Content) -> some View {
        content.background { if isPointed { RoundedRectangle(cornerRadius: 6, style: .continuous).fill(HomeTheme.chip) } }
            .contentShape(Rectangle())
    }
}

/// The ground of a menu drawn over the page.
struct JournalMenuCard: ViewModifier {
    func body(content: Content) -> some View {
        content.padding(6).frame(width: JournalCountMenu.width, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(HomeTheme.card)
                .shadow(color: .black.opacity(0.14), radius: 16, y: 8))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(HomeTheme.border, lineWidth: 1))
    }
}

// MARK: The menu of the goals

/// First line of « Compte pour » for work: its goal, and the way to choose another.
struct JournalGoalRow: View {
    let name: String?
    let isPointed: Bool
    let onPoint: () -> Void
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Text("Objectif").homeText(13, HomeTheme.ink).fixedSize()
                Spacer(minLength: 4)
                Text(name ?? "Aucun").homeText(13, HomeTheme.muted).lineLimit(1).truncationMode(.tail)
                HomeIcon(path: HomeIcons.chevron, size: 11, stroke: 2).foregroundStyle(HomeTheme.soft)
            }
            .padding(.horizontal, 10).frame(height: 30).modifier(JournalMenuPoint(isPointed: isPointed))
        }
        .buttonStyle(.plain).onHover { if $0 { onPoint() } }
        .help(name ?? "Choisir un objectif pour ce temps")
        .accessibilityLabel("Objectif").accessibilityValue(name ?? "Aucun").accessibilityHint("Choisir un objectif pour ce temps")
        .accessibilityIdentifier("journal-count-goal")
    }
}

/// The active goals, then none, then « Toujours ». Arrows move, Return chooses, the left arrow goes back, Escape closes.
struct JournalGoalMenu: View {
    private static let shownRows: CGFloat = 8.5
    private struct Section: Identifiable {
        let side: GoalSide, first: Int, choices: [GoalRules.Choice]
        var id: String { side.rawValue }
    }
    let count: JournalCount
    let current: UUID?
    let onChoose: (UUID?, Set<JournalCount.GoalHabit>) -> Void
    let onAlways: (JournalCount.GoalHabit, Bool) -> Void
    let onBack: () -> Void
    let onClose: () -> Void
    private let sections: [Section]
    private let goals: [UUID]
    private let habits: [JournalCount.GoalHabit]
    @State private var always: Set<JournalCount.GoalHabit>
    @State private var pointed: Int?

    init(count: JournalCount, rules: GoalRules, time: GoalTimeRules, onChoose: @escaping (UUID?, Set<JournalCount.GoalHabit>) -> Void,
         onAlways: @escaping (JournalCount.GoalHabit, Bool) -> Void, onBack: @escaping () -> Void, onClose: @escaping () -> Void) {
        self.count = count; self.onChoose = onChoose; self.onAlways = onAlways; self.onBack = onBack; self.onClose = onClose
        let current = time.goal(of: count.visits)
        self.current = current
        var sections: [Section] = [], goals: [UUID] = []
        for side in GoalSide.allCases {
            let choices = rules.choices(side)
            guard !choices.isEmpty else { continue }
            sections.append(Section(side: side, first: goals.count, choices: choices))
            goals += choices.map(\.id)
        }
        self.sections = sections; self.goals = goals
        habits = JournalCount.GoalHabit.allCases.filter { count.goalTarget($0) != nil }
        _always = State(initialValue: count.goalHabits(current, time))
    }

    /// Enough to know on which side of the pill it opens.
    static func height(_ count: JournalCount, rules: GoalRules) -> CGFloat {
        let habits = CGFloat(JournalCount.GoalHabit.allCases.filter { count.goalTarget($0) != nil }.count) * 30
        return listHeight(GoalSide.allCases.map { rules.choices($0).count }) + habits + 141
    }
    private static func listHeight(_ counts: [Int]) -> CGFloat {
        let sides = counts.filter { $0 > 0 }, rows = CGFloat(sides.reduce(0, +)) * 28, titles = CGFloat(sides.count) * 24
        return min(rows + titles, shownRows * 28)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: onBack) {
                HStack(spacing: 9) {
                    HomeIcon(path: HomeIcons.chevron, size: 11, stroke: 2).rotationEffect(.degrees(180)).foregroundStyle(HomeTheme.soft)
                    Text("Objectif").homeText(13, .medium, HomeTheme.ink)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10).frame(height: 30).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel("Retour à « Compte pour »").accessibilityIdentifier("journal-goal-back")
            HomeLine().padding(.vertical, 5)
            list
            HomeLine().padding(.vertical, 5)
            row(goals.count, "Aucun objectif", HomeTheme.rest, on: current == nil) { onChoose(nil, []) }
            HomeLine().padding(.vertical, 5)
            ForEach(Array(habits.enumerated()), id: \.element) { index, habit in
                JournalMenuCheck(title: title(habit), note: nil, isOn: always.contains(habit), isPointed: pointed == goals.count + 1 + index,
                                 onPoint: { pointed = goals.count + 1 + index }) { toggle(habit) }
                    .accessibilityIdentifier(habit == .place ? "journal-goal-always" : "journal-goal-always-task")
            }
            Text("Ton total de travail ne change pas.").homeText(11, HomeTheme.muted).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 10).padding(.vertical, 5)
        }
        .modifier(JournalMenuCard()).background(keys)
        .accessibilityElement(children: .contain).accessibilityAddTraits(.isModal).accessibilityLabel("Objectif de ce temps")
        .accessibilityIdentifier("journal-goal-menu")
    }

    private var list: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(sections) { section in
                        Text(section.side.title).homeText(11, .medium, HomeTheme.muted).padding(.horizontal, 10).frame(height: 24)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(Array(section.choices.enumerated()), id: \.element.id) { index, choice in
                            row(section.first + index, choice.goal.title, section.side.tone, on: current == choice.id,
                                indent: CGFloat(min(choice.depth, 3)) * 14) { onChoose(choice.id, always) }
                                .id(choice.id)
                        }
                    }
                }
            }
            .frame(height: Self.listHeight(sections.map(\.choices.count)))
            .onAppearWhenShown { if let current, goals.contains(current) { scroll.scrollTo(current, anchor: .center) } }
            .onChange(of: pointed) { index in if let index, goals.indices.contains(index) { scroll.scrollTo(goals[index]) } }
        }
    }

    private func title(_ habit: JournalCount.GoalHabit) -> String {
        habit == .place ? "Toujours pour \(count.place?.name ?? "")" : "Toujours pour la tâche \(count.task ?? "")"
    }
    private func row(_ index: Int, _ title: String, _ color: Color, on: Bool, indent: CGFloat = 0, action: @escaping () -> Void) -> some View {
        JournalMenuRow(title: title, color: color, isOn: on, isPointed: pointed == index, indent: indent, onPoint: { pointed = index }, action: action)
    }
    /// This time already has its goal: the habit is written at once. Not yet: it goes with the choice.
    private func toggle(_ habit: JournalCount.GoalHabit) {
        let on = !always.contains(habit)
        if on { always.insert(habit) } else { always.remove(habit) }
        onAlways(habit, on)
    }

    // MARK: Keyboard

    private var rowCount: Int { goals.count + 1 + habits.count }
    private func move(_ step: Int) {
        pointed = pointed.map { ($0 + step + rowCount) % rowCount } ?? (step > 0 ? 0 : rowCount - 1)
    }
    private func press() {
        guard let pointed else { return }
        if goals.indices.contains(pointed) { onChoose(goals[pointed], always) }
        else if pointed == goals.count { onChoose(nil, []) }
        else if habits.indices.contains(pointed - goals.count - 1) { toggle(habits[pointed - goals.count - 1]) }
    }
    private var keys: some View {
        ZStack {
            Button("") { move(1) }.keyboardShortcut(.downArrow, modifiers: [])
            Button("") { move(-1) }.keyboardShortcut(.upArrow, modifiers: [])
            Button("", action: onBack).keyboardShortcut(.leftArrow, modifiers: [])
            Button("", action: press).keyboardShortcut(.return, modifiers: [])
            Button("", action: onClose).keyboardShortcut(.cancelAction)
        }
        .buttonStyle(.plain).frame(width: 0, height: 0).opacity(0).accessibilityHidden(true)
    }
}
#endif
