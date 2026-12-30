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
    var hours = "4"
    var times = "3"
    var per = Habit.Period.week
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
        if let minutes = target.minutes { hours = GoalongUIFormat.number(Double(minutes) / 60) }
        if let count = target.times { times = String(count) }
        per = target.per ?? .week
        week = target.texts ?? HabitProgram.rest
        if habit.kind == .time { exactMinutes = target.minutes }
    }
    /// « 5,4 » h is what the field can show of 325 min: untouched, the real value stays.
    private var exactMinutes: Int?
    private var shownHours: String? { exactMinutes.map { GoalongUIFormat.number(Double($0) / 60) } }

    /// « 4 », « 4,5 », « 4 h 30 », « 90 min ».
    static func minutes(_ text: String) -> Int? {
        let clean = text.lowercased().replacingOccurrences(of: "\u{00A0}", with: "").replacingOccurrences(of: " ", with: "").replacingOccurrences(of: ",", with: ".")
        let value: Double?
        if clean.hasSuffix("min"), !clean.contains("h") { value = Double(clean.dropLast(3)) } else if clean.contains("h") {
            let parts = clean.replacingOccurrences(of: "min", with: "").split(separator: "h", omittingEmptySubsequences: false)
            guard parts.count == 2, let hours = Double(parts[0]), let rest = parts[1].isEmpty ? 0 : Double(parts[1]), rest < 60 else { return nil }
            value = hours * 60 + rest
        } else { value = Double(clean).map { $0 * 60 } }
        guard let value, value.isFinite, value >= 1, value <= 1_440 else { return nil }
        return Int(value.rounded())
    }

    var cleanName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    var minutes: Int? { hours == shownHours ? exactMinutes : Self.minutes(hours) }
    var count: Int? { Int(times.trimmingCharacters(in: .whitespaces)).flatMap { (1...999).contains($0) ? $0 : nil } }

    /// Why it cannot be saved yet; nil when it can.
    var problem: String? {
        if cleanName.isEmpty { return "Donne un nom à ton habitude." }
        if kind == .time, minutes == nil { return "Écris une durée, par exemple 4 ou 4 h 30." }
        if kind == .count, count == nil { return "Écris un nombre entre 1 et 999." }
        if kind == .plan, proposal != nil { return "Termine d’abord la semaine proposée : accepte-la ou refuse-la." }
        if kind == .plan, week.allSatisfy({ HabitProgram.clean($0).isEmpty }) { return "Écris au moins une séance dans la semaine." }
        if kind == .simple || kind == .time, weekdays.isEmpty { return "Choisis au moins un jour." }
        return nil
    }

    func habit(today: HabitDay) -> Habit? {
        guard problem == nil else { return nil }
        var value = existing ?? Habit(name: cleanName, kind: kind, created: today, targets: [])
        value.name = String(cleanName.prefix(200)); value.goalIDs = goalIDs
        value.anchor = kind == .simple ? String(anchor.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200)) : ""
        value.mini = kind.isTicked ? String(mini.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60)) : ""
        let target = kind == .plan ? HabitProgram.target(week, from: today) : Habit.Target(from: today, weekdays: kind == .count ? Habit.everyDay : weekdays, minutes: kind == .time ? minutes : nil,
                                  times: kind == .count ? count : nil, per: kind == .count ? per : nil)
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
    @FocusState private var nameFocused: Bool
    @FocusState private var whenFocused: Bool
    private let first: HabitDraft
    /// « Tous les X jours » is another sheet: its tab is there only where a round can be written.
    let onRound: ((String, UUID?) -> Void)?
    let onClose: () -> Void
    static let ideas = ["Au lit à 23 h", "Marcher dehors", "Appeler quelqu’un que j’aime", "Pas de café après 14 h"]
    /// The ideas fill an empty name, or replace another idea. Beside words already written, they are only noise.
    static func showsIdeas(_ name: String) -> Bool { name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || ideas.contains(name) }

    init(draft: HabitDraft, center: HabitsCenter, onRound: ((String, UUID?) -> Void)? = nil, onClose: @escaping () -> Void) {
        _draft = State(initialValue: draft); first = draft; self.center = center; self.onRound = onRound; self.onClose = onClose
    }

    private var isDirty: Bool {
        draft.name != first.name || draft.anchor != first.anchor || draft.mini != first.mini || draft.weekdays != first.weekdays
            || draft.hours != first.hours || draft.times != first.times || draft.per != first.per || draft.goalIDs != first.goalIDs || draft.kind != first.kind
            || draft.week != first.week || draft.proposal != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            BlocageSheetHeader(title: draft.existing?.name ?? "Nouvelle habitude", onClose: onClose)
                .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 14)
            GoalongSheetScroll(cap: 520) {
                VStack(alignment: .leading, spacing: 18) {
                    if let habit = draft.existing { past(habit) } else { kinds; if draft.kind == .simple, Self.showsIdeas(draft.name) { ideas } }
                    fields
                    BlocageFoldFrame {
                        if !center.goalChoices.isEmpty { goalRow }
                        if draft.kind.isTicked {
                            if !center.goalChoices.isEmpty { HomeLine() }
                            miniRow
                            HomeLine()
                            BlocageFoldRow(title: "Validation", value: "En un clic", id: "habit-check")
                        } else {
                            if !center.goalChoices.isEmpty { HomeLine() }
                            BlocageFoldRow(title: "Compté par", value: draft.kind == .time ? "Goalong, ton temps de travail" : "Concentration", id: "habit-source")
                        }
                    }
                    if draft.kind == .count { BlocageHelp("Une séance compte à partir de 15 min de travail.") }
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
        let start = age <= 30 ? "Jour \(age) sur 30" : "30 derniers jours"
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
            // The 30 days of a young habit start with it; those of an older one end today.
            let from = age <= 30 ? habit.created : rules.today - 29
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
            if let onRound {
                BlockingFlow(spacing: 8) {
                    kindChips(fill: false)
                    BlocageChip(title: "Tous les X jours", selected: false) {
                        onRound(Self.measuredNames.values.contains(draft.name) ? "" : draft.cleanName, draft.goalIDs.first)
                        onClose()
                    }.accessibilityIdentifier("habit-kind-round")
                }
            } else { HStack(spacing: 8) { kindChips(fill: true) } }
        }
        .accessibilityElement(children: .contain).accessibilityLabel("Type d’habitude")
    }
    private func kindChips(fill: Bool) -> some View {
        ForEach(Habit.Kind.allCases.filter { $0 != .plan || center.canHaveProgram }, id: \.self) { kind in
            BlocageChip(title: Self.title(kind), selected: draft.kind == kind, fill: fill) { choose(kind) }
                .accessibilityIdentifier("habit-kind-\(kind.rawValue)")
        }
    }
    private static let measuredNames = [Habit.Kind.time: "Travail", .count: "Séances de concentration"]
    static func title(_ kind: Habit.Kind) -> String {
        switch kind {
        case .simple: return "Simple"
        case .time: return "Durée"
        case .count: return "Nombre de fois"
        case .plan: return "Programme"
        }
    }
    private func choose(_ kind: Habit.Kind) {
        // The names of the two measured types say what is measured; a name typed by hand stays.
        let names = Self.measuredNames
        if draft.name.isEmpty || names.values.contains(draft.name) { draft.name = names[kind] ?? "" }
        if kind == .time, draft.kind != .time { draft.weekdays = Habit.workDays }
        if kind == .simple, draft.kind != .simple { draft.weekdays = Habit.everyDay }
        draft.kind = kind; open = nil
    }

    private var ideas: some View {
        BlockingFlow(spacing: 6) {
            ForEach(Self.ideas, id: \.self) { idea in BlocageChip(title: idea, selected: draft.name == idea) { draft.name = idea } }
        }
        .accessibilityElement(children: .contain).accessibilityLabel("Idées")
    }

    // MARK: Fields

    private func labelled(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).homeText(12, .medium, HomeTheme.soft).accessibilityHidden(true)
            content()
        }
    }

    @ViewBuilder private var fields: some View {
        let example = [Habit.Kind.simple: "Étirements", .time: "Travail", .count: "Séances de concentration", .plan: "Plan d’entraînement"][draft.kind] ?? ""
        labelled("Habitude") {
            BlocageField(label: "Habitude", placeholder: example, text: $draft.name).accessibilityIdentifier("habit-name")
                .focused($nameFocused).takesKeyboardWhenShown($nameFocused, if: first.existing == nil && first.name.isEmpty)
        }
        switch draft.kind {
        case .simple:
            labelled("Quand") {
                BlocageField(label: "Quand", placeholder: "Après le café", text: $draft.anchor).accessibilityIdentifier("habit-when")
                    // The name was just written on the page: the next thing to say. Selected, the first key would erase it.
                    .focused($whenFocused).takesKeyboardWhenShown($whenFocused, if: first.existing == nil && !first.name.isEmpty)
            }
            labelled("Fréquence") { days([Habit.threeDays, Habit.workDays, Habit.everyDay]) }
        case .time:
            labelled("Heures par jour") {
                BlocageField(label: "Heures par jour", placeholder: "4", text: $draft.hours).frame(width: 120).accessibilityIdentifier("habit-hours")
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
        if draft.existing != nil, let habit = draft.habit(today: center.rules.today), !habit.target.sameAim(as: first.existing?.target ?? habit.target) {
            BlocageHelp("\(draft.kind == .plan ? "Le nouveau programme" : "Le nouveau but") compte à partir d’aujourd’hui. Les jours passés gardent l’ancien.")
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

    private var goalRow: some View {
        let chosen = center.goalChoices.filter { draft.goalIDs.contains($0.id) }
        return BlocageFoldRow(title: "Utile pour", value: chosen.isEmpty ? "Aucun objectif" : chosen.map(\.name).joined(separator: ", "),
                              open: open == "goals", toggle: { open = open == "goals" ? nil : "goals" }, id: "habit-goals") {
            BlockingFlow(spacing: 8) {
                ForEach(center.goalChoices) { goal in
                    let on = draft.goalIDs.contains(goal.id)
                    BlocageChip(title: goal.name, selected: on) {
                        if on { draft.goalIDs.removeAll { $0 == goal.id } } else { draft.goalIDs.append(goal.id) }
                    }
                }
            }
        }
    }

    // MARK: Foot

    private var message: String? {
        if tried, let problem = draft.problem { return problem }
        return refused ? center.refusal ?? "Goalong n’a pas pu enregistrer. Rien n’a été perdu ; réessaie." : nil
    }
    private var footer: some View {
        HStack(spacing: 8) {
            if let habit = draft.existing {
                Button("Supprimer") { if center.delete(habit.id) { onClose() } else { refused = true } }.buttonStyle(HomeLinkButtonStyle())
                    .help("Tu peux annuler juste après").accessibilityIdentifier("habit-delete")
            }
            Spacer(minLength: 0)
            Button("Annuler", action: onClose).buttonStyle(HomeSecondaryButtonStyle(tall: true)).keyboardShortcut(.cancelAction)
            Button(draft.existing == nil ? "Ajouter une habitude" : "Enregistrer", action: save)
                .buttonStyle(HomeMainButtonStyle()).keyboardShortcut(.defaultAction).accessibilityIdentifier("habit-save")
        }
    }

    private func save() {
        tried = true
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
