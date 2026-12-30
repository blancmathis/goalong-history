#if os(macOS)
import Foundation
import LocalHistoryCore

/// T-mobile D4: `work.correct`, the « OK » and the « Compte pour » of a row of the Journal, written by `GoalongWorkStore` as
/// the Mac's own menu does (`JournalCount`). « Toujours » stays on the Mac.
extension PhoneLinkJournalPage {
    static let taskLimit = 8

    var actions: [PhoneLinkActionType] {
        [PhoneLinkActionType(name: "work.correct", right: .journal, keeps: nil) { [unowned self] in try await correct($0) }]
    }

    /// What a row counts for, as the phone showed it. Not its end: the row that goes on grows at each minute.
    nonisolated static func rev(_ block: GoalongDayBlocks.Block, _ zone: TimeZone) -> String {
        PhoneLinkJSON.print(["start": PhoneLinkJSON.iso(block.start, zone), "class": kind(block.kind), "task": PhoneLinkJSON.orNull(block.task), "mixed": block.isMixed] as [String: Any])
    }

    /// Nil: a phone may correct. Work measured by a promise is corrected on the Mac, which warns first; the same for a task
    /// whose stake blocks lists (contract §6.4).
    func refusal(_ now: Date) -> PhoneLinkRefusal? {
        let commitments = GoalongWorkStore.openCommitments(controller: environment.now.concentration(), store: FocusStore(directory: sources.plans()))
        guard FocusCommitmentRules.reclassifyWarning(commitments, at: now) != nil || commitments?.contains(where: { $0.result == nil && $0.kind == .task && $0.stake != nil }) != false else { return nil }
        return PhoneLinkRefusal(.needsMac, "Un engagement en cours mesure ce temps : corrigez-le sur le Mac.")
    }

    /// `{day, start, class: work | other, task?}`: `start` and `base` are those of the row. All the visits of its windows follow.
    private func correct(_ action: PhoneLinkAction) async throws -> PhoneLinkActionResult {
        let day = try action.day("day"), base = try action.requiredBase(), calendar = sources.calendar(), zone = environment.timeZone(), store = sources.work()
        guard Self.window.contains(day - HabitDay(environment.wallClock(), calendar: calendar)) else { throw PhoneLinkRefusal(.badRequest, "day invalide.") }
        guard let start = (action.args["start"] as? String).flatMap(PhoneLinkJSON.date) else { throw PhoneLinkRefusal(.badRequest, "start (ISO 8601) manquant.") }
        let task = try action.words("task", maximum: 80).flatMap(GoalongWorkClassification.cleanTask)
        let choice: JournalCount.Choice
        switch action.args["class"] as? String {
        case "work": choice = .work(task: task.map { name in store.knownTasks.first { $0.localizedCaseInsensitiveCompare(name) == .orderedSame } ?? name })
        case "other": choice = .other
        default: throw PhoneLinkRefusal(.badRequest, "class : work ou other.")
        }
        if let refusal = refusal(environment.wallClock()) { throw refusal }
        let verdicts = sources.verdicts(), date = day.start(calendar: calendar), root = sources.history()
        // A read that had begun may be older than the last answer: the second one is sure. A long day takes a few seconds.
        var answer = await read(day, verdicts, waits: true)
        for _ in 0..<5 { answer = await read(day, verdicts, waits: true); if !answer.isReading { break } }
        let queue = GoalongWorkStateModel.readQueue
        // The title of a window makes the correction precise. It stays on the Mac.
        let named = await titles.answer(day, waits: true) { _ in
            await withCheckedContinuation { go in
                queue.async { go.resume(returning: GoalongWorkClassification.observe(root: root, day: date, shouldContinue: { true })?.labels.compactMapValues(\.title) ?? [:]) }
            }
        }
        // From here nothing waits.
        guard !answer.isReading, let measured = answer.value, named.value != nil || named.failure != nil, sources.verdicts() == verdicts else {
            throw PhoneLinkRefusal(.off, "Le Mac lit encore ce jour. Réessayez dans un instant.")
        }
        if let refusal = refusal(environment.wallClock()) { throw refusal }
        let blocks = measured.day.blocks.blocks
        guard let block = blocks.first(where: { Self.rev($0, zone) == base }) ?? blocks.first(where: { $0.start <= start.addingTimeInterval(1) && start < $0.end }) else {
            throw PhoneLinkRefusal(.notFound, "Cette ligne n’est plus dans le Journal.")
        }
        guard let count = JournalCount(block, day: measured.day, verdicts: verdicts) else { throw PhoneLinkRefusal(.needsMac, "Goalong n’a pas gardé les fenêtres de cette ligne.") }
        let result = PhoneLinkActionResult(pages: [name, "trends", "home"])
        if count.choice == choice, count.windows.allSatisfy({ store.entry(for: $0.key)?.byOwner == true }) {
            var same = result
            same.applied = false
            return same
        }
        guard Self.rev(block, zone) == base else {
            throw PhoneLinkRefusal(.conflict, "Cette ligne a changé sur le Mac.", extra: ["current": Self.row(.block(block), id: "r", zone)])
        }
        // Time that becomes work counts at once for a rule that waits for it.
        if case .work = choice, count.kind != .work, let refusal = environment.blocking()?.phoneRefusal(measure: .work) { throw refusal }
        count.apply(choice, always: false, day: date, titles: named.value ?? [:], store: store)
        guard store.lastError == nil else { throw PhoneLinkRefusal(.off, "Le Mac n’a pas pu enregistrer ce changement. Réessayez.") }
        return result
    }
}
#endif
