#if os(macOS)
import Foundation
import LocalHistoryCore

/// A few steps in the same order, at the same moment. Goalong leads from one to the next; it starts nothing by itself.
struct Routine: Codable, Equatable, Identifiable {
    /// What the routine follows, in the words of the person.
    enum Start: String, Codable, CaseIterable { case time, wake, mac }
    /// What is heard between two steps.
    enum Cue: String, Codable, CaseIterable { case chime, voice, none }

    struct Step: Codable, Equatable, Identifiable {
        /// `own` is written by the person; the others are led by Goalong.
        enum Kind: String, Codable, CaseIterable { case own, notes, tomorrow, morning, evening, breathe, training, first }
        /// What says that the step is done.
        enum Check: String, Codable, CaseIterable { case tap, timer }
        var id = UUID()
        var name: String
        /// 0: no length of its own (the workout, the first task).
        var seconds: Int
        var kind = Kind.own
        var check = Check.tap
        /// « Pose ton téléphone dans l’entrée. »: one sentence under the step while it plays. Nil: nothing is shown.
        var help: String?

        var questions: CheckinKind? { kind == .morning ? .morning : kind == .evening ? .evening : nil }
        var isValid: Bool {
            !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && name.count <= Routine.stepNameLimit && (0...7_200).contains(seconds)
                && (kind != .own || seconds > 0) && (help?.count ?? 0) <= Routine.helpLimit
        }
    }

    static let nameLimit = 24, stepNameLimit = 60, stepLimit = 30, helpLimit = 120
    var id = UUID()
    var name: String
    /// The hour it is expected at, in minutes; the order of the day for « J’ouvre mon Mac ».
    var minute: Int
    var start = Start.time
    /// Monday 1 … Sunday 7.
    var days: [Int]
    var cue = Cue.chime
    var steps: [Step]
    let created: HabitDay
    /// The lists it holds until it is done. Never part of `isValid`: a bad one blocks nothing and damages no routine.
    var block: RoutineBlock? = nil

    var isValid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && name.count <= Self.nameLimit && (0..<1_440).contains(minute)
            && !days.isEmpty && Set(days).isSubset(of: Set(1...7)) && days.count == Set(days).count
            && steps.count <= Self.stepLimit && steps.allSatisfy(\.isValid) && Set(steps.map(\.id)).count == steps.count
    }

    var seconds: Int { steps.reduce(0) { $0 + $1.seconds } }
    var hasTraining: Bool { steps.contains { $0.kind == .training } }
    func asks(_ kind: CheckinKind) -> Bool { steps.contains { $0.questions == kind } }
    /// Expected from this minute. « J’ouvre mon Mac » follows no hour: it opens the morning.
    var order: Int { start == .mac ? 5 * 60 : minute }

    // MARK: Ready to use

    enum Template: String, CaseIterable, Identifiable {
        case morning, evening
        var id: String { rawValue }
        var name: String { self == .morning ? "Matin" : "Soir" }
    }
    static func ready(_ template: Template, training: Bool, today: HabitDay) -> Routine {
        switch template {
        case .morning:
            var steps = [Step(name: "Se lever, ouvrir les rideaux", seconds: 60), Step(name: "Boire un verre d’eau", seconds: 30),
                         Step(name: "Se brosser les dents", seconds: 120, check: .timer)]
            if training { steps.append(Step(name: "Entraînement du jour", seconds: 0, kind: .training)) }
            steps += [Step(name: "Douche", seconds: 480), Step(name: CheckinKind.morning.title, seconds: 60, kind: .morning),
                      Step(name: "Lancer la première tâche", seconds: 0, kind: .first)]
            return Routine(name: template.name, minute: 7 * 60, start: .wake, days: Habit.workDays, steps: steps, created: today)
        case .evening:
            return Routine(name: template.name, minute: 22 * 60, days: Habit.everyDay, steps: [
                Step(name: "Se vider la tête", seconds: 300, kind: .notes), Step(name: "Préparer demain", seconds: 180, kind: .tomorrow),
                Step(name: CheckinKind.evening.title, seconds: 120, kind: .evening), Step(name: "Se brosser les dents", seconds: 120, check: .timer),
                Step(name: "Respirer", seconds: 180, kind: .breathe, check: .timer), Step(name: "Range ton téléphone", seconds: 30),
            ], created: today)
        }
    }
    /// What « Ajouter une étape » offers.
    static func ideas(training: Bool) -> [Step] {
        [Step(name: "Étirements", seconds: 120, check: .timer), Step(name: "Préparer mon sac de sport", seconds: 120),
         Step(name: "Sortir, lumière du matin", seconds: 600), Step(name: "Lire un livre", seconds: 900, check: .timer),
         Step(name: "Respirer", seconds: 180, kind: .breathe, check: .timer),
         Step(name: "Se vider la tête", seconds: 300, kind: .notes), Step(name: "Préparer demain", seconds: 180, kind: .tomorrow),
         Step(name: CheckinKind.morning.title, seconds: 60, kind: .morning), Step(name: CheckinKind.evening.title, seconds: 120, kind: .evening)]
            + (training ? [Step(name: "Entraînement du jour", seconds: 0, kind: .training)] : [])
            + [Step(name: "Lancer la première tâche", seconds: 0, kind: .first)]
    }
}

/// One day a routine was followed. Started is kept: a day with one step done is a day.
struct RoutineRun: Codable, Equatable {
    /// Who said that the step was done.
    enum By: String, Codable { case you, timer, goalong }
    struct Step: Codable, Equatable, Identifiable {
        let id: UUID
        var name: String
        /// Nil: passed over.
        var by: By?
    }
    var day: HabitDay
    /// The minute it was started.
    var minute: Int
    /// Time spent in the steps.
    var seconds: Int
    var steps: [Step]
    /// How many steps the routine had that day.
    var total: Int

    var done: Int { steps.filter { $0.by != nil }.count }
    var share: Double { total == 0 ? 0 : Double(done) / Double(total) }
    var isValid: Bool { (0..<1_440).contains(minute) && seconds >= 0 && total > 0 && steps.count <= total }
}

/// The place in a routine that was closed before its end; it is good for its own day.
struct RoutinePlace: Codable, Equatable {
    var routineID: UUID
    var day: HabitDay
    var minute: Int
    var spent: Int
    var results: [RoutineRun.Step]
}

/// Everything the routines write: `Habits/routines.json`.
struct RoutineBook: Codable, Equatable, PageBook {
    static let current = 1
    var version = Self.current
    var routines: [Routine] = []
    /// One per day, the oldest first.
    var runs: [String: [RoutineRun]] = [:]
    var place: RoutinePlace?

    static let kept = 400
    var isValid: Bool {
        Set(routines.map(\.id)).count == routines.count && routines.allSatisfy(\.isValid) && runs.values.allSatisfy { $0.allSatisfy(\.isValid) }
    }
    func runs(_ id: UUID) -> [RoutineRun] { runs[id.uuidString] ?? [] }
    func run(_ id: UUID, _ day: HabitDay) -> RoutineRun? { runs(id).last { $0.day == day } }

    /// The last one of a day replaces the one before; begun again and left on the way, a routine already done stays done.
    mutating func record(_ run: RoutineRun, of id: UUID) {
        guard run.isValid, run.done > 0, run.isWhole || self.run(id, run.day)?.isWhole != true else { return }
        var values = runs(id).filter { $0.day != run.day }
        values.append(run)
        values.sort { $0.day < $1.day }
        runs[id.uuidString] = Array(values.suffix(Self.kept))
    }
    /// A place left on a day that is over becomes the run of that day.
    mutating func closePlace(before today: HabitDay) {
        guard let place, place.day < today else { return }
        self.place = nil
        guard let routine = routines.first(where: { $0.id == place.routineID }), !routine.steps.isEmpty else { return }
        record(RoutineRun(day: place.day, minute: place.minute, seconds: place.spent, steps: Array(place.results.prefix(routine.steps.count)),
                          total: routine.steps.count), of: routine.id)
    }
}
#endif
