#if os(macOS)
import Foundation
import LocalHistoryCore

/// The answers of the person, and what they chose for the next morning. One for the whole app.
@MainActor final class CheckinCenter: ObservableObject {
    static let shared = CheckinCenter(store: .standard(folder: "Checkin", name: "checkin"))
    /// Read by every view: the gallery puts its own here.
    static var current: CheckinCenter {
        #if DEBUG
        if let gallery { return gallery }
        #endif
        return shared
    }
    #if DEBUG
    static var gallery: CheckinCenter?
    #endif

    @Published private(set) var book = CheckinBook()
    /// The file was damaged, or cannot be written.
    @Published private(set) var notice: String?
    private(set) var isReadOnly = false
    private let store: PageFileStore<CheckinBook>
    private let clock: () -> Date
    /// Puts the first thing of a day in its plan. False: Concentration is off, or refused.
    private let plan: @MainActor (String, HabitDay) -> Void

    init(store: PageFileStore<CheckinBook>, clock: @escaping () -> Date = { GoalongToday.now }, plan: (@MainActor (String, HabitDay) -> Void)? = nil) {
        self.store = store; self.clock = clock; self.plan = plan ?? { TomorrowPlan.add($0, on: $1) }
        do {
            let loaded = try store.load()
            book = loaded.book
            switch loaded.origin {
            case .file, .none: break
            case .previous: notice = "Le fichier de tes réponses était abîmé. Voici la copie d’avant ; l’autre est gardée à côté."
            case .lost: notice = "Le fichier de tes réponses était abîmé. Il est gardé à côté, et tes questions repartent de zéro."
            }
        } catch {
            isReadOnly = true
            notice = error as? PageFileStore<CheckinBook>.Failure == .newer
                ? "Tes réponses ont été écrites par une version plus récente de Goalong. Mets Goalong à jour pour les voir."
                : "Goalong n’a pas pu lire tes réponses. Le fichier n’a pas été touché."
        }
    }

    // MARK: Reading

    var now: (today: HabitDay, minute: Int) {
        let date = clock(), parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (HabitDay(date), (parts.hour ?? 0) * 60 + (parts.minute ?? 0))
    }
    /// The day these questions are for, now.
    func day(_ kind: CheckinKind) -> HabitDay { let now = now; return CheckinRules.day(kind, today: now.today, minute: now.minute) }
    /// Opened again the same day, the questions show what was answered.
    func run(_ kind: CheckinKind) -> CheckinRun {
        let questions = book.questions(kind)
        return CheckinRun(kind, questions: questions, noted: book.record(kind, day(kind))?.noted(questions) ?? [:])
    }
    /// The questions to offer now; nil once they are answered, or paused.
    func asked(dayIsOver: Bool) -> CheckinKind? {
        guard !isReadOnly, let kind = CheckinRules.asked(minute: now.minute, dayIsOver: dayIsOver), !book.paused.contains(kind),
              book.record(kind, day(kind)) == nil else { return nil }
        return kind
    }
    /// The answers and the lines of one day, for the Journal.
    func records(on day: HabitDay) -> [CheckinRecord] { book.records.filter { $0.day == day } }
    func lines(on day: HabitDay) -> [String] { book.lines[day.key] ?? [] }

    // MARK: Writing

    @discardableResult private func change(_ edit: (inout CheckinBook) -> Void) -> Bool {
        guard !isReadOnly else { return false }
        var next = book
        edit(&next)
        guard next != book else { return true }
        do { try store.save(next) } catch {
            notice = "Goalong n’a pas pu enregistrer tes réponses. Réessaie."
            return false
        }
        if notice?.hasPrefix("Goalong n’a pas pu enregistrer") == true { notice = nil }
        book = next
        return true
    }

    /// False: nothing was saved. Without an answer there is nothing to save.
    /// `plans`: false for an answer that comes late, when the next day has begun.
    @discardableResult func finish(_ run: CheckinRun, on day: HabitDay? = nil, plans: Bool = true) -> Bool {
        guard let kind = run.kind else { return false }
        let day = day ?? self.day(kind)
        guard run.questions.contains(where: { $0.clean(run.answers[$0.id]) != nil }) else { return true }
        // A question that was not asked this time keeps its answer (« Préparer demain » already gave the first thing).
        let old = book.record(kind, day), before = old?.answers ?? [:]
        var record = old ?? CheckinRecord(kind: kind, day: day, minute: now.minute, answers: [:])
        record.minute = now.minute
        for question in run.questions {
            let id = question.id
            // The phone only has the beginning of a long text: sent back as it is, the whole of it stays.
            if let old, old.isLong(id), !run.saw(id), run.answers[id] == old.answers[id] { continue }
            // Its question changed since: what was answered could not be shown, so passing it takes nothing out.
            if case .own = question.form, run.answers[id] == nil, !run.saw(id) { continue }
            record.put(run.answers[id], to: question)
        }
        guard change({ $0.keep(record) }) else { return false }
        // Seen again and left as it is, the first thing is already in the plan of the day after.
        if plans, kind == .evening, let first = run.text(CheckinQuestion.first), before[CheckinQuestion.first] != run.answers[CheckinQuestion.first] { plan(first, day + 1) }
        return true
    }
    /// « Préparer demain » of a routine.
    @discardableResult func setFirst(_ text: String, evening day: HabitDay) -> Bool {
        guard let answer = CheckinAnswer.text(text).clean else { return false }
        var record = book.record(.evening, day) ?? CheckinRecord(kind: .evening, day: day, minute: now.minute, answers: [:])
        record.answers[CheckinQuestion.first] = answer
        guard change({ $0.keep(record) }) else { return false }
        plan(answer.words, day + 1)
        return true
    }
    @discardableResult func keep(_ lines: [String], on day: HabitDay) -> Bool {
        let clean = lines.compactMap { CheckinAnswer.text($0).clean?.words }
        return change { $0.lines[day.key] = clean.isEmpty ? nil : clean }
    }
    /// The list of the morning or of the evening: taken out, put back, moved, added. The answers already given do not change. False: nothing was saved.
    @discardableResult func set(_ items: [CheckinItem], for kind: CheckinKind) -> Bool {
        let value = items.map { item in item.own.map { CheckinItem(own: $0.clean) } ?? item }
        guard !value.isEmpty, value.allSatisfy({ $0.question(kind) != nil }), Set(value.map(\.id)).count == value.count else { return false }
        return change { book in
            var lists = book.lists ?? [:]
            lists[kind.rawValue] = value == CheckinItem.standard(kind) ? nil : value
            book.lists = lists.isEmpty ? nil : lists
        }
    }
    func pause(_ kind: CheckinKind, _ paused: Bool) {
        change { book in
            book.paused.removeAll { $0 == kind }
            if paused { book.paused.append(kind) }
        }
    }
}

/// The first thing of tomorrow, in the plan of Concentration: the first hour free from 9 h. Once: the same words are never added twice.
@MainActor enum TomorrowPlan {
    static let from = 9 * 60, length = 60

    static func add(_ title: String, on day: HabitDay, controller: ConcentrationController? = nil) {
        guard let controller = controller ?? ConcentrationRuntime.shared.controller, let plan = try? controller.plan(on: day.key) else { return }
        let slots = plan.agenda?.slots.filter { $0.state != .skipped && $0.state != .unscheduled } ?? []
        guard !slots.contains(where: { $0.title.compare(title, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }) else { return }
        // Before everything else that day.
        var start = from
        if let first = slots.map(\.startMinute).min(), first < start + length { start = max(6 * 60, first - length) }
        guard !slots.contains(where: { $0.startMinute < start + length && $0.endMinute > start }) else { return }
        _ = try? CalendarPlanWriter(controller: controller).add(.init(title: title, start: start, end: start + length), day: day.key)
    }
    /// What is still open in the plan of today: the choices of « Préparer demain ».
    static func open() -> [String] {
        guard let plan = ConcentrationRuntime.shared.controller?.plan else { return [] }
        var names: [String] = []
        for name in plan.items.filter({ $0.status == .open }).map(\.title) + (plan.agenda?.slots.filter { !$0.state.isFinished && $0.itemID == nil }.map(\.title) ?? [])
        where !names.contains(name) { names.append(name) }
        return Array(names.prefix(4))
    }
}
#endif
