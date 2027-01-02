#if os(macOS)
import Combine
import Foundation
import LocalHistoryCore

/// The goals of the person and their file. One for the whole app.
@MainActor final class GoalsCenter: ObservableObject {
    static let shared = GoalsCenter(store: .standard(folder: "Goals", name: "goals"), habits: .shared)
    /// Read by every view: the gallery puts its own here.
    static var current: GoalsCenter {
        #if DEBUG
        if let gallery { return gallery }
        #endif
        return shared
    }
    #if DEBUG
    static var gallery: GoalsCenter?
    #endif

    @Published private(set) var rules: GoalRules
    /// The file was damaged, or cannot be written: said at the top of the page.
    @Published private(set) var notice: String?
    @Published var undo: PageUndo?
    /// The goal whose page is open; nil, the list.
    @Published var opened: UUID?
    /// The goal just added: its line asks where the person stands today.
    @Published var asking: UUID?
    /// True while the file belongs to a later version, or could not be read: nothing is written.
    private(set) var isReadOnly = false

    var book: GoalBook { rules.book }
    /// Which time of the Journal counts for them, in a file beside theirs.
    let time: GoalTimeCenter
    /// What is being written in their fields, in a file beside theirs.
    let drafts: GoalDrafts
    private let store: PageFileStore<GoalBook>
    /// Told the names and the sides of the goals.
    private weak var habits: HabitsCenter?
    private let clock: () -> Date
    var today: HabitDay { HabitDay(clock()) }

    init(store: PageFileStore<GoalBook>, habits: HabitsCenter? = nil, clock: @escaping () -> Date = { GoalongToday.now }) {
        self.store = store; self.habits = habits; self.clock = clock
        time = GoalTimeCenter(store: PageFileStore(directory: store.directory, name: "goal-time"), clock: clock)
        drafts = GoalDrafts(store: PageFileStore(directory: store.directory, name: "goals-draft"))
        var book = GoalBook()
        do {
            let loaded = try store.load()
            book = loaded.book
            switch loaded.origin {
            case .file, .none: break
            case .previous: notice = "Le fichier de tes objectifs était abîmé. Voici la copie d’avant ; l’autre est gardée à côté."
            case .lost: notice = "Le fichier de tes objectifs était abîmé. Il est gardé à côté, et la page repart de zéro."
            }
        } catch {
            isReadOnly = true
            notice = error as? PageFileStore<GoalBook>.Failure == .newer
                ? "Tes objectifs ont été écrits par une version plus récente de Goalong. Mets Goalong à jour pour les voir."
                : "Goalong n’a pas pu lire tes objectifs. Le fichier n’a pas été touché."
        }
        rules = GoalRules(book: book, today: HabitDay(clock()))
        tellHabits()
        time.follow(book.goals)
    }

    /// Midnight has passed.
    func refresh() { if rules.today != today { rules = GoalRules(book: book, today: today) } }

    private func tellHabits() {
        guard let habits else { return }
        let choices = book.goals.filter { $0.status == .active }.map { HabitsCenter.GoalChoice(id: $0.id, name: $0.title) }
        if habits.goalChoices != choices { habits.goalChoices = choices }
        habits.healthGoals = Set(book.goals.filter { rules.side($0) == .health }.map(\.id))
    }

    // MARK: Writing

    /// False: nothing was saved, and the page says it.
    @discardableResult func change(_ edit: (inout GoalBook) -> Void) -> Bool {
        guard !isReadOnly else { return false }
        var next = book
        edit(&next)
        guard next != book else { return true }
        do { try store.save(next) } catch {
            notice = "Goalong n’a pas pu enregistrer ce changement. Rien n’a été perdu ; réessaie."
            return false
        }
        if notice?.hasPrefix("Goalong n’a pas pu enregistrer") == true { notice = nil }
        rules = GoalRules(book: next, today: today)
        tellHabits()
        time.follow(next.goals)
        return true
    }

    /// A change with its line at the bottom: « Annuler » puts back the goals it touched, and only them.
    private func act(_ text: String, _ edit: (inout GoalBook) -> Void) {
        let before = book.goals
        guard change(edit) else { return }
        let touched = before.filter { book.goal($0.id) != $0 }
        guard !touched.isEmpty else { return }
        undo = PageUndo(text: text) { [weak self] in
            self?.change { book in for goal in touched { book.update(goal.id) { $0 = goal } } }
        }
    }

    struct Entry { let title: String, phrase: GoalPhrase, side: GoalSide }
    /// Nil: no words, or too many. Nothing is ever cut.
    private func make(_ entry: Entry, under parent: UUID?) -> Goal? {
        let title = entry.title.trimmingCharacters(in: .whitespacesAndNewlines), phrase = entry.phrase
        guard !title.isEmpty, title.count <= Goal.nameLimit else { return nil }
        return Goal(id: UUID(), title: title.prefix(1).uppercased() + title.dropFirst(), side: entry.side, parentID: parent, kind: phrase.kind,
                    due: phrase.kind == .finish ? phrase.due : nil, created: today, measure: phrase.measure)
    }
    /// All of them or none. « Annuler » takes them away again.
    func add(_ entries: [Entry], under parent: UUID? = nil) -> Bool {
        let goals = entries.compactMap { make($0, under: parent) }, ids = goals.map(\.id)
        guard !goals.isEmpty, goals.count == entries.count, change({ $0.goals += goals }) else { return false }
        undo = PageUndo(text: FrenchCount.count(goals.count, "objectif ajouté.", "objectifs ajoutés.")) { [weak self] in
            self?.change { book in for id in ids { self?.close(id, .dropped, &book) } }
        }
        return true
    }
    @discardableResult func add(_ title: String, _ phrase: GoalPhrase = GoalPhrase(), side: GoalSide = .time, under parent: UUID? = nil) -> UUID? {
        guard let goal = make(Entry(title: title, phrase: phrase, side: side), under: parent), change({ $0.goals.append(goal) }) else { return nil }
        if goal.measure != nil { asking = goal.id }
        return goal.id
    }
    func set(_ id: UUID, value: Double) { change { $0.set(id, value, on: today) } }
    /// From the sheet « Modifier ».
    @discardableResult func save(_ goal: Goal) -> Bool { change { $0.update(goal.id) { $0 = goal } } }

    func finish(_ id: UUID) {
        guard let goal = book.goal(id) else { return }
        act("« \(goal.title) » : c’est fait. Bravo.") { self.close(id, .finished, &$0) }
    }
    func drop(_ id: UUID) {
        guard let goal = book.goal(id) else { return }
        act("« \(goal.title) » : supprimé.") { self.close(id, .dropped, &$0) }
    }
    /// With everything under it.
    func pause(_ id: UUID) {
        guard let goal = book.goal(id) else { return }
        let under = rules.descendants(id)
        let text = under.isEmpty ? "« \(goal.title) » est en pause."
            : "« \(goal.title) » est en pause, avec \(under.count == 1 ? "son sous-objectif" : "ses \(under.count) sous-objectifs")."
        act(text) { book in
            for goal in under { book.update(goal.id) { $0.status = .paused; $0.closed = self.today } }
            self.close(id, .paused, &book)
        }
    }
    func resume(_ id: UUID) {
        guard let goal = book.goal(id) else { return }
        let under = rules.descendants(id, .paused)
        act("« \(goal.title) » est repris.") { book in
            for id in [id] + under.map(\.id) { book.update(id) { $0.status = .active; $0.closed = nil } }
        }
    }
    /// The goals under it stand by themselves then: each keeps the side it had.
    private func close(_ id: UUID, _ status: Goal.Status, _ book: inout GoalBook) {
        guard let goal = book.goal(id) else { return }
        let side = rules.side(goal)
        for child in rules.descendants(id) { book.update(child.id) { $0.side = side } }
        book.update(id) { $0.status = status; $0.side = side; $0.closed = self.today }
    }

    func move(_ id: UUID, under parent: UUID?) {
        guard let goal = book.goal(id), rules.parent(goal)?.id != parent else { return }
        let name = parent.flatMap(book.goal)?.title, side = rules.side(goal)
        act(name.map { "« \(goal.title) » sert maintenant « \($0) »." } ?? "« \(goal.title) » est maintenant un grand objectif.") { book in
            book.update(id) { $0.parentID = parent; $0.side = side }
        }
    }
    func count(_ id: UUID, as side: GoalSide) {
        guard let goal = book.goal(id), goal.side != side else { return }
        act(side == .time ? "« \(goal.title) » compte maintenant comme temps d’objectif." : "« \(goal.title) » compte maintenant pour la santé.") { book in
            book.update(id) { $0.side = side }
        }
    }
    /// Nothing more from Otto today.
    func quiet() { change { $0.quiet = self.today } }

    // MARK: Actions

    @discardableResult func addAction(_ title: String, to goal: UUID) -> Bool { addActions([title], to: goal) }
    /// All of them or none. False: no words, or too many.
    func addActions(_ titles: [String], to goal: UUID) -> Bool {
        let titles = titles.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard !titles.isEmpty, titles.allSatisfy({ !$0.isEmpty && $0.count <= Goal.nameLimit }) else { return false }
        return change { $0.actions += titles.map { GoalAction(id: UUID(), goalID: goal, title: $0) } }
    }
    func toggleAction(_ id: UUID) {
        change { book in
            guard let index = book.actions.firstIndex(where: { $0.id == id }) else { return }
            book.actions[index].done = book.actions[index].done == nil ? self.today : nil
        }
    }
    func deleteAction(_ id: UUID) {
        guard let index = book.actions.firstIndex(where: { $0.id == id }) else { return }
        let action = book.actions[index]
        guard change({ $0.actions.remove(at: index) }) else { return }
        undo = PageUndo(text: "« \(action.title) » : supprimée.") { [weak self] in
            self?.change { book in
                guard !book.actions.contains(where: { $0.id == id }) else { return }
                book.actions.insert(action, at: min(index, book.actions.count))
            }
        }
    }

    // MARK: Opening

    /// From Accueil, or from another page.
    func open(_ id: UUID?) { opened = id }
}
#endif
