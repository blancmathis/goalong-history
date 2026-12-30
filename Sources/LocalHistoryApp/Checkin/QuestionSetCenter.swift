#if os(macOS)
import Foundation
import LocalHistoryCore

/// The questions the person wrote, and their answers. One for the whole app.
@MainActor final class QuestionSetCenter: ObservableObject {
    static let shared = QuestionSetCenter(store: .standard(folder: "Checkin", name: "sets"))
    /// Read by every view: the gallery puts its own here.
    static var current: QuestionSetCenter {
        #if DEBUG
        if let gallery { return gallery }
        #endif
        return shared
    }
    #if DEBUG
    static var gallery: QuestionSetCenter?
    #endif

    @Published private(set) var book = QuestionSetBook()
    /// The file was damaged, or cannot be written.
    @Published private(set) var notice: String?
    @Published var undo: PageUndo?
    private(set) var isReadOnly = false
    private let store: PageFileStore<QuestionSetBook>
    private let clock: () -> Date
    private let session: @MainActor () -> EndedSession?

    init(store: PageFileStore<QuestionSetBook>, clock: @escaping () -> Date = { GoalongToday.now }, session: @escaping @MainActor () -> EndedSession? = QuestionSetCenter.lastSession) {
        self.store = store; self.clock = clock; self.session = session
        do {
            let loaded = try store.load()
            book = loaded.book
            switch loaded.origin {
            case .file, .none: break
            case .previous: notice = "Le fichier de tes propres questions était abîmé. Voici la copie d’avant ; l’autre est gardée à côté."
            case .lost: notice = "Le fichier de tes propres questions était abîmé. Il est gardé à côté."
            }
        } catch {
            isReadOnly = true
            notice = error as? PageFileStore<QuestionSetBook>.Failure == .newer
                ? "Tes propres questions ont été écrites par une version plus récente de Goalong. Mets Goalong à jour pour les voir."
                : "Goalong n’a pas pu lire tes propres questions. Le fichier n’a pas été touché."
        }
    }

    /// Nil while one runs: the questions wait for its end.
    static func lastSession() -> EndedSession? {
        guard let controller = ConcentrationRuntime.shared.controller, controller.currentSession == nil else { return nil }
        return EndedSession.last(controller.sessions)
    }

    // MARK: Reading

    var sets: [QuestionSet] { book.sets }
    var canAdd: Bool { !isReadOnly && sets.count < QuestionSetBook.setLimit }
    var today: HabitDay { HabitDay(clock()) }
    func set(_ id: UUID) -> QuestionSet? { sets.first { $0.id == id } }
    /// The ones to offer now, the first asked first.
    func asked(dayIsOver: Bool) -> (set: QuestionSet, session: UUID?)? {
        isReadOnly || !sets.contains { !$0.paused } ? nil : QuestionSetRules.due(book, now: clock(), dayIsOver: dayIsOver, session: session()).first
    }
    /// The session the answers of now are about.
    func about(_ set: QuestionSet) -> UUID? { set.when == .focus ? session()?.id : nil }
    /// The day the answers of now belong to: after midnight, the evening is still the day that ends.
    func day(_ set: QuestionSet) -> HabitDay {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: clock())
        return set.when == .last ? CheckinRules.day(.evening, today: today, minute: (parts.hour ?? 0) * 60 + (parts.minute ?? 0)) : today
    }
    /// Opened again for the same day (or the same session), the questions show what was answered.
    func run(_ set: QuestionSet) -> CheckinRun {
        let day = day(set), session = about(set), entries = book.records.last { $0.set == set.id && $0.day == day && $0.session == session }?.entries ?? []
        var noted: [String: CheckinAnswer] = [:]
        for entry in entries { if let answer = set.questions.first(where: { $0.id == entry.id })?.answer(entry) { noted[entry.id.uuidString] = answer } }
        return CheckinRun(set, day: day, session: session, noted: noted)
    }
    func records(on day: HabitDay) -> [QuestionRecord] { book.records.filter { $0.day == day } }

    // MARK: Writing

    @discardableResult private func change(_ edit: (inout QuestionSetBook) -> Void) -> Bool {
        guard !isReadOnly else { return false }
        var next = book
        edit(&next)
        guard next != book else { return true }
        guard next.isValid, (try? store.save(next)) != nil else {
            notice = "Goalong n’a pas pu enregistrer tes propres questions. Réessaie."
            return false
        }
        if notice?.hasPrefix("Goalong n’a pas pu enregistrer") == true { notice = nil }
        book = next
        return true
    }

    /// False: nothing was saved.
    @discardableResult func save(_ set: QuestionSet) -> Bool {
        var value = set.clean
        guard value.problem(among: sets) == nil else { return false }
        if self.set(value.id)?.when != value.when { value.since = clock() }
        return change { book in
            if let index = book.sets.firstIndex(where: { $0.id == value.id }) { book.sets[index] = value } else { book.sets.append(value) }
        }
    }
    func pause(_ id: UUID, _ paused: Bool) {
        let now = clock()
        change { book in if let index = book.sets.firstIndex(where: { $0.id == id }) { book.sets[index].paused = paused; if !paused { book.sets[index].since = now } } }
    }
    /// Its answers stay in the Journal.
    func delete(_ id: UUID) {
        guard let index = sets.firstIndex(where: { $0.id == id }) else { return }
        let value = sets[index]
        guard change({ $0.sets.remove(at: index) }) else { return }
        undo = PageUndo(text: "« \(value.name) » : supprimées. Les réponses restent dans le Journal.") { [weak self] in
            self?.change { book in if !book.sets.contains(where: { $0.id == id }) { book.sets.insert(value, at: min(index, book.sets.count)) } }
        }
    }
    /// Written once, at the end, on the day they were opened. Without an answer there is nothing to save.
    @discardableResult func finish(_ run: CheckinRun) -> Bool {
        guard let set = run.set, let day = run.day else { return false }
        let entries = set.questions.compactMap { question in run.answers[question.id.uuidString].flatMap(question.entry) }
        guard !entries.isEmpty else { return true }
        let parts = Calendar.current.dateComponents([.hour, .minute], from: clock())
        return change { $0.keep(.init(set: set.id, name: set.name, day: day, minute: (parts.hour ?? 0) * 60 + (parts.minute ?? 0), session: run.session, entries: entries)) }
    }
}
#endif
