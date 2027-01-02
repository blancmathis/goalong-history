#if os(macOS)
import AppKit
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
    private enum Field: Hashable { case name, words, step(UUID), other(String) }

    let workout: Workout?
    @ObservedObject var store: TrainingStore
    /// « Démarrer », for a workout that exists. Nil: no button.
    let onStart: ((Workout) -> Void)?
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
    /// The steps as « Créer les étapes » wrote them: others were changed by hand.
    @State private var readSteps: [Draft]
    /// The steps that were there before the last « Créer les étapes », when some were written by hand.
    @State private var replaced: [Draft]?
    @State private var nameWasCut = false
    /// What was just opened or added, to show.
    @State private var shown: String?
    @FocusState private var field: Field?
    private let firstSteps: [Draft], firstDays: Set<Int>, firstGoals: [UUID]?
    private let goalRules = GoalsCenter.current.rules

    /// `words`, `openStep`, `showsDays`, `showsGoals`: the state the gallery starts in.
    init(workout: Workout?, store: TrainingStore, name: String? = nil, words: String = "", openStep: Int? = nil, showsDays: Bool = false, showsGoals: Bool = false, showsWords: Bool = false,
         onStart: ((Workout) -> Void)? = nil, onClose: @escaping () -> Void) {
        (self.workout, self.onStart, self.onClose) = (workout, onStart, onClose)
        _store = ObservedObject(wrappedValue: store)
        let drafts = (workout?.steps ?? WorkoutTextReader.read(words).steps).map(Draft.init), planned = workout.map { store.days(of: $0.id) } ?? []
        let chosen = workout.flatMap { store.chosenGoals($0.id) }
        (firstSteps, firstDays, firstGoals) = (drafts, planned, chosen)
        _goals = State(initialValue: chosen)
        _name = State(initialValue: name ?? workout?.name ?? "")
        _words = State(initialValue: words); _steps = State(initialValue: drafts); _readSteps = State(initialValue: workout == nil ? drafts : []); _days = State(initialValue: planned)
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
    private var canSave: Bool { !givenName.isEmpty && !isTaken && result != nil }
    /// Without a name, a new workout takes the member's own words.
    private var givenName: String {
        cleanName.isEmpty && isNew ? Self.name(from: words, steps: result ?? []) { store.isNameTaken($0, except: nil) } : cleanName
    }
    static func name(from words: String, steps: [WorkoutStep], isTaken: (String) -> Bool) -> String {
        guard !steps.isEmpty else { return "" }
        let text = words.trimmingCharacters(in: .whitespacesAndNewlines)
        var base = text.count <= 40 && !text.contains("\n") ? text.capitalizedFirst : ""
        if base.isEmpty {
            var names: [String] = []
            for step in steps where !names.contains(step.name) && (names + [step.name]).joined(separator: ", ").count <= 40 { names.append(step.name) }
            base = names.isEmpty ? String(steps[0].name.prefix(40)) : names.joined(separator: ", ")
        }
        guard isTaken(base) else { return base }
        return (2...99).map { "\(base) \($0)" }.first { !isTaken($0) } ?? ""
    }
    /// Why « Enregistrer » is grey.
    private var missing: String? {
        if canSave { return nil }
        if isTaken { return "Ce nom existe déjà." }
        if steps.isEmpty {
            if words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return isNew ? "Décris la séance, ou ajoute une étape." : "Ajoute une étape." }
            return "Il manque une durée ou un nombre, comme « Footing 5 km »."
        }
        return result == nil ? "Une étape est à corriger." : "Donne un nom à la séance."
    }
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
            ScrollViewReader { scroll in
                ScrollView {
                    fields.padding(.horizontal, 24).padding(.bottom, 20)
                        .background(GeometryReader { area in Color.clear.preference(key: WorkoutEditorHeight.self, value: area.size.height) })
                }
                // What opens under the bottom of the sheet comes into view, once it is laid out.
                .onChange(of: shown) { id in
                    guard let id else { return }
                    DispatchQueue.main.async { scroll.scrollTo(id, anchor: .bottom); shown = nil }
                }
            }
            // As tall as its content, never taller than the smallest window.
            .frame(height: bodyHeight == 0 ? nil : min(bodyHeight, 470)).onPreferenceChange(WorkoutEditorHeight.self) { bodyHeight = $0 }
            HomeLine()
            HStack(spacing: 8) {
                if let workout {
                    Button("Supprimer") { store.delete(workout.id); if store.notice == nil { onClose() } }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("workout-delete")
                    if let onStart {
                        Button(isDirty ? "Enregistrer et démarrer" : "Démarrer") { if let kept = isDirty ? save() : workout { onStart(kept) } }
                            .buttonStyle(HomeLinkButtonStyle()).disabled(isDirty && !canSave).fixedSize().accessibilityIdentifier("workout-start")
                    }
                }
                if let notice = store.notice { Text(notice).homeText(12, HomeTheme.error).lineLimit(2) } else if let missing {
                    Text(missing).homeText(12, HomeTheme.muted).lineLimit(2).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("workout-missing")
                }
                Spacer(minLength: 0)
                Button("Annuler", action: onClose).buttonStyle(HomeSecondaryButtonStyle(tall: true)).keyboardShortcut(.cancelAction)
                Button("Enregistrer") { if save() != nil { onClose() } }.buttonStyle(HomeMainButtonStyle()).disabled(!canSave).keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("workout-save")
            }
            .padding(.horizontal, 24).padding(.top, 14).padding(.bottom, 18)
        }
        .frame(width: 620).fixedSize(horizontal: false, vertical: true).background(HomeTheme.card)
        .goalongDismissOnOutsideClick(isDirty: { isDirty }, onCancel: onClose)
        .onAppear { field = isNew ? .words : .name; if !isNew { caretToEnd(of: name) } } // own layout
        // A container: without it, its identifier covers those of its buttons.
        .accessibilityElement(children: .contain).accessibilityIdentifier("workout-editor")
    }

    private var fields: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                label("Nom").accessibilityHidden(true)
                TextField("Nom", text: $name, prompt: hint(givenName.isEmpty ? "Technique de boxe" : givenName)).textFieldStyle(.plain).focused($field, equals: .name)
                    .onChange(of: name) { if $0.count > 60 { name = String($0.prefix(60)); nameWasCut = true } else if $0.count < 60 { nameWasCut = false } }
                    .modifier(TrainingFieldBox(error: isTaken)).accessibilityLabel("Nom").accessibilityIdentifier("workout-name")
                if isTaken { Text("Ce nom existe déjà.").homeText(12, HomeTheme.error) }
                if nameWasCut { Text("60 caractères au plus : la suite n’est pas gardée.").homeText(12, HomeTheme.muted) }
            }
            if isNew { writing("La décrire") }
            if !isNew || !steps.isEmpty { stepList }
            VStack(spacing: 0) {
                row("Jours", days.isEmpty ? "Pas encore de jour" : days.sorted().map { TrainingText.shortDays[$0 - 1] }.joined(separator: ", "), strong: true, isOpen: openPart == .days, id: "workout-days") {
                    openPart = openPart == .days ? nil : .days
                    if openPart != nil { shown = Self.parts }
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
                    if let moved = store.handover(days, to: workout?.id, name: givenName.isEmpty ? "cette séance" : givenName) {
                        Text(moved).fixedSize(horizontal: false, vertical: true).homeText(12, HomeTheme.muted).padding(.horizontal, 14).padding(.bottom, 14).frame(maxWidth: .infinity, alignment: .leading)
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
            .modifier(TrainingFrame()).id(Self.parts)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    private static let parts = "workout-parts", opened = "workout-opened"

    // MARK: Goals

    private var goalChoices: [Goal] { goalRules.sorted(goalRules.book.goals.filter { $0.status == .active }) }
    private var habitGoals: [UUID] { HabitsCenter.current.goals(ofHabit: givenName) }

    @ViewBuilder private var goalRow: some View {
        let served = WorkoutGoal.shown(chosen: goals, habit: habitGoals, rules: goalRules)
        row("Utile pour", served.isEmpty ? "Aucun objectif" : served.map(\.name).joined(separator: ", "), strong: true, isOpen: openPart == .goals, id: "workout-goals") {
            openPart = openPart == .goals ? nil : .goals
            if openPart != nil { shown = Self.parts }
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
                        Text("Repris de l’habitude « \(givenName) ».").homeText(12, HomeTheme.muted)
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
                .focused($field, equals: .words).textFieldStyle(.plain).lineLimit(3...8).lineSpacing(3).modifier(TrainingFieldBox(tall: true))
                .onChange(of: words) { _ in reading = nil }.accessibilityLabel(title).accessibilityIdentifier("workout-words")
            HStack(spacing: 12) {
                Button("Créer les étapes", action: read).buttonStyle(HomeSecondaryButtonStyle())
                    .disabled(words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).accessibilityIdentifier("workout-read")
                if let reading { Text(reading).homeText(12, HomeTheme.muted).fixedSize(horizontal: false, vertical: true) }
            }
            .padding(.top, 2)
            if let replaced {
                HStack(spacing: 8) {
                    Text("Ces étapes remplacent les tiennes.").homeText(12, HomeTheme.muted)
                    Button("Annuler") { steps = replaced; readSteps = []; openStep = nil; self.replaced = nil }.buttonStyle(HomeLinkButtonStyle())
                        .accessibilityLabel("Reprendre tes étapes").accessibilityIdentifier("workout-read-undo")
                }
            }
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
                        if openStep == step.id { opened($step).id(Self.opened) }
                    }
                }
                .modifier(TrainingFrame())
            }
            Button("+ Ajouter une étape") {
                let new = Draft(WorkoutStep(name: "Exercice", goal: .seconds(60)))
                steps.append(new); openStep = new.id; shown = Self.opened
                // Its name is typed at once, once its field is there; « Exercice », selected, goes with the first letter.
                DispatchQueue.main.async { field = .step(new.id) }
            }
            .buttonStyle(HomeLinkButtonStyle()).accessibilityLabel("Ajouter une étape").accessibilityIdentifier("workout-add")
        }
    }

    private func opened(_ step: Binding<Draft>) -> some View {
        let value = step.wrappedValue
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                field("Étape", step.name, error: value.nameValue == nil, width: nil, focus: .step(value.id))
                field("Séries", step.sets, error: value.setsValue == nil, width: 64)
                field("Durée ou répétitions", step.goal, error: WorkoutTextReader.goal(value.goal) == nil, width: 124)
                field("Repos", step.rest, prompt: "Aucun", error: WorkoutTextReader.rest(value.rest) == nil, width: 84)
            }
            if let expected = Self.expected(value) {
                Text(expected).homeText(12, HomeTheme.error).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("workout-step-expected")
            }
            Button("Retirer cette étape") { steps.removeAll { $0.id == value.id }; openStep = nil }.buttonStyle(HomeLinkButtonStyle())
        }
        .padding(.horizontal, 14).padding(.bottom, 10)
    }

    /// What a field in red waits for.
    static func expected(_ step: Draft) -> String? {
        let all: [String?] = [step.nameValue == nil ? "Étape : donne-lui un nom." : nil,
                              step.setsValue == nil ? "Séries : un nombre de 1 à 50, comme 4." : nil,
                              WorkoutTextReader.goal(step.goal) == nil ? "Durée ou répétitions : 1:30, 10 rép. ou 5 km." : nil,
                              WorkoutTextReader.rest(step.rest) == nil ? "Repos : 1:30, ou rien." : nil]
        let said = all.compactMap { $0 }
        return said.isEmpty ? nil : said.joined(separator: " ")
    }

    private func field(_ title: String, _ text: Binding<String>, prompt: String = "", error: Bool, width: CGFloat?, focus: Field? = nil) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            label(title).lineLimit(1).fixedSize()
            TextField(title, text: text, prompt: hint(prompt)).textFieldStyle(.plain).focused($field, equals: focus ?? .other(title)).modifier(TrainingFieldBox(error: error)).accessibilityLabel(title)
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
        // Steps written or changed by hand can come back.
        replaced = !steps.isEmpty && steps != readSteps ? steps : nil
        steps = found.steps.map(Draft.init); readSteps = steps; openStep = nil
        reading = found.missed.isEmpty ? nil : "Pas compris : « \(found.missed.joined(separator: " », « ")) ». Ajoute une durée ou un nombre."
    }

    /// The workout as it was kept; nil: nothing was written.
    private func save() -> Workout? {
        guard canSave, let result else { return nil }
        let kept = Workout(id: workout?.id ?? UUID(), name: givenName, steps: result)
        return store.save(kept, days: days, goals: goals, now: GoalongToday.now) ? kept : nil
    }

    /// macOS selects the whole text of the field it opens on: the first letter typed would erase the name.
    private func caretToEnd(of text: String) {
        Task { @MainActor in
            for _ in 0..<20 {
                let editors = NSApp.windows.compactMap { $0.firstResponder as? NSTextView }.filter { $0.isFieldEditor && $0.string == text }
                if let editor = editors.first(where: { $0.selectedRange().length > 0 }) {
                    return editor.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
                }
                try? await Task.sleep(nanoseconds: 20_000_000)
            }
        }
    }
}

private struct WorkoutEditorHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// A field of the mock-up: sunken ground, one line around it, red when its value is wrong.
struct TrainingFieldBox: ViewModifier {
    var error = false
    var tall = false
    @FocusState private var focused: Bool
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        content.font(.system(size: 13)).foregroundStyle(HomeTheme.ink).focused($focused)
            .padding(.horizontal, 11).padding(.vertical, tall ? 8 : 0).frame(height: tall ? nil : 34).frame(minHeight: tall ? 64 : nil, alignment: .topLeading)
            .background(shape.fill(HomeTheme.well)).overlay(shape.strokeBorder(error ? HomeTheme.error : focused ? HomeTheme.ink : HomeTheme.border, lineWidth: 1))
            .contentShape(shape).onTapGesture { focused = true; FieldCursor.toTheEnd() }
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
