#if os(macOS)
import Foundation
import LocalHistoryCore

/// « Lancer Respirer, Calme pendant 1 min, au début des séances ».
struct BreatheRule: Codable, Equatable, Identifiable {
    enum Moment: String, Codable, CaseIterable {
        /// When a focus session starts, at fixed hours, after each slice of focus work.
        case session, schedule, work

        var title: String {
            switch self {
            case .session: return "au début des séances de concentration"
            case .schedule: return "à heures fixes"
            case .work: return "après chaque tranche de"
            }
        }
    }
    var id = UUID()
    var pattern: BreathePattern = .calm
    var minutes = 1
    var moment: Moment = .session
    /// 1 = Monday … 7 = Sunday, and the minute of the day.
    var weekdays: Set<Int> = Set(1...7)
    var minute = 21 * 60 + 30
    /// Minutes of focus work.
    var every = 25
    var why: String?

    static let everyChoices = [25, 50, 90]
    var plan: BreathePlan { BreathePlan(pattern: pattern, minutes: minutes) }

    /// Nil = the rule can be saved.
    var problem: String? { moment == .schedule && weekdays.isDisjoint(with: Set(1...7)) ? "Choisis au moins un jour." : nil }

    /// A file written by hand never gives an endless run or an hour that does not exist.
    var isValid: Bool {
        problem == nil && BreathePlan.minuteChoices.contains(minutes) && (0..<1_440).contains(minute) && (5...240).contains(every)
    }

    var phrase: String {
        let start = "Lancer Respirer, \(pattern.title) pendant \(minutes) min, "
        switch moment {
        case .session: return start + "au début des séances"
        case .schedule: return start + "\(BlocageWords.weekdays(weekdays)) à \(BlocageWords.hour(minute))"
        case .work: return start + "après chaque tranche de \(Self.slice(every)) de concentration"
        }
    }
    static func slice(_ minutes: Int) -> String { BlockingFormat.duration(minutes: minutes) }

    /// The short grey words at the end of the line.
    func state(session: FocusSession?, now: Date, calendar: Calendar = .current) -> String {
        switch moment {
        case .session: return "Prochaine séance"
        case .schedule:
            guard weekdays.contains(BreatheMoments.weekday(now, calendar)) else { return "Pas aujourd’hui" }
            guard let today = BreatheMoments.date(minute: minute, on: now, calendar) else { return "Pas aujourd’hui" }
            return today > now ? BlocageWords.hour(minute) : "Fini pour aujourd’hui"
        case .work:
            guard let session, let next = BreatheMoments.work(every: every, in: session, after: now) else { return "Prochaine séance" }
            return "Dans \(BlockingFormat.duration(minutes: max(1, Int((next.timeIntervalSince(now) / 60).rounded(.up)))))"
        }
    }
}

/// When a rule fires. Pure: the clock and the session come in.
enum BreatheMoments {
    /// Later than this, the moment is lost: nobody wants the breath of an hour ago.
    static let grace: TimeInterval = 120

    static func weekday(_ date: Date, _ calendar: Calendar) -> Int { (calendar.component(.weekday, from: date) + 5) % 7 + 1 }
    static func date(minute: Int, on day: Date, _ calendar: Calendar) -> Date? {
        calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: day)
    }

    static func schedule(_ rule: BreatheRule, after date: Date, calendar: Calendar) -> Date? {
        (0...7).lazy.compactMap { offset -> Date? in
            guard let day = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: date)), rule.weekdays.contains(weekday(day, calendar)),
                  let moment = self.date(minute: rule.minute, on: day, calendar), moment > date else { return nil }
            return moment
        }.first
    }

    /// The end of the next full slice of work of this session, breaks left out. Nil when the session has no slice left.
    static func work(every minutes: Int, in session: FocusSession, after date: Date) -> Date? {
        guard minutes > 0 else { return nil }
        let slice = Double(minutes * 60)
        var done = 0.0
        // Two slices ahead is enough to find the next one, whatever the breaks between.
        for part in FocusMeasurement.workIntervals(session, until: max(date, session.startedAt).addingTimeInterval(slice * 2 + 86_400)) {
            var next = (floor(done / slice + 0.000_1) + 1) * slice
            while next <= done + part.duration + 0.001 {
                let moment = part.start.addingTimeInterval(next - done)
                if moment > date { return moment }
                next += slice
            }
            done += part.duration
        }
        return nil
    }

    static func next(_ rule: BreatheRule, session: FocusSession?, after date: Date, calendar: Calendar) -> Date? {
        switch rule.moment {
        case .session: return nil
        case .schedule: return schedule(rule, after: date, calendar: calendar)
        case .work: return session.flatMap { work(every: rule.every, in: $0, after: date) }
        }
    }

    /// The rule to start now: the first of the list whose moment came since `last`, and not too long ago.
    static func due(_ rules: [BreatheRule], session: FocusSession?, since last: Date, now: Date, calendar: Calendar) -> BreatheRule? {
        let from = max(last, now.addingTimeInterval(-grace))
        guard from < now else { return nil }
        return rules.first { rule in next(rule, session: session, after: from, calendar: calendar).map { $0 <= now } == true }
    }
}

struct BreatheDocument: Codable, Equatable {
    var version = 1
    var rules: [BreatheRule] = []
}

/// The rules of « Respirer », in Breathe/rules.json of the data folder.
@MainActor final class BreatheRuleStore: ObservableObject {
    @Published private(set) var rules: [BreatheRule] = []
    /// Said on the page until it is closed.
    @Published var problem: String?
    private let file: KeptJSONFile<BreatheDocument>

    static let damaged = "Tes règles n’étaient plus lisibles. La copie d’avant est reprise, et le fichier abîmé est gardé à part."
    static let lost = "Tes règles ne sont plus lisibles. Le fichier est gardé à part dès que tu en enregistres une."
    static let unsaved = "La règle n’a pas pu être enregistrée. Vérifie l’espace libre de ton Mac, puis réessaie."

    init(folder: URL = AppPaths.applicationSupportDirectory.appendingPathComponent("Breathe", isDirectory: true)) {
        file = KeptJSONFile(url: folder.appendingPathComponent("rules.json"))
        switch file.load() {
        case .missing: break
        case .value(let document): rules = document.rules.filter(\.isValid)
        case .damaged(let previous?): rules = previous.rules.filter(\.isValid); problem = Self.damaged
        case .damaged(nil): problem = Self.lost
        }
    }

    /// A new rule goes at the end; a known one keeps its place. False = nothing changed, and `problem` says why.
    @discardableResult func save(_ rule: BreatheRule) -> Bool {
        guard rule.isValid else { return false }
        var next = rules
        if let index = next.firstIndex(where: { $0.id == rule.id }) { next[index] = rule } else { next.append(rule) }
        return write(next)
    }
    @discardableResult func delete(_ id: UUID) -> Bool { write(rules.filter { $0.id != id }) }

    private func write(_ next: [BreatheRule]) -> Bool {
        guard next != rules else { return true }
        do { try file.save(BreatheDocument(rules: next)) } catch { problem = Self.unsaved; return false }
        rules = next; problem = nil
        return true
    }
}
#endif
