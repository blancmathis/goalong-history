#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// Right of the time card of Accueil: the habits of today, each with its week.
struct HomeHabitsCard: View {
    @ObservedObject var center: HabitsCenter
    @ObservedObject var routines: RoutinesCenter = .current
    @ObservedObject var rounds: RoundsCenter = .current
    let onOpen: () -> Void
    /// A few habits keep their place at the top; a full card shows as many as it can and leads to the page.
    static let shown = 8

    var body: some View {
        let rules = center.rules, digest = center.digest, count = routines.rules.count, longer = rounds.rules.count
        let done = digest.done + count.done + longer.done, due = digest.due + count.due + longer.due
        // In the order of the day; the last places are for the routines of the evening.
        let first = routines.rules.mornings.prefix(2), last = routines.rules.others.suffix(2), steps = rounds.rules.due.prefix(2)
        let all = center.habits.count + routines.routines.count + longer.due
        let values = center.habits.prefix(Self.shown - first.count - last.count - steps.count), shown = first.count + values.count + steps.count + last.count
        VStack(alignment: .leading, spacing: 0) {
            Button(action: onOpen) {
                HStack(spacing: 6) {
                    Text("Habitudes").homeText(14, .semibold, tracking: -0.1, HomeTheme.ink)
                    Spacer(minLength: 0)
                    if due > 0 {
                        Text("\(done) sur \(due) aujourd’hui").homeText(12, HomeTheme.muted).monospacedDigit().lineLimit(1)
                    }
                    HomeIcon(path: HomeIcons.chevron, size: 14, stroke: 2).foregroundStyle(HomeTheme.muted)
                }.frame(height: 20)
            }
            .buttonStyle(HomeRowButtonStyle(radius: 6, spread: 6)).accessibilityAddTraits(.isHeader)
            .accessibilityHint("Ouvre Habitudes").accessibilityIdentifier("home-habits-open")
            .padding(.bottom, 10)
            VStack(alignment: .leading, spacing: shown <= 5 ? 12 : 4) {
                ForEach(first) { row($0) }
                ForEach(values) { row($0, rules) }
                ForEach(steps) { row($0) }
                ForEach(last) { row($0) }
            }
            if all > shown {
                Button("Tout voir (\(all))", action: onOpen).buttonStyle(HomeLinkButtonStyle()).padding(.top, 6)
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 18).padding(.horizontal, 20).padding(.bottom, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).homeCard()
        .accessibilityElement(children: .contain).accessibilityIdentifier("home-habits")
    }

    private func row(_ routine: Routine) -> some View {
        let rules = routines.rules, state = rules.circle(routine), run = rules.book.run(routine.id, rules.day(routine))
        return HStack(alignment: .top, spacing: 10) {
            HabitCircle(fraction: state.fraction, done: state.done, size: 16, quiet: state.quiet).padding(.top, 1).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(RoutineText.title(routine)).homeText(13, .medium, HomeTheme.active).lineLimit(2)
                    Spacer(minLength: 0)
                    Text(run.map { "\($0.done) sur \(FrenchCount.count($0.total, "étape", "étapes"))" } ?? FrenchCount.count(routine.steps.count, "étape", "étapes"))
                        .homeText(12, HomeTheme.muted).monospacedDigit().lineLimit(1).layoutPriority(1)
                }
                HStack(spacing: 3) { ForEach(rules.today.week, id: \.self) { HabitDash(mark: rules.mark(routine, $0), tone: HomeTheme.lime) } }.accessibilityHidden(true)
            }
        }
        .padding(.vertical, 6).accessibilityElement(children: .combine).accessibilityValue(state.done ? "Faite aujourd’hui" : "Pas encore faite aujourd’hui")
    }

    /// The step of today leads: « Construire la première version », then the round it belongs to.
    private func row(_ round: Round) -> some View {
        let rules = rounds.rules, tone = center.tone(round), state = rules.look(round)
        return HStack(alignment: .top, spacing: 10) {
            Group {
                // Its step of today is done: the same tick as the other lines, and not the share of the whole round.
                if state.isMet, !state.isSimple { HabitCircle(fraction: 1, done: true, tone: tone, size: 16).accessibilityLabel("Fait aujourd’hui") } else {
                    RoundCheck(round: round, rules: rules, tone: tone, size: 16) { rounds.toggle(round.id) }
                }
            }.padding(.top, 1)
            Button { rounds.unfolded = round.id; onOpen() } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(RoundText.today(round, state, rules.today)).homeText(13, .medium, HomeTheme.active).lineLimit(2).multilineTextAlignment(.leading)
                    Text(state.isSimple ? RoundText.every(round.every) : round.name).homeText(12, HomeTheme.muted).lineLimit(1).truncationMode(.tail)
                    RoundDays(round: round, rules: rules, tone: tone, isThin: true).padding(.top, 4)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.buttonStyle(HomeRowButtonStyle(radius: 6, spread: 4)).accessibilityValue(state.isMet ? "Fait aujourd’hui" : "Pas encore fait aujourd’hui")
                .accessibilityHint("Ouvre Habitudes").accessibilityIdentifier("home-round-\(round.name)")
        }
        .padding(.vertical, 6).accessibilityElement(children: .contain)
    }

    private func row(_ habit: Habit, _ rules: HabitRules) -> some View {
        let tone = center.tone(habit)
        return HStack(alignment: .top, spacing: 10) {
            HabitCheckButton(habit: habit, rules: rules, tone: tone, size: 16) { center.toggle(habit.id) }.padding(.top, 1)
            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(Self.title(habit, rules)).homeText(13, .medium, HomeTheme.active).lineLimit(2).multilineTextAlignment(.leading)
                        .accessibilityHidden(habit.isByHand) // its circle says the name
                    Spacer(minLength: 0)
                    if let note = Self.note(habit, rules) {
                        Text(note.replacingOccurrences(of: " par semaine", with: " par\nsemaine")).homeText(12, HomeTheme.muted).monospacedDigit()
                            .lineLimit(2).multilineTextAlignment(.trailing).layoutPriority(1).accessibilityLabel(note)
                    }
                }
                HStack(spacing: 3) { ForEach(rules.today.week, id: \.self) { HabitDash(mark: rules.mark(habit, $0), tone: tone) } }
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 6).accessibilityElement(children: .contain)
    }

    /// A programme says its session of the day.
    static func title(_ habit: Habit, _ rules: HabitRules) -> String {
        let session = rules.session(habit, rules.today)
        return session.isEmpty ? habit.name : session
    }
    /// « 5 h 25 / 6 h », « 11 / 12 par semaine », « au minimum 2 min ».
    static func note(_ habit: Habit, _ rules: HabitRules) -> String? {
        switch habit.kind {
        case .simple: return habit.mini.isEmpty ? nil : "au minimum \(habit.mini)"
        case .plan: return !rules.isDue(habit, rules.today) ? "Repos" : habit.mini.isEmpty ? nil : "au minimum \(habit.mini)"
        case .time:
            guard habit.isByPerson || rules.measures.isLoaded else { return nil }
            if habit.isMeasured, rules.measures.needsDefinition { return "À classer" }
            guard rules.isDue(habit, rules.today) else { return "Repos" }
            let aim = HabitText.amount(habit, rules.aim(habit, rules.today))
            return "\(rules.amount(habit, rules.today).map { HabitText.amount(habit, $0.value) } ?? "–") / \(aim)"
        case .count:
            guard habit.isByPerson || rules.measures.isLoaded else { return nil }
            if habit.target.per == .day {
                return "\(rules.amount(habit, rules.today).map { HabitText.number($0.value) } ?? "–") / \(habit.target.times ?? 0)"
            }
            guard let total = rules.week(habit, of: rules.today) else { return "– / \(habit.target.times ?? 0) par semaine" }
            return "\(HabitText.number(total.got)) / \(HabitText.number(total.aim)) par semaine"
        }
    }
}

/// One day of the week as a dash.
private struct HabitDash: View {
    let mark: HabitMark
    let tone: Color
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 2, style: .continuous)
        ZStack(alignment: .leading) {
            switch mark {
            case .done: shape.fill(tone)
            case .part(let share):
                shape.fill(HomeTheme.track)
                GeometryReader { area in tone.frame(width: area.size.width * min(1, share)) }.clipShape(shape)
            case .missed: shape.fill(HomeTheme.rest)
            case .open: shape.strokeBorder(tone, lineWidth: 1.5)
            case .ahead, .rest, .unmeasured: shape.fill(HomeTheme.track)
            }
        }
        .frame(maxWidth: .infinity).frame(height: 5)
    }
}

/// In a window under 1 240 pt: one line of pills in the card « Aujourd’hui ».
struct HomeHabitPills: View {
    @ObservedObject var center: HabitsCenter
    @ObservedObject var rounds: RoundsCenter = .current
    let onOpen: () -> Void

    /// The counts per week have no place in one day.
    static func shown(_ rules: HabitRules) -> [Habit] { rules.book.habits.filter { $0.kind != .count && rules.isDue($0, rules.today) } }

    var body: some View {
        let rules = center.rules
        HStack(alignment: .top, spacing: 14) {
            Button(action: onOpen) { Text("Habitudes").homeText(13, .medium, HomeTheme.ink).frame(height: 26) }
                .buttonStyle(HomeRowButtonStyle(radius: 6, spread: 6)).accessibilityHint("Ouvre Habitudes")
            BlockingFlow(spacing: 8) {
                ForEach(Self.shown(rules)) { habit in pill(habit, rules) }
                ForEach(rounds.rules.due) { pill($0) }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 9).accessibilityElement(children: .contain).accessibilityIdentifier("home-habit-pills")
    }

    private func pill(_ round: Round) -> some View {
        let state = rounds.rules.look(round), circle = rounds.rules.circle(round), name = RoundText.today(round, state, rounds.rules.today)
        return Button { if state.isSimple { rounds.toggle(round.id) } else { rounds.unfolded = round.id; onOpen() } } label: {
            HStack(spacing: 6) {
                HabitCircle(fraction: state.isMet ? 1 : circle.fraction, done: state.isMet, tone: center.tone(round), size: 14, quiet: circle.quiet)
                Text(name).homeText(12, HomeTheme.active).lineLimit(1)
            }
            .padding(.leading, 7).padding(.trailing, 10).padding(.vertical, 5).frame(height: 26)
            .overlay(Capsule().strokeBorder(HomeTheme.border, lineWidth: 1)).contentShape(Capsule())
        }
        .buttonStyle(.plain).accessibilityLabel(state.isSimple ? name : "\(name), \(round.name)").accessibilityValue(state.isMet ? "Fait aujourd’hui" : "Pas encore fait aujourd’hui")
        .accessibilityHint(state.isSimple ? "Coche ou décoche" : "Ouvre Habitudes")
    }
    private func pill(_ habit: Habit, _ rules: HabitRules) -> some View {
        let state = rules.circle(habit), tone = center.tone(habit)
        return Button { if habit.isByHand { center.toggle(habit.id) } else { onOpen() } } label: {
            HStack(spacing: 6) {
                HabitCircle(fraction: state.fraction, done: state.done, tone: tone, size: 14, quiet: state.quiet)
                Text(HomeHabitsCard.title(habit, rules)).homeText(12, HomeTheme.active).lineLimit(1)
            }
            .padding(.leading, 7).padding(.trailing, 10).padding(.vertical, 5).frame(height: 26)
            .overlay(Capsule().strokeBorder(HomeTheme.border, lineWidth: 1)).contentShape(Capsule())
        }
        .buttonStyle(.plain).accessibilityLabel(HomeHabitsCard.title(habit, rules)).accessibilityValue(state.done ? "Fait aujourd’hui" : "Pas encore fait aujourd’hui")
        .accessibilityHint(habit.isByHand ? "Coche ou décoche" : "Ouvre Habitudes")
    }
}

// MARK: - Score

/// At the top of the time card: « 81 /100 ———— Ta semaine → ».
struct HomeScoreRow: View {
    let value: Int?
    let period: HomePeriod
    let onOpen: () -> Void

    static func title(_ period: HomePeriod) -> String {
        switch period {
        case .today: return "Score du jour"
        case .week: return "Score, 7 jours"
        case .month: return "Score, 28 jours"
        }
    }

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 8) {
                Circle().fill(HomeTheme.lime).frame(width: 10, height: 10)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(value.map(String.init) ?? "–").homeText(24, .semibold, tracking: -0.5, HomeTheme.strong).monospacedDigit()
                    Text("/100").homeText(14, HomeTheme.muted)
                }.fixedSize()
                HomeBar(fraction: Double(value ?? 0) / 100, height: 6).padding(.leading, 8)
                HStack(spacing: 5) {
                    Text(Self.title(period))
                    HomeIcon(path: HomeIcons.arrow, size: 11, stroke: 2.2)
                }
                .homeText(12, HomeTheme.muted).fixedSize().frame(width: 112, alignment: .leading).padding(.leading, 8)
            }.frame(height: 29)
        }
        .buttonStyle(HomeRowButtonStyle(radius: 6, spread: 6)).frame(maxWidth: 560)
        .accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton).accessibilityAction { onOpen() }
        .accessibilityLabel("\(Self.title(period)) : \(value.map { "\($0) sur 100" } ?? "pas encore de score")")
        .accessibilityHint("Ouvre le détail du score").accessibilityIdentifier("home-score")
    }
}

/// Where the score comes from: its lines for today, its days for a week or a month.
struct HomeScoreSheet: View {
    @ObservedObject var center: HabitsCenter
    let period: HomePeriod
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            BlocageSheetHeader(title: HomeScoreRow.title(period), onClose: onClose).padding(.horizontal, 24).padding(.top, 22)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(value.map(String.init) ?? "–").homeText(40, .semibold, tracking: -1.2, HomeTheme.strong).monospacedDigit()
                Text(period == .today ? "/100 jusqu’ici" : "/100 en moyenne").homeText(14, HomeTheme.muted)
            }
            .padding(.horizontal, 24).padding(.top, 16).padding(.bottom, 12).accessibilityElement(children: .combine)
            GoalongSheetScroll(cap: 400) {
                VStack(alignment: .leading, spacing: 0) {
                    if period == .today { lines } else { days }
                }
                .padding(.horizontal, 24)
            }
            Text(foot).homeText(12, HomeTheme.muted).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 24).padding(.top, 12).padding(.bottom, 22)
        }
        .frame(width: 520).background(HomeTheme.card)
        .goalongDismissOnOutsideClick(onCancel: onClose)
        .accessibilityElement(children: .contain).accessibilityIdentifier("home-score-sheet")
    }

    private var value: Int? { center.digest.value(period) }
    private var foot: String {
        if period == .today {
            return "Il repart de 0 chaque matin. Un jour que Goalong n’a pas mesuré ne compte pas."
                + (center.habits.contains(where: center.isHealth) ? " La santé est un bonus : elle n’enlève jamais de points." : "")
        }
        return value == nil ? "Le premier score vient après une journée finie avec une habitude prévue."
            : "La journée comptera une fois finie. Un jour sans habitude prévue, ou non mesuré, est laissé de côté."
    }

    @ViewBuilder private var lines: some View {
        if let score = center.digest.today {
            ForEach(Array(score.lines.enumerated()), id: \.element.id) { index, line in
                if index > 0 { HomeLine() }
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(line.name).homeText(13, .medium, HomeTheme.active).lineLimit(1)
                        if let measure = line.measure { Text(measure).homeText(12, HomeTheme.muted).monospacedDigit() }
                    }
                    Spacer(minLength: 12)
                    HomeBar(fraction: Double(line.got) / Double(max(1, line.of)), height: 6).frame(width: 120)
                    HStack(spacing: 0) {
                        Text("\(line.got)").homeText(13, .semibold, HomeTheme.ink)
                        Text(" sur \(line.of)").homeText(13, HomeTheme.muted)
                    }.lineLimit(1).fixedSize().monospacedDigit().frame(width: 92, alignment: .trailing) // « 100 sur 100 » on one line
                }
                .frame(height: 48).accessibilityElement(children: .combine)
            }
        } else { Text("Rien à compter aujourd’hui.").homeText(13, HomeTheme.soft).padding(.vertical, 12) }
    }

    private var days: some View {
        let rules = center.rules
        return ForEach(0..<period.rawValue, id: \.self) { offset in
            let day = rules.today - offset, score = offset == 0 ? center.digest.today : rules.score(day, isHealth: center.isHealth)
            if offset > 0 { HomeLine() }
            HStack(spacing: 12) {
                Text(offset == 0 ? "Aujourd’hui" : day.text("EEE d MMM")).homeText(13, HomeTheme.active)
                Spacer(minLength: 12)
                if let score {
                    HomeBar(fraction: Double(score.total) / 100, height: 6).frame(width: 120).opacity(offset == 0 ? 0.55 : 1)
                    HStack(spacing: 4) {
                        Text("\(score.total)").homeText(13, .semibold, HomeTheme.ink).monospacedDigit()
                        if offset == 0 { Text("jusqu’ici").homeText(13, HomeTheme.muted) }
                    }.frame(width: 90, alignment: .trailing)
                } else { Text("–").homeText(13, HomeTheme.muted).frame(width: 90, alignment: .trailing).accessibilityLabel("Pas de score") }
            }
            .frame(height: 43).accessibilityElement(children: .combine)
        }
    }
}
#endif
