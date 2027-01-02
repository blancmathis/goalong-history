#if os(macOS)
import Combine
import Foundation
import LocalHistoryCore

/// The habits of the person: the file, what Goalong measured for them, and the figures of Accueil. One for the whole app.
@MainActor final class HabitsCenter: ObservableObject {
    /// What Accueil shows; made once per change, not at each redraw.
    struct Digest: Equatable {
        var done = 0, due = 0
        var today: HabitScore?
        var week: Int?
        var month: Int?
        var series = 0

        func value(_ period: HomePeriod) -> Int? { period == .today ? today?.total : period == .week ? week : month }
    }
    /// What one day gives to the measured habits; nil where Goalong saw nothing.
    struct Reading: Equatable, Sendable {
        var work: HabitMeasures.Amount?
        var sessions: HabitMeasures.Amount?
    }
    typealias Reader = @Sendable (HabitDay, GoalongWorkVerdicts) async -> Reading

    static let shared = HabitsCenter(store: .standard(folder: "Habits", name: "habits"), reader: HabitsCenter.measured)
    /// Read by every view: the gallery puts its own here.
    static var current: HabitsCenter {
        #if DEBUG
        if let gallery { return gallery }
        #endif
        return shared
    }
    #if DEBUG
    static var gallery: HabitsCenter?
    #endif

    /// 30 little squares of the editor, and the 28 days of the score.
    nonisolated static let window = 35

    @Published private(set) var rules: HabitRules
    @Published private(set) var digest = Digest()
    /// The file was damaged, or cannot be written: said at the top of the page.
    @Published private(set) var notice: String?
    /// Why the last change was refused: a protected rule of « Blocage » waits for this habit. Said by the sheet.
    @Published private(set) var refusal: String?
    @Published var undo: PageUndo?
    /// True while the file belongs to a later version, or could not be read: nothing is written.
    private(set) var isReadOnly = false

    var book: HabitBook { rules.book }
    /// The habits that run. Those stopped stay in the book, with their ticks.
    var habits: [Habit] { rules.book.habits.filter { $0.stopped == nil } }
    var stoppedHabits: [Habit] { rules.book.habits.filter { $0.stopped != nil } }
    struct GoalChoice: Identifiable, Equatable { let id: UUID; let name: String }
    /// The goals a habit can serve; empty, the row « Utile pour » is not drawn.
    @Published var goalChoices: [GoalChoice] = []
    /// The goals of the side « Santé » (the page Objectifs tells them).
    var healthGoals: Set<UUID> = [] { didSet { if healthGoals != oldValue { publish(book: book) } } }

    private let store: PageFileStore<HabitBook>
    /// The sentence being written, kept until it is added.
    let drafts: GoalDrafts
    /// The programmes have their own file: the other one stays readable by an older Goalong.
    private let programs: PageFileStore<ProgramBook>
    private var programsAreReadOnly = false
    private let reader: Reader?
    private let clock: () -> Date
    private var measures: HabitMeasures
    private var readings: [HabitDay: Reading] = [:]
    private var verdicts: GoalongWorkVerdicts?
    private var reading: Task<Void, Never>?
    private var again = false
    /// What the engine was told of each habit, until something changes: it asks at every reading of the screen.
    private var untilKnown: [UUID: BlockUntilProgress] = [:]

    init(store: PageFileStore<HabitBook>, reader: Reader? = nil, measures: HabitMeasures = HabitMeasures(),
         clock: @escaping () -> Date = { GoalongToday.now }) {
        self.store = store; programs = .init(directory: store.directory, name: "programs"); drafts = GoalDrafts(store: .init(directory: store.directory, name: "habits-draft")); self.reader = reader; self.clock = clock; self.measures = measures
        var book = HabitBook()
        do {
            let loaded = try store.load()
            book = loaded.book
            switch loaded.origin {
            case .file, .none: break
            case .previous: notice = "Le fichier de tes habitudes était abîmé. Voici la copie d’avant ; l’autre est gardée à côté."
            case .lost: notice = "Le fichier de tes habitudes était abîmé. Il est gardé à côté, et la page repart de zéro."
            }
        } catch {
            isReadOnly = true
            notice = error as? PageFileStore<HabitBook>.Failure == .newer
                ? "Tes habitudes ont été écrites par une version plus récente de Goalong. Mets Goalong à jour pour les voir."
                : "Goalong n’a pas pu lire tes habitudes. Le fichier n’a pas été touché."
        }
        var others = ProgramBook(), said: String?
        do {
            let loaded = try programs.load()
            others = loaded.book
            switch loaded.origin {
            case .file, .none: break
            case .previous: said = "Le fichier de tes programmes était abîmé. Voici la copie d’avant ; l’autre est gardée à côté."
            case .lost: said = "Le fichier de tes programmes était abîmé. Il est gardé à côté, et tes programmes repartent de zéro."
            }
        } catch {
            programsAreReadOnly = true
            said = error as? PageFileStore<ProgramBook>.Failure == .newer
                ? "Tes programmes ont été écrits par une version plus récente de Goalong. Mets Goalong à jour pour les voir."
                : "Goalong n’a pas pu lire tes programmes. Le fichier n’a pas été touché."
        }
        book = HabitBook(book, with: others)
        rules = HabitRules(book: book, measures: measures, today: HabitDay(clock()))
        if let said { notice = [notice, said].compactMap { $0 }.joined(separator: " ") }
        publish(book: book)
    }

    func isHealth(_ habit: Habit) -> Bool { !habit.goalIDs.isEmpty && habit.goalIDs.allSatisfy(healthGoals.contains) }

    var canHaveProgram: Bool { !isReadOnly && !programsAreReadOnly }

    private func publish(book: HabitBook) {
        let next = HabitRules(book: book, measures: measures, today: HabitDay(clock()))
        let moved = book.habits != rules.book.habits || book.checks != rules.book.checks
        rules = next
        if moved { untilKnown = [:] }
        var value = Digest()
        (value.done, value.due) = next.day
        value.today = next.score(next.today, isHealth: isHealth)
        value.week = next.mean(days: 7, isHealth: isHealth)
        value.month = next.mean(days: 28, isHealth: isHealth)
        value.series = next.series
        if digest != value { digest = value }
        if moved { UntilLinks.onChange?() }
    }

    // MARK: The rules « tant que » of Blocage

    /// More than any period a rule counts.
    private static let untilDays = 62

    /// What the engine is told of a habit: the days it is ticked, and its days. Only a simple habit can be waited for.
    func untilFact(_ id: String) -> BlockUntilFact {
        if isReadOnly { return .unreadable }
        guard let habit = habits.first(where: { $0.kind == .simple && $0.id.uuidString == id }) else { return .missing }
        if let known = untilKnown[habit.id] { return .known(known) }
        let first = rules.today - Self.untilDays
        let value = BlockUntilProgress(title: habit.name, doneDays: Set(book.ticks(habit.id).filter { $0 >= first }.map(\.key)),
                                       weekdays: Set(habit.target.weekdays))
        untilKnown[habit.id] = value
        return .known(value)
    }
    /// « C’est fait » (true) or its undo, on the day of the window: one write. False: not written.
    func markUntil(_ id: String, on key: String, done: Bool) -> Bool {
        guard let day = HabitDay(key: key), let habit = habits.first(where: { $0.kind == .simple && $0.id.uuidString == id }) else { return false }
        return change { book in
            if done { book.declare(habit.id, on: day) } else { book.set(habit.id, on: day, done: false) }
        }
    }
    /// A protected rule that blocks now waits for this habit: it is not deleted nor stopped, keeps its kind, and loses no day.
    private static func held(_ was: HabitBook, _ next: HabitBook) -> String? {
        guard was.habits != next.habits, let refusal = UntilLinks.holdRefusal else { return nil }
        for old in was.habits {
            if let new = next.habits.first(where: { $0.id == old.id }), new.kind == old.kind,
               new.stopped == nil || old.stopped != nil,
               Set(old.target.weekdays).isSubset(of: new.target.weekdays) { continue }
            if let why = refusal(.habit, old.id.uuidString) { return why }
        }
        return nil
    }

    // MARK: Writing

    /// False: nothing was saved, and the page says it.
    @discardableResult func change(_ edit: (inout HabitBook) -> Void) -> Bool {
        if refusal != nil { refusal = nil }
        guard !isReadOnly else { return false }
        var next = book
        edit(&next)
        guard next != book else { return true }
        if let why = Self.held(book, next) { refusal = why; return false }
        do { try save(next.files, was: book.files) } catch {
            notice = "Goalong n’a pas pu enregistrer ce changement. Rien n’a été perdu ; réessaie."
            return false
        }
        if notice?.hasPrefix("Goalong n’a pas pu enregistrer") == true { notice = nil }
        publish(book: next)
        refresh()
        return true
    }

    /// Only the file that changed is written; both or none.
    private func save(_ next: (habits: HabitBook, programs: ProgramBook), was: (habits: HabitBook, programs: ProgramBook)) throws {
        if next.programs != was.programs {
            guard !programsAreReadOnly else { throw PageFileStore<ProgramBook>.Failure.newer }
            try programs.save(next.programs)
        }
        guard next.habits != was.habits else { return }
        do { try store.save(next.habits) } catch {
            if next.programs != was.programs { try? programs.save(was.programs) }
            throw error
        }
    }

    /// A new habit, or a changed one. A new target starts today: the days before keep the old one.
    @discardableResult func save(_ habit: Habit) -> Bool {
        change { book in
            if let index = book.habits.firstIndex(where: { $0.id == habit.id }) { book.habits[index] = habit } else { book.habits.append(habit) }
        }
    }

    /// A click on its circle. Counted by the person: adds what is missing of a time, or one time; once it is done, takes it back.
    func toggle(_ id: UUID) {
        let today = HabitDay(clock())
        guard let habit = habits.first(where: { $0.id == id }), habit.isByHand else { return }
        if habit.isByPerson {
            let got = book.amount(id, on: today), aim = Int(rules.aim(habit, today))
            if habit.kind == .time { setAmount(id, to: got >= aim ? 0 : aim) } else {
                setAmount(id, to: got > 0 && rules.circle(habit).done ? got - 1 : got + 1)
            }
            return
        }
        change { $0.set(id, on: today, done: !$0.ticks(id).contains(today)) }
    }

    /// Minutes or times of today, in all. « Annuler » puts back what was there.
    func setAmount(_ id: UUID, to value: Int) {
        let today = HabitDay(clock()), was = book.amount(id, on: today), next = min(max(0, value), 1_440)
        guard let habit = habits.first(where: { $0.id == id }), habit.isByPerson, next != was, change({ $0.setAmount(id, on: today, next) }) else { return }
        let text = next == 0 ? "rien aujourd’hui" : habit.kind == .time ? "\(HabitText.amount(habit, Double(next))) aujourd’hui" : "\(next) fois aujourd’hui"
        undo = PageUndo(text: "« \(habit.name) » : \(text).") { [weak self] in self?.change { $0.setAmount(id, on: today, was) } }
    }

    /// Another page saw it done: ticks the simple habit of this name on that day. Never takes a tick back.
    func tick(name: String, on date: Date) {
        let day = HabitDay(date)
        guard let habit = habits.first(where: { $0.kind == .simple && $0.name.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }),
              !book.ticks(habit.id).contains(day) else { return }
        change { $0.set(habit.id, on: day, done: true) }
    }

    /// False: it is still there, and `refusal` or `notice` says why.
    @discardableResult func delete(_ id: UUID) -> Bool {
        guard let index = book.habits.firstIndex(where: { $0.id == id }) else { return true }
        let habit = book.habits[index], checks = book.checks[id.uuidString], declared = book.declared?[id.uuidString], amounts = book.amounts?[id.uuidString]
        guard change({ book in
            book.habits.remove(at: index)
            book.checks[id.uuidString] = nil
            book.refused[id.uuidString] = nil
            book.declared?[id.uuidString] = nil
            book.amounts?[id.uuidString] = nil
            if book.amounts?.isEmpty == true { book.amounts = nil }
        }) else { return false }
        undo = PageUndo(text: "« \(habit.name) » : supprimée.") { [weak self] in
            self?.change { book in
                guard !book.habits.contains(where: { $0.id == id }) else { return }
                book.habits.insert(habit, at: min(index, book.habits.count))
                book.checks[id.uuidString] = checks
                if let declared { book.declared = (book.declared ?? [:]).merging([id.uuidString: declared]) { $1 } }
                if let amounts { book.amounts = (book.amounts ?? [:]).merging([id.uuidString: amounts]) { $1 } }
            }
        }
        return true
    }

    /// It asks nothing from today on, and nothing is erased. « Annuler » does `onUndo` too. False: `refusal` or `notice` says why.
    @discardableResult func stop(_ id: UUID, onUndo: @escaping () -> Void = {}) -> Bool {
        let today = HabitDay(clock())
        guard let habit = habits.first(where: { $0.id == id }), set(id, { $0.stop(from: today) }) else { return false }
        undo = PageUndo(text: "« \(habit.name) » : arrêtée. Ses jours cochés sont gardés.") { [weak self] in
            if self?.set(id, { $0.stops = habit.stops }) == true { onUndo() }
        }
        return true
    }
    @discardableResult func resume(_ id: UUID) -> Bool {
        let today = HabitDay(clock())
        return set(id) { $0.resume(from: today) }
    }
    private func set(_ id: UUID, _ edit: (inout Habit) -> Void) -> Bool {
        change { book in
            guard let index = book.habits.firstIndex(where: { $0.id == id }) else { return }
            edit(&book.habits[index])
        }
    }

    func refuseAdvice(_ id: UUID) {
        let today = HabitDay(clock())
        change { $0.refused[id.uuidString] = today }
    }
    /// The missed session moves to its new day, and « Annuler » puts it back.
    func postpone(_ missed: HabitRules.Missed) {
        let id = missed.habit.id, move = HabitMove(from: missed.from, to: missed.to, text: missed.text)
        guard change({ book in
            guard let index = book.habits.firstIndex(where: { $0.id == id }) else { return }
            book.habits[index].moves = (book.habits[index].moves ?? []).filter { $0.from != move.from } + [move]
        }) else { return }
        undo = PageUndo(text: "« \(missed.text) » : \(missed.to.text("EEEE d MMMM")).") { [weak self] in
            self?.change { book in
                guard let index = book.habits.firstIndex(where: { $0.id == id }) else { return }
                let rest = (book.habits[index].moves ?? []).filter { $0 != move }
                book.habits[index].moves = rest.isEmpty ? nil : rest
            }
        }
    }
    func lower(_ id: UUID, to minutes: Int) {
        let today = HabitDay(clock())
        change { book in
            guard let index = book.habits.firstIndex(where: { $0.id == id }) else { return }
            var target = book.habits[index].target
            target.minutes = minutes; target.from = today
            book.habits[index].aim(target)
        }
    }

    /// A habit that is ticked, every day. The same name twice is one habit.
    func createSimple(name: String, moment: String) -> Bool {
        let name = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
        guard !name.isEmpty, !isReadOnly else { return false }
        if habits.contains(where: { $0.name.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }) { return true }
        // Stopped before: the same habit again, with its days.
        if let stopped = stoppedHabits.first(where: { $0.kind == .simple && $0.name.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }) {
            return resume(stopped.id)
        }
        return save(.simple(name, anchor: String(moment.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200)), from: HabitDay(clock())))
    }

    // MARK: Measures

    /// Days being read (the gallery waits for them).
    private(set) static var inFlight = 0

    /// The minutes move with the clock, the day changes at midnight. Reads today again; a finished day only once.
    func refresh(force: Bool = false) {
        let today = HabitDay(clock())
        if rules.today != today { readings = [:]; publish(book: book) }
        if force { readings = [:] }
        guard let reader, habits.contains(where: \.readsMeasures) else { return }
        guard reading == nil else { again = again || force; return }
        let work = GoalongWorkStore.shared, verdicts = work.verdicts
        if self.verdicts != verdicts { readings = [:]; self.verdicts = verdicts }
        guard !GoalongGlobalPause.load().blocksActivity else { return }
        let hasDefinition = work.definition.hasWorkCriteria, first = today - (Self.window - 1)
        let missing = (0..<Self.window).map { today - $0 }.filter { $0 == today || readings[$0] == nil }
        Self.inFlight += 1
        reading = Task { [weak self] in
            for day in missing {
                let value = await reader(day, verdicts)
                guard let self else { break }
                self.readings[day] = value
            }
            Self.inFlight -= 1
            guard let self else { return }
            self.reading = nil
            var next = HabitMeasures(first: first, isLoaded: true)
            for (day, value) in self.readings where day >= first { next.work[day] = value.work; next.sessions[day] = value.sessions }
            next.needsDefinition = !hasDefinition && !next.work.values.contains { $0.value > 0 }
            if next != self.measures { self.measures = next; self.publish(book: self.book) }
            if self.again { self.again = false; self.refresh(force: true) }
        }
    }

    /// The real reading: the same day as Accueil and Tendances, and the sessions of Concentration.
    private static let measured: Reader = { day, verdicts in
        let start = day.start()
        guard let value = try? await GoalongAnalyticsReader.shared.focusDay(start, verdicts: verdicts) else { return Reading() }
        return await Task.detached(priority: .utility) {
            reading(value, sessions: try? FocusStore.standard.sessions(day.key), now: GoalongToday.now)
        }.value
    }

    /// Not measured: no reading of that day, or a day with neither activity nor pause. Then no session is not « zero ».
    nonisolated static func reading(_ day: GoalongLocalAnalytics.Day, sessions: [FocusSession]?, now: Date) -> Reading {
        let isMeasured = day.state == .ready && (day.activeSeconds > 0 || day.seconds(.idle) > 0)
        var value = Reading()
        if isMeasured {
            let unseen = day.segments.filter { !FocusCommitmentRules.isKnown($0) }.reduce(0) { $0 + $1.seconds }
            value.work = .init(value: (day.seconds(.work) / 60).rounded(.down), unseen: (unseen / 60).rounded(.up))
        }
        if let sessions {
            let count = sessions.filter { FocusMeasurement.unionSeconds(FocusMeasurement.workIntervals($0, until: now)) >= 900 }.count
            if count > 0 || isMeasured { value.sessions = .init(value: Double(count)) }
        }
        return value
    }
}
#endif
