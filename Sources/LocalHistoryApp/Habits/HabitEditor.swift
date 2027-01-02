#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// What the editor holds until « Enregistrer ».
struct HabitDraft: Identifiable {
    let id = UUID()
    /// Nil: a new habit.
    let existing: Habit?
    var name: String
    var kind: Habit.Kind
    var anchor = ""
    var mini = ""
    var weekdays: [Int]
    /// « 20 min », « 4 h ».
    var hours = Self.personTime
    var times = "3"
    var per = Habit.Period.week
    /// « Compté par »: the person, or Goalong. Read for a time and a number only.
    var isByPerson = true
    /// « Tous les X jours »: a round, with its own rhythm.
    var isRound = false
    var every = "12 jours"
    static let personTime = "20 min", goalongTime = "4 h"
    var goalIDs: [UUID] = []
    /// The sessions of a programme, Monday first.
    var week = HabitProgram.rest
    /// « Proposer une semaine », while it is open.
    var proposal: ProgramProposal?
    /// After the habit was added.
    var onAdded: () -> Void = {}

    init(new name: String, goalIDs: [UUID] = [], onAdded: @escaping () -> Void = {}) {
        existing = nil; self.name = name; kind = .simple; weekdays = Habit.everyDay; self.goalIDs = goalIDs; self.onAdded = onAdded
    }
    init(_ habit: Habit) {
        let target = habit.target
        existing = habit; name = habit.name; kind = habit.kind; anchor = habit.anchor; mini = habit.mini
        weekdays = target.weekdays; goalIDs = habit.goalIDs
        isByPerson = target.by == .person
        if let minutes = target.minutes { hours = Self.written(minutes) }
        if let count = target.times { times = String(count) }
        per = target.per ?? .week
        week = target.texts ?? HabitProgram.rest
        if habit.kind == .time { exactMinutes = target.minutes }
    }
    /// Untouched, the field keeps the real value.
    private var exactMinutes: Int?
    private var shownHours: String? { exactMinutes.map(Self.written) }

    /// « 20 min », « 90 min », then « 2 h », « 4 h 30 ».
    static func written(_ minutes: Int) -> String {
        minutes < 120 ? "\(minutes) min" : minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(String(format: "%02d", minutes % 60))"
    }

    /// « 4 h », « 4,5 h », « 4 h 30 », « 90 min ». A number alone is hours (`bare` 60), or minutes (1) when the person counts.
    static func minutes(_ text: String, bare: Double = 60) -> Int? {
        let clean = text.lowercased().replacingOccurrences(of: "minutes", with: "min").replacingOccurrences(of: "minute", with: "min")
            .replacingOccurrences(of: "heures", with: "h").replacingOccurrences(of: "heure", with: "h").replacingOccurrences(of: "\u{00A0}", with: "").replacingOccurrences(of: " ", with: "").replacingOccurrences(of: ",", with: ".")
        let value: Double?
        if clean.hasSuffix("min"), !clean.contains("h") { value = Double(clean.dropLast(3)) } else if clean.contains("h") {
            let parts = clean.replacingOccurrences(of: "min", with: "").split(separator: "h", omittingEmptySubsequences: false)
            guard parts.count == 2, let hours = Double(parts[0]), let rest = parts[1].isEmpty ? 0 : Double(parts[1]), rest < 60 else { return nil }
            value = hours * 60 + rest
        } else { value = Double(clean).map { $0 * bare } }
        guard let value, value.isFinite, value >= 1, value <= 1_440 else { return nil }
        return Int(value.rounded())
    }

    var cleanName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    var minutes: Int? { hours == shownHours ? exactMinutes : Self.minutes(hours, bare: isByPerson ? 1 : 60) }
    var days: Int? { RoundPhrase.days(every).flatMap { Round.rhythms.contains($0) ? $0 : nil } }
    /// The person adds to it, day after day.
    var hasPersonCount: Bool { (kind == .time || kind == .count) && isByPerson }
    var count: Int? { Int(times.trimmingCharacters(in: .whitespaces)).flatMap { (1...999).contains($0) ? $0 : nil } }

    /// Why it cannot be saved yet; nil when it can.
    var problem: String? {
        if cleanName.isEmpty { return "Donne un nom à ton habitude." }
        // Nothing is ever cut: it says how much to take out. A longer name written before stays.
        if cleanName.count > Habit.nameLimit, cleanName != existing?.name { return "Nom : " + GoalText.tooLong(cleanName.count - Habit.nameLimit) }
        if isRound { return days == nil ? "Écris un nombre de jours entre \(Round.rhythms.lowerBound) et \(Round.rhythms.upperBound)." : nil }
        if kind == .simple || hasPersonCount, GoalText.over(anchor, 200) > 0 { return "Quand : " + GoalText.tooLong(GoalText.over(anchor, 200)) }
        if kind.isTicked, GoalText.over(mini, 60) > 0 { return "Plan B : " + GoalText.tooLong(GoalText.over(mini, 60)) }
        if kind == .time, minutes == nil { return isByPerson ? "Écris une durée, par exemple 20 min ou 1 h 30." : "Écris une durée, par exemple 4 h ou 4 h 30." }
        if kind == .count, count == nil { return "Écris un nombre entre 1 et 999." }
        if kind == .plan, proposal != nil { return "Termine d’abord la semaine proposée : accepte-la ou refuse-la." }
        if kind == .plan, week.allSatisfy({ HabitProgram.clean($0).isEmpty }) { return "Écris au moins une séance dans la semaine." }
        if kind == .plan, let long = HabitProgram.tooLong(week) { return long }
        if kind == .simple || kind == .time, weekdays.isEmpty { return "Choisis au moins un jour." }
        return nil
    }

    func habit(today: HabitDay) -> Habit? {
        guard !isRound, problem == nil else { return nil }
        var value = existing ?? Habit(name: cleanName, kind: kind, created: today, targets: [])
        value.name = cleanName; value.goalIDs = goalIDs
        value.anchor = kind == .simple || (kind == .time && isByPerson) ? anchor.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        value.mini = kind.isTicked ? mini.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        let target = kind == .plan ? HabitProgram.target(week, from: today) : Habit.Target(from: today, weekdays: kind == .count ? Habit.everyDay : weekdays, minutes: kind == .time ? minutes : nil,
                                  times: kind == .count ? count : nil, per: kind == .count ? per : nil, by: hasPersonCount ? .person : nil)
        if existing == nil { value.targets = [target] } else { value.aim(target) }
        return value
    }
}

/// The sheet of a habit, new or not. Nothing changes before its button.
struct HabitEditor: View {
    @State private var draft: HabitDraft
    @State private var open: String?
    @State private var tried = false
    @ObservedObject var center: HabitsCenter
    @State private var refused = false
    /// « Voir la semaine » was clicked.
    @State private var triedProposal = false
    @FocusState private var nameFocused: Bool
    @FocusState private var whenFocused: Bool
    private let first: HabitDraft
    /// « Tous les X jours »: its tab is there only where a round can be written. False: not saved.
    let onRound: ((Round) -> Bool)?
    let onClose: () -> Void
    static let ideas = ["Au lit à 23 h", "Marcher dehors", "Appeler quelqu’un que j’aime", "Pas de café après 14 h"]
    /// The ideas fill an empty name, or replace another idea. Beside words already written, they are only noise.
    static func showsIdeas(_ name: String) -> Bool { name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || ideas.contains(name) }

    init(draft: HabitDraft, center: HabitsCenter, onRound: ((Round) -> Bool)? = nil, onClose: @escaping () -> Void) {
        _draft = State(initialValue: draft); first = draft; self.center = center; self.onRound = onRound; self.onClose = onClose
    }

    private var isDirty: Bool {
        draft.name != first.name || draft.anchor != first.anchor || draft.mini != first.mini || draft.weekdays != first.weekdays
            || draft.hours != first.hours || draft.times != first.times || draft.per != first.per || draft.goalIDs != first.goalIDs || draft.kind != first.kind
            || draft.isByPerson != first.isByPerson || draft.isRound != first.isRound || draft.every != first.every || draft.week != first.week || draft.proposal != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            BlocageSheetHeader(title: draft.existing?.name ?? "Nouvelle habitude", onClose: onClose)
                .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 14)
            GoalongSheetScroll(cap: 520) {
                VStack(alignment: .leading, spacing: 18) {
                    if let habit = draft.existing { past(habit) } else { labelled("Type") { kinds }; if draft.kind == .simple, !draft.isRound, Self.showsIdeas(draft.name) { labelled("Exemples") { ideas } } }
                    fields
                    if !draft.isRound || !center.goalChoices.isEmpty {
                        BlocageFoldFrame {
                            if !center.goalChoices.isEmpty { goalRow }
                            if !draft.isRound {
                                if !center.goalChoices.isEmpty { HomeLine() }
                                if draft.kind.isTicked { miniRow } else { counterRow }
                            }
                        }
                    }
                    if let habit = draft.existing { UntilRuleLinks(kind: .habit, id: habit.id, waits: isDirty, onClose: onClose) }
                }
                .padding(.horizontal, 24).padding(.bottom, 20)
            }
            HomeLine()
            // Beside the button, out of what scrolls: a refusal is seen where the click was.
            if let message { BlocageHelp(message, error: true).accessibilityIdentifier("habit-problem").padding(.horizontal, 24).padding(.top, 14) }
            footer.padding(.horizontal, 24).padding(.vertical, 16)
        }
        .frame(width: 480).background(HomeTheme.card)
        .goalongDismissOnOutsideClick(isDirty: { isDirty }, onCancel: onClose)
        .accessibilityElement(children: .contain).accessibilityIdentifier("habit-editor")
    }

    // MARK: Head

    private func past(_ habit: Habit) -> some View {
        let rules = center.rules, age = rules.today - habit.created + 1, tone = center.tone(habit)
        // A young habit says when it began: the squares before it are empty, and they are not misses.
        let start = age > 30 ? "30 derniers jours" : age == 1 ? "30 derniers jours · commencée aujourd’hui" : "30 derniers jours · commencée le \(habit.created.text("d MMMM"))"
        var figures: [String] = []
        if let total = rules.week(habit, of: rules.today) {
            let text = HabitText.figures(habit, total)
            figures.append("\(text.got) / \(text.of) cette semaine")
        }
        if let streak = rules.streak(habit).flatMap(HabitText.streak) { figures.append(streak) }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Text(start).homeText(12, HomeTheme.muted)
                Spacer(minLength: 0)
                Text(figures.joined(separator: " · ")).homeText(12, .medium, HomeTheme.ink).monospacedDigit()
            }
            let from = rules.today - 29
            HStack(spacing: 3) {
                ForEach(0..<30, id: \.self) { offset in
                    HabitSquare(mark: rules.mark(habit, from + offset), isToday: from + offset == rules.today, tone: tone)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(FrenchCount.count((0..<30).filter { rules.mark(habit, from + $0) == .done }.count, "jour fait", "jours faits") + " sur 30")
        }
    }

    @ViewBuilder private var kinds: some View {
        Group {
            if onRound != nil {
                BlockingFlow(spacing: 8) {
                    kindChips(fill: false)
                    BlocageChip(title: "Tous les X jours", selected: draft.isRound) {
                        if Self.measuredNames.values.contains(draft.name) { draft.name = "" }
                        draft.isRound = true; draft.proposal = nil; draft.goalIDs = Array(draft.goalIDs.prefix(1)); open = nil
                    }.accessibilityIdentifier("habit-kind-round")
                }
            } else { HStack(spacing: 8) { kindChips(fill: true) } }
        }
        .accessibilityElement(children: .contain).accessibilityLabel("Type d’habitude")
    }
    private func kindChips(fill: Bool) -> some View {
        ForEach(Habit.Kind.allCases.filter { $0 != .plan || center.canHaveProgram }, id: \.self) { kind in
            BlocageChip(title: Self.title(kind), selected: !draft.isRound && draft.kind == kind, fill: fill) { choose(kind) }
                .accessibilityIdentifier("habit-kind-\(kind.rawValue)")
        }
    }
    private static let measuredNames = [Habit.Kind.time: "Travail", .count: "Séances de concentration"]
    static func title(_ kind: Habit.Kind) -> String {
        switch kind {
        case .simple: return "Simple"
        case .time: return "Durée"
        case .count: return "Nombre"
        case .plan: return "Programme"
        }
    }
    private func choose(_ kind: Habit.Kind) {
        // The names of the two measured types say what is measured; a name typed by hand stays.
        let names = Self.measuredNames
        if names.values.contains(draft.name) || (draft.name.isEmpty && !draft.isByPerson) { draft.name = draft.isByPerson ? "" : names[kind] ?? "" }
        if !draft.isByPerson {
            if kind == .time, draft.kind != .time { draft.weekdays = Habit.workDays }
            if kind == .simple, draft.kind != .simple { draft.weekdays = Habit.everyDay }
        }
        draft.kind = kind; draft.isRound = false; open = nil
    }
    /// Goalong counts the work of a working day; the person, what they want, every day. What was typed by hand stays.
    private func count(byPerson: Bool) {
        guard draft.isByPerson != byPerson else { return }
        draft.isByPerson = byPerson
        guard draft.existing == nil else { return }
        if byPerson { if Self.measuredNames.values.contains(draft.name) { draft.name = "" } } else if draft.cleanName.isEmpty { draft.name = Self.measuredNames[draft.kind] ?? "" }
        guard draft.kind == .time else { return }
        if draft.hours == (byPerson ? HabitDraft.goalongTime : HabitDraft.personTime) { draft.hours = byPerson ? HabitDraft.personTime : HabitDraft.goalongTime }
        if draft.weekdays == (byPerson ? Habit.workDays : Habit.everyDay) { draft.weekdays = byPerson ? Habit.everyDay : Habit.workDays }
    }

    private var ideas: some View {
        // Plain words: they fill the name, they are not a choice like the types over them.
        BlockingFlow(spacing: 12) {
            ForEach(Self.ideas, id: \.self) { idea in
                Button(idea) { draft.name = idea }.buttonStyle(HomeLinkButtonStyle()).accessibilityAddTraits(draft.name == idea ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain).accessibilityLabel("Exemples")
    }

    // MARK: Fields

    private func labelled(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).homeText(12, .medium, HomeTheme.soft).accessibilityHidden(true)
            content()
        }
    }

    @ViewBuilder private var fields: some View {
        let example = draft.isRound ? "Sortir une app" : [Habit.Kind.simple: "Étirements", .time: draft.isByPerson ? "Lire" : "Travail", .count: draft.isByPerson ? "Courir" : "Séances de concentration", .plan: "Plan d’entraînement"][draft.kind] ?? ""
        labelled("Habitude") {
            BlocageField(label: "Habitude", placeholder: example, text: $draft.name).accessibilityIdentifier("habit-name")
                .focused($nameFocused).takesKeyboardWhenShown($nameFocused, if: first.existing == nil && first.name.isEmpty)
        }
        if draft.isRound {
            labelled("Tous les") {
                BlocageField(label: "Tous les", placeholder: "12 jours", text: $draft.every).frame(width: 120).accessibilityIdentifier("habit-every")
            }
            BlocageHelp("Une chose à refaire : le compte repart à chaque fois. Ses étapes s’écrivent ensuite sur la page.")
        } else { kindFields }
        if draft.existing != nil, let habit = draft.habit(today: center.rules.today), !habit.target.sameAim(as: first.existing?.target ?? habit.target) {
            BlocageHelp("\(draft.kind == .plan ? "Le nouveau programme" : "Le nouveau but") compte à partir d’aujourd’hui. Les jours passés gardent l’ancien.")
        }
    }
    @ViewBuilder private var kindFields: some View {
        switch draft.kind {
        case .simple:
            labelled("Quand") {
                BlocageField(label: "Quand", placeholder: "Après le café", text: $draft.anchor).accessibilityIdentifier("habit-when")
                    // The name was just written on the page: the next thing to say. Selected, the first key would erase it.
                    .focused($whenFocused).takesKeyboardWhenShown($whenFocused, if: first.existing == nil && !first.name.isEmpty)
            }
            labelled("Fréquence") { days([Habit.threeDays, Habit.workDays, Habit.everyDay]) }
        case .time:
            labelled("Durée par jour") {
                HStack(spacing: 10) {
                    BlocageField(label: "Durée par jour", placeholder: draft.isByPerson ? HabitDraft.personTime : HabitDraft.goalongTime, text: $draft.hours)
                        .frame(width: 120).accessibilityIdentifier("habit-hours")
                    // A number alone: said how it is read.
                    if Int(draft.hours.trimmingCharacters(in: .whitespaces)) != nil, let minutes = draft.minutes { Text("= \(HabitDraft.written(minutes))").homeText(12, HomeTheme.muted) }
                }
            }
            if draft.isByPerson {
                labelled("Quand") { BlocageField(label: "Quand", placeholder: "Le soir", text: $draft.anchor).accessibilityIdentifier("habit-when") }
            }
            labelled("Jours") { days([Habit.workDays, Habit.everyDay]) }
        case .count:
            HStack(alignment: .top, spacing: 20) {
                labelled("Combien") {
                    BlocageField(label: "Combien", placeholder: "3", text: $draft.times).frame(width: 120).accessibilityIdentifier("habit-times")
                }
                labelled("Par") {
                    HStack(spacing: 8) {
                        BlocageChip(title: "Jour", selected: draft.per == .day, height: 34) { draft.per = .day }
                        BlocageChip(title: "Semaine", selected: draft.per == .week, height: 34) { draft.per = .week }
                    }
                }
            }
        case .plan: ProgramWeekFields(week: $draft.week, proposal: $draft.proposal, today: center.rules.today)
        }
    }

    private func days(_ choices: [[Int]]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            BlockingFlow(spacing: 8) {
                ForEach(choices, id: \.self) { value in
                    BlocageChip(title: HabitText.days(value), selected: draft.weekdays == value) { draft.weekdays = value }
                }
            }
            HStack(spacing: 6) {
                ForEach(1...7, id: \.self) { day in
                    let on = draft.weekdays.contains(day)
                    Button { draft.weekdays = on ? draft.weekdays.filter { $0 != day } : (draft.weekdays + [day]).sorted() } label: {
                        Text(HabitDay.letters[day - 1]).homeText(12, .medium, on ? HomeTheme.onInk : HomeTheme.ink).frame(width: 30, height: 28)
                            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(on ? HomeTheme.ink : HomeTheme.card))
                            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(on ? HomeTheme.ink : HomeTheme.border, lineWidth: 1))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityLabel(HabitDay(number: 3 + day).text("EEEE")).accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
    }

    private var miniRow: some View {
        BlocageFoldRow(title: "Si je ne peux pas, je fais", value: draft.mini.isEmpty ? "Rien" : draft.mini, open: open == "mini",
                       toggle: { open = open == "mini" ? nil : "mini" }, id: "habit-mini") {
            HStack(spacing: 8) {
                ForEach(["", "2 min", "5 min"], id: \.self) { value in
                    BlocageChip(title: value.isEmpty ? "Rien" : value, selected: draft.mini == value) { draft.mini = value }
                }
                BlocageField(label: "Plan B", placeholder: "un seul étirement", text: $draft.mini)
            }
            BlocageHelp("Le plan B compte comme fait : c’est la même coche.")
        }
    }

    private var counterRow: some View {
        let isTime = draft.kind == .time
        return BlocageFoldRow(title: "Compté par", value: draft.isByPerson ? "Toi" : isTime ? "Goalong, ton temps de travail" : "Goalong, tes séances", open: open == "counter",
                              toggle: { open = open == "counter" ? nil : "counter" }, id: "habit-source") {
            HStack(spacing: 8) {
                BlocageChip(title: "Toi", selected: draft.isByPerson) { count(byPerson: true) }.accessibilityIdentifier("habit-by-person")
                BlocageChip(title: "Goalong", selected: !draft.isByPerson) { count(byPerson: false) }.accessibilityIdentifier("habit-by-goalong")
            }
            BlocageHelp(draft.isByPerson ? (isTime ? "Tu ajoutes tes minutes d’un clic, sur la ligne de l’habitude." : "Tu ajoutes chaque fois d’un clic, sur la ligne de l’habitude.")
                : isTime ? "Goalong mesure ton temps de travail sur ce Mac." : "Goalong compte tes séances de concentration, à partir de 15 min de travail.")
        }
    }

    private var goalRow: some View {
        let chosen = center.goalChoices.filter { draft.goalIDs.contains($0.id) }
        return BlocageFoldRow(title: "Utile pour", value: chosen.isEmpty ? "Aucun objectif" : chosen.map(\.name).joined(separator: ", "),
                              open: open == "goals", toggle: { open = open == "goals" ? nil : "goals" }, id: "habit-goals") {
            BlockingFlow(spacing: 8) {
                ForEach(center.goalChoices) { goal in
                    let on = draft.goalIDs.contains(goal.id)
                    BlocageChip(title: goal.name, selected: on) {
                        // A round serves one goal.
                        if on { draft.goalIDs.removeAll { $0 == goal.id } } else if draft.isRound { draft.goalIDs = [goal.id] } else { draft.goalIDs.append(goal.id) }
                    }
                }
            }
        }
    }

    // MARK: Foot

    private var message: String? {
        if let proposal = draft.proposal, draft.kind == .plan { return triedProposal ? proposal.problem : nil }
        if tried, let problem = draft.problem { return problem }
        return refused ? center.refusal ?? "Goalong n’a pas pu enregistrer. Rien n’a été perdu ; réessaie." : nil
    }
    @ViewBuilder private var footer: some View {
        if draft.kind == .plan, !draft.isRound, draft.proposal != nil {
            ProgramProposalFooter(week: $draft.week, proposal: $draft.proposal, tried: $triedProposal)
        } else { mainFooter }
    }
    private var mainFooter: some View {
        HStack(spacing: 8) {
            if let habit = draft.existing {
                Button("Supprimer") { if center.delete(habit.id) { onClose() } else { refused = true } }.buttonStyle(HomeLinkButtonStyle())
                    .help("Tu peux annuler juste après").accessibilityIdentifier("habit-delete")
            }
            Spacer(minLength: 0)
            Button("Annuler", action: onClose).buttonStyle(HomeSecondaryButtonStyle(tall: true)).keyboardShortcut(.cancelAction)
            Button(draft.existing != nil ? "Enregistrer" : draft.isRound ? "Ajouter" : "Ajouter une habitude", action: save)
                .buttonStyle(HomeMainButtonStyle()).keyboardShortcut(.defaultAction).accessibilityIdentifier("habit-save")
        }
    }

    private func save() {
        tried = true
        if draft.isRound {
            guard draft.problem == nil, let every = draft.days, let onRound else { return }
            var round = Round(name: draft.cleanName, every: every, start: center.rules.today)
            round.goalID = draft.goalIDs.first
            refused = !onRound(round)
            guard !refused else { return }
            draft.onAdded()
            onClose()
            return
        }
        guard let habit = draft.habit(today: center.rules.today) else { return }
        refused = !center.save(habit)
        guard !refused else { return }
        draft.onAdded()
        onClose()
    }
}

/// One of the 30 little days of the editor.
private struct HabitSquare: View {
    let mark: HabitMark
    let isToday: Bool
    let tone: Color
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 3, style: .continuous)
        ZStack {
            switch mark {
            case .done: shape.fill(tone)
            case .part(let share): shape.fill(HomeTheme.track); shape.fill(tone.opacity(max(0.3, share * 0.8)))
            case .missed: shape.strokeBorder(HomeTheme.lineMark, style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
            case .ahead, .open: shape.strokeBorder(tone, lineWidth: 1)
            case .rest, .unmeasured: shape.fill(HomeTheme.track)
            }
        }
        .frame(maxWidth: .infinity).frame(height: 11.5)
        .overlay { if isToday { RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(HomeTheme.ink, lineWidth: 1).padding(-2) } }
    }
}

#endif
