#if os(macOS)
import Foundation
import LocalHistoryCore

/// What the member chose here: the practices refused, and those tried with a habit.
struct PracticeState: Codable, Equatable {
    var version = 1
    var refused: Set<String> = []
    /// Practice → day the habit was created (yyyy-MM-dd). The habit stays after the two weeks: nothing is taken out alone.
    var tried: [String: String] = [:]
    /// Practices tried with a habit the member had before: « Retirer » ends the trial and leaves that habit alone.
    var ownHabit: Set<String>?
    /// Practices whose two weeks are over and whose habit was kept: the question is not asked again.
    var kept: Set<String>?
}

/// A habit created for two weeks, as its row tells it.
struct PracticeTrial: Equatable {
    static let length = 14
    let practice: String
    /// Today included. Zero: the two weeks are over, and the row asks « Garder » or « Arrêter » until it is answered.
    let left: Int
    var isOver: Bool { left == 0 }
    var text: String { "Essai, encore \(FrenchCount.count(left, "jour", "jours"))" }
}

@MainActor final class PracticeStore: ObservableObject {
    static let shared = PracticeStore()
    static let damagedText = "Tes choix de Bonnes pratiques étaient illisibles. L’ancien fichier est gardé à côté."
    static let saveFailedText = "Ton choix n’a pas pu être enregistré. Rien n’a changé. Vérifie l’espace libre de ton Mac, puis réessaie."

    @Published private(set) var state = PracticeState()
    @Published var notice: String?
    /// The practice another page asks to open; the page takes it when it is shown.
    @Published var request: String?
    private let folder: () -> URL
    private var file: KeptJSONFile<PracticeState> { .init(url: folder().appendingPathComponent("state.json")) }

    init(folder: @escaping () -> URL = { AppPaths.applicationSupportDirectory.appendingPathComponent("Practices", isDirectory: true) }) {
        self.folder = folder
    }

    /// Reads the file again; writes nothing.
    func reload() {
        let next: PracticeState
        switch file.load() {
        case .missing: next = PracticeState()
        case .value(let value): next = value
        case .damaged(let previous): next = previous ?? PracticeState(); if notice == nil { notice = Self.damagedText }
        }
        if next != state { state = next }
    }

    func status(_ practice: Practice, links: PracticesLinks, steps: Int? = nil) -> PracticeStatus {
        if state.refused.contains(practice.id) { return .refused }
        if case .habit(let name, _) = practice.action, state.tried[practice.id] != nil, links.hasHabit?(name) ?? true { return .trying }
        if practice.id == "steps", let steps, steps >= PracticeSteps.target { return .doing }
        return .none
    }

    func refuse(_ practice: Practice) { change { $0.refused.insert(practice.id) } }
    func allow(_ practice: Practice) { change { $0.refused.remove(practice.id) } }

    /// Creates the habit once: a second click, or a habit of the same name already there, creates nothing.
    func startTrying(_ practice: Practice, links: PracticesLinks, now: Date) {
        guard case .habit(let name, let moment) = practice.action, let create = links.createHabit,
              status(practice, links: links) == .none else { return }
        let own = links.hasHabit?(name) == true
        guard own || create(name, moment) else { notice = "L’habitude n’a pas pu être créée."; return }
        change {
            $0.tried[practice.id] = GoalongSystemSourceFiles.dayKey(now)
            $0.kept?.remove(practice.id); $0.ownHabit?.remove(practice.id)
            if own { $0.ownHabit = ($0.ownHabit ?? []).union([practice.id]) }
        }
    }

    func stopTrying(_ practice: Practice, links: PracticesLinks) {
        guard case .habit(let name, _) = practice.action, let remove = links.removeHabit else { return }
        guard state.ownHabit?.contains(practice.id) == true || remove(name) else { notice = "L’habitude n’a pas pu être retirée."; return }
        change { $0.tried[practice.id] = nil; $0.ownHabit?.remove(practice.id); $0.kept?.remove(practice.id) }
    }

    /// The trial of this habit. None for a habit the member had before, one already kept, or one written again later.
    func trial(_ habit: Habit, today: HabitDay) -> PracticeTrial? {
        guard habit.kind == .simple else { return nil }
        for (id, key) in state.tried where state.ownHabit?.contains(id) != true && state.kept?.contains(id) != true {
            guard case .habit(let name, _)? = Practice.find(id)?.action, let start = HabitDay(key: key), habit.created <= start,
                  habit.name.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame else { continue }
            return PracticeTrial(practice: id, left: min(PracticeTrial.length, max(0, PracticeTrial.length - (today - start))))
        }
        return nil
    }
    /// « Garder »: the habit goes on, and the question goes. Returns what « Annuler » does; nil: not saved.
    func keep(_ trial: PracticeTrial) -> (() -> Void)? {
        change { $0.kept = ($0.kept ?? []).union([trial.practice]) }
        guard state.kept?.contains(trial.practice) == true else { return nil }
        return { [weak self] in self?.change { $0.kept?.remove(trial.practice) } }
    }
    /// « Arrêter », once the habit is stopped. Returns what « Annuler » does.
    func end(_ trial: PracticeTrial) -> () -> Void {
        let day = state.tried[trial.practice]
        change { $0.tried[trial.practice] = nil }
        return { [weak self] in self?.change { $0.tried[trial.practice] = day } }
    }

    /// The file first: the page never shows a choice that is not kept.
    private func change(_ edit: (inout PracticeState) -> Void) {
        var next = state
        edit(&next)
        guard next != state else { return }
        do { try file.save(next); state = next; notice = nil } catch { notice = Self.saveFailedText }
    }
}
#endif
