#if os(macOS)
import SwiftUI

/// The page of one goal: where it stands, what serves it, what is to be done, the habits that carry it.
struct GoalDetail: View {
    let goal: Goal
    @ObservedObject var center: GoalsCenter
    @ObservedObject private var time: GoalTimeCenter
    @ObservedObject var habits: HabitsCenter
    let narrow: Bool
    let addsChild: Bool
    let onSheet: (GoalSheet) -> Void
    let onClassify: () -> Void
    let onChild: (UUID) -> Void
    let onRound: (UUID) -> Void
    let reader: GoalongAnalyticsReader
    /// Counts the refreshes of the page.
    let tick: Int
    let onJournal: () -> Void
    @State private var showsTime: Bool
    #if DEBUG
    /// Test gallery only: « + Temps » was clicked.
    static var galleryShowsTime = false
    #endif
    @State private var sentence: String
    @State private var childField: Bool
    @State private var actionField = false
    @FocusState private var sentenceFocused: Bool

    init(goal: Goal, center: GoalsCenter, habits: HabitsCenter, narrow: Bool, addsChild: Bool, onSheet: @escaping (GoalSheet) -> Void,
         onClassify: @escaping () -> Void, onChild: @escaping (UUID) -> Void, onRound: @escaping (UUID) -> Void,
         reader: GoalongAnalyticsReader, tick: Int, onJournal: @escaping () -> Void) {
        self.goal = goal; self.center = center; self.habits = habits; self.narrow = narrow; self.addsChild = addsChild
        self.onSheet = onSheet; self.onClassify = onClassify; self.onChild = onChild; self.onRound = onRound
        self.reader = reader; self.tick = tick; self.onJournal = onJournal
        _time = ObservedObject(wrappedValue: center.time)
        #if DEBUG
        _showsTime = State(initialValue: Self.galleryShowsTime)
        #else
        _showsTime = State(initialValue: false)
        #endif
        _sentence = State(initialValue: goal.doneWhen); _childField = State(initialValue: addsChild)
    }

    private var rules: GoalRules { center.rules }
    private var tone: Color { rules.side(goal).tone }
    private var isActive: Bool { goal.status == .active }
    /// Some time was given to it, or to a goal under it.
    private var hasTime: Bool { !rules.family(goal.id).isDisjoint(with: time.rules.goals) }

    var body: some View {
        let children = rules.children(goal.id), finished = rules.finished(under: goal.id), actions = rules.actions(goal.id)
        let own = habits.habits.filter { $0.goalIDs.contains(goal.id) }
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 14) {
                path
                title
                doneWhen
                if isActive, rules.parent(goal) == nil { counts }
            }
            if let notice = center.notice { PageNotice(text: notice) }
            if goal.measure != nil { measure }
            if hasTime || showsTime {
                GoalTimeCard(goal: goal, rules: rules, time: time, reader: reader, narrow: narrow, tick: tick, onJournal: onJournal)
            }
            if !children.isEmpty || !finished.isEmpty || childField { childrenCard(children, finished) }
            if !actions.isEmpty || actionField { actionsCard(actions) }
            if !own.isEmpty { habitsCard(own) }
            GoalRoundsCard(goalID: goal.id, habits: habits, narrow: narrow, onOpen: onRound)
            if isActive { foot(hasChildren: !children.isEmpty || !finished.isEmpty || childField, hasActions: !actions.isEmpty || actionField, hasHabits: !own.isEmpty) }
        }
        .onChange(of: addsChild) { if $0 { childField = true } }
        .onDisappear(perform: saveSentence)
        .accessibilityElement(children: .contain).accessibilityIdentifier("goal-page")
    }

    // MARK: Head

    private var path: some View {
        HStack(spacing: 8) {
            Button { center.open(nil) } label: {
                HStack(spacing: 6) { HomeIcon(path: HomeIcons.back, size: 13, stroke: 2); Text("Objectifs") }
            }.buttonStyle(HomeLinkButtonStyle()).keyboardShortcut("[", modifiers: .command).accessibilityLabel("Retour aux objectifs").accessibilityIdentifier("goal-back")
            if let parent = center.book.goal(goal.parentID), parent.status != .dropped {
                HomeIcon(path: HomeIcons.chevron, size: 11, stroke: 2).foregroundStyle(HomeTheme.muted)
                Button { center.open(parent.id) } label: { Text(parent.title).truncationMode(.tail) }.buttonStyle(HomeLinkButtonStyle())
            }
            Spacer(minLength: 0)
            Text(pill).homeText(12, .medium, HomeTheme.ink).lineLimit(1).fixedSize().padding(.horizontal, 8).frame(height: 21)
                .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(HomeTheme.chip)).accessibilityIdentifier("goal-state")
        }.frame(height: 24).clipped()
    }

    private var pill: String {
        switch goal.status {
        case .finished: return goal.closed.map { "Terminé le \(GoalText.day($0, today: rules.today))" } ?? "Terminé"
        case .paused: return "En pause"
        case .dropped: return "Supprimé"
        case .active:
            if let trend = rules.trend(goal), goal.kind == .ongoing { return "\(trend.sign) \(trend.word)" }
            if let state = GoalText.state(rules.state(goal)) { return state }
            return goal.created == rules.today ? "Vient d’être ajouté" : "En cours"
        }
    }

    private var title: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(goal.title).homeText(26, .medium, tracking: -0.6, HomeTheme.ink).fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader).accessibilityIdentifier("goal-title")
            Spacer(minLength: 12)
            // A finished goal without a date says nothing here.
            if isActive || goal.due != nil { Button { onSheet(.edit(goal.id, .date)) } label: {
                HStack(spacing: 8) {
                    HomeIcon(path: HomeIcons.calendar, size: 15, stroke: 1.8)
                    Text(goal.kind == .ongoing ? "En continu · sans date de fin" : goal.due.map { "Échéance : \(GoalText.day($0, today: rules.today))" } ?? "Pas encore de date")
                }.homeText(13, HomeTheme.body).lineLimit(1).fixedSize().frame(height: 31)
            }
            .buttonStyle(HomeRowButtonStyle(radius: 6, spread: 6)).disabled(!isActive).help("Changer la date").accessibilityHint("Ouvre « Modifier l’objectif »").accessibilityIdentifier("goal-due") }
            GoalMenuButton(menu: GoalMenu(goal: goal, center: center, onChild: { childField = true }, onMove: { onSheet(.move(goal.id)) }, onEdit: { onSheet(.edit(goal.id)) }))
                .padding(.top, 2)
        }
    }

    private var doneWhen: some View {
        let lead = goal.kind == .finish ? "Fini quand" : "Ça va bien quand"
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(lead).homeText(14, HomeTheme.muted).fixedSize().accessibilityHidden(true)
            TextField("", text: $sentence).textFieldStyle(.plain).homeText(14, HomeTheme.body).focused($sentenceFocused).disabled(!isActive)
                .overlay(alignment: .leading) {
                    if sentence.isEmpty { Text(isActive ? "écris à quoi tu le verras…" : "–").homeText(14, HomeTheme.faint).allowsHitTesting(false).accessibilityHidden(true) }
                }
                .onChange(of: sentence) { if $0.count > Goal.sentenceLimit { sentence = String($0.prefix(Goal.sentenceLimit)) } }
                .onSubmit { saveSentence(); sentenceFocused = false }
                .onChange(of: sentenceFocused) { if !$0 { saveSentence() } }
                .accessibilityLabel("\(lead)…").accessibilityIdentifier("goal-done-when")
        }
    }
    private func saveSentence() {
        let text = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isActive, center.book.goal(goal.id).map({ $0.doneWhen != text }) == true else { return }
        center.change { $0.update(goal.id) { $0.doneWhen = text } }
    }

    private var counts: some View {
        HStack(spacing: 12) {
            Text("Compte comme").homeText(13, HomeTheme.muted).accessibilityHidden(true)
            GoalSegment(label: "Compte comme", values: GoalSide.allCases.map { ($0, $0.title) }, selected: goal.side, id: "goal-side") { center.count(goal.id, as: $0) }
            Text(goal.side == .time ? "Ce que je fais avancer. Il fait mon score." : "Ce qui me garde en forme, à part de mon score.")
                .homeText(13, HomeTheme.muted).lineLimit(1).minimumScaleFactor(0.85)
        }.frame(height: 31)
    }

    // MARK: Measure

    private var measure: some View {
        let unit = goal.measure?.unit ?? "", name = goal.measure?.name ?? "", points = center.book.values(goal.id)
        let way = rules.way(goal), figure = GoalText.figure(goal, rules), trend = goal.kind == .ongoing ? rules.trend(goal) : nil
        return VStack(alignment: .leading, spacing: 0) {
            Text(name.isEmpty ? Self.name(unit) : name).homeText(12, .medium, HomeTheme.muted).lineLimit(1)
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(figure?.got ?? "–").homeText(32, .medium, tracking: -1, HomeTheme.strong)
                if let rest = pageRest(unit) { Text(rest).homeText(18, HomeTheme.muted) }
                Group {
                    if let plan = way?.plan, isActive {
                        Text("Prévu pour le \(GoalText.day(rules.today, today: rules.today, short: true)) : \(GoalText.plan(plan, unit))")
                    } else if let trend { Text("\(trend.sign) \(trend.word) sur \(GoalText.span(trend.days))") }
                }.homeText(12, HomeTheme.muted).padding(.leading, 8)
                Spacer(minLength: 0)
                if way?.plan != nil, points.count > 0 { legend }
            }
            .monospacedDigit().lineLimit(1).padding(.top, 4)
            if points.isEmpty {
                Text("La courbe commence avec ta première valeur.").homeText(13, HomeTheme.soft).padding(.vertical, 18)
            } else {
                GoalChart(goal: goal, points: points, way: way, today: goal.status == .active ? rules.today : max(goal.closed ?? rules.today, points[points.count - 1].day), tone: tone)
                    .frame(height: 210).padding(.top, 22)
            }
            if isActive { GoalAsk(goal: goal, center: center).padding(.top, 14) }
        }
        .padding(.horizontal, 24).padding(.vertical, 22)
        .frame(maxWidth: .infinity, alignment: .leading).homeCard(shadow: true)
        .accessibilityElement(children: .contain).accessibilityIdentifier("goal-measure")
    }
    static func name(_ unit: String) -> String {
        switch unit {
        case "€", "$": return "Montant"
        case "min": return "Temps"
        case "%", "": return "Avancement"
        default: return unit.prefix(1).uppercased() + unit.dropFirst()
        }
    }
    private func pageRest(_ unit: String) -> String? {
        let isWord = !["€", "$", "%", "min", ""].contains(unit)
        guard let target = goal.measure?.target else { return isWord ? unit : nil }
        return "/ " + GoalText.quantity(target, unit)
    }
    private var legend: some View {
        HStack(spacing: 14) {
            HStack(spacing: 6) { RoundedRectangle(cornerRadius: 2, style: .continuous).fill(tone).frame(width: 8, height: 8); Text("Réel") }
            HStack(spacing: 6) {
                Path { $0.move(to: CGPoint(x: 0, y: 1)); $0.addLine(to: CGPoint(x: 18, y: 1)) }
                    .stroke(HomeTheme.muted, style: StrokeStyle(lineWidth: 2, dash: [5, 4])).frame(width: 18, height: 2)
                Text("Prévu")
            }
        }.homeText(12, HomeTheme.muted).accessibilityHidden(true)
    }

    // MARK: Cards

    private func card(_ title: String, _ note: String?, id: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(title).homeText(17, .semibold, tracking: -0.2, HomeTheme.ink).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if let note { Text(note).homeText(12, HomeTheme.muted) }
            }.frame(height: 24).padding(.bottom, 8)
            content()
        }
        .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 16)
        .frame(maxWidth: .infinity, alignment: .leading).homeCard(shadow: true)
        .accessibilityElement(children: .contain).accessibilityIdentifier(id)
    }

    private func childrenCard(_ children: [Goal], _ finished: [Goal]) -> some View {
        card("Sous-objectifs", "Pour y arriver", id: "goal-children") {
            ForEach(children) { child in
                GoalRow(goal: child, rules: rules, narrow: narrow, onOpen: { center.open(child.id) },
                        menu: GoalMenu(goal: child, center: center, onChild: { onChild(child.id) }, onMove: { onSheet(.move(child.id)) }, onEdit: { onSheet(.edit(child.id)) }))
                if center.asking == child.id { GoalAsk(goal: child, center: center) { center.asking = nil }.padding(.top, 2).padding(.bottom, 12) }
            }
            if isActive {
                if childField {
                    GoalAdd(center: center, parent: goal.id, takesFocus: true) { childField = false }.padding(.vertical, 12)
                } else {
                    Button { childField = true } label: {
                        Text("+ Ajouter un sous-objectif…").homeText(13, HomeTheme.faint).frame(maxWidth: .infinity, alignment: .leading).frame(height: 40)
                    }.buttonStyle(HomeRowButtonStyle(radius: 6, spread: 12)).accessibilityLabel("Ajouter un sous-objectif").accessibilityIdentifier("goal-add-child")
                }
            }
            if !finished.isEmpty {
                if isActive || !children.isEmpty { HomeLine().padding(.vertical, 4) }
                ForEach(finished) { child in GoalFinishedRow(goal: child, rules: rules) { center.open(child.id) } }
            }
        }
    }

    private func actionsCard(_ actions: [GoalAction]) -> some View {
        card("Actions", nil, id: "goal-actions") {
            // What is left first, in the order it was written.
            ForEach(actions.filter { $0.done == nil } + actions.filter { $0.done != nil }) { action in
                GoalActionRow(action: action, tone: tone, today: rules.today, onToggle: { center.toggleAction(action.id) }, onDelete: { center.deleteAction(action.id) })
            }
            if isActive {
                GoalInlineAdd(title: "Ajouter une action", placeholder: "La prochaine chose à faire", id: "goal-add-action", startsOpen: actionField,
                              onClose: { actionField = false }) { center.addAction($0, to: goal.id) }
            }
        }
    }

    private func habitsCard(_ own: [Habit]) -> some View {
        card("Habitudes", "Cette semaine", id: "goal-habits") {
            ForEach(own) { habit in
                HabitRow(habit: habit, center: habits, narrow: narrow, note: also(habit), onOpen: { onSheet(.habit(HabitDraft(habit))) }, onClassify: onClassify)
            }
            if isActive {
                Button(action: newHabit) {
                    Text("+ Ajouter une habitude…").homeText(13, HomeTheme.faint).frame(maxWidth: .infinity, alignment: .leading).frame(height: 40)
                }.buttonStyle(HomeRowButtonStyle(radius: 6, spread: 12)).accessibilityLabel("Ajouter une habitude").accessibilityIdentifier("goal-add-habit")
            }
        }
    }
    private func also(_ habit: Habit) -> String? {
        let names = habits.goalChoices.filter { habit.goalIDs.contains($0.id) && $0.id != goal.id }.map(\.name)
        return names.isEmpty ? nil : "aussi pour \(names.map { "« \($0) »" }.joined(separator: ", "))"
    }
    private func newHabit() { onSheet(.habit(HabitDraft(new: "", goalIDs: [goal.id]))) }

    private func foot(hasChildren: Bool, hasActions: Bool, hasHabits: Bool) -> some View {
        HStack(spacing: 18) {
            if !hasChildren { Button("+ Sous-objectif") { childField = true }.accessibilityIdentifier("goal-foot-child") }
            if !hasActions { Button("+ Action") { actionField = true }.accessibilityIdentifier("goal-foot-action") }
            if !hasHabits, !habits.isReadOnly { Button("+ Habitude", action: newHabit).accessibilityIdentifier("goal-foot-habit") }
            if goal.measure == nil { Button("+ Mesure") { onSheet(.edit(goal.id, .measure)) }.accessibilityIdentifier("goal-foot-measure") }
            if !hasTime, !showsTime { Button("+ Temps") { showsTime = true }.accessibilityHint("Dit comment compter du temps du Journal").accessibilityIdentifier("goal-foot-time") }
        }.buttonStyle(HomeLinkButtonStyle())
    }
}

// MARK: - Curve

/// The values up to today, and the straight plan to the target.
struct GoalChart: View {
    let goal: Goal
    let points: [GoalPoint]
    let way: GoalRules.Way?
    let today: HabitDay
    let tone: Color

    /// Round lines around the values: at most six.
    static func scale(_ values: [Double]) -> [Double] {
        var low = values.min() ?? 0, high = values.max() ?? 1
        if low == high { low = min(0, low); high = high == low ? low + 1 : high }
        // Not far from zero: zero is the bottom.
        if low > 0, low < high / 4 { low = 0 }
        let raw = (high - low) / 4, size = pow(10, floor(log10(raw)))
        let step = [1, 2, 2.5, 5, 10].map { $0 * size }.first { $0 >= raw * 0.999 } ?? raw
        let first = (low / step).rounded(.down), last = (high / step - 1e-9).rounded(.up)
        return stride(from: first, through: max(first + 1, last), by: 1).map { $0 * step }
    }

    var body: some View {
        let unit = goal.measure?.unit ?? "", target = goal.measure?.target
        let from = points[0].day, plan = way?.plan == nil ? nil : goal.due
        let end = max(today, points[points.count - 1].day, plan ?? today)
        // A target far from the values of a goal without an end would flatten its curve: it is written above.
        let lines = Self.scale(points.map(\.value) + (goal.kind == .finish ? [target].compactMap { $0 } : []))
        GeometryReader { area in
            let left: CGFloat = 54, bottom: CGFloat = 26, right: CGFloat = 18
            let box = CGRect(x: left, y: 6, width: max(1, area.size.width - left - right), height: max(1, area.size.height - bottom - 6))
            let days = max(1, end - from), low = lines[0], high = lines[lines.count - 1]
            let x = { (day: HabitDay) in box.minX + box.width * CGFloat(day - from) / CGFloat(days) }
            let y = { (value: Double) in box.maxY - box.height * CGFloat((value - low) / (high - low)) }
            let curve = points.map { CGPoint(x: x($0.day), y: y($0.value)) }, last = curve[curve.count - 1]
            ZStack(alignment: .topLeading) {
                ForEach(lines, id: \.self) { value in
                    Path { $0.move(to: CGPoint(x: box.minX, y: y(value))); $0.addLine(to: CGPoint(x: box.maxX, y: y(value))) }.stroke(HomeTheme.hairline, lineWidth: 1)
                    Text(GoalText.value(value, unit)).homeText(11, HomeTheme.muted).lineLimit(1).fixedSize()
                        .frame(width: left - 10, alignment: .trailing).position(x: (left - 10) / 2, y: y(value))
                }
                Path { path in
                    path.move(to: CGPoint(x: curve[0].x, y: box.maxY)); path.addLines([CGPoint(x: curve[0].x, y: box.maxY)] + curve + [CGPoint(x: last.x, y: box.maxY)])
                }.fill(tone.opacity(0.12))
                if let due = plan, let target {
                    Path { $0.move(to: curve[0]); $0.addLine(to: CGPoint(x: x(due), y: y(target))) }
                        .stroke(HomeTheme.muted, style: StrokeStyle(lineWidth: 2, dash: [6, 5]))
                }
                Path { $0.move(to: CGPoint(x: x(today), y: box.minY)); $0.addLine(to: CGPoint(x: x(today), y: box.maxY)) }
                    .stroke(HomeTheme.lineStrong, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                Path { $0.addLines(curve) }.stroke(tone, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                Circle().fill(tone).frame(width: 9, height: 9).overlay(Circle().strokeBorder(HomeTheme.card, lineWidth: 1.5).padding(-1.5)).position(last)
                ForEach(labels(from: from, end: end, due: plan, width: box.width), id: \.self) { day in
                    let words = GoalText.day(day, today: today, short: true), half = max(24, CGFloat(words.count) * 3.2 + 2) // « 28 sept. 2027 » stays inside
                    Text(words).homeText(11, day == today ? .semibold : .regular, day == today ? HomeTheme.ink : HomeTheme.muted)
                        .lineLimit(1).fixedSize().position(x: min(area.size.width - half, max(half, x(day))), y: box.maxY + 16)
                }
            }
        }
        .monospacedDigit().accessibilityElement(children: .ignore).accessibilityLabel("Courbe").accessibilityValue(spoken(unit))
    }

    /// Today always; then the ends, then a day between, each only with room of its own.
    private func labels(from: HabitDay, end: HabitDay, due: HabitDay?, width: CGFloat) -> [HabitDay] {
        let days = max(1, end - from)
        var kept = [today]
        let between = [from + (today - from) / 2] + (due.map { [today + ($0 - today) / 2] } ?? [])
        for day in [from, due ?? end] + between where kept.allSatisfy({ width * CGFloat(abs(day - $0)) / CGFloat(days) >= 76 }) { kept.append(day) }
        return kept
    }
    private func spoken(_ unit: String) -> String {
        let last = points[points.count - 1], first = points[0]
        let start = points.count > 1 ? "de \(GoalText.value(first.value, unit)) le \(GoalText.day(first.day, today: today)) à " : ""
        return "\(start)\(GoalText.value(last.value, unit)) le \(GoalText.day(last.day, today: today))" + (way?.plan.map { ", prévu aujourd’hui \(GoalText.value($0, unit))" } ?? "")
    }
}
#endif
