#if os(macOS)
import Combine
import SwiftUI

/// « Objectifs »: every goal with what serves it, what Otto would put first, and the lists with a time a day.
struct GoalsPage: View {
    let model: DashboardViewModel
    /// Calendrier: opens a new slot with this name. Nil: Otto's line has no « Trouver un créneau ».
    private let plan: ((_ title: String) -> Void)?
    @ObservedObject private var navigationStore: DashboardNavigation
    @ObservedObject private var runtimeStore: DashboardRuntimeState
    @ObservedObject private var center: GoalsCenter
    @ObservedObject private var habits: HabitsCenter
    @ObservedObject private var less: LessCenter
    @ObservedObject private var time: GoalTimeCenter
    @ObservedObject private var work = GoalongWorkStore.shared
    @StateObject private var totals: GoalTimeModel
    @StateObject private var limits = GoalsLimits()
    @State private var adding = false
    @State private var why = false
    @State private var showsPaused = true
    @State private var showsFinished = false
    @State private var full: Set<UUID> = []
    @State private var sheet: GoalSheet?
    /// The menu « Ajouter un sous-objectif » opens the page of the goal with its field.
    @State private var addingUnder: UUID?
    /// Each refresh of the page: the time of the open goal is read again.
    @State private var tick = 0
    /// Another answer, or the recording goes on: the totals are read again.
    @State private var revision = 0
    private let timer = Timer.publish(every: 60, on: .main, in: .common).autoconnect()
    #if DEBUG
    static var gallerySentence: String?
    static var galleryOpens: ((GoalsCenter) -> UUID?)?
    #endif

    init(model: DashboardViewModel, plan: ((_ title: String) -> Void)? = nil) {
        self.model = model
        self.plan = plan
        _navigationStore = ObservedObject(wrappedValue: model.navigationStore)
        _runtimeStore = ObservedObject(wrappedValue: model.runtimeStore)
        let center = GoalsCenter.current
        _center = ObservedObject(wrappedValue: center)
        _time = ObservedObject(wrappedValue: center.time)
        _totals = StateObject(wrappedValue: GoalTimeModel(reader: model.analyticsReader))
        _habits = ObservedObject(wrappedValue: HabitsCenter.current)
        _less = ObservedObject(wrappedValue: LessCenter.current)
        #if DEBUG
        if let sentence = Self.gallerySentence { center.drafts.set(sentence, for: .new(under: nil)) }
        if let opens = Self.galleryOpens { center.opened = opens(center) }
        #endif
        // A goal begun before is still in its field.
        _adding = State(initialValue: !center.drafts.text(.new(under: nil)).isEmpty)
    }

    /// A goal deleted meanwhile leads back to the list.
    private var opened: Goal? { center.book.goal(center.opened).flatMap { $0.status == .dropped ? nil : $0 } }

    var body: some View {
        GeometryReader { area in
            let narrow = area.size.width <= 840, margin: CGFloat = narrow ? 24 : 48
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if let goal = opened {
                        GoalDetail(goal: goal, center: center, habits: habits, narrow: narrow, addsChild: addingUnder == goal.id,
                                   onSheet: { sheet = $0 }, onClassify: { model.openSettingsPane(.work) },
                                   onChild: { addingUnder = $0; center.open($0) },
                                   onRound: { GoalsLinks.showRound($0) { model.selectSection($0) } },
                                   reader: model.analyticsReader, tick: tick, onJournal: { model.selectSection(.history) }).id(goal.id)
                    } else { list(narrow: narrow) }
                }
                .frame(maxWidth: 1_024)
                .padding(.horizontal, margin).padding(.top, narrow ? 24 : 32).padding(.bottom, narrow ? 36 : 48)
                .frame(maxWidth: .infinity)
            }
            // Another goal starts at its top, not where the last page was left.
            .id(opened?.id)
        }
        .background(HomeTheme.canvas)
        .overlay(alignment: .bottom) { PageUndoBar(undo: $center.undo) }
        .sheet(item: $sheet) { value in
            GoalSheetView(sheet: value, center: center, onBlocage: { model.selectSection(.blocking) }) { sheet = nil }.goalongControls()
        }
        .onAppearWhenShown { refresh(); habits.refresh() }
        .onReceiveWhileShown(timer) { _ in if runtimeStore.dashboardIsVisible { refresh() } }
        .onChange(of: runtimeStore.dashboardIsVisible) { if $0 { refresh() } }
        .onReceive(NotificationCenter.default.publisher(for: .goalongRefreshPageRequested)) { _ in
            if navigationStore.selectedSection == .goals { refresh() }
        }
        .onChange(of: center.opened) { if $0 != addingUnder { addingUnder = nil } }
        .onDisappear { sheet = nil }
        .onChange(of: work.verdicts) { _ in revision += 1 }
        .onChange(of: time.rules) { _ in revision += 1 }
        .onReceive(NotificationCenter.default.publisher(for: .goalongGlobalPauseDidChange)) { _ in revision += 1 }
        .taskWhenShown(id: totalsRequest) { await loadTotals() }
        .accessibilityIdentifier("goals-page")
    }

    private struct TotalsRequest: Equatable { let sides: [GoalSide: Set<UUID>], days: [HabitDay], tick: Int, revision: Int }
    /// Nothing is read while the page of a goal is open.
    private var totalsRequest: TotalsRequest {
        TotalsRequest(sides: opened == nil ? linkedSides : [:], days: center.rules.lastSevenDays, tick: tick, revision: revision)
    }
    private func loadTotals() async {
        let request = totalsRequest
        guard !request.sides.isEmpty else { return }
        await totals.load(request.days, sides: request.sides, today: center.rules.today, verdicts: work.verdicts, rules: time.rules)
    }
    /// The sides with a goal that has time given to it. The others have no total: nothing is known of them.
    private var linkedSides: [GoalSide: Set<UUID>] {
        var found: [GoalSide: Set<UUID>] = [:]
        for side in GoalSide.allCases {
            let family = center.rules.family(side)
            if !family.isDisjoint(with: time.rules.goals) { found[side] = family }
        }
        return found
    }

    private func refresh() { tick += 1; center.refresh(); limits.refresh(); less.refresh(); RoundsCenter.current.refresh() }

    // MARK: The list

    @ViewBuilder private func list(narrow: Bool) -> some View {
        let rules = center.rules, tops = rules.sorted(rules.tops)
        header(isEmpty: center.book.goals.isEmpty || tops.isEmpty)
        if let notice = center.notice { PageNotice(text: notice) }
        if !center.isReadOnly {
            if let first = rules.first { otto(first, rules, narrow: narrow) }
            if adding || tops.isEmpty {
                VStack(alignment: .leading, spacing: 18) {
                    GoalAdd(center: center, takesFocus: true, onLess: less.isReadOnly ? nil : { sheet = .less($0) }, onOpen: { center.open($0) },
                            onAdded: { adding = true }, onClose: { adding = false })
                    if tops.isEmpty, rules.drawer(.paused).isEmpty, rules.drawer(.finished).isEmpty { GoalExamples(drafts: center.drafts) }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 24).padding(.vertical, 20).homeCard(shadow: true)
            }
            let sides = GoalSide.allCases.filter { side in tops.contains { $0.side == side } }
            let linked = linkedSides
            ForEach(sides, id: \.self) { side in
                if sides.count > 1 || linked[side] != nil {
                    head(side.title, side.tone, total: linked[side] == nil || totals.suspended ? nil : totals.sides[side])
                }
                let own = tops.filter { $0.side == side }, plain = Self.plain(own, rules), isPlainFirst = own.first.map { plain.contains($0.id) } == true
                if isPlainFirst { plainCard(own.filter { plain.contains($0.id) }, rules, narrow: narrow, id: "\(side)") }
                ForEach(own.filter { !plain.contains($0.id) }) { goal in card(goal, rules, narrow: narrow) }
                if !isPlainFirst, !plain.isEmpty { plainCard(own.filter { plain.contains($0.id) }, rules, narrow: narrow, id: "\(side)") }
            }
        }
        if let notice = less.notice { PageNotice(text: notice) }
        if !limits.values.isEmpty || !less.book.limits.isEmpty || !less.isReadOnly {
            head("Réduire", HomeTheme.rest)
            GoalLimitsCard(values: limits.values, blocked: limits.blocked, less: less.book.limits.map { ($0, less.day($0)) }, narrow: narrow, onOpen: { model.selectSection(.blocking) },
                           onLess: { sheet = .less(LessDraft(limitID: $0)) }, onNew: less.isReadOnly ? nil : { sheet = .less(LessDraft()) })
        }
        if !center.isReadOnly { drawers(rules) }
    }

    private func header(isEmpty: Bool) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Text("Objectifs").homeText(26, .medium, tracking: -0.6, HomeTheme.ink).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if !isEmpty, !center.isReadOnly {
                Button { adding.toggle() } label: {
                    HStack(spacing: 7) {
                        HomeIcon(path: adding ? HomeIcons.close : HomeIcons.plus, size: 12, stroke: 2.2)
                        Text(adding ? "Fermer" : "Nouvel objectif")
                    }
                }
                .buttonStyle(HomeSecondaryButtonStyle(tall: true)).accessibilityIdentifier("goals-new")
            }
        }.frame(height: 34)
    }

    private func head(_ title: String, _ tone: Color, total: GoalTimeSummary? = nil) -> some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 2, style: .continuous).fill(tone).frame(width: 8, height: 8).accessibilityHidden(true)
            Text(title).homeText(14, .semibold, tracking: -0.1, HomeTheme.ink).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if let total {
                Text(GoalTimeText.total(total)).homeText(12, .medium, HomeTheme.muted).monospacedDigit().lineLimit(1)
                    .help((total.week == nil ? nil : GoalTimeText.missing(total, isCurrent: true)) ?? "").accessibilityIdentifier("goals-total")
            }
        }.frame(height: 17).padding(.top, 8).padding(.bottom, -4)
    }

    private func otto(_ goal: Goal, _ rules: GoalRules, narrow: Bool) -> some View {
        HStack(alignment: .center, spacing: 20) {
            HomeOtto(width: narrow ? 44 : 61).foregroundStyle(HomeTheme.ink)
            VStack(alignment: .leading, spacing: 5) {
                Text("Mets d’abord ton énergie sur « \(goal.title) ».").homeText(16, .medium, tracking: -0.2, HomeTheme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                if why {
                    Text(GoalText.why(goal, rules)).homeText(13, HomeTheme.body).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("goals-why-text")
                } else {
                    Button("Pourquoi ?") { why = true }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("goals-why")
                }
            }
            Spacer(minLength: 0)
            if let plan {
                Button("Trouver un créneau") { plan(goal.title) }.buttonStyle(HomeSecondaryButtonStyle(tall: true)).accessibilityHint("Ouvre Calendrier").accessibilityIdentifier("goals-plan")
            }
            Button("Pas maintenant") { center.quiet() }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("goals-quiet")
        }
        .frame(minHeight: 60).accessibilityElement(children: .contain).accessibilityIdentifier("goals-otto")
    }

    // MARK: Cards

    private struct Line: Identifiable {
        let goal: Goal, level: Int
        /// Set: the line « Tout voir (n) » of this goal instead.
        var more: Int?
        var id: String { goal.id.uuidString + (more == nil ? "" : "-more") }
    }

    /// The goal, then everything under it. Over eight under one goal, seven and « Tout voir ».
    private func lines(_ goal: Goal, _ rules: GoalRules, level: Int = 0) -> [Line] {
        let children = rules.children(goal.id), isCut = children.count > 8 && !full.contains(goal.id)
        return [Line(goal: goal, level: level)] + children.prefix(isCut ? 7 : children.count).flatMap { lines($0, rules, level: level + 1) }
            + (isCut ? [Line(goal: goal, level: level + 1, more: children.count)] : [])
    }

    private func card(_ goal: Goal, _ rules: GoalRules, narrow: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(lines(goal, rules)) { line in
                let indent = line.level
                if let more = line.more {
                    Button("Tout voir (\(more))") { full.insert(line.goal.id) }.buttonStyle(HomeLinkButtonStyle())
                        .padding(.leading, CGFloat(indent) * 24).frame(height: 36)
                } else {
                    row(line.goal, rules, indent: indent, isTop: line.level == 0, narrow: narrow)
                }
            }
        }
        .padding(.horizontal, 24).padding(.top, 20).padding(.bottom, 20)
        .frame(maxWidth: .infinity, alignment: .leading).homeCard(shadow: true)
        .accessibilityElement(children: .contain).accessibilityIdentifier("goals-card-\(goal.id.uuidString)")
    }

    @ViewBuilder private func row(_ goal: Goal, _ rules: GoalRules, indent: Int = 0, isTop: Bool = false, narrow: Bool) -> some View {
        GoalRow(goal: goal, rules: rules, indent: indent, isTop: isTop, narrow: narrow, onOpen: { center.open(goal.id) },
                menu: GoalMenu(goal: goal, center: center, onChild: { addingUnder = goal.id; center.open(goal.id) },
                               onMove: { sheet = .move(goal.id) }, onEdit: { sheet = .edit(goal.id) }))
        if center.asking == goal.id {
            GoalAsk(goal: goal, center: center) { center.asking = nil }
                .padding(.leading, CGFloat(indent) * 24).padding(.top, 2).padding(.bottom, 12)
        }
    }

    /// The goals with nothing counted and nothing under them: from three on, one card holds them, one a line.
    static func plain(_ goals: [Goal], _ rules: GoalRules) -> Set<UUID> {
        let found = goals.filter { $0.measure == nil && rules.children($0.id).isEmpty }
        return found.count < 3 ? [] : Set(found.map(\.id))
    }
    private func plainCard(_ goals: [Goal], _ rules: GoalRules, narrow: Bool, id: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(goals.enumerated()), id: \.element.id) { index, goal in
                if index > 0 { HomeLine() }
                row(goal, rules, narrow: narrow)
            }
        }
        .padding(.horizontal, 24).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading).homeCard(shadow: true)
        .accessibilityElement(children: .contain).accessibilityIdentifier("goals-plain-\(id)")
    }

    // MARK: Drawers

    @ViewBuilder private func drawers(_ rules: GoalRules) -> some View {
        let paused = rules.drawer(.paused), finished = rules.drawer(.finished)
        if !paused.isEmpty {
            drawer("En pause · \(paused.count)", isOpen: $showsPaused, id: "goals-paused") {
                ForEach(paused) { goal in
                    HStack(spacing: 12) {
                        Text(goal.title).homeText(13, .medium, HomeTheme.active).lineLimit(1)
                        Spacer(minLength: 0)
                        Button("Reprendre") { center.resume(goal.id) }.buttonStyle(HomeSecondaryButtonStyle()).accessibilityLabel("Reprendre « \(goal.title) »")
                        GoalMenuButton(menu: menu(goal))
                    }.frame(height: 40)
                }
            }
        }
        if !finished.isEmpty {
            drawer("Terminé · \(finished.count)", isOpen: $showsFinished, id: "goals-finished") {
                ForEach(finished) { goal in GoalFinishedRow(goal: goal, rules: rules) { center.open(goal.id) } }
            }
        }
    }
    private func menu(_ goal: Goal) -> GoalMenu { GoalMenu(goal: goal, center: center, onChild: {}, onMove: {}, onEdit: { sheet = .edit(goal.id) }) }

    private func drawer(_ title: String, isOpen: Binding<Bool>, id: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { isOpen.wrappedValue.toggle() } label: {
                HStack(spacing: 8) {
                    HomeIcon(path: HomeIcons.chevron, size: 12, stroke: 2).rotationEffect(.degrees(isOpen.wrappedValue ? 90 : 0))
                    Text(title).homeText(12, HomeTheme.muted)
                }.foregroundStyle(HomeTheme.muted).frame(height: 23)
            }
            .buttonStyle(HomeRowButtonStyle(radius: 6, spread: 6)).accessibilityLabel(title)
            .accessibilityValue(isOpen.wrappedValue ? "Ouvert" : "Fermé").accessibilityIdentifier(id)
            if isOpen.wrappedValue { VStack(alignment: .leading, spacing: 0) { content() }.padding(.leading, 20) }
        }
    }
}

/// A finished goal: its tick, its name, its day.
struct GoalFinishedRow: View {
    let goal: Goal
    let rules: GoalRules
    let onOpen: () -> Void
    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 12) {
                HabitCircle(fraction: 1, done: true, tone: rules.side(goal).tone, size: 18)
                Text(goal.title).homeText(13, .medium, HomeTheme.active).lineLimit(1)
                Spacer(minLength: 0)
                if let day = goal.closed { Text(GoalText.day(day, today: rules.today)).homeText(12, HomeTheme.muted) }
            }.frame(height: 40)
        }
        .buttonStyle(HomeRowButtonStyle(radius: 6, spread: 8)).accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton).accessibilityAction { onOpen() }
        .accessibilityLabel(goal.title).accessibilityValue(goal.closed.map { "Terminé le \(GoalText.day($0, today: rules.today))" } ?? "Terminé")
    }
}

// MARK: - Réduire

/// The lists of Blocage with a time a day. Read only: the limit itself is changed in Blocage.
@MainActor final class GoalsLimits: ObservableObject {
    /// Nil: Blocage is off.
    static var live: BlockingController? {
        #if DEBUG
        if let gallery = HomeModel.gallery { return gallery.blocking }
        #endif
        return BlockingRuntime.shared.controller
    }
    @Published private(set) var values: [HomeLimit] = []
    /// The lists whose time is over and that Blocage holds right now.
    @Published private(set) var blocked: Set<UUID> = []
    private var controller: BlockingController?
    private var subscription: AnyCancellable?, change: AnyCancellable?

    init() {
        #if DEBUG
        if let gallery = HomeModel.gallery { follow(gallery.blocking); return }
        #endif
        subscription = BlockingRuntime.shared.$controller.sink { [weak self] in self?.follow($0) }
    }
    private func follow(_ value: BlockingController?) {
        controller = value
        // The change is published before it is made: read just after.
        change = value?.objectWillChange.debounce(for: .milliseconds(50), scheduler: DispatchQueue.main).sink { [weak self] _ in self?.refresh() }
        refresh()
    }
    func refresh() {
        let usage = controller?.todayUsage(), next = controller.flatMap { found in usage.map { HomeLimit.make(found.lists, usage: $0) } } ?? []
        if next != values { values = next }
        let held = controller.flatMap { found in usage.map { Self.blocked(next, by: found.activeBlocks, usage: $0, at: GoalongToday.now) } } ?? []
        if held != blocked { blocked = held }
    }
    /// Not during a break, nor during the minutes a list still gives once its time is over.
    static func blocked(_ values: [HomeLimit], by blocks: [BlockingActiveBlock], usage: BlockDayUsage, at now: Date) -> Set<UUID> {
        Set(values.filter { value in
            value.isOver && !BlockingRules.graceRunning(value.list, usage: usage, at: now)
                && blocks.contains { $0.listIDs.contains(value.id) && ($0.breakEnds[value.id].map { $0 <= now } ?? true) }
        }.map(\.id))
    }
}

/// What the person wants less of: the times of Blocage, then those that only speak.
struct GoalLimitsCard: View {
    let values: [HomeLimit]
    /// Of them, those that hold right now.
    let blocked: Set<UUID>
    let less: [(limit: LessLimit, day: LessRules.Day)]
    let narrow: Bool
    let onOpen: () -> Void
    let onLess: (UUID) -> Void
    /// Nil: nothing can be written.
    let onNew: (() -> Void)?

    /// « Encore 34 min », « 5 min de trop ».
    static func rest(_ value: HomeLimit) -> String {
        let minutes = Int((value.limit / 60).rounded(.down)) - Int((value.used / 60).rounded(.down))
        return minutes > 0 ? "Encore \(HabitText.minutes(Double(minutes)))" : minutes == 0 ? "Temps écoulé" : "\(HabitText.minutes(Double(-minutes))) de trop"
    }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(values) { value in
                Button(action: onOpen) {
                    HStack(spacing: 12) {
                        HStack(spacing: 10) {
                            HomeListIcon(list: value.list)
                            Text(value.list.name).homeText(14, .medium, HomeTheme.ink).lineLimit(1).truncationMode(.tail)
                        }
                        Spacer(minLength: 0)
                        HomeBar(fraction: value.fraction, color: value.isOver ? HomeTheme.muted : HomeTheme.rest, height: 6).frame(width: 84)
                        HabitFigure(got: value.usedText, of: value.limitText).frame(width: 112, alignment: .trailing)
                        Text(Self.rest(value)).homeText(13, HomeTheme.muted).lineLimit(1).frame(width: narrow ? 110 : 136, alignment: .leading)
                        if !narrow { LessKind(end: blocked.contains(value.id) ? .blocked : .blocks) }
                    }
                    .monospacedDigit().padding(.trailing, narrow ? 0 : 28).frame(height: 44)
                }
                .buttonStyle(HomeRowButtonStyle(radius: 8, spread: 12)).accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton).accessibilityAction { onOpen() }
                .accessibilityLabel(value.list.name).accessibilityValue("\(value.usedText) sur \(value.limitText) aujourd’hui, \(Self.rest(value)), \((blocked.contains(value.id) ? LessKind.End.blocked : .blocks).rawValue.lowercased())")
                .accessibilityHint("Ouvre Blocage")
            }
            ForEach(less, id: \.limit.id) { value in LessRow(limit: value.limit, day: value.day, narrow: narrow) { onLess(value.limit.id) } }
            if let onNew {
                Button(action: onNew) {
                    Text("+ Moins de… une app ou un site, avec un maximum par jour").homeText(13, HomeTheme.faint).lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading).frame(height: 40)
                }.buttonStyle(HomeRowButtonStyle(radius: 6, spread: 12)).accessibilityLabel("Moins de : ajouter un maximum par jour").accessibilityIdentifier("less-new")
            }
        }
        .padding(.horizontal, 24).padding(.vertical, 20)
        .frame(maxWidth: .infinity).homeCard(shadow: true)
        .accessibilityElement(children: .contain).accessibilityIdentifier("goals-limits")
    }
}
#endif
