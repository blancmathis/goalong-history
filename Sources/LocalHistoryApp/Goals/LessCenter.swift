#if os(macOS)
import Combine
import Foundation
import LocalHistoryCore

/// The « Moins de » that only speak, their file, and the time of each day. One for the whole app. It blocks nothing.
@MainActor final class LessCenter: ObservableObject {
    static let shared = LessCenter(store: .standard(folder: "Goals", name: "less"), reader: measured)
    /// Read by every view: the gallery puts its own here.
    static var current: LessCenter {
        #if DEBUG
        if let gallery { return gallery }
        #endif
        return shared
    }
    #if DEBUG
    static var gallery: LessCenter?
    #endif

    /// Nil: this day cannot be read now, and nothing is known of it.
    typealias Reader = @Sendable (HabitDay) async -> LessReading?
    /// Over today: since when the banners know it. Nil: they did not ask since; a moment before their last look would be « late » for them.
    private struct Over { var at: Date?; var minutes: Int }

    @Published private(set) var book = LessBook()
    @Published private(set) var today: HabitDay
    @Published private(set) var readings: [HabitDay: LessReading] = [:]
    /// The file was damaged, or cannot be written: said above the limits.
    @Published private(set) var notice: String?
    private(set) var isReadOnly = false
    private let store: PageFileStore<LessBook>
    private let reader: Reader
    private let clock: () -> Date
    private var over: [UUID: Over] = [:]
    /// No reading for the banners before this moment.
    private var next = Date.distantPast
    private var task: Task<Void, Never>?
    private var again = false

    /// `readings`: days already known (gallery and tests).
    init(store: PageFileStore<LessBook>, clock: @escaping () -> Date = { GoalongToday.now }, readings: [HabitDay: LessReading] = [:], reader: @escaping Reader) {
        self.store = store; self.clock = clock; self.readings = readings; self.reader = reader
        today = HabitDay(clock())
        do {
            let loaded = try store.load()
            book = loaded.book
            switch loaded.origin {
            case .file, .none: break
            case .previous: notice = "Le fichier de tes maximums était abîmé. Voici la copie d’avant ; l’autre est gardée à côté."
            case .lost: notice = "Le fichier de tes maximums était abîmé. Il est gardé à côté, et la liste repart de zéro."
            }
        } catch {
            isReadOnly = true
            notice = error as? PageFileStore<LessBook>.Failure == .newer
                ? "Tes maximums ont été écrits par une version plus récente de Goalong. Mets Goalong à jour pour les voir."
                : "Goalong n’a pas pu lire tes maximums. Le fichier n’a pas été touché."
        }
    }

    // MARK: Writing

    /// False: nothing was saved, and the page says it.
    @discardableResult func change(_ edit: (inout LessBook) -> Void) -> Bool {
        guard !isReadOnly else { return false }
        var value = book
        edit(&value)
        guard value != book else { return true }
        do { try store.save(value) } catch {
            notice = "Goalong n’a pas pu enregistrer ce changement. Rien n’a été perdu ; réessaie."
            return false
        }
        if notice?.hasPrefix("Goalong n’a pas pu enregistrer") == true { notice = nil }
        book = value
        over = over.filter { value.limit($0.key) != nil }
        next = .distantPast
        return true
    }

    /// One maximum for a thing: a second one changes the first. Already over: the person sees it here, no banner today.
    @discardableResult func save(_ thing: LessThing, minutes: Int) -> Bool {
        guard thing.isValid, LessLimit.range.contains(minutes) else { return false }
        roll()
        let today = today, used = readings[today]?.seconds(thing) ?? 0
        return change { book in
            let index = book.limits.firstIndex { $0.thing.key == thing.key } ?? book.limits.endIndex
            if index == book.limits.endIndex { book.limits.append(LessLimit(thing: thing, minutes: minutes, created: today)) }
            book.limits[index].set(minutes, today: today)
            if used > Double(book.limits[index].maximum(on: today) * 60) { book.limits[index].quiet = today }
        }
    }

    /// Gives back what puts it again, at its place.
    func remove(_ id: UUID, text: String? = nil) -> PageUndo? {
        guard let index = book.limits.firstIndex(where: { $0.id == id }) else { return nil }
        let limit = book.limits[index]
        guard change({ $0.limits.remove(at: index) }) else { return nil }
        return PageUndo(text: text ?? "« \(limit.thing.name) » n’a plus de maximum.") { [weak self] in
            self?.change { book in
                guard book.limit(of: limit.thing) == nil else { return }
                book.limits.insert(limit, at: min(index, book.limits.count))
            }
        }
    }

    // MARK: The time

    func day(_ limit: LessLimit) -> LessRules.Day { LessRules.day(limit, today, readings[today], today: today) }
    func week(_ limit: LessLimit) -> [LessRules.Day] { LessRules.week(limit, readings, today: today) }

    /// Days being read (the gallery and the tests wait for it).
    var isReading: Bool { task != nil }

    private func roll() {
        let day = HabitDay(clock())
        guard day != today else { return }
        today = day; readings = [:]; over = [:]; next = .distantPast
    }

    /// The page is shown. `always`: someone is choosing a maximum, and there may be none yet.
    func refresh(always: Bool = false) { read(isWeek: true, always: always) }

    /// Today again; a finished day only once.
    private func read(isWeek: Bool, always: Bool = false) {
        roll()
        guard always || !book.limits.isEmpty else { return }
        guard task == nil else { again = again || isWeek; return }
        let today = today, first = isWeek ? max(today - 7, book.limits.map(\.created).min() ?? today) : today
        let days = (0...max(0, today - first)).map { today - $0 }.filter { $0 == today || readings[$0] == nil }, reader = reader
        task = Task { [weak self] in
            var found: [HabitDay: LessReading] = [:]
            for day in days { if let value = await reader(day) { found[day] = value } }
            self?.received(found, for: today)
        }
    }

    private func received(_ found: [HabitDay: LessReading], for day: HabitDay) {
        task = nil
        roll()
        if day == today {
            let all = readings.merging(found) { $1 }
            if all != readings { readings = all }
            measure(found[day])
        }
        if again { again = false; read(isWeek: true) }
    }

    private func measure(_ reading: LessReading?) {
        let now = clock()
        guard let reading else { next = now.addingTimeInterval(300); return }
        for limit in book.limits where limit.quiet != today {
            let value = LessRules.day(limit, today, reading, today: today)
            if value.mark == .over { over[limit.id] = Over(at: over[limit.id]?.at, minutes: value.minutes) }
        }
        next = LessRules.wait(book.limits, reading, today: today).map { now.addingTimeInterval($0) } ?? .distantFuture
    }

    // MARK: The banner

    /// Asked every twenty seconds by the banners (`MomentNoticeCenter`): it reads the day only when a maximum can be reached.
    /// One banner a day for a maximum: the banners keep what was shown, by name and day.
    func notices(at now: Date, calendar: Calendar) -> [MomentNotice] {
        guard !book.limits.isEmpty else { return [] }
        roll()
        if now >= next { read(isWeek: false) }
        for id in Array(over.keys) where over[id]?.at == nil { over[id]?.at = now }
        let end = (today + 1).start(calendar: calendar)
        return book.limits.compactMap { limit in
            guard limit.quiet != today, let value = over[limit.id], let due = value.at else { return nil }
            return MomentNotice(what: .less(limit.id), day: today, due: due, title: "\(LessText.minutes(value.minutes)) sur \(limit.thing.name) aujourd’hui",
                                detail: "Ton maximum : \(LessText.minutes(limit.maximum(on: today))) par jour", until: end)
        }
    }

    /// The same day as Accueil and Tendances. Paused: nothing is read.
    private static let measured: Reader = { day in
        guard !GoalongGlobalPause.load().blocksActivity else { return nil }
        let verdicts = await GoalongWorkStore.shared.verdicts
        guard let value = try? await GoalongAnalyticsReader.shared.focusDay(day.start(), verdicts: verdicts) else { return LessReading() }
        return await Task.detached(priority: .utility) { LessRules.reading(value) }.value
    }
}
#endif
