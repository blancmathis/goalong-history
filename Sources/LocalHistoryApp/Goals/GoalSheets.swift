#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// What the person clicked before « Modifier l’objectif »: its field takes the keyboard.
enum GoalEditFocus { case nothing, measure, date }

enum GoalSheet: Identifiable {
    case move(UUID), edit(UUID, GoalEditFocus = .nothing), habit(HabitDraft), less(LessDraft)
    var id: String {
        switch self {
        case .move(let id): return "move-\(id)"
        case .edit(let id, _): return "edit-\(id)"
        case .habit(let draft): return "habit-\(draft.id)"
        case .less(let draft): return "less-\(draft.id)"
        }
    }
}

struct GoalSheetView: View {
    let sheet: GoalSheet
    let center: GoalsCenter
    var onBlocage: () -> Void = {}
    let onClose: () -> Void
    var body: some View {
        switch sheet {
        case .move(let id): if let goal = center.book.goal(id) { GoalMoveSheet(goal: goal, center: center, onClose: onClose) }
        case .edit(let id, let focus): if let goal = center.book.goal(id) { GoalEditSheet(goal: goal, center: center, focus: focus, onClose: onClose) }
        case .habit(let draft): HabitEditor(draft: draft, center: .current, onClose: onClose)
        case .less(let draft):
            LessSheet(draft: draft, less: .current, blocking: GoalsLimits.live, onUndo: { center.undo = $0 }, onBlocage: onBlocage, onClose: onClose)
        }
    }
}

/// « Déplacer « X » »: under which goal.
struct GoalMoveSheet: View {
    let goal: Goal
    let center: GoalsCenter
    let onClose: () -> Void

    var body: some View {
        let rules = center.rules, current = rules.parent(goal)?.id
        VStack(alignment: .leading, spacing: 0) {
            BlocageSheetHeader(title: "Déplacer « \(goal.title) »", onClose: onClose).padding(.horizontal, 24).padding(.top, 22)
            Text("C’est utile pour quel objectif ?").homeText(13, HomeTheme.soft).padding(.horizontal, 24).padding(.top, 6).padding(.bottom, 12)
            GoalongSheetScroll(cap: 360) {
                VStack(spacing: 0) {
                    row("Aucun autre objectif", nil, isCurrent: current == nil)
                    ForEach(rules.places(for: goal.id)) { place in
                        HomeLine()
                        row(place.title, place.id, isCurrent: current == place.id)
                    }
                }.padding(.horizontal, 24).padding(.bottom, 20)
            }
        }
        .frame(width: 440).background(HomeTheme.card)
        .goalongDismissOnOutsideClick(onCancel: onClose)
        .accessibilityElement(children: .contain).accessibilityIdentifier("goal-move-sheet")
    }

    private func row(_ title: String, _ id: UUID?, isCurrent: Bool) -> some View {
        Button { center.move(goal.id, under: id); onClose() } label: {
            HStack(spacing: 12) {
                Text(title).homeText(13, .medium, isCurrent ? HomeTheme.muted : HomeTheme.ink).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 0)
                if isCurrent { Text("Maintenant").homeText(12, HomeTheme.muted) }
            }.frame(height: 42)
        }
        .buttonStyle(HomeRowButtonStyle(radius: 6, spread: 10)).disabled(isCurrent)
        .accessibilityLabel(title).accessibilityValue(isCurrent ? "Maintenant" : "")
    }
}

/// « Modifier l’objectif »: its words, its end, what is counted.
struct GoalEditSheet: View {
    let goal: Goal
    let center: GoalsCenter
    let focus: GoalEditFocus
    let onClose: () -> Void
    @State private var title: String
    @State private var kind: Goal.Kind
    @State private var hasDate: Bool
    @State private var date: Date
    @State private var name: String
    @State private var unit: String
    @State private var target: String
    @State private var problem: String?
    @FocusState private var measureFocused: Bool
    @FocusState private var dateFocused: Bool
    /// As the sheet opened.
    private let hadDate: Bool, firstDate: HabitDay
    static let units = ["€", "%", "min"]

    init(goal: Goal, center: GoalsCenter, focus: GoalEditFocus = .nothing, onClose: @escaping () -> Void) {
        self.goal = goal; self.center = center; self.focus = focus; self.onClose = onClose
        let hadDate = Self.startsWithDate(goal, focus), firstDate = goal.due ?? GoalPhrase.after(center.today, months: 6)
        self.hadDate = hadDate; self.firstDate = firstDate
        _title = State(initialValue: goal.title); _kind = State(initialValue: goal.kind); _hasDate = State(initialValue: hadDate)
        _date = State(initialValue: firstDate.start())
        _name = State(initialValue: goal.measure?.name ?? ""); _unit = State(initialValue: goal.measure?.unit ?? "")
        _target = State(initialValue: goal.measure?.target.map { GoalEditSheet.typed($0, goal.measure?.unit ?? "") } ?? "")
    }
    /// A click on « Pas encore de date » is about the date: its field is already there.
    static func startsWithDate(_ goal: Goal, _ focus: GoalEditFocus) -> Bool { goal.due != nil || focus == .date }
    /// A target as one would type it: every figure of it, never rounded for the eye.
    static func typed(_ value: Double, _ unit: String) -> String {
        if unit == "min" { return HabitText.minutes(value) }
        return value == value.rounded() ? "\(Int(value))" : "\(value)".replacingOccurrences(of: ".", with: ",")
    }

    private var yearEnd: HabitDay { GoalPhrase.yearEnd(center.today) }
    private var endsWithYear: Bool { hasDate && HabitDay(date) == yearEnd }
    private var isDirty: Bool {
        title != goal.title || kind != goal.kind || hasDate != hadDate || (hasDate && HabitDay(date) != firstDate)
            || name != (goal.measure?.name ?? "") || unit != (goal.measure?.unit ?? "") || target != (goal.measure?.target.map { Self.typed($0, goal.measure?.unit ?? "") } ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            BlocageSheetHeader(title: "Modifier l’objectif", onClose: onClose).padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 14)
            VStack(alignment: .leading, spacing: 18) {
                labelled("Objectif") { BlocageField(label: "Objectif", placeholder: "Lire 12 livres", text: $title).accessibilityIdentifier("goal-edit-title") }
                GoalSegment(label: "Type d’objectif", values: Goal.Kind.allCases.map { ($0, $0.title) }, selected: kind, id: "goal-edit-kind") { kind = $0 }
                if kind == .finish {
                    labelled("Échéance") {
                        HStack(spacing: 12) {
                            BlocageChip(title: "Pas encore de date", selected: !hasDate) { hasDate = false }
                            BlocageChip(title: "Fin \(yearEnd.text("yyyy"))", selected: endsWithYear) { hasDate = true; date = yearEnd.start() }.accessibilityIdentifier("goal-edit-year-end")
                            BlocageChip(title: "Le", selected: hasDate && !endsWithYear) {
                                if endsWithYear { date = GoalPhrase.after(center.today, months: 6).start() }
                                hasDate = true
                            }.accessibilityLabel("À une date")
                            if hasDate {
                                DatePicker("Échéance", selection: $date, displayedComponents: .date).labelsHidden().goalongDateField().accessibilityLabel("Échéance")
                                    .accessibilityIdentifier("goal-edit-date")
                                    .focused($dateFocused).takesKeyboardWhenShown($dateFocused, if: focus == .date)
                            }
                        }
                    }
                }
                labelled("Ce que tu comptes") {
                    BlocageField(label: "Ce que tu comptes", placeholder: "Livres lus cette année", text: $name).accessibilityIdentifier("goal-edit-name")
                        .focused($measureFocused).takesKeyboardWhenShown($measureFocused, if: focus == .measure)
                }
                HStack(alignment: .top, spacing: 12) {
                    labelled(kind == .finish ? "But" : "But (si tu en as un)") { BlocageField(label: "But", placeholder: "12", text: $target).accessibilityIdentifier("goal-edit-target") }
                    labelled("Unité") {
                        HStack(spacing: 6) {
                            BlocageField(label: "Unité", placeholder: "livres", text: $unit).accessibilityIdentifier("goal-edit-unit")
                            ForEach(Self.units, id: \.self) { value in BlocageChip(title: value, selected: unit == value, height: 34) { unit = value } }
                        }
                    }
                }
                if let problem { BlocageHelp(problem, error: true).accessibilityIdentifier("goal-edit-problem") }
            }
            .padding(.horizontal, 24).padding(.bottom, 20)
            HomeLine()
            HStack(spacing: 10) {
                Spacer(minLength: 0)
                Button("Annuler", action: onClose).buttonStyle(HomeSecondaryButtonStyle(tall: true)).keyboardShortcut(.cancelAction)
                Button("Enregistrer", action: save).buttonStyle(HomeMainButtonStyle()).keyboardShortcut(.defaultAction).accessibilityIdentifier("goal-edit-save")
            }.padding(.horizontal, 24).padding(.vertical, 16)
        }
        .frame(width: 480).background(HomeTheme.card)
        .goalongDismissOnOutsideClick(isDirty: { isDirty }, onCancel: onClose)
        .accessibilityElement(children: .contain).accessibilityIdentifier("goal-edit-sheet")
    }

    private func labelled(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).homeText(12, .medium, HomeTheme.soft).accessibilityHidden(true)
            content()
        }
    }

    private func save() {
        var next = goal
        let unit = unit.trimmingCharacters(in: .whitespacesAndNewlines), typed = target.trimmingCharacters(in: .whitespacesAndNewlines)
        next.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !next.title.isEmpty else { problem = "Écris l’objectif avec tes mots."; return }
        for (label, text, limit) in [("L’objectif", title, Goal.nameLimit), ("Ce que tu comptes", name, Goal.nameLimit), ("L’unité", unit, 40)] where GoalText.over(text, limit) > 0 {
            problem = "\(label) : \(FrenchCount.count(GoalText.over(text, limit), "lettre", "lettres")) de trop. Raccourcis un peu."; return
        }
        next.kind = kind
        next.due = kind == .finish && hasDate ? HabitDay(date) : nil
        // A date behind is kept when it is not touched: the goal is late, and says it.
        if let due = next.due, due != goal.due, due <= center.today { problem = "Choisis une date après aujourd’hui."; return }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if typed.isEmpty, unit.isEmpty, name.isEmpty { next.measure = nil } else {
            var measure = goal.measure ?? Goal.Measure()
            measure.name = name; measure.unit = unit
            if typed.isEmpty { measure.target = nil } else {
                guard let value = GoalPhrase.value(typed, unit: unit) else { problem = "Écris le but en chiffres, par exemple « 12 »."; return }
                measure.target = value
            }
            next.measure = measure
        }
        if center.save(next) { onClose() } else { problem = "Goalong n’a pas pu enregistrer. Rien n’a été perdu ; réessaie." }
    }
}
#endif
