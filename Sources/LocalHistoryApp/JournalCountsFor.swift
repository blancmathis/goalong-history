#if os(macOS)
import AppKit
import LocalHistoryCore
import SwiftUI

/// What one row, or one window of it, counts for, and what a choice changes. A window is a context (application, site,
/// title): an answer reaches all of its visits, and the menu says so.
struct JournalCount: Equatable, Identifiable {
    struct Window: Equatable, Hashable { let key: String, application: String, bundleIdentifier: String?, host: String? }
    /// The one application or site of these windows, for « Toujours ».
    struct Place: Equatable {
        let scope: GoalongWorkSource
        let target: String
        let name: String
        /// Its visits this day.
        let visits: Int
        /// Its windows this day: with « Toujours », an answer given earlier to one of them changes too.
        let windows: [Window]
    }
    let id: String
    let kind: GoalongLocalAnalytics.Kind
    let task: String?
    let windows: [Window]
    let place: Place?
    /// What these windows were, and the windows of the same task this day: a goal is chosen for them.
    let visits: [GoalongDayBlocks.Visit]
    let taskWindows: [Window]
    /// The only place of the row this answer is for: the others keep theirs. Nil when it is for all the row.
    var onlyPlace: String?
    /// A row of several applications or sites nobody classified: one answer here names only one of them.
    var isSeveralToClassify = false

    static func id(_ block: GoalongDayBlocks.Block) -> String { "row-\(block.start.timeIntervalSinceReferenceDate)" }
    static func id(_ visit: GoalongDayBlocks.Visit) -> String { "window-\(visit.start.timeIntervalSinceReferenceDate)" }
    static func canChange(_ visits: [GoalongDayBlocks.Visit]) -> Bool { visits.contains { $0.contextKey != nil } }

    /// A row: the windows of what leads it, that count for the same thing as it. A detour keeps its own answer.
    init?(_ block: GoalongDayBlocks.Block, day: JournalDay, verdicts: GoalongWorkVerdicts) {
        let own = Self.own(block, verdicts)
        self.init(id: Self.id(block), kind: block.kind, task: block.task, visits: own, day: day)
        if Set(own.map(\.place)).count == 1, Set(block.visits.map(\.place)).count > 1, let first = own.first {
            onlyPlace = JournalText.name(application: first.application, host: first.host)
        }
        isSeveralToClassify = block.isMixed && Set(block.visits.filter { $0.kind == .unclassified }.map(\.place)).count > 1
    }
    /// The places that lead the row: its own ones, never its detours. « Divers » has no single one: its longest.
    private static func leading(_ block: GoalongDayBlocks.Block) -> Set<String> {
        guard block.isMixed else { return Set(block.places.map(\.id)) }
        let longest = block.places.first { place in
            block.visits.contains { $0.place == place.id && $0.kind == block.kind && $0.contextKey != nil }
        }
        return longest.map { [$0.id] } ?? []
    }
    static func own(_ block: GoalongDayBlocks.Block, _ verdicts: GoalongWorkVerdicts) -> [GoalongDayBlocks.Visit] {
        let leading = leading(block)
        let same = block.visits.filter { leading.contains($0.place) && $0.kind == block.kind && (block.isMixed || $0.task == block.task) }
        // A few seconds elsewhere can be lent to the task around them: that window never said it was this.
        let own = same.filter { Self.isOwn($0, verdicts) }
        return own.isEmpty ? same : own
    }
    init?(_ visit: GoalongDayBlocks.Visit, day: JournalDay) {
        self.init(id: Self.id(visit), kind: visit.kind, task: visit.task, visits: [visit], day: day)
    }

    private init?(id: String, kind: GoalongLocalAnalytics.Kind, task: String?, visits: [GoalongDayBlocks.Visit], day: JournalDay) {
        let windows = Self.windows(visits)
        guard !windows.isEmpty else { return nil }
        self.id = id; self.kind = kind; self.task = task; self.windows = windows; self.visits = visits
        let same = task.map(GoalTimeLink.target(task:))
        taskWindows = same == nil ? [] : Self.windows(day.blocks.blocks.flatMap(\.visits).filter { $0.task.map(GoalTimeLink.target(task:)) == same })
        place = Set(visits.map(\.place)).count == 1 ? visits.first.flatMap { Self.place(of: $0, day: day) } : nil
    }

    private static func isOwn(_ visit: GoalongDayBlocks.Visit, _ verdicts: GoalongWorkVerdicts) -> Bool {
        let verdict = verdicts.resolution(key: visit.contextKey, application: visit.application, bundleIdentifier: visit.bundleIdentifier,
                                          host: visit.host)?.assignment.verdict
        switch visit.kind {
        case .work: return verdict == .work
        case .other: return verdict == .other
        default: return verdict == nil || verdict == .unclear
        }
    }
    private static func windows(_ visits: [GoalongDayBlocks.Visit]) -> [Window] {
        var seen: Set<String> = []
        return visits.compactMap { visit in
            guard let key = visit.contextKey, seen.insert(key).inserted else { return nil }
            return Window(key: key, application: visit.application ?? "", bundleIdentifier: visit.bundleIdentifier, host: visit.host)
        }
    }
    private static func place(of visit: GoalongDayBlocks.Visit, day: JournalDay) -> Place? {
        let all = day.blocks.blocks.flatMap(\.visits)
        if let host = visit.host, !host.isEmpty {
            let target = GoalongWorkRule.siteTarget(host)
            let visits = all.filter { $0.host.map(GoalongWorkRule.siteTarget) == target }
            return Place(scope: .site, target: target, name: host, visits: visits.count, windows: windows(visits))
        }
        guard let application = visit.application, !application.isEmpty else { return nil }
        func own(_ other: GoalongDayBlocks.Visit) -> String {
            GoalongWorkRule.applicationTarget(application: other.application ?? "", bundleIdentifier: other.bundleIdentifier)
        }
        let target = own(visit), visits = all.filter { own($0) == target }
        // A browser is not one thing: « Toujours » is said of a site.
        guard !visits.contains(where: { $0.host?.isEmpty == false }) else { return nil }
        return Place(scope: .application, target: target, name: GoalongActivityPresentation.displayName(application), visits: visits.count, windows: windows(visits))
    }
}

/// The rows of today nobody classified yet, one after the other, in a loop.
enum JournalToCheck {
    static func rows(_ day: JournalDay) -> [Date] {
        day.blocks.blocks.filter { $0.kind == .unclassified && JournalCount.canChange($0.visits) }.map(\.id)
    }
    static func next(after current: Date?, in rows: [Date]) -> Date? {
        guard let current else { return rows.first }
        return rows.first { $0 > current } ?? rows.first
    }
    static func title(_ count: Int) -> String { "\(GoalongUIFormat.count(count, "bloc")) à vérifier" }
}

extension JournalCount {
    enum Choice: Equatable { case work(task: String?), other }
    var choice: Choice? {
        switch kind {
        case .work: return .work(task: task)
        case .other: return .other
        default: return nil
        }
    }

    /// The answer of the member. With `always`, the application or the site too, for the days to come and the days past.
    @MainActor func apply(_ choice: Choice, always: Bool, day: Date, titles: [String: String], store: GoalongWorkStore = .shared) {
        let verdict: GoalongWorkVerdict, task: String?
        switch choice {
        case .work(let name): (verdict, task) = (.work, name.flatMap(GoalongWorkClassification.cleanTask))
        case .other: (verdict, task) = (.other, nil)
        }
        let written = GoalongWorkAgent.dayString(day)
        var changed = windows
        if always, let place {
            store.setRule(scope: place.scope, target: place.target, label: place.name, verdict: verdict, task: task, day: written)
            // The rule answers for the others; an answer given to one window is stronger, so it is given again.
            changed = place.windows.filter { store.entry(for: $0.key)?.byOwner == true }
        }
        store.correct(changed.map { (key: $0.key, label: GoalongWorkContext.Label(application: $0.application, bundleIdentifier: $0.bundleIdentifier,
                                                                                  host: $0.host, title: titles[$0.key])) },
                      verdict: verdict, task: task, day: written)
    }
    /// « Toujours » taken back: the windows of the menu keep what they count for.
    @MainActor func stopAlways(day: Date, titles: [String: String], store: GoalongWorkStore = .shared) {
        guard let place else { return }
        store.setRule(scope: place.scope, target: place.target, label: place.name, verdict: nil, day: GoalongWorkAgent.dayString(day))
        if let choice { apply(choice, always: false, day: day, titles: titles, store: store) }
    }
    func hasRule(_ rules: GoalongWorkRules) -> Bool {
        guard let place else { return false }
        return (place.scope == .site ? rules.sites[place.target] : rules.applications[place.target]) != nil
    }
}

// MARK: Pill

/// Where the open pill is: its menu is drawn over the page.
struct JournalCountAnchor: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
}

/// « Compte pour »: a point and a name; its border and its arrow come with the pointer. Not said yet: dashed, with « ? ».
struct JournalCountPill: View {
    let id: String
    let kind: GoalongLocalAnalytics.Kind
    let task: String?
    /// The goal this time counts for.
    var goal: String?
    let isOpen: Bool
    var focus: FocusState<String?>.Binding
    let onOpen: () -> Void
    @State private var hovered = false

    private var pending: Bool { kind == .unclassified }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous), marked = hovered || isOpen || focus.wrappedValue == id
        Button(action: onOpen) {
            HStack(spacing: 7) {
                if pending { Text("?").homeText(12, .semibold, HomeTheme.soft) }
                JournalKindLabel(kind: kind, goal: goal)
                HomeIcon(path: HomeIcons.chevron, size: 10, stroke: 2).rotationEffect(.degrees(90)).foregroundStyle(HomeTheme.soft)
                    .opacity(marked || pending ? 1 : 0)
            }
            .padding(.leading, 10).padding(.trailing, 9).frame(height: 28)
            .background { if marked { shape.fill(HomeTheme.card) } }
            .overlay {
                if pending { shape.strokeBorder(HomeTheme.lineMark, style: StrokeStyle(lineWidth: 1, dash: isOpen ? [] : [3, 2])) }
                else if marked { shape.strokeBorder(HomeTheme.lineStrong, lineWidth: 1) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).focused(focus, equals: id).onHover { hovered = $0 }
        .anchorPreference(key: JournalCountAnchor.self, value: .bounds) { isOpen ? $0 : nil }
        .help(goal.map { "Objectif : \($0)" } ?? "Choisir ce que ce temps compte pour")
        .accessibilityLabel("Compte pour").accessibilityValue([JournalText.kind(kind), task, goal.map { "objectif \($0)" }].compactMap { $0 }.joined(separator: ", "))
        .accessibilityIdentifier("journal-count")
    }
}

// MARK: Menu

/// Work, by task, or outside work. Arrows move, Return chooses, Escape closes.
struct JournalCountMenu: View {
    static let width: CGFloat = 280
    private static let taskLimit = 8
    let count: JournalCount
    let tasks: [String]
    let isToday: Bool
    /// The application or the site already has its rule.
    let hasRule: Bool
    /// Work, and there are goals: its goal comes first, and leads to them.
    let showsGoal: Bool
    let goal: String?
    let onChoose: (JournalCount.Choice, _ always: Bool) -> Void
    let onAlways: (Bool) -> Void
    let onGoal: () -> Void
    /// « Classer ces apps… ». Nil when the row is one thing, or when nothing is left to classify.
    let onClassify: (() -> Void)?
    let onClose: () -> Void
    @State private var always: Bool
    @State private var pointed: Int?
    @State private var naming = false
    @State private var name = ""
    @FocusState private var nameFocused: Bool

    init(count: JournalCount, tasks: [String], isToday: Bool, hasRule: Bool, showsGoal: Bool, goal: String?,
         onChoose: @escaping (JournalCount.Choice, Bool) -> Void, onAlways: @escaping (Bool) -> Void, onGoal: @escaping () -> Void,
         onClassify: (() -> Void)? = nil, onClose: @escaping () -> Void) {
        self.count = count; self.isToday = isToday; self.hasRule = hasRule; self.showsGoal = showsGoal; self.goal = goal
        self.onChoose = onChoose; self.onAlways = onAlways; self.onGoal = onGoal; self.onClassify = onClassify; self.onClose = onClose
        self.tasks = Self.shown(tasks, current: count.task)
        _always = State(initialValue: hasRule)
    }

    /// The tasks used the most; the current one is always there.
    static func shown(_ tasks: [String], current: String?) -> [String] {
        var result = Array(tasks.prefix(taskLimit))
        if let current, !result.contains(current) { result = [current] + result.prefix(taskLimit - 1) }
        return result
    }

    /// Enough to know on which side of the pill it opens.
    static func height(_ count: JournalCount, tasks: [String], showsGoal: Bool) -> CGFloat {
        let rows = CGFloat(shown(tasks, current: count.task).count + 3) * 28, always: CGFloat = count.place != nil ? 44 : 0, goal: CGFloat = showsGoal ? 41 : 0
        return rows + 96 + always + goal + (count.isSeveralToClassify ? 28 : 0)
    }

    private var showsAlways: Bool { (count.place?.visits ?? 0) > 1 || hasRule }
    /// Tasks, « Sans tâche », « Autre tâche… », « Hors travail », then « Toujours » and « Classer ces apps… ».
    private var choices: Int { classifyIndex + (onClassify == nil ? 0 : 1) }
    private var classifyIndex: Int { tasks.count + 3 + (showsAlways ? 1 : 0) }
    /// The row of the goal, above them all.
    private static let goalIndex = -1

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if showsGoal {
                JournalGoalRow(name: goal, isPointed: pointed == Self.goalIndex, onPoint: { pointed = Self.goalIndex }, action: onGoal)
                HomeLine().padding(.vertical, 5)
            }
            Text("Travail").homeText(11, .medium, HomeTheme.muted).padding(.horizontal, 10).frame(height: 24)
                .accessibilityAddTraits(.isHeader)
            ForEach(Array(tasks.enumerated()), id: \.element) { index, task in
                row(index, task, HomeTheme.lime, on: count.choice == .work(task: task)) { onChoose(.work(task: task), always) }
            }
            row(tasks.count, "Sans tâche", HomeTheme.lime, on: count.choice == .work(task: nil)) { onChoose(.work(task: nil), always) }
            if naming { field } else {
                row(tasks.count + 1, "Autre tâche…", nil, on: false, action: startNaming)
            }
            HomeLine().padding(.vertical, 5)
            row(tasks.count + 2, "Hors travail", HomeTheme.rest, on: count.choice == .other) { onChoose(.other, always) }
            HomeLine().padding(.vertical, 5)
            if showsAlways, let place = count.place { alwaysRow(place) }
            if let onClassify {
                row(classifyIndex, "Classer ces apps…", nil, on: false, action: onClassify).accessibilityIdentifier("journal-count-classify")
            }
            Text(Self.reach(count))
                .homeText(11, HomeTheme.muted).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 10).padding(.vertical, 5)
        }
        .modifier(JournalMenuCard()).background(keys)
        .accessibilityElement(children: .contain).accessibilityAddTraits(.isModal).accessibilityLabel("Compte pour")
        .accessibilityIdentifier("journal-count-menu")
    }

    /// What the answer changes, in one sentence.
    static func reach(_ count: JournalCount) -> String {
        if let place = count.onlyPlace { return "Vaut pour \(place) seulement. Le reste du bloc ne change pas." }
        return count.windows.count > 1 ? "Change toutes les visites de ces \(count.windows.count) fenêtres." : "Change toutes les visites de cette fenêtre."
    }
    static func alwaysTitle(_ place: JournalCount.Place) -> String {
        "Toujours pour " + (place.scope == .site ? JournalText.name(application: nil, host: place.name) : place.name)
    }
    static func alwaysNote(_ place: JournalCount.Place, isToday: Bool) -> String {
        GoalongUIFormat.count(place.visits, "visite") + (isToday ? " aujourd’hui" : " ce jour-là")
    }

    private func startNaming() { naming = true; DispatchQueue.main.async { nameFocused = true; FieldCursor.toTheEnd() } }

    private func row(_ index: Int, _ title: String, _ color: Color?, on: Bool, action: @escaping () -> Void) -> some View {
        JournalMenuRow(title: title, color: color, isOn: on, isPointed: pointed == index, onPoint: { pointed = index }, action: action)
    }

    private var field: some View {
        HStack(spacing: 8) {
            TextField("Nom de la tâche", text: $name).textFieldStyle(.plain).homeText(13, HomeTheme.ink).focused($nameFocused)
                .onSubmit(choosesName).onExitCommand { naming = false }.accessibilityIdentifier("journal-count-name")
                .keepsTyping($name, as: nameKey, in: .shared, from: "")
            Button("OK", action: choosesName).buttonStyle(HomeSecondaryButtonStyle()).disabled(GoalongWorkClassification.cleanTask(name) == nil)
        }
        .padding(.leading, 10).padding(.trailing, 4).frame(height: 34)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(HomeTheme.well))
    }
    /// Closed before « OK », the name begun is there at the next opening.
    private var nameKey: String { "journal-task-\(count.id)" }
    private func choosesName() {
        guard let task = GoalongWorkClassification.cleanTask(name) else { return }
        TypedDrafts.shared.forget(nameKey)
        // The same name in another case is the task that exists.
        onChoose(.work(task: tasks.first { $0.localizedCaseInsensitiveCompare(task) == .orderedSame } ?? task), always)
    }

    private func alwaysRow(_ place: JournalCount.Place) -> some View {
        JournalMenuCheck(title: Self.alwaysTitle(place), note: Self.alwaysNote(place, isToday: isToday), isOn: always,
                         isPointed: pointed == tasks.count + 3, onPoint: { pointed = tasks.count + 3 }, action: toggleAlways)
            .accessibilityIdentifier("journal-count-always")
    }
    /// Already classified: the rule is written at once. Not yet: it goes with the choice.
    private func toggleAlways() { always.toggle(); onAlways(always) }

    // MARK: Keyboard

    private func move(_ step: Int) {
        let rows = (showsGoal ? [Self.goalIndex] : []) + Array(0..<choices)
        guard let pointed, let place = rows.firstIndex(of: pointed) else { self.pointed = step > 0 ? rows.first : rows.last; return }
        self.pointed = rows[(place + step + rows.count) % rows.count]
    }
    private func press() {
        switch pointed {
        case Self.goalIndex: onGoal()
        case let index? where index < tasks.count: onChoose(.work(task: tasks[index]), always)
        case tasks.count: onChoose(.work(task: nil), always)
        case tasks.count + 1: startNaming()
        case tasks.count + 2: onChoose(.other, always)
        case classifyIndex: onClassify?()
        case tasks.count + 3: toggleAlways()
        default: break
        }
    }
    @ViewBuilder private var keys: some View {
        if !naming {
            ZStack {
                Button("") { move(1) }.keyboardShortcut(.downArrow, modifiers: [])
                Button("") { move(-1) }.keyboardShortcut(.upArrow, modifiers: [])
                Button("", action: press).keyboardShortcut(.return, modifiers: [])
                Button("", action: onClose).keyboardShortcut(.cancelAction)
            }
            .buttonStyle(.plain).frame(width: 0, height: 0).opacity(0).accessibilityHidden(true)
        }
    }
}
#endif
