#if os(macOS)
import Foundation
import LocalHistoryCore

/// What the editor of a schedule rule holds. `lock` is the stored lock of the rule's ranges.
struct BlockRuleDraft: Equatable {
    var weekdays: Set<Int> = Set(1...5)
    var startMinute = 9 * 60
    var endMinute = 12 * 60
    var listIDs: Set<UUID> = []
    var red = false
    var intensity = 0.6
    /// Nil = the brightness stays free.
    var brightness: Double?
    /// « Petit à petit »: `intensity` and `brightness` are the levels at the end. Nil = at once.
    var ramp: ScreenRamp?
    var lock: BlockLock = .free
    /// T-060 L2b: the password of a « Mot de passe » rule, nil = the global one. Ignored for another lock.
    var passwordProfileID: UUID?
    /// A rule with the red screen only can be switched off without being removed.
    var paused = false
    /// « Prévenir avant » the hours of a rule that blocks, in minutes. Nil = no banner.
    var warnMinutes: Int?
    /// « Surveillance » checked, with its settings (T-050 B1). Nil = unchecked.
    var surveillance: JevInterventionSettings?
    /// « Pauses » of the rule or session (T-050 D1). Nil = no pause. Change it with `setPause`.
    private(set) var pause: PausePolicy?
    /// The rule's pause when the editor opened: an unchanged pause is not written again.
    private(set) var originalPause: PausePolicy?
    /// The original pause is a list's former pauses (its id is the list's): a change gets its own pool.
    private var originalLegacy = false
    /// « Passages » of the rule (T-deblocage D1b). Nil = none.
    var passes: BlockPasses?
    /// The rule's passes when the editor opened: unchanged ones are not written again.
    private(set) var originalPasses: BlockPasses?

    init() {}

    init(_ rule: BlockRule) {
        weekdays = rule.key.weekdays; startMinute = rule.key.start; endMinute = rule.key.end
        listIDs = Set(rule.lists.map(\.id))
        warnMinutes = rule.lists.lazy.compactMap(\.warnMinutes).first
        lock = rule.key.lock; passwordProfileID = rule.key.passwordProfileID
        if let part = rule.red {
            red = part.intensity > 0 || part.brightness == nil
            if red { intensity = part.intensity }
            brightness = part.brightness
            ramp = part.ramp
            paused = !part.enabled
        }
        surveillance = rule.jev?.settings
        pause = rule.pause; originalPause = rule.pause
        originalLegacy = rule.lists.contains { $0.id == rule.pause?.id }
        passes = rule.passes; originalPasses = rule.passes
    }

    /// A new pause for the rule. Back to the opening values = unchanged. A change of a list's former pauses gets a new
    /// pool, so the rule's lists share one budget.
    mutating func setPause(_ value: PausePolicy?) {
        guard var value else { pause = nil; return }
        if let original = originalPause {
            var same = value; same.id = original.id
            if same == original { pause = original; return }
            // The timer's choice (T-portage E1) changes no budget: the former pauses keep their pool.
            same.stopsTimer = original.stopsTimer
            if originalLegacy, value.id == original.id, same != original { value.id = UUID() }
        }
        pause = value
    }

    /// For a prepared session or a preset: the pause it was saved with, as the opening value.
    mutating func loadPause(_ value: PausePolicy?) { pause = value; originalPause = value; originalLegacy = false }

    var passesChanged: Bool { passes != originalPasses }
    /// The counter that passes chosen now would use: the rule's, else its first range. Passes removed then added again
    /// are not full again.
    func passCounter(of rule: BlockRule?) -> UUID { passes?.id ?? originalPasses?.id ?? rule?.lists.first?.rangeIDs.first ?? UUID() }

    var pauseChanged: Bool { pause != originalPause }
    /// Only « Pendant une pause, le minuteur » changed: each list keeps its own pauses.
    var pauseTimerOnly: Bool {
        guard var value = pause, let original = originalPause, value != original else { return false }
        value.stopsTimer = original.stopsTimer
        return value == original
    }

    var hasRedPart: Bool { red || brightness != nil }
    /// A rule « tout le temps » never begins.
    var warning: Int? { key.isAlways ? nil : warnMinutes }
    /// The password profile the ranges get: only for « Mot de passe ».
    var profile: UUID? { lock == .password ? passwordProfileID : nil }
    /// The key of the rule's ranges.
    var key: BlockRule.Key { BlockRule.Key(weekdays: weekdays, start: startMinute, end: endMinute, lock: lock, passwordProfileID: profile) }
    /// A new range with the rule's days, hours, lock and password.
    var newRange: BlockProgramRange {
        var range = BlockProgramRange(weekdays: weekdays, startMinute: startMinute, endMinute: endMinute, lock: lock)
        range.passwordProfileID = profile
        return range
    }

    /// Why the rule cannot be saved as it is. Nil = it can be handed to the engines.
    var problem: String? {
        if weekdays.isEmpty || startMinute == endMinute { return tu("Choisissez au moins un jour et deux heures différentes.") }
        if listIDs.isEmpty && !hasRedPart && surveillance == nil { return tu("Choisissez ce que la règle fait.") }
        if surveillance != nil, profile != nil {
            return tu("La surveillance s’arrête avec le mot de passe de blocage : choisissez-le pour cette règle.")
        }
        return nil
    }
}

/// A rule saved as writes to the two engines. The engines keep every check: this plan only says which
/// ranges change. Ranges already in a rule keep their identifier, so holds, skips and blocks in progress stay
/// tied to them.
enum BlockRulePlan {
    struct Writes {
        var lists: [BlockList] = []
        var red: [BraiseController.RangeWrite] = []
        var deleting: Set<UUID> = []
        var jev: [JevRangeWrite] = []

        var touchesRed: Bool { !red.isEmpty || !deleting.isEmpty }
        var isEmpty: Bool { lists.isEmpty && !touchesRed && jev.isEmpty }
    }

    /// The writes that turn `rule` into `draft`. A nil draft removes the rule; a nil rule creates one. Pure.
    static func writes(_ draft: BlockRuleDraft?, replacing rule: BlockRule?, lists: [BlockList],
                       red: RedScreenProgram?) -> Writes {
        var result = Writes()
        let carried = Dictionary((rule?.lists ?? []).map { ($0.id, Set($0.rangeIDs)) }, uniquingKeysWith: { $0.union($1) })
        let changed = draft.map { rule == nil || $0.pauseChanged } ?? false
        let timerOnly = draft?.pauseTimerOnly ?? false
        let shared = draft.map { $0.pause.map { lists.map(\.id).contains($0.id) } != true } ?? false
        /// The pause of a new range: the rule's when it is changed or its own pool; else the list's former pauses, as
        /// before (T-050 D1).
        func newPause(_ list: BlockList, _ draft: BlockRuleDraft) -> PausePolicy? {
            if (changed && !timerOnly) || shared { return draft.pause }
            var own = list.breaks.map { PausePolicy.migrated($0, listID: list.id, lock: draft.lock) }
            if timerOnly { own?.timerStops = draft.pause?.timerStops == true }
            return own
        }
        // « Verrouillé » has no pass: a new rule is written without any; a saved one keeps its setting.
        let passes = rule == nil && draft?.lock == .locked ? nil : draft?.passes
        /// The first range of a new rule takes the counter's id: the same counter is found again later (`passCounter`).
        var firstID = rule == nil ? passes?.id : nil
        for list in lists {
            let own = carried[list.id] ?? []
            var next = list
            if let draft, draft.listIDs.contains(list.id) {
                if own.isEmpty {
                    if !next.program.ranges.contains(where: { BlockRule.Key($0) == draft.key }) {
                        var range = draft.newRange
                        range.pause = newPause(list, draft); range.warnMinutes = draft.warning
                        // A list added to a rule joins its passes, changed or not.
                        range.passes = passes
                        if let id = firstID { range.id = id; firstID = nil }
                        next.program.ranges.append(range)
                    }
                } else {
                    next.program.ranges = next.program.ranges.map { range in
                        guard own.contains(range.id) else { return range }
                        var value = edited(range, draft)
                        value.warnMinutes = draft.warning
                        if timerOnly { value.pause?.timerStops = draft.pause?.timerStops == true } else if changed { value.pause = draft.pause }
                        if draft.passesChanged { value.passes = passes }
                        return value
                    }
                }
            } else {
                next.program.ranges.removeAll { own.contains($0.id) }
            }
            if next != list { result.lists.append(next) }
        }
        if let draft, let settings = draft.surveillance {
            let range = JevSurveillanceRange(id: rule?.jev?.rangeID ?? UUID(), weekdays: draft.weekdays,
                                             startMinute: draft.startMinute, endMinute: draft.endMinute, lock: draft.lock,
                                             settings: settings,
                                             pause: changed || shared || rule?.jev == nil ? draft.pause : rule?.jev?.pause)
            if rule?.jev == nil || rule?.jev?.settings != settings || rule?.key != range.key || rule?.jev?.pause != range.pause {
                result.jev = [.save(range)]
            }
        } else if let part = rule?.jev {
            result.jev = [.delete(part.rangeID)]
        }
        guard let program = red else { return result }
        let existing = rule?.red.flatMap { part in program.program.ranges.first { $0.id == part.rangeID } }
        if let draft, draft.hasRedPart {
            let range = existing.map { edited($0, draft) }
                ?? draft.newRange
            let intensity = draft.red ? draft.intensity : 0
            let enabled = draft.listIDs.isEmpty ? !draft.paused : true
            // A whole day has no evening to go down.
            let ramp = draft.key.isAlways ? nil : draft.ramp?.fitted(range.durationMinutes)
            let same = existing == range && program.ramp(of: range.id) == ramp && program.intensity(of: range.id) == intensity
                && program.brightness(of: range.id) == draft.brightness && program.disabled.contains(range.id) != enabled
            if !same {
                result.red = [BraiseController.RangeWrite(range: range, intensity: intensity, enabled: enabled,
                                                          brightness: .some(draft.brightness), ramp: .some(ramp))]
            }
        } else if let existing {
            result.deleting = [existing.id]
        }
        return result
    }

    /// The range with the rule's days and hours. Its stored lock is rewritten only when the rule's lock changes.
    private static func edited(_ range: BlockProgramRange, _ draft: BlockRuleDraft) -> BlockProgramRange {
        var next = range
        next.weekdays = draft.weekdays; next.startMinute = draft.startMinute; next.endMinute = draft.endMinute
        if next.effectiveLock != draft.lock { next.lock = draft.lock }
        next.passwordProfileID = draft.profile
        return next
    }

    /// Checks both engines, then writes: the lists in one change, then the red ranges in one change. A refusal
    /// of either engine comes back as its own words and nothing is written. Nil = saved.
    /// The « Surveillance » block is checked with the others and written last.
    /// P3 (T-059): a weakening of a protected rule, running or not, needs the strongest stop it touches. It is asked
    /// once (`confirmStop`, which passes it in `grant`), then every engine checks the grant itself; « Verrouillé » refuses.
    @MainActor static func apply(_ writes: Writes, blocking: BlockingController?, braise: BraiseController?,
                                 surveillance: JevSurveillanceStore? = nil, now: Date = Date(),
                                 grant: RuleStopGrant = .shared,
                                 confirmStop: ((BlockLock) -> Bool)? = nil,
                                 confirmProfileStop: ((BlockLock, Set<UUID?>) -> Bool)? = nil,
                                 askPassword: ((String) -> String?)? = nil) -> String? {
        let confirmStop = confirmStop ?? { RuleStopGrant.confirm($0, grant: grant) }
        let confirmProfileStop = confirmProfileStop ?? { RuleStopGrant.confirm($0, keys: $1, grant: grant) }
        if !writes.jev.isEmpty, surveillance == nil { return "La surveillance n’a pas pu être enregistrée. Relance Goalong, puis réessaie." }
        if !writes.lists.isEmpty, blocking == nil { return tu("Le blocage est désactivé. Activez-le dans Réglages › Modules.") }
        if writes.touchesRed, braise == nil { return "L’écran rouge n’est pas disponible sur ce Mac pour l’instant." }
        var asked = false
        defer { if asked { grant.revoke() } }
        // Mathis (2026-11-21): a running « Mot de passe » range ends with the password. Deleting or weakening its rule
        // asks it, stops the window in progress, then goes on; the same password passes the rule's stop below.
        // T-057 L4 (blocage-05): every check that can refuse runs before that stop. A refusal of the lists (a joined
        // rule whose list is still running) used to come after the red window was already ended: now nothing moves.
        var runningRed: Set<UUID> = []
        var password: String?
        if writes.touchesRed, let braise {
            runningRed = braise.runningPasswordRanges(writes.red, deleting: writes.deleting)
            if !runningRed.isEmpty {
                // T-060 L2b: one typed password stops windows of one password only.
                let runningKeys = braise.passwordKeys(of: runningRed)
                guard runningKeys.count <= 1 else { return BraiseController.severalPasswordsText }
                let action = writes.red.isEmpty ? "Supprimer la règle" : "Modifier la règle"
                guard let given = (askPassword ?? { RuleStopGrant.askPassword(action: $0, key: runningKeys.first ?? nil, grant: grant) })(action) else { return RuleStopGrant.keptText }
                if given.isEmpty { return BlockingController.emptyPasswordText }
                // The window checked it already; checked here when a caller brings its own question.
                if !grant.covers(.password, keys: [runningKeys.first ?? nil]),
                   let refusal = grant.pass(.password, proof: .password(given), key: runningKeys.first ?? nil) { return refusal }
                asked = true; password = given
            }
        }
        var stop = BlockLock.free
        func raise(_ lock: BlockLock?) { if let lock, lock.strength > stop.strength { stop = lock } }
        // T-060 L2b: the passwords a « Mot de passe » stop names, from each engine whose own stop is « Mot de passe ».
        var keys: Set<UUID?> = []
        for write in writes.jev {
            switch surveillance?.check(write, now: now) {
            case .refused(let reason): return reason
            case .stop(let lock): raise(lock); if lock == .password { keys.insert(nil) }
            default: continue
            }
        }
        for list in writes.lists {
            let need = blocking?.weakeningStop(list)
            raise(need)
            if need == .password { keys.formUnion(blocking?.weakeningKeys(list) ?? [nil]) }
        }
        if writes.touchesRed, let braise {
            // Before the running windows end: the stop the change needs once they are ended (never weaker than after).
            do {
                let need = runningRed.isEmpty ? braise.weakeningStop(writes.red, deleting: writes.deleting)
                    : try braise.idleWeakeningStop(writes.red, deleting: writes.deleting)
                raise(need)
                if need == .password { keys.formUnion(braise.weakeningKeys(writes.red, deleting: writes.deleting)) }
            } catch { return words(error) }
        }
        if keys.isEmpty { keys = [nil] }
        if stop == .locked { return RuleStopGrant.lockedText }
        // The stop is passed before the checks: each engine then reads the same grant, used for this change only.
        if stop != .free, !grant.covers(stop, keys: keys) {
            let passed = stop == .password && keys != [nil] ? confirmProfileStop(stop, keys) : confirmStop(stop)
            guard passed, grant.covers(stop, keys: keys) else { return RuleStopGrant.keptText }
            asked = true
        }
        for write in writes.jev {
            switch surveillance?.check(write, now: now) {
            case .refused(let reason): return reason
            case .stop(let lock): return RuleStopGrant.needText(lock)
            default: continue
            }
        }
        if let blocking {
            for list in writes.lists {
                if case .refused(let reason) = blocking.editCheck(list) { return "« \(list.name) » : \(reason)" }
            }
        }
        if let braise, let password {
            for id in runningRed.sorted(by: { $0.uuidString < $1.uuidString }) {
                if let refusal = RedScreenPasswordSheet.stopWords(braise.stopRange(id, password: password)) { return refusal }
            }
            // The windows just ended: the real stop of the red change, read again (a stricter one still refuses).
            if let need = braise.weakeningStop(writes.red, deleting: writes.deleting), need != .free,
               !grant.covers(need, keys: braise.weakeningKeys(writes.red, deleting: writes.deleting)) {
                return need == .locked ? RuleStopGrant.lockedText : RuleStopGrant.needText(need)
            }
        }
        if writes.touchesRed, let braise {
            do { try braise.checkRanges(writes.red, deleting: writes.deleting) } catch { return words(error) }
        }
        if !writes.lists.isEmpty, let refusal = blocking?.saveAll(writes.lists) { return refusal }
        if writes.touchesRed, let braise {
            do { try braise.saveRanges(writes.red, deleting: writes.deleting) } catch {
                return writes.lists.isEmpty ? words(error) : "Les listes sont enregistrées, pas l’écran rouge. \(words(error))"
            }
        }
        if let surveillance {
            for write in writes.jev where !surveillance.apply(write, now: now) && surveillance.restoredNotice == ProtectedFloor.unsavedText {
                return ProtectedFloor.unsavedText
            }
        }
        return nil
    }

    private static func words(_ error: Error) -> String {
        (error as? RedScreenRefusal)?.message ?? error.localizedDescription
    }
}
#endif
