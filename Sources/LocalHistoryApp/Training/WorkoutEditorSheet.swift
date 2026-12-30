#if os(macOS)
import SwiftUI

/// « Nouvelle séance » / « Modifier la séance »: its name, the member's own words, then the steps read in them.
@MainActor struct WorkoutEditorSheet: View {
    /// A step as it is typed: a wrong value stays in its field, in red.
    struct Draft: Identifiable, Equatable {
        var id = UUID()
        var name, sets, goal, rest: String

        init(_ step: WorkoutStep) {
            (id, name, sets) = (step.id, step.name, String(step.sets))
            goal = TrainingText.goal(step.goal, short: true)
            rest = step.restSeconds > 0 ? TrainingText.clock(step.restSeconds) : ""
        }

        var nameValue: String? { let text = name.trimmingCharacters(in: .whitespacesAndNewlines); return text.isEmpty ? nil : text }
        var setsValue: Int? { Int(sets.trimmingCharacters(in: .whitespaces)).flatMap { WorkoutStep.setsRange.contains($0) ? $0 : nil } }
        var step: WorkoutStep? {
            guard let name = nameValue, let sets = setsValue, let goal = WorkoutTextReader.goal(goal), let rest = WorkoutTextReader.rest(rest) else { return nil }
            return WorkoutStep(id: id, name: name, sets: sets, goal: goal, restSeconds: rest)
        }
    }

    private enum Part { case days, goals, words }

    let workout: Workout?
    @ObservedObject var store: TrainingStore
    let onClose: () -> Void
    @State private var name: String
    @State private var words: String
    @State private var steps: [Draft]
    @State private var days: Set<Int>
    /// Nil: the goals of the habit with this name.
    @State private var goals: [UUID]?
    @State private var openStep: UUID?
    @State private var openPart: Part?
    @State private var reading: String?
    @State private var bodyHeight: CGFloat = 0
    @FocusState private var nameFocused: Bool
    private let firstSteps: [Draft], firstDays: Set<Int>, firstGoals: [UUID]?
    private let goalRules = GoalsCenter.current.rules

    /// `words`, `openStep`, `showsDays`, `showsGoals`: the state the gallery starts in.
    init(workout: Workout?, store: TrainingStore, name: String? = nil, words: String = "", openStep: Int? = nil, showsDays: Bool = false, showsGoals: Bool = false, showsWords: Bool = false,
         onClose: @escaping () -> Void) {
        (self.workout, self.onClose) = (workout, onClose)
        _store = ObservedObject(wrappedValue: store)
        let drafts = (workout?.steps ?? WorkoutTextReader.read(words).steps).map(Draft.init), planned = workout.map { store.days(of: $0.id) } ?? []
        let chosen = workout.flatMap { store.chosenGoals($0.id) }
        (firstSteps, firstDays, firstGoals) = (drafts, planned, chosen)
        _goals = State(initialValue: chosen)
        _name = State(initialValue: name ?? workout?.name ?? "")
        _words = State(initialValue: words); _steps = State(initialValue: drafts); _days = State(initialValue: planned)
        _openStep = State(initialValue: openStep.flatMap { drafts.indices.contains($0) ? drafts[$0].id : nil })
        _openPart = State(initialValue: showsDays ? .days : showsGoals ? .goals : showsWords ? .words : nil)
    }

    private var isNew: Bool { workout == nil }
    private var cleanName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isTaken: Bool { !cleanName.isEmpty && store.isNameTaken(cleanName, except: workout?.id) }
    /// Words written but not turned into steps yet are read when the workout is saved.
    private var result: [WorkoutStep]? {
        if steps.isEmpty { let read = WorkoutTextReader.read(words); return read.steps.isEmpty || !read.missed.isEmpty ? nil : read.steps }
        let all = steps.compactMap(\.step)
        return all.count == steps.count ? all : nil
    }
    private var canSave: Bool { !cleanName.isEmpty && !isTaken && result != nil }
    private var isDirty: Bool { name != (workout?.name ?? "") || !words.isEmpty || steps != firstSteps || days != firstDays || goals != firstGoals }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Text(isNew ? "Nouvelle séance" : "Modifier la séance").homeText(17, .semibold, tracking: -0.3, HomeTheme.strong).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button(action: onClose) { HomeIcon(path: HomeIcons.close, size: 14, stroke: 2) }.buttonStyle(HomeIconButtonStyle())
                    .help("Fermer").accessibilityLabel("Fermer").accessibilityIdentifier("workout-close")
            }
            .padding(.horizontal, 24).padding(.top, 24).padding(.bottom, 16)
            ScrollView {
                fields.padding(.horizontal, 24).padding(.bottom, 20)
                    .background(GeometryReader { area in Color.clear.preference(key: WorkoutEditorHeight.self, value: area.size.height) })
            }
            // As tall as its content, never taller than the smallest window.
            .frame(height: bodyHeight == 0 ? nil : min(bodyHeight, 470)).onPreferenceChange(WorkoutEditorHeight.self) { bodyHeight = $0 }
            HomeLine()
            HStack(spacing: 8) {
                if let workout {
                    Button("Supprimer") { store.delete(workout.id); if store.notice == nil { onClose() } }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("workout-delete")
                }
                if let notice = store.notice { Text(notice).homeText(12, HomeTheme.error).lineLimit(2) }
                Spacer(minLength: 0)
                Button("Annuler", action: onClose).buttonStyle(HomeSecondaryButtonStyle(tall: true)).keyboardShortcut(.cancelAction)
                Button("Enregistrer", action: save).buttonStyle(HomeMainButtonStyle()).disabled(!canSave).keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("workout-save")
            }
            .padding(.horizontal, 24).padding(.top, 14).padding(.bottom, 18)
        }
        .frame(width: 620).fixedSize(horizontal: false, vertical: true).background(HomeTheme.card)
        .goalongDismissOnOutsideClick(isDirty: { isDirty }, onCancel: onClose)
        .onAppear { if isNew { nameFocused = true } } // own layout
        .accessibilityIdentifier("workout-editor")
    }

    private var fields: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                label("Nom").accessibilityHidden(true)
                TextField("Nom", text: $name, prompt: hint("Technique de boxe")).textFieldStyle(.plain).focused($nameFocused)
                    .onChange(of: name) { if $0.count > 60 { name = String($0.prefix(60)) } }
                    .modifier(TrainingFieldBox(error: isTaken)).accessibilityLabel("Nom").accessibilityIdentifier("workout-name")
                if isTaken { Text("Ce nom existe déjà.").homeText(12, HomeTheme.error) }
            }
            if isNew { writing("La décrire") }
            if !isNew || !steps.isEmpty { stepList }
            VStack(spacing: 0) {
                row("Jours", days.isEmpty ? "Pas encore de jour" : days.sorted().map { TrainingText.shortDays[$0 - 1] }.joined(separator: ", "), strong: true, isOpen: openPart == .days, id: "workout-days") {
                    openPart = openPart == .days ? nil : .days
                }
                if openPart == .days {
                    HStack(spacing: 6) {
                        ForEach(1...7, id: \.self) { day in
                            Button(TrainingText.shortDays[day - 1]) { days.formSymmetricDifference([day]) }.buttonStyle(TrainingPillStyle(selected: days.contains(day)))
                                .accessibilityLabel(TrainingText.longDays[day - 1]).accessibilityAddTraits(days.contains(day) ? .isSelected : [])
                                .help(taken(day) ?? TrainingText.longDays[day - 1])
                        }
                    }
                    .padding(.horizontal, 14).padding(.bottom, 14).frame(maxWidth: .infinity, alignment: .leading)
                    if let moved = days.sorted().compactMap(taken).first {
                        Text(moved).homeText(12, HomeTheme.muted).padding(.horizontal, 14).padding(.bottom, 14).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                if !goalChoices.isEmpty {
                    HomeLine()
                    goalRow
                }
                if !isNew {
                    HomeLine()
                    row("La réécrire", "Avec tes mots", strong: true, isOpen: openPart == .words, id: "workout-rewrite") { openPart = openPart == .words ? nil : .words }
                    if openPart == .words { writing("Les nouvelles étapes remplacent celles-ci").padding(.horizontal, 14).padding(.bottom, 14) }
                }
            }
            .modifier(TrainingFrame())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Goals

    private var goalChoices: [Goal] { goalRules.sorted(goalRules.book.goals.filter { $0.status == .active }) }
    private var habitGoals: [UUID] { HabitsCenter.current.goals(ofHabit: cleanName) }

    @ViewBuilder private var goalRow: some View {
        let served = WorkoutGoal.shown(chosen: goals, habit: habitGoals, rules: goalRules)
        row("Utile pour", served.isEmpty ? "Aucun objectif" : served.map(\.name).joined(separator: ", "), strong: true, isOpen: openPart == .goals, id: "workout-goals") {
            openPart = openPart == .goals ? nil : .goals
        }
        if openPart == .goals {
            VStack(alignment: .leading, spacing: 10) {
                BlockingFlow(spacing: 6) {
                    ForEach(goalChoices) { goal in
                        let on = served.contains { $0.id == goal.id }
                        Button { toggle(goal.id, on: on) } label: { Text(goal.title).lineLimit(1).frame(maxWidth: 300) }.buttonStyle(TrainingPillStyle(selected: on))
                            .help(goal.title).accessibilityLabel(goal.title).accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                if !habitGoals.isEmpty {
                    if goals == nil {
                        Text("Repris de l’habitude « \(cleanName) ».").homeText(12, HomeTheme.muted)
                    } else {
                        Button("Reprendre ceux de l’habitude") { goals = nil }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("workout-goals-habit")
                    }
                }
            }
            .padding(.horizontal, 14).padding(.bottom, 14).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    /// The first click starts from what is shown, so the goals of the habit are not lost.
    private func toggle(_ id: UUID, on: Bool) {
        var next = goals ?? habitGoals
        if on { next.removeAll { $0 == id } } else { next.append(id) }
        goals = next
    }

    /// The day has another workout: it changes hands when this one is saved.
    private func taken(_ day: Int) -> String? {
        guard let other = store.workout(weekday: day), other.id != workout?.id else { return nil }
        return "\(TrainingText.longDays[day - 1]) : remplace « \(other.name) »."
    }

    private func writing(_ title: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            label(title).accessibilityHidden(true)
            TextField(title, text: $words, prompt: hint("5 min d’échauffement, 4 x 3 min de sac de frappe avec 1 min de repos, 3 x 12 pompes"), axis: .vertical)
                .textFieldStyle(.plain).lineLimit(3...8).lineSpacing(3).modifier(TrainingFieldBox(tall: true))
                .onChange(of: words) { _ in reading = nil }.accessibilityLabel(title).accessibilityIdentifier("workout-words")
            HStack(spacing: 12) {
                Button("Créer les étapes", action: read).buttonStyle(HomeSecondaryButtonStyle())
                    .disabled(words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).accessibilityIdentifier("workout-read")
                if let reading { Text(reading).homeText(12, HomeTheme.muted).fixedSize(horizontal: false, vertical: true) }
            }
            .padding(.top, 2)
        }
    }

    // MARK: Steps

    private var stepList: some View {
        VStack(alignment: .leading, spacing: 6) {
            label("Étapes")
            if !steps.isEmpty {
                VStack(spacing: 0) {
                    ForEach($steps) { $step in
                        if step.id != steps.first?.id { HomeLine() }
                        row(step.nameValue ?? "Étape", step.step.map { TrainingText.summary($0) } ?? "À corriger", isOpen: openStep == step.id, id: "workout-step") {
                            openStep = openStep == step.id ? nil : step.id
                        }
                        if openStep == step.id { opened($step) }
                    }
                }
                .modifier(TrainingFrame())
            }
            Button("+ Ajouter une étape") {
                let new = Draft(WorkoutStep(name: "Exercice", goal: .seconds(60)))
                steps.append(new); openStep = new.id
            }
            .buttonStyle(HomeLinkButtonStyle()).accessibilityLabel("Ajouter une étape").accessibilityIdentifier("workout-add")
        }
    }

    private func opened(_ step: Binding<Draft>) -> some View {
        let value = step.wrappedValue
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                field("Étape", step.name, error: value.nameValue == nil, width: nil)
                field("Séries", step.sets, error: value.setsValue == nil, width: 64)
                field("Durée ou répétitions", step.goal, error: WorkoutTextReader.goal(value.goal) == nil, width: 124)
                field("Repos", step.rest, prompt: "Aucun", error: WorkoutTextReader.rest(value.rest) == nil, width: 84)
            }
            Button("Retirer cette étape") { steps.removeAll { $0.id == value.id }; openStep = nil }.buttonStyle(HomeLinkButtonStyle())
        }
        .padding(.horizontal, 14).padding(.bottom, 10)
    }

    private func field(_ title: String, _ text: Binding<String>, prompt: String = "", error: Bool, width: CGFloat?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            label(title).lineLimit(1).fixedSize()
            TextField(title, text: text, prompt: hint(prompt)).textFieldStyle(.plain).modifier(TrainingFieldBox(error: error)).accessibilityLabel(title)
                .accessibilityValue(error ? "\(text.wrappedValue), à corriger" : text.wrappedValue)
        }
        .frame(width: width).frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
    }

    private func row(_ title: String, _ value: String, strong: Bool = false, isOpen: Bool, id: String, toggle: @escaping () -> Void) -> some View {
        Button(action: toggle) {
            HStack(spacing: 10) {
                Text(title).homeText(13, HomeTheme.ink).lineLimit(1)
                Spacer(minLength: 12)
                Text(value).homeText(13, strong ? .medium : .regular, strong ? HomeTheme.ink : HomeTheme.muted).monospacedDigit().lineLimit(1)
                HomeIcon(path: HomeIcons.chevron, size: 14, stroke: 2).foregroundStyle(HomeTheme.faint).rotationEffect(.degrees(isOpen ? -90 : 90))
            }
            .padding(.horizontal, 14).frame(height: 42)
        }
        .buttonStyle(HomeRowButtonStyle(radius: 0)).accessibilityElement(children: .ignore).accessibilityLabel("\(title), \(value)")
        .accessibilityAddTraits(.isButton).accessibilityValue(isOpen ? "Ouvert" : "Fermé").accessibilityAction(.default, toggle).accessibilityIdentifier(id)
    }

    /// An example, paler than what the member types.
    private func hint(_ text: String) -> Text { Text(text).foregroundColor(HomeTheme.faint) }
    private func label(_ text: String) -> some View { Text(text).homeText(12, HomeTheme.muted) }

    // MARK: Actions

    private func read() {
        let found = WorkoutTextReader.read(words)
        // Nothing to read in it: what is there stays, and an example says how.
        guard !found.steps.isEmpty else { reading = "Aucune étape trouvée. Essaie « 3 x 12 pompes »."; return }
        steps = found.steps.map(Draft.init); openStep = nil
        reading = found.missed.isEmpty ? nil : "Pas compris : « \(found.missed.joined(separator: " », « ")) ». Ajoute une durée ou un nombre."
    }

    private func save() {
        guard canSave, let result else { return }
        if store.save(Workout(id: workout?.id ?? UUID(), name: cleanName, steps: result), days: days, goals: goals, now: GoalongToday.now) { onClose() }
    }
}

private struct WorkoutEditorHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// A field of the mock-up: sunken ground, one line around it, red when its value is wrong.
private struct TrainingFieldBox: ViewModifier {
    var error = false
    var tall = false
    @FocusState private var focused: Bool
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        content.font(.system(size: 13)).foregroundStyle(HomeTheme.ink).focused($focused)
            .padding(.horizontal, 11).padding(.vertical, tall ? 8 : 0).frame(height: tall ? nil : 34).frame(minHeight: tall ? 64 : nil, alignment: .topLeading)
            .background(shape.fill(HomeTheme.well)).overlay(shape.strokeBorder(error ? HomeTheme.error : focused ? HomeTheme.ink : HomeTheme.border, lineWidth: 1))
            .contentShape(shape).onTapGesture { focused = true }
    }
}

/// A frame around rows that open.
private struct TrainingFrame: ViewModifier {
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        content.clipShape(shape).overlay(shape.strokeBorder(HomeTheme.border, lineWidth: 1))
    }
}
#endif
