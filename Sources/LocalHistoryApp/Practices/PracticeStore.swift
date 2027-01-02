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
            if own { $0.ownHabit = ($0.ownHabit ?? []).union([practice.id]) }
        }
    }

    func stopTrying(_ practice: Practice, links: PracticesLinks) {
        guard case .habit(let name, _) = practice.action, let remove = links.removeHabit else { return }
        guard state.ownHabit?.contains(practice.id) == true || remove(name) else { notice = "L’habitude n’a pas pu être retirée."; return }
        change { $0.tried[practice.id] = nil; $0.ownHabit?.remove(practice.id) }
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
