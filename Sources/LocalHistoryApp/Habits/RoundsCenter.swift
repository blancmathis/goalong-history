#if os(macOS)
import Foundation
import LocalHistoryCore

/// The rounds of the person: « Sur plusieurs jours ». One for the whole app.
@MainActor final class RoundsCenter: ObservableObject {
    static let shared = RoundsCenter(store: .standard(folder: "Habits", name: "rounds"))
    /// Read by every view: the gallery puts its own here.
    static var current: RoundsCenter {
        #if DEBUG
        if let gallery { return gallery }
        #endif
        return shared
    }
    #if DEBUG
    static var gallery: RoundsCenter?
    #endif

    @Published private(set) var rules: RoundRules
    @Published private(set) var notice: String?
    @Published var undo: PageUndo?
    /// The one open in the page Habitudes.
    @Published var unfolded: UUID?
    /// The one just made on the page: its first step is what comes next, so its field takes the keyboard once.
    @Published var writing: UUID?
    private(set) var isReadOnly = false

    var rounds: [Round] { rules.book.rounds }
    private let store: PageFileStore<RoundBook>
    private let clock: () -> Date

    init(store: PageFileStore<RoundBook>, clock: @escaping () -> Date = { GoalongToday.now }) {
        self.store = store; self.clock = clock
        var book = RoundBook()
        do {
            let loaded = try store.load()
            book = loaded.book
            switch loaded.origin {
            case .file, .none: break
            case .previous: notice = "Le fichier de tes choses à refaire était abîmé. Voici la copie d’avant ; l’autre est gardée à côté."
            case .lost: notice = "Le fichier de tes choses à refaire était abîmé. Il est gardé à côté, et elles repartent de zéro."
            }
        } catch {
            isReadOnly = true
            notice = error as? PageFileStore<RoundBook>.Failure == .newer
                ? "Tes choses à refaire ont été écrites par une version plus récente de Goalong. Mets Goalong à jour pour les voir."
                : "Goalong n’a pas pu lire tes choses à refaire. Le fichier n’a pas été touché."
        }
        rules = RoundRules(book: book, today: HabitDay(clock()))
    }

    private func publish(_ book: RoundBook) {
        let next = RoundRules(book: book, today: HabitDay(clock()))
        if next != rules { rules = next }
    }
    /// The day moves; the next round begins on its day, never over one that is not finished.
    func refresh() {
        publish(rules.book)
        let rules = rules
        guard rounds.contains(where: { $0.closed != nil && rules.look($0).again <= rules.today }) else { return }
        change { book in
            for index in book.rounds.indices where book.rounds[index].closed != nil {
                let again = rules.look(book.rounds[index]).again
                if again <= rules.today { book.rounds[index] = rules.begun(book.rounds[index], on: again) }
            }
        }
    }

    // MARK: Writing

    /// False: nothing was saved, and the page says it.
    @discardableResult func change(_ edit: (inout RoundBook) -> Void) -> Bool {
        guard !isReadOnly else { return false }
        var next = rules.book
        edit(&next)
        guard next != rules.book else { return true }
        do { try store.save(next) } catch {
            notice = "Goalong n’a pas pu enregistrer ce changement. Rien n’a été perdu ; réessaie."
            return false
        }
        if notice?.hasPrefix("Goalong n’a pas pu enregistrer") == true { notice = nil }
        publish(next)
        return true
    }
    private func edit(_ id: UUID, _ edit: (inout Round) -> Void) -> Bool {
        // The page can stay open past midnight: what is written is of the day it is.
        publish(rules.book)
        let rules = rules
        return change { book in
            guard let index = book.rounds.firstIndex(where: { $0.id == id }) else { return }
            edit(&book.rounds[index])
            book.rounds[index] = rules.settled(book.rounds[index])
        }
    }

    @discardableResult func save(_ round: Round) -> Bool {
        if rules.round(round.id) != nil { return edit(round.id) { $0 = round } }
        guard change({ $0.rounds.append(round) }) else { return false }
        unfolded = round.id
        return true
    }
    /// From the page: a new round opens on its steps, ready to be written.
    @discardableResult func saveThenWrite(_ round: Round) -> Bool {
        let isNew = rules.round(round.id) == nil
        guard save(round) else { return false }
        if isNew { writing = round.id }
        return true
    }
    func delete(_ id: UUID) {
        guard let index = rounds.firstIndex(where: { $0.id == id }) else { return }
        let round = rounds[index]
        guard change({ $0.rounds.remove(at: index) }) else { return }
        if unfolded == id { unfolded = nil }
        if writing == id { writing = nil }
        undo = PageUndo(text: "« \(round.name) » : supprimé.") { [weak self] in
            self?.change { book in
                guard !book.rounds.contains(where: { $0.id == id }) else { return }
                book.rounds.insert(round, at: min(index, book.rounds.count))
            }
        }
    }
    func title(_ id: UUID, _ text: String) {
        let title = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Round.titleLimit))
        _ = edit(id) { $0.title = title }
    }
    /// The next round now. The steps left in this one are said in « Les fois d’avant », and « Annuler » comes back to it.
    func begin(_ id: UUID) {
        publish(rules.book)
        guard let round = rules.round(id) else { return }
        let next = rules.begun(round, on: rules.today)
        guard change({ book in if let index = book.rounds.firstIndex(where: { $0.id == id }) { book.rounds[index] = next } }) else { return }
        undo = PageUndo(text: "C’est reparti : \(RoundText.time(next.number)).") { [weak self] in
            self?.change { book in if let index = book.rounds.firstIndex(where: { $0.id == id }) { book.rounds[index] = round } }
        }
    }

    // MARK: Doing

    /// A round without steps: done today, or not yet.
    func toggle(_ id: UUID) {
        let today = HabitDay(clock())
        _ = edit(id) { round in if round.steps.isEmpty { round.closed = round.closed == nil ? today : nil } }
    }
    func toggle(_ step: UUID, in id: UUID) {
        let today = HabitDay(clock())
        guard let item = rules.round(id).map(rules.look)?.items.first(where: { $0.id == step }) else { return }
        _ = edit(id) { $0.done[step.uuidString] = item.done == nil ? .init(day: today, due: $0.start + (item.at - 1)) : nil }
    }

    // MARK: Steps

    @discardableResult func add(_ text: String, to id: UUID) -> Bool {
        let names = Round.lines(text)
        guard !names.isEmpty else { return false }
        return edit(id) { round in round.steps += names.prefix(max(0, Round.stepLimit - round.steps.count)).map { Round.Step(name: $0) } }
    }
    enum Often: Hashable { case all, only, skipped }
    /// With a new day, the step takes its place in the order of the days.
    @discardableResult func save(_ step: UUID, in id: UUID, name: String, day: Int, often: Often) -> Bool {
        guard let round = rules.round(id), let was = rules.look(round).items.first(where: { $0.id == step }) else { return false }
        let others = rules.look(round).items.filter { $0.id != step && $0.at <= day }
        return edit(id) { round in
            guard let index = round.steps.firstIndex(where: { $0.id == step }) else { return }
            var value = round.steps[index]
            value.name = name
            value.only = often == .only ? round.number : nil
            round.skipped.removeAll { $0 == step }
            if often == .skipped { round.skipped.append(step); round.done[step.uuidString] = nil }
            guard day != was.at else { round.steps[index] = value; return }
            value.day = day
            round.steps.remove(at: index)
            let after = others.last.flatMap { last in round.steps.firstIndex { $0.id == last.id } }
            round.steps.insert(value, at: after.map { $0 + 1 } ?? 0)
        }
    }
    /// The two steps change places; the days stay where they are.
    func move(_ step: UUID, in id: UUID, by offset: Int) {
        _ = edit(id) { round in
            guard let index = round.steps.firstIndex(where: { $0.id == step }), round.steps.indices.contains(index + offset) else { return }
            let day = round.steps[index].day
            round.steps[index].day = round.steps[index + offset].day; round.steps[index + offset].day = day
            round.steps.swapAt(index, index + offset)
        }
    }
    func remove(_ step: UUID, from id: UUID) {
        guard let round = rules.round(id), let value = round.steps.first(where: { $0.id == step }), edit(id, { next in
            next.steps.removeAll { $0.id == step }
            next.done[step.uuidString] = nil; next.skipped.removeAll { $0 == step }
        }) else { return }
        undo = PageUndo(text: "« \(value.name) » : retirée.") { [weak self] in
            guard let self, let now = rules.round(id), !now.steps.contains(where: { $0.id == step }) else { return }
            _ = edit(id) { next in
                next.steps.insert(value, at: min(round.steps.firstIndex(of: value) ?? 0, next.steps.count))
                if next.number == round.number {
                    next.done[step.uuidString] = round.done[step.uuidString]
                    if round.skipped.contains(step) { next.skipped.append(step) }
                }
            }
        }
    }
    /// « La mettre au jour 10 ».
    func earlier(_ late: RoundRules.Late, in id: UUID) {
        guard let round = rules.round(id), let step = round.steps.first(where: { $0.id == late.item.id }) else { return }
        let day = late.item.at - 1
        guard edit(id, { next in
            if let index = next.steps.firstIndex(where: { $0.id == step.id }) { next.steps[index].day = day }
            next.quiet[step.id.uuidString] = late.times
        }) else { return }
        undo = PageUndo(text: "« \(step.name) » : jour \(day).") { [weak self] in
            _ = self?.edit(id) { next in
                if let index = next.steps.firstIndex(where: { $0.id == step.id }) { next.steps[index].day = step.day }
                next.quiet[step.id.uuidString] = round.quiet[step.id.uuidString]
            }
        }
    }
    func leave(_ late: RoundRules.Late, in id: UUID) { _ = edit(id) { $0.quiet[late.item.id.uuidString] = late.times } }
}
#endif
