#if os(macOS)
import Foundation
import LocalHistoryCore

/// The sheet of a routine left for « Blocage », with what was typed.
struct ParkedRoutine: Equatable {
    let isNew: Bool
    let first: Routine
    let draft: Routine
    let notifies: Bool
}

/// The routines of the person and the days they followed them. One for the whole app.
@MainActor final class RoutinesCenter: ObservableObject {
    static let shared = RoutinesCenter(store: .standard(folder: "Habits", name: "routines"))
    /// Read by every view: the gallery puts its own here.
    static var current: RoutinesCenter {
        #if DEBUG
        if let gallery { return gallery }
        #endif
        return shared
    }
    #if DEBUG
    static var gallery: RoutinesCenter?
    #endif

    @Published private(set) var rules: RoutineRules
    @Published private(set) var notice: String?
    /// Why the last change was refused: a protected rule of « Blocage » waits for this routine. Said by the sheet.
    @Published private(set) var refusal: String?
    @Published var undo: PageUndo?
    /// The one open in the page Habitudes.
    @Published var unfolded: UUID?
    /// Kept until the page is back. Nothing of it is written.
    var parked: ParkedRoutine?
    private(set) var isReadOnly = false

    var book: RoutineBook { rules.book }
    var routines: [Routine] { rules.book.routines }
    /// The routines that block lists, as the engine reads them.
    private(set) var blockRules: [BlockRoutineRule] = []
    /// What the engine was told of each routine, until something changes.
    private var untilKnown: [UUID: BlockUntilProgress] = [:]
    private let store: PageFileStore<RoutineBook>
    private let clock: () -> Date

    init(store: PageFileStore<RoutineBook>, clock: @escaping () -> Date = { GoalongToday.now }) {
        self.store = store; self.clock = clock
        var book = RoutineBook()
        do {
            let loaded = try store.load()
            book = loaded.book
            switch loaded.origin {
            case .file, .none: break
            case .previous: notice = "Le fichier de tes routines était abîmé. Voici la copie d’avant ; l’autre est gardée à côté."
            case .lost: notice = "Le fichier de tes routines était abîmé. Il est gardé à côté, et tes routines repartent de zéro."
            }
        } catch {
            isReadOnly = true
            notice = error as? PageFileStore<RoutineBook>.Failure == .newer
                ? "Tes routines ont été écrites par une version plus récente de Goalong. Mets Goalong à jour pour les voir."
                : "Goalong n’a pas pu lire tes routines. Le fichier n’a pas été touché."
        }
        let now = Self.moment(clock())
        rules = RoutineRules(book: book, today: now.day, minute: now.minute)
        blockRules = book.routines.compactMap { BlockRoutineRule($0, book: book) }
    }

    var now: Date { clock() }
    static func moment(_ date: Date) -> (day: HabitDay, minute: Int) {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (HabitDay(date), (parts.hour ?? 0) * 60 + (parts.minute ?? 0))
    }
    private func publish(_ book: RoutineBook) {
        let now = Self.moment(clock()), next = RoutineRules(book: book, today: now.day, minute: now.minute)
        guard next != rules else { return }
        let moved = next.book != rules.book
        rules = next
        if moved { untilKnown = [:] }
        let blocks = book.routines.compactMap { BlockRoutineRule($0, book: book) }
        if blocks != blockRules { blockRules = blocks; Self.onBlockChange?() }
        if moved { UntilLinks.onChange?() }
    }

    // MARK: The rules « tant que » of Blocage

    /// What the engine is told of a routine: the days it was brought to its last step, its days, and its place. Without a
    /// step it can never be done: as if it were not there.
    func untilFact(_ id: String) -> BlockUntilFact {
        if isReadOnly { return .unreadable }
        guard let routine = routines.first(where: { $0.id.uuidString == id }), !routine.steps.isEmpty else { return .missing }
        if let known = untilKnown[routine.id] { return .known(known) }
        let place = book.place.flatMap { $0.routineID == routine.id ? $0 : nil }
        let done = book.runs(routine.id).suffix(62).filter(\.isWhole).map { routine.untilDay($0.day, minute: $0.minute).key }
        let value = BlockUntilProgress(title: RoutineText.title(routine), doneDays: Set(done), weekdays: Set(routine.days), steps: routine.steps.count,
                                       place: place.map { .init(day: routine.untilDay($0.day, minute: $0.minute).key, step: min(routine.steps.count, $0.results.count + 1)) })
        untilKnown[routine.id] = value
        return .known(value)
    }
    /// A protected rule that blocks now waits for this routine: it is not deleted, and loses no step and no day.
    private static func held(_ was: RoutineBook, _ next: RoutineBook) -> String? {
        guard was.routines != next.routines, let refusal = UntilLinks.holdRefusal else { return nil }
        for old in was.routines {
            if let new = next.routines.first(where: { $0.id == old.id }), Set(old.days).isSubset(of: new.days),
               Set(old.steps.map(\.id)).isSubset(of: new.steps.map(\.id)) { continue }
            if let why = refusal(.routine, old.id.uuidString) { return why }
        }
        return nil
    }
    /// The day and the minute move; a place left yesterday becomes its run.
    func refresh() {
        let today = Self.moment(clock()).day
        // An evening goes on after midnight: its place is still good.
        if let place = book.place, let routine = rules.routine(place.routineID) {
            let now = Self.moment(clock())
            let day = RoutineRules(book: book, today: now.day, minute: now.minute).day(routine)
            if place.day < day { change { $0.closePlace(before: day) } }
        } else if book.place != nil { change { $0.closePlace(before: today + 1) } }
        publish(book)
    }

    /// The sheet to open again, once. Deleted meanwhile, a routine does not come back by itself.
    func takeParked() -> ParkedRoutine? {
        guard let value = parked else { return nil }
        parked = nil
        return !isReadOnly && (value.isNew || rules.routine(value.draft.id) != nil) ? value : nil
    }

    // MARK: Writing

    /// False: nothing was saved, and the page says it.
    @discardableResult func change(_ edit: (inout RoutineBook) -> Void) -> Bool {
        if refusal != nil { refusal = nil }
        guard !isReadOnly else { return false }
        var next = book
        edit(&next)
        guard next != book else { return true }
        if let why = Self.held(book, next) { refusal = why; return false }
        RoutineBlocking.stamp(&next, was: book, now: clock())
        do { try store.save(next) } catch {
            notice = "Goalong n’a pas pu enregistrer ce changement. Rien n’a été perdu ; réessaie."
            return false
        }
        if notice?.hasPrefix("Goalong n’a pas pu enregistrer") == true { notice = nil }
        publish(next)
        return true
    }

    @discardableResult func save(_ routine: Routine) -> Bool {
        change { book in
            if let index = book.routines.firstIndex(where: { $0.id == routine.id }) {
                if book.routines[index].steps != routine.steps, book.place?.routineID == routine.id { book.place = nil }
                let over = book.routines[index].block?.over
                book.routines[index] = routine
                book.routines[index].block?.over = over
            } else { book.routines.append(routine) }
        }
    }
    /// Adds the ready one, open: the person sees at once what they can change.
    @discardableResult func add(_ template: Routine.Template, training: Bool) -> Bool {
        let routine = Routine.ready(template, training: training, today: HabitDay(clock()))
        guard save(routine) else { return false }
        unfolded = routine.id
        return true
    }
    /// The ones that are not there yet.
    var templates: [Routine.Template] {
        Routine.Template.allCases.filter { template in !routines.contains { RoutineText.title($0).compare(RoutineText.title(template.name), options: .caseInsensitive) == .orderedSame } }
    }

    /// False: it is still there, and `refusal` or `notice` says why.
    @discardableResult func delete(_ id: UUID) -> Bool {
        guard let index = routines.firstIndex(where: { $0.id == id }) else { return true }
        let routine = routines[index], runs = book.runs[id.uuidString]
        guard change({ book in
            book.routines.remove(at: index); book.runs[id.uuidString] = nil
            if book.place?.routineID == id { book.place = nil }
        }) else { return false }
        if unfolded == id { unfolded = nil }
        undo = PageUndo(text: "« \(RoutineText.title(routine)) » : supprimée." + askedAlone(routine.steps)) { [weak self] in
            self?.change { book in
                guard !book.routines.contains(where: { $0.id == id }) else { return }
                book.routines.insert(routine, at: min(index, book.routines.count)); book.runs[id.uuidString] = runs
            }
        }
        return true
    }

    /// The questions these steps asked and that no routine asks any more: they come back by themselves, and it is said.
    private func askedAlone(_ gone: [Routine.Step]) -> String {
        let paused = CheckinCenter.current.book.paused
        return CheckinKind.allCases.filter { kind in
            gone.contains { $0.questions == kind } && !paused.contains(kind) && !routines.contains { $0.asks(kind) }
        }.map { kind in " \(kind.title) : maintenant \(kind.moment.prefix(1).lowercased() + kind.moment.dropFirst())." }.joined()
    }

    // MARK: Steps

    private func edit(_ id: UUID, _ edit: (inout Routine) -> Void) -> Bool {
        change { book in
            guard let index = book.routines.firstIndex(where: { $0.id == id }) else { return }
            edit(&book.routines[index])
            // The steps changed under a place left open: it starts again.
            if book.place?.routineID == id { book.place = nil }
        }
    }
    /// Before « Range ton téléphone », which stays last.
    @discardableResult func add(_ step: Routine.Step, to id: UUID) -> Bool {
        edit(id) { routine in
            guard routine.steps.count < Routine.stepLimit else { return }
            let last = routine.steps.last?.name == "Range ton téléphone" || routine.steps.last?.kind == .first
            routine.steps.insert(step, at: last ? routine.steps.count - 1 : routine.steps.count)
        }
    }
    @discardableResult func save(_ step: Routine.Step, in id: UUID) -> Bool {
        edit(id) { routine in if let index = routine.steps.firstIndex(where: { $0.id == step.id }) { routine.steps[index] = step } }
    }
    func move(_ step: UUID, in id: UUID, by offset: Int) {
        _ = edit(id) { routine in
            guard let index = routine.steps.firstIndex(where: { $0.id == step }), routine.steps.indices.contains(index + offset) else { return }
            routine.steps.swapAt(index, index + offset)
        }
    }
    /// False: it is still there, and `refusal` or `notice` says why.
    @discardableResult func remove(_ step: UUID, from id: UUID) -> Bool {
        guard let routine = rules.routine(id), let index = routine.steps.firstIndex(where: { $0.id == step }) else { return true }
        let value = routine.steps[index]
        guard edit(id, { $0.steps.remove(at: index) }) else { return false }
        undo = PageUndo(text: "« \(value.name) » : retirée." + askedAlone([value])) { [weak self] in
            _ = self?.edit(id) { routine in
                guard !routine.steps.contains(where: { $0.id == step }) else { return }
                routine.steps.insert(value, at: min(index, routine.steps.count))
            }
        }
        return true
    }

    // MARK: Following

    func keep(_ place: RoutinePlace?) { change { $0.place = place } }
    @discardableResult func finish(_ run: RoutineRun, of id: UUID) -> Bool {
        change { book in
            book.record(run, of: id); book.place = nil
            if let index = book.routines.firstIndex(where: { $0.id == id }) { book.routines[index].block?.over = run.day }
        }
    }

    /// The page « Entraînement » is in the menu: its step has a meaning.
    static var hasTraining: Bool { ExtraPage.of(.training)?.isInMenu(modules: [], choices: ExtraPageStore.shared.choices) == true }
}
#endif
