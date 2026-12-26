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

    static func id(_ block: GoalongDayBlocks.Block) -> String { "row-\(block.start.timeIntervalSinceReferenceDate)" }
    static func id(_ visit: GoalongDayBlocks.Visit) -> String { "window-\(visit.start.timeIntervalSinceReferenceDate)" }
    static func canChange(_ visits: [GoalongDayBlocks.Visit]) -> Bool { visits.contains { $0.contextKey != nil } }

    /// A row: the windows that count for the same thing as the row. A detour keeps its own answer.
    init?(_ block: GoalongDayBlocks.Block, day: JournalDay, verdicts: GoalongWorkVerdicts) {
        let same = block.visits.filter { $0.kind == block.kind && (block.isMixed || $0.task == block.task) }
        // A few seconds elsewhere can be lent to the task around them: that window never said it was this.
        let own = same.filter { Self.isOwn($0, verdicts) }
        self.init(id: Self.id(block), kind: block.kind, task: block.task, visits: own.isEmpty ? same : own, day: day)
    }
    init?(_ visit: GoalongDayBlocks.Visit, day: JournalDay) {
        self.init(id: Self.id(visit), kind: visit.kind, task: visit.task, visits: [visit], day: day)
    }

    private init?(id: String, kind: GoalongLocalAnalytics.Kind, task: String?, visits: [GoalongDayBlocks.Visit], day: JournalDay) {
        let windows = Self.windows(visits)
        guard !windows.isEmpty else { return nil }
        self.id = id; self.kind = kind; self.task = task; self.windows = windows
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
                JournalKindLabel(kind: kind)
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
        .help("Choisir ce que ce temps compte pour")
        .accessibilityLabel("Compte pour").accessibilityValue([JournalText.kind(kind), task].compactMap { $0 }.joined(separator: ", "))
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
    let onChoose: (JournalCount.Choice, _ always: Bool) -> Void
    let onAlways: (Bool) -> Void
    let onClose: () -> Void
    @State private var always: Bool
    @State private var pointed: Int?
    @State private var naming = false
    @State private var name = ""
    @FocusState private var nameFocused: Bool

    init(count: JournalCount, tasks: [String], isToday: Bool, hasRule: Bool, onChoose: @escaping (JournalCount.Choice, Bool) -> Void,
         onAlways: @escaping (Bool) -> Void, onClose: @escaping () -> Void) {
        self.count = count; self.isToday = isToday; self.hasRule = hasRule
        self.onChoose = onChoose; self.onAlways = onAlways; self.onClose = onClose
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
    static func height(_ count: JournalCount, tasks: [String]) -> CGFloat {
        CGFloat(shown(tasks, current: count.task).count + 3) * 28 + 24 + 22 + 12 + 24 + (count.place != nil ? 30 : 0)
    }

    private var showsAlways: Bool { (count.place?.visits ?? 0) > 1 || hasRule }
    /// Tasks, « Sans tâche », « Autre tâche… », « Hors travail », then « Toujours ».
    private var choices: Int { tasks.count + 3 + (showsAlways ? 1 : 0) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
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
            Text(count.windows.count > 1 ? "Change toutes les visites de ces \(count.windows.count) fenêtres." : "Change toutes les visites de cette fenêtre.")
                .homeText(11, HomeTheme.muted).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 10).padding(.vertical, 5)
        }
        .padding(6).frame(width: Self.width, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(HomeTheme.card)
            .shadow(color: .black.opacity(0.14), radius: 16, y: 8))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(HomeTheme.border, lineWidth: 1))
        .background(keys)
        .accessibilityElement(children: .contain).accessibilityAddTraits(.isModal).accessibilityLabel("Compte pour")
        .accessibilityIdentifier("journal-count-menu")
    }

    private func startNaming() { naming = true; DispatchQueue.main.async { nameFocused = true } }

    private func row(_ index: Int, _ title: String, _ color: Color?, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 9) {
                if let color { Circle().fill(color).frame(width: 8, height: 8) }
                else { HomeIcon(path: HomeIcons.plus, size: 10, stroke: 2).frame(width: 8, height: 8).foregroundStyle(HomeTheme.muted) }
                Text(title).homeText(13, on ? .medium : .regular, HomeTheme.ink).lineLimit(1).truncationMode(.tail).help(title)
                Spacer(minLength: 4)
                if on { HomeIcon(path: HomeIcons.check, size: 13, stroke: 2).foregroundStyle(HomeTheme.ink) }
            }
            .padding(.horizontal, 10).frame(height: 28)
            .background { if pointed == index { RoundedRectangle(cornerRadius: 6, style: .continuous).fill(HomeTheme.chip) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { if $0 { pointed = index } }
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var field: some View {
        HStack(spacing: 8) {
            TextField("Nom de la tâche", text: $name).textFieldStyle(.plain).homeText(13, HomeTheme.ink).focused($nameFocused)
                .onSubmit(choosesName).onExitCommand { naming = false; name = "" }.accessibilityIdentifier("journal-count-name")
            Button("OK", action: choosesName).buttonStyle(HomeSecondaryButtonStyle()).disabled(GoalongWorkClassification.cleanTask(name) == nil)
        }
        .padding(.leading, 10).padding(.trailing, 4).frame(height: 34)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(HomeTheme.well))
    }
    private func choosesName() {
        guard let task = GoalongWorkClassification.cleanTask(name) else { return }
        // The same name in another case is the task that exists.
        onChoose(.work(task: tasks.first { $0.localizedCaseInsensitiveCompare(task) == .orderedSame } ?? task), always)
    }

    private func alwaysRow(_ place: JournalCount.Place) -> some View {
        Button(action: toggleAlways) {
            HStack(spacing: 9) {
                RoundedRectangle(cornerRadius: 3.5, style: .continuous).fill(always ? HomeTheme.ink : .clear)
                    .overlay(RoundedRectangle(cornerRadius: 3.5, style: .continuous).strokeBorder(always ? HomeTheme.ink : HomeTheme.lineMark, lineWidth: 1))
                    .overlay { if always { HomeIcon(path: HomeIcons.check, size: 10, stroke: 2.6).foregroundStyle(HomeTheme.onInk) } }
                    .frame(width: 14, height: 14)
                Text("Toujours pour \(place.name)").homeText(12, HomeTheme.ink).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                Text("\(place.visits) \(isToday ? "aujourd’hui" : "ce jour-là")").homeText(12, HomeTheme.muted).lineLimit(1).fixedSize()
            }
            .padding(.horizontal, 10).frame(height: 30)
            .background { if pointed == tasks.count + 3 { RoundedRectangle(cornerRadius: 6, style: .continuous).fill(HomeTheme.chip) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { if $0 { pointed = tasks.count + 3 } }
        .help("Vaut aussi pour les autres jours")
        .accessibilityLabel("Toujours pour \(place.name)").accessibilityValue(always ? "activé" : "désactivé")
        .accessibilityIdentifier("journal-count-always")
    }
    /// Already classified: the rule is written at once. Not yet: it goes with the choice.
    private func toggleAlways() { always.toggle(); onAlways(always) }

    // MARK: Keyboard

    private func move(_ step: Int) { pointed = pointed.map { ($0 + step + choices) % choices } ?? (step > 0 ? 0 : choices - 1) }
    private func press() {
        switch pointed {
        case let index? where index < tasks.count: onChoose(.work(task: tasks[index]), always)
        case tasks.count: onChoose(.work(task: nil), always)
        case tasks.count + 1: startNaming()
        case tasks.count + 2: onChoose(.other, always)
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
