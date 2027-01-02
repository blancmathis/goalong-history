#if os(macOS)
import Foundation
import LocalHistoryCore

// The rules « tant que je n’ai pas fait… » in the engine (T-deblocage D1b), and what the screens call. The blocks are
// computed beside the programs, as those of the routines: never written in `sessions` nor `heldPrograms`.
// Dates given to the screens are in the wall frame; every other one is in the trusted frame.

/// Presentation only: what a pass can do on the screen of a blocked app, or in the page.
struct BlockPassOffer: Hashable {
    var blockID: UUID
    var left: Int
    /// When passes come back (wall time).
    var next: Date
    /// True: « Passer aujourd’hui ». False: « Passer cette fois » (a rule with fixed hours).
    var isDay: Bool
    /// Why it cannot be taken now. Nil: it can.
    var refusal: String?

    /// « Passer aujourd’hui · il en reste 1 ».
    var button: String { "\(isDay ? "Passer aujourd’hui" : "Passer cette fois") · il en reste \(left)" }
}

/// Presentation only: what the screen of a blocked app says of the rule « tant que » that closes it.
struct BlockUntilOffer: Hashable {
    var ruleID: UUID
    /// « Courir d’abord ».
    var line: String
    /// « 1 fois sur 3 cette semaine », « étape 3 sur 7 ». Nil: nothing more to say.
    var progress: String?
    /// The « C’est fait » button: a habit that nothing measures.
    var canDeclare: Bool
    /// The day in progress is counted already: doing it again today opens nothing.
    var isMarked = false
    /// The routine to go on with.
    var routineID: UUID?
    var hasBegun = false
    /// Wall time. Nil: no limit hour.
    var limit: Date?
    var pass: BlockPassOffer?
    /// Several things, or a measure: one line each. Empty: one habit or one routine, said by the fields above.
    var steps: [BlockUntilStep] = []
    /// One of them is enough.
    var isAny = false
    /// « Vérifier maintenant »: Goalong measures one of them.
    var canCheck: Bool { steps.contains { $0.thing.kind.isMeasured && !$0.isDone } }
}

/// Presentation only: one thing of the rule on the screen.
struct BlockUntilStep: Hashable {
    var thing: BlockUntilThing
    var title: String
    var isDone = false
    /// « fait à 09:10 », « 38 min sur 1 h ». Nil: nothing more to say.
    var detail: String?
    /// Why Goalong cannot verify it now.
    var reason: String?
    /// « C’est fait », for this thing alone.
    var canDeclare = false
    /// « Reprendre »: the recording is paused.
    var canResume = false
    /// The routine to go on with.
    var routineID: UUID?
    var hasBegun = false
}

extension BlockingController {
    /// Where a rule stands, for the page « Blocage ». Dates in the wall frame.
    struct UntilState: Equatable, Identifiable {
        enum Moment: Equatable {
            case running(end: Date), done, notPlanned, skipped(until: Date), waiting(next: Date?)
            case broken(BlockUntilReading.Broken)
        }
        var id: UUID { rule.id }
        var rule: BlockUntilRule
        var titles: [String]
        var moment: Moment
        var progress: String?
        /// Nil: the rule has no passes.
        var passesLeft: Int?
        /// Why a thing still to do cannot be verified now.
        var blind: String?
    }

    static let untilLaunchWait: TimeInterval = 10
    /// A measure takes longer to read than a file. Until then the rule closes and nothing can be declared.
    static let untilMeasureWait: TimeInterval = 60
    static let untilReadOnly = "Réglable quand la règle ne bloque pas."
    static let untilStoreText = "Le fichier de blocage est indisponible."

    // MARK: Reading

    var untilRules: [BlockUntilRule] { (snapshot.untilRules ?? []).compactMap(\.rule) }
    /// Rules kept in the file that this build cannot read: they block nothing, and the page says so.
    var unreadableUntilRules: Int { (snapshot.untilRules ?? []).filter { $0.rule == nil }.count }
    func untilRule(_ id: UUID) -> BlockUntilRule? { untilRules.first { $0.id == id } }

    /// `rule`: the rule that waits for it. Under any level but « Libre », switching « Nouvelle interface » off frees nothing:
    /// what is done is still read. Without a rule (a new setting), « off » stays off.
    private func fact(_ thing: BlockUntilThing, of rule: BlockUntilRule? = nil) -> BlockUntilFact {
        if case .other = thing.kind { return .missing }
        if thing.kind.isMeasured, !thing.isKnownMeasure { return .missing }
        var value = untilFacts?(thing) ?? .pending
        if value == .off, let rule, effectiveLock(rule.lock, key: rule.passwordProfileID) != .free { value = untilFactsWhenOff?(thing) ?? value }
        return thing.kind.isMeasured ? measureFact(thing, value) : value
    }
    /// A measure not read yet is not done: it never opens by itself. After a minute, it cannot be verified.
    private func measureFact(_ thing: BlockUntilThing, _ value: BlockUntilFact) -> BlockUntilFact {
        var progress: BlockUntilProgress
        switch value {
        case .known(let read): progress = read
        case .pending: progress = BlockUntilProgress(title: "", blind: now < startedAt.addingTimeInterval(Self.untilMeasureWait) ? nil : .late)
        case .unreadable: progress = BlockUntilProgress(title: "", blind: .unreadable)
        case .missing, .off: return value
        }
        progress.source = .measured; progress.title = thing.measuredTitle ?? progress.title
        return .known(progress)
    }
    /// Where one thing of a rule stands on a day of the engine.
    private func state(_ thing: BlockUntilThing, of rule: BlockUntilRule, on day: String) -> BlockUntilState {
        guard let civil = BlockUntilDay.civil(day, calendar: civilCalendar) else { return .missing }
        return thing.state(fact(thing, of: rule), on: civil, calendar: civilCalendar,
                           mark: .find(snapshot.untilMarks, thing, rule: rule.id, on: civil, calendar: civilCalendar))
    }
    private func reading(_ rule: BlockUntilRule, on day: String, at date: Date) -> BlockUntilReading {
        rule.reading(on: day, calendar: civilCalendar, waits: date < startedAt.addingTimeInterval(Self.untilLaunchWait),
                     marks: snapshot.untilMarks, facts: { self.fact($0, of: rule) })
    }
    private func isSkipped(_ rule: BlockUntilRule, at date: Date) -> Bool { snapshot.programSkips?[rule.id].map { $0 > date } == true }
    /// Without the deleted lists, which block nothing.
    private func untilWindows(_ rule: BlockUntilRule, at now: Date) -> [BlockUntilRule.Window] {
        rule.windows(at: now, calendar: civilCalendar, hold: snapshot.untilHeld?[rule.id]).compactMap { window in
            var window = window
            window.listIDs = window.listIDs.filter { list($0) != nil }
            return window.listIDs.isEmpty ? nil : window
        }
    }
    private func untilWindow(_ rule: BlockUntilRule, at now: Date) -> BlockUntilRule.Window? {
        untilWindows(rule, at: now).first { $0.start <= now && $0.end > now }
    }

    /// The rules in force at `now`. No pause and no quota of their own: closed means closed.
    func untilBlocks(at now: Date) -> [BlockingActiveBlock] {
        untilRules.compactMap { rule in
            guard !isSkipped(rule, at: now), let window = untilWindow(rule, at: now), reading(rule, on: window.day, at: now) == .closed else { return nil }
            let lock = effectiveLock(rule.lock, key: rule.passwordProfileID)
            var block = BlockingActiveBlock(id: rule.id, listIDs: window.listIDs, start: window.start, end: window.end, lock: lock, origin: .until(rule.id))
            if lock == .password { block.passwordProfileID = rule.passwordProfileID }
            return block
        }
    }

    /// The next window of each rule that would close something, as `routineStarts`.
    func untilStarts(after now: Date) -> [(id: UUID, listIDs: [UUID], date: Date)] {
        untilRules.compactMap { rule in
            untilWindows(rule, at: now).first { $0.start > now && !isSkipped(rule, at: $0.start) && reading(rule, on: $0.day, at: $0.start) == .closed }
                .map { (id: rule.id, listIDs: $0.listIDs, date: $0.start) }
        }
    }
    /// Routines and rules « tant que » together: what is computed and not in `document`.
    func computedStarts(after now: Date) -> [(id: UUID, listIDs: [UUID], date: Date)] { routineStarts(after: now) + untilStarts(after: now) }

    /// Launch: when what was not read yet stops closing.
    var untilWaitEnd: Date? { untilFacts == nil && !untilRules.isEmpty ? startedAt.addingTimeInterval(Self.untilLaunchWait) : nil }

    /// « Arrêter » and « Passer » hold until the day of the rule ends (4 h).
    func untilDayEnd(_ block: BlockingActiveBlock) -> Date {
        max(block.end, untilRule(block.id).flatMap { untilWindow($0, at: now) }?.dayEnd ?? block.end)
    }

    /// The day a rule is read on: the one of its window in progress, else the day in progress.
    private func untilDay(of rule: BlockUntilRule, at now: Date) -> String {
        untilWindow(rule, at: now)?.day ?? BlockUntilDay.key(BlockUntilDay.civil(at: now, calendar: civilCalendar), calendar: civilCalendar)
    }

    // MARK: Measures

    /// The marks of the periods in progress, with those of the goals reached now. Nil: none.
    func untilMarks(at now: Date) -> [BlockUntilMark]? {
        let rules = untilRules
        var marks = (snapshot.untilMarks ?? []).filter { mark in mark.until > now && rules.contains { $0.id == mark.rule } }
        for rule in rules where rule.things.contains(where: \.kind.isMeasured) {
            guard let civil = BlockUntilDay.civil(untilDay(of: rule, at: now), calendar: civilCalendar) else { continue }
            for thing in rule.things where thing.kind.isMeasured && BlockUntilMark.find(marks, thing, rule: rule.id, on: civil, calendar: civilCalendar) == nil {
                guard thing.state(fact(thing, of: rule), on: civil, calendar: civilCalendar).isDone else { continue }
                marks.append(BlockUntilMark(thing, rule: rule.id, on: civil, at: now, declared: false, calendar: civilCalendar))
            }
        }
        return marks.isEmpty ? nil : marks
    }

    /// What is worth measuring now: what a rule still waits for. Asked by `UntilMeasures`.
    func untilWants() -> UntilMeasures.Wants {
        var wants = UntilMeasures.Wants()
        for rule in untilRules {
            let measured = rule.things.filter { $0.kind.isMeasured && $0.isKnownMeasure }
            guard !measured.isEmpty else { continue }
            wants.hasRules = true
            let day = untilDay(of: rule, at: now)
            let open = measured.filter { !state($0, of: rule, on: day).isDone && fact($0, of: rule) != .off }
            guard !open.isEmpty else { continue }
            for thing in open where !wants.things.contains(thing) { wants.things.append(thing) }
            // Ten minutes ahead too: a goal reached before the hour never closes anything.
            if !wants.isClosing { wants.isClosing = untilWindows(rule, at: now).contains { $0.start <= now.addingTimeInterval(600) && $0.end > now } }
        }
        return wants
    }

    /// Why time cannot be classed as work now: a rule that is not « Libre » still waits for work in the period in progress.
    /// Nil: it can. Read again at the click.
    func untilReclassifyRefusal() -> String? {
        for rule in untilRules where effectiveLock(rule.lock, key: rule.passwordProfileID) != .free {
            let day = untilDay(of: rule, at: now)
            guard let thing = rule.things.first(where: { $0.kind == .work && !state($0, of: rule, on: day).isDone }), reading(rule, on: day, at: now) == .closed,
                  let civil = BlockUntilDay.civil(day, calendar: civilCalendar) else { continue }
            let last = BlockUntilDay.key(BlockUntilDay.span(thing.per, of: civil, calendar: civilCalendar).last, calendar: civilCalendar)
            guard untilWindows(rule, at: now).contains(where: { $0.end > now && $0.day <= last }) else { continue }
            return "Une règle bloque « \(listNames(rule.listIDs)) » \(untilCondition(rule)). Tu pourras reclasser ce temps quand ce sera fait."
        }
        return nil
    }

    /// The rule would close what fills its own condition: said before it is saved, never refused.
    func untilClash(_ draft: BlockUntilRule) -> String? {
        guard draft.things.contains(where: { $0.kind == .work }), let places = untilWorkPlaces?() else { return nil }
        let lists = draft.listIDs.compactMap { list($0) }.filter { $0.mode == .block }
        let app = lists.flatMap(\.apps).first { places.apps.contains($0.bundleIdentifier.lowercased()) }?.name
        let site = lists.flatMap(\.sites).first { rule in places.hosts.contains { $0 == rule.host || $0.hasSuffix("." + rule.host) } }?.host
        guard let name = app ?? site else { return nil }
        return "Tu travailles aussi dans \(name), que cette règle ferme : ce temps de travail n’avancera plus tant qu’elle bloque."
    }

    /// Something was done, undone, renamed or deleted: read again now, not at the next tick.
    func untilFactsChanged() { cancelSiteActions(); refresh() }

    /// Before the time zone changes: a window in progress that is not « Libre » keeps its day and its end.
    func untilHolds(at now: Date) -> [UUID: BlockUntilHold]? {
        var holds = (snapshot.untilHeld ?? [:]).filter { $0.value.end > now }
        for block in untilBlocks(at: now) where block.lock != .free && holds[block.id] == nil {
            guard let window = untilRule(block.id).flatMap({ untilWindow($0, at: now) }) else { continue }
            holds[block.id] = BlockUntilHold(day: window.day, start: window.start, end: window.end, dayEnd: window.dayEnd)
        }
        return holds.isEmpty ? nil : holds
    }

    /// A clock step: the windows held, and those in progress of a rule that protects its lists, moved by it as the held
    /// programs are. Whether it is done is still read on their day. The lists are not read: at launch they are not published.
    func untilHolds(movedBy jump: Double, at wall: Date) -> [UUID: BlockUntilHold]? {
        var holds = (snapshot.untilHeld ?? [:]).filter { $0.value.end > wall }
        for rule in untilRules where holds[rule.id] == nil && !isSkipped(rule, at: wall) && effectiveLock(rule.lock, key: rule.passwordProfileID).protectsLists {
            guard let window = rule.windows(at: wall, calendar: civilCalendar).first(where: { $0.start <= wall && $0.end > wall }) else { continue }
            holds[rule.id] = BlockUntilHold(day: window.day, start: window.start, end: window.end, dayEnd: window.dayEnd)
        }
        guard !holds.isEmpty else { return nil }
        return holds.mapValues { hold in
            BlockUntilHold(day: hold.day, start: hold.start.addingTimeInterval(min(0, jump)), end: hold.end.addingTimeInterval(jump),
                           dayEnd: hold.dayEnd.addingTimeInterval(jump))
        }
    }

    // MARK: Changing a rule

    /// Creates or changes a rule. Nil: written. Else the reason, and nothing changed.
    @discardableResult func saveUntilRule(_ value: BlockUntilRule) -> String? {
        guard admitEdit() else { return error ?? Self.untilStoreText }
        let old = untilRule(value.id)
        if let refusal = untilRefusal(value) { return refusal }
        var next = normalized(value)
        if let old, old.sameSetting(as: next) { return nil }
        if let old, let refusal = passUntilStop(of: old, when: BlockUntilRule.weakening(old, next)) { return refusal }
        // Time went by while it was asked: the rule may have started.
        guard !isUntilClosing(value.id) else { return Self.untilReadOnly }
        next.since = now; next.kept = nil
        return writeDocument { document in
            var entries = document.untilRules ?? []
            if let index = entries.firstIndex(where: { $0.rule?.id == next.id }) { entries[index] = .rule(next) } else { entries.append(.rule(next)) }
            document.untilRules = entries
        } ? untilRulesWritten() : error ?? Self.untilStoreText
    }
    /// The measures of a new rule are read at once.
    private func untilRulesWritten() -> String? { untilRulesChanged?(); return nil }

    @discardableResult func deleteUntilRule(_ id: UUID) -> String? {
        guard admitEdit() else { return error ?? Self.untilStoreText }
        guard let old = untilRule(id) else { return "Cette règle n’existe plus." }
        guard !isUntilClosing(id) else { return Self.untilReadOnly }
        if let refusal = passUntilStop(of: old, when: "La suppression") { return refusal }
        guard !isUntilClosing(id) else { return Self.untilReadOnly }
        return writeDocument { document in
            document.untilRules?.removeAll { $0.rule?.id == id }
            if document.untilRules?.isEmpty == true { document.untilRules = nil }
            document.passUses?[id] = nil; document.untilHeld?[id] = nil; document.untilMarks?.removeAll { $0.rule == id }
        } ? untilRulesWritten() : error ?? Self.untilStoreText
    }

    /// The rule closes its lists now: it and its passes are read-only, whatever its level.
    func isUntilClosing(_ id: UUID) -> Bool { activeBlocks.contains { $0.origin == .until(id) && $0.end > now } }

    /// Why this setting cannot be written, before any stop is asked. Nil: it can.
    func untilRefusal(_ value: BlockUntilRule) -> String? {
        if isUntilClosing(value.id) { return Self.untilReadOnly }
        if value.listIDs.filter({ list($0) != nil }).isEmpty { return "Choisis une liste à bloquer." }
        if value.things.isEmpty { return "Choisis une chose à faire." }
        if value.things.count > 3 { return "Choisis 3 choses au plus." }
        if Set(value.things.map { [$0.kind.raw, $0.id] }).count < value.things.count { return "La même chose est là deux fois." }
        if let refusal = value.things.lazy.compactMap({ self.thingRefusal($0) }).first { return refusal }
        if value.weekdays.isEmpty { return "Choisis au moins un jour." }
        if value.lock == .locked, value.limitMinute == nil { return "« Verrouillé » demande une heure limite." }
        if value.lock == .locked, value.passes != nil { return "« Verrouillé » n’a pas de passage." }
        if let passes = value.passes, !passes.isValid { return "Choisis de 1 à 10 passages." }
        if value.lock == .password, !passwordAvailable(value.passwordProfileID) { return "Définis d’abord le mot de passe de blocage." }
        return normalized(value).isValid ? nil : "L’heure limite vient après le début, avant 04:00."
    }

    private func thingRefusal(_ thing: BlockUntilThing) -> String? {
        if case .other = thing.kind { return "Choisis une chose de la liste." }
        guard thing.per != .month, thing.amounts.contains(thing.amount) else {
            if thing.countsMinutes { return thing.per == .day ? "Choisis de 5 min à 16 h par jour." : "Choisis de 5 min à 80 h par semaine." }
            return thing.kind == .focus ? "Choisis au moins une séance." : "Choisis de 1 à \(thing.amounts.upperBound) fois par semaine."
        }
        switch fact(thing) {
        case .known: return nil
        case .off: return "« Nouvelle interface » est éteinte."
        // A measure is read while the rule already waits: nothing to refuse.
        case .unreadable: return thing.kind.isMeasured ? nil : "Tes habitudes sont illisibles."
        case .pending: return thing.kind.isMeasured ? nil : "Tes habitudes ne sont pas encore lues."
        case .missing: return thing.kind == .routine ? "Cette routine n’existe plus." : thing.kind == .habit ? "Cette habitude n’existe plus." : "Choisis une chose de la liste."
        }
    }

    private func normalized(_ value: BlockUntilRule) -> BlockUntilRule {
        var next = value
        // With one thing, « tout » and « une au choix » are the same: one way to write it.
        if next.things.count < 2 { next.need = .all }
        var seen = Set<UUID>()
        next.listIDs = value.listIDs.filter { list($0) != nil && seen.insert($0).inserted }
        if next.lock != .password { next.passwordProfileID = nil }
        // One counter for the life of the rule: passes removed then added again are not full again.
        next.passes?.id = value.id
        return next
    }

    /// Nil: nothing to ask, or the stop of the rule was passed.
    private func passUntilStop(of old: BlockUntilRule, when weakening: String?) -> String? {
        let need = effectiveLock(old.lock, key: old.passwordProfileID)
        guard weakening != nil, need != .free else { return nil }
        let keys: Set<UUID?> = [need == .password ? old.passwordProfileID : nil]
        let asked = askIfNeeded(need, keys: keys)
        defer { if asked { stopGrant.revoke() } }
        return stopGrant.covers(need, keys: keys) ? nil : RuleStopGrant.needText(need)
    }

    /// The locks of the rules that use a list: its content and its deletion ask the same stop as the rule.
    func untilLocks(_ listID: UUID) -> [(lock: BlockLock, key: UUID?)] {
        untilRules.filter { $0.listIDs.contains(listID) }
            .map { rule -> (lock: BlockLock, key: UUID?) in (lock: effectiveLock(rule.lock, key: rule.passwordProfileID), key: rule.passwordProfileID) }
            .filter { $0.lock != .free }
    }
    func untilLock(_ listID: UUID) -> BlockLock? { untilLocks(listID).map(\.lock).max { $0.strength < $1.strength } }

    /// A habit or a routine that a protected rule waits for right now: not deleted, no step and no day less. Under « Mot de
    /// passe » and « Verrouillé », at any time: it would take a thing away from the rule without its stop.
    func untilHoldRefusal(_ kind: BlockUntilThing.Kind, id: String) -> String? {
        if let rule = untilRules.first(where: { rule in
            effectiveLock(rule.lock, key: rule.passwordProfileID).protectsLists && rule.things.contains { $0.kind == kind && $0.id == id }
        }) { return "La règle protégée de « \(listNames(rule.listIDs)) » attend que ce soit fait. Change d’abord la règle dans Blocage." }
        guard let block = activeBlocks.first(where: { block in
            guard block.lock != .free, case .until(let rule) = block.origin else { return false }
            return untilRule(rule)?.things.contains { $0.kind == kind && $0.id == id } == true
        }) else { return nil }
        return "« \(listNames(block.listIDs)) » attend que ce soit fait. Modifiable quand la règle ne bloque pas."
    }

    /// Why « Nouvelle interface » cannot be switched off now: the habits and the routines live there, and a rule that is not
    /// « Libre » closes its lists until one of them is done. Nil: it can. Read again at the click.
    func untilInterfaceRefusal() -> String? {
        refresh(enforceLast: false)
        let held = activeBlocks.filter { block in
            guard block.lock != .free, block.end > now, case .until = block.origin else { return false }
            return true
        }
        guard let last = held.max(by: { $0.end < $1.end }), let rule = untilRule(last.id) else { return nil }
        let end = BlockingFormat.deadline(wallFrame(last.end), now: wallFrame(now)), limit = end.contains(" à ") ? end : "à \(end)"
        return "Une règle bloque « \(listNames(last.listIDs)) » \(untilCondition(rule)). "
            + "Tu pourras éteindre la nouvelle interface quand la règle ne bloquera plus, au plus tard \(limit)."
    }

    /// The rules that wait for a habit or a routine, for its sheet (« Ouvre Jeux → »).
    func untilLinks(_ kind: BlockUntilThing.Kind, id: String) -> [UntilLinks.Rule] {
        untilRules.filter { rule in rule.things.contains { $0.kind == kind && $0.id == id } }.compactMap { rule in
            let names = rule.listIDs.compactMap { list($0)?.name }
            return names.isEmpty ? nil : UntilLinks.Rule(id: rule.id, lists: names)
        }
    }

    // MARK: Done

    /// « C’est fait », or its undo: marks the day of the window (at 1 h, the day before). Nil: written.
    /// `chosen`: the thing clicked, when the rule has several. A measure is declared only while it cannot be verified.
    @discardableResult func declareUntil(_ ruleID: UUID, thing chosen: BlockUntilThing? = nil, done: Bool = true) -> String? {
        guard let rule = untilRule(ruleID) else { return "Cette règle n’existe plus." }
        // Before the hour of the rule too: the day in progress.
        let day = untilDay(of: rule, at: now)
        if let chosen, chosen.kind.isMeasured, case .blind(let why) = state(chosen, of: rule, on: day), isNoWayOut(why, rule) {
            return why == .unseen ? "Goalong n’a pas vu ce travail, et cette règle est protégée." : "Rallume l’enregistrement : cette règle est protégée."
        }
        guard let thing = rule.things.first(where: { (chosen == nil || $0 == chosen) && canDeclare($0, of: rule, on: day) }) else {
            return "Goalong voit cette chose tout seul."
        }
        if thing.kind.isMeasured { return declareMeasure(thing, of: rule, on: day) }
        guard markUntil?(thing, day, done) == true else { return "Ce n’est pas enregistré. Réessaie." }
        untilFactsChanged()
        return nil
    }
    /// Under « Mot de passe » and « Verrouillé », pausing the recording is not a way out, nor is the hole it leaves once it
    /// goes on, nor time never classed (it can be classed). What broke by itself (a file, a definition) can still be declared.
    private func isNoWayOut(_ why: BlockUntilBlind, _ rule: BlockUntilRule) -> Bool {
        [.paused, .recordingOff, .unseen].contains(why) && effectiveLock(rule.lock, key: rule.passwordProfileID).protectsLists
    }
    /// « C’est fait » for a measure Goalong cannot verify: noted « déclaré », until the period ends.
    private func declareMeasure(_ thing: BlockUntilThing, of rule: BlockUntilRule, on day: String) -> String? {
        guard admitEdit() else { return error ?? Self.untilStoreText }
        // Verified in between: it is done, or it can be seen again.
        guard case .blind(let why) = state(thing, of: rule, on: day), !isNoWayOut(why, rule), let civil = BlockUntilDay.civil(day, calendar: civilCalendar) else {
            return state(thing, of: rule, on: day).isDone ? nil : "Goalong voit cette chose tout seul."
        }
        let mark = BlockUntilMark(thing, rule: rule.id, on: civil, at: now, declared: true, calendar: civilCalendar)
        return writeDocument { $0.untilMarks = ($0.untilMarks ?? []) + [mark] } ? nil : error ?? Self.untilStoreText
    }
    private func canDeclare(_ thing: BlockUntilThing, of rule: BlockUntilRule, on day: String) -> Bool {
        if thing.kind.isMeasured {
            if case .blind(let why) = state(thing, of: rule, on: day) { return !isNoWayOut(why, rule) }
            return false
        }
        guard thing.kind == .habit, case .known(let progress) = fact(thing, of: rule) else { return false }
        return progress.source == .declared
    }

    // MARK: Passes

    /// The passes of a running block: its rule « tant que », or its range.
    private func passes(of block: BlockingActiveBlock) -> BlockPasses? {
        switch block.origin {
        case .until(let id): return untilRule(id)?.livePasses
        case .program(let range):
            return block.listIDs.lazy.compactMap { self.list($0)?.program.ranges.first { $0.id == range }?.passes }.first { $0.isValid }
        default: return nil
        }
    }
    /// Every running block that one pass lifts: the same rule, and nothing else.
    private func passPool(_ block: BlockingActiveBlock) -> [BlockingActiveBlock] {
        guard case .program = block.origin, let id = passes(of: block)?.id else { return [block] }
        return activeBlocks.filter { if case .program = $0.origin { return passes(of: $0)?.id == id }; return false }
    }
    func passUse(_ passes: BlockPasses) -> BlockPassUse {
        BlockPassEngine.current(snapshot.passUses?[passes.id], passes, now: now, calendar: civilCalendar)
    }

    /// What « Passer » says for a running block. Nil: the rule has no passes. `target`: the app or the page in front.
    func passOffer(blockID: UUID, target: BlockingObservation? = nil) -> BlockPassOffer? {
        guard let block = activeBlocks.first(where: { $0.id == blockID }), let passes = passes(of: block) else { return nil }
        let use = passUse(passes)
        var offer = BlockPassOffer(blockID: blockID, left: use.left, next: wallFrame(use.periodEnd), isDay: true)
        if case .program = block.origin { offer.isDay = false }
        let pool = passPool(block)
        if pool.contains(where: { $0.lock == .locked }) { offer.refusal = "Verrouillé : aucun passage." }
        else if use.left <= 0 { offer.refusal = "Plus de passage. Le prochain : \(untilDate(offer.next))." }
        else { offer.refusal = passUseless(pool, target: target) }
        return offer
    }

    /// Takes one pass: the counter and the skip in one write. Nil: taken. Else the reason, and nothing was taken.
    @discardableResult func takePass(blockID: UUID, target: BlockingObservation? = nil) -> String? {
        guard admitEdit() else { return error ?? Self.untilStoreText }
        // A second click finds no block any more: one pass only.
        guard let block = activeBlocks.first(where: { $0.id == blockID }) else { return "Ce blocage est terminé." }
        guard let passes = passes(of: block), let offer = passOffer(blockID: blockID, target: target) else { return "Cette règle n’a pas de passage." }
        if let refusal = offer.refusal { return refusal }
        var use = passUse(passes); use.left -= 1
        let ends = passPool(block).map { held -> (UUID, Date) in
            if case .until = held.origin { return (held.id, untilDayEnd(held)) }
            return (held.id, held.end)
        }
        return writeDocument { document in
            document.passUses = document.passUses ?? [:]; document.passUses?[passes.id] = use
            document.programSkips = document.programSkips ?? [:]
            for (id, end) in ends { document.programSkips?[id] = end }
        } ? nil : error ?? Self.untilStoreText
    }

    /// Would another rule, a session or a freeze keep it closed? The sentence that says so.
    private func passUseless(_ pool: [BlockingActiveBlock], target: BlockingObservation?) -> String? {
        if let freeze { return "Le gel garde tout fermé \(untilHour(freeze.end))." }
        let ids = Set(pool.map(\.id)), others = activeBlocks.filter { !ids.contains($0.id) }, usage = todayUsage()
        if let target {
            var seen = target; seen.at = now
            let clocks = pendingClocks(pid: target.pid)
            guard case .act(let list, let block, _) = decide(seen, blocks: others, usage: usage, freeze: nil, unreadableSince: clocks.address,
                                                             titleUnreadableSince: clocks.title).outcome else { return nil }
            let app = pool.flatMap(\.listIDs).compactMap { self.list($0) }.flatMap(\.apps).first { $0.bundleIdentifier == target.bundleIdentifier }?.name
            return "Une autre règle garde \(app ?? list.name) fermé \(untilHour(block.end))."
        }
        // Without a target: useless only when every list of the rule stays closed.
        var last: (name: String, end: Date)?
        for id in Set(pool.flatMap(\.listIDs)) {
            guard let list = list(id), Self.pauseEnd(of: id, blocks: others, at: now) == nil,
                  let end = others.filter({ closes($0, list: list, usage: usage) }).map(\.end).max() else { return nil }
            if last.map({ end > $0.end }) ?? true { last = (list.name, end) }
        }
        return last.map { "Une autre règle garde \($0.name) fermé \(untilHour($0.end))." }
    }
    /// The block shuts the list now: a rule « tant que », or a list with nothing left of its quota.
    private func closes(_ block: BlockingActiveBlock, list: BlockList, usage: BlockDayUsage) -> Bool {
        guard block.listIDs.contains(list.id) else { return false }
        if case .until = block.origin { return true }
        guard let quota = BlockingRules.effectiveQuotaSeconds(list, usage: usage) else { return list.effectiveAction != .slowDown }
        return BlockingRules.quotaSecondsUsedTotal(list.id, usage: usage) >= quota && !BlockingRules.graceRunning(list, usage: usage, at: now)
    }

    /// Lists given by `block-list apply` never erase passes: a range they name without any keeps its own.
    func keepingPasses(_ values: [BlockList]) -> [BlockList] {
        values.map { value in
            var value = value
            for index in value.program.ranges.indices where value.program.ranges[index].passes == nil {
                let id = value.program.ranges[index].id
                value.program.ranges[index].passes = list(value.id)?.program.ranges.first { $0.id == id }?.passes
            }
            return value
        }
    }
    /// The passes of a rule with fixed hours are read-only while it blocks, whatever its level.
    func changesRunningPasses(_ current: BlockList, _ next: BlockList) -> Bool {
        current.program.ranges.contains { old in
            guard let new = next.program.ranges.first(where: { $0.id == old.id }), new.passes != old.passes else { return false }
            return activeBlocks.contains { $0.origin == .program(old.id) }
        }
    }

    // MARK: What the screens say

    /// The rule to satisfy, when doing it would open this list: with another rule that closes it, it would open nothing.
    func untilOffer(listID: UUID, target: BlockingObservation? = nil) -> BlockUntilOffer? {
        let usage = todayUsage()
        guard freeze == nil, let list = list(listID) else { return nil }
        let over = activeBlocks.filter { closes($0, list: list, usage: usage) }
        guard over.allSatisfy({ if case .until = $0.origin { return true }; return false }), let block = over.max(by: { $0.end < $1.end }),
              let rule = untilRule(block.id), let window = untilWindow(rule, at: now) else { return nil }
        if rule.things.count > 1 || rule.things.contains(where: \.kind.isMeasured) {
            let steps = rule.things.compactMap { step($0, of: rule, on: window.day) }
            guard let first = steps.first, steps.contains(where: { !$0.isDone }) else { return nil }
            let isAny = rule.need == .any && steps.count > 1
            return BlockUntilOffer(ruleID: rule.id, line: steps.count == 1 ? untilFirstLine(first.title, kind: first.thing.kind) : isAny ? "D’abord, une au choix" : "D’abord, tout ça",
                                   canDeclare: false, limit: rule.limitMinute == nil ? nil : wallFrame(block.end),
                                   pass: passOffer(blockID: rule.id, target: target), steps: steps, isAny: isAny)
        }
        guard let thing = rule.things.first(where: { !isDone($0, of: rule, on: window.day) }), case .known(let progress) = fact(thing, of: rule) else { return nil }
        let step = progress.place.flatMap { $0.day == window.day ? $0.step : nil }
        return BlockUntilOffer(ruleID: rule.id, line: untilFirstLine(progress.title, kind: thing.kind), progress: progressText(thing, progress, day: window.day),
                               canDeclare: canDeclare(thing, of: rule, on: window.day), isMarked: progress.doneDays.contains(window.day), routineID: thing.kind == .routine ? UUID(uuidString: thing.id) : nil, hasBegun: step != nil,
                               limit: rule.limitMinute == nil ? nil : wallFrame(block.end), pass: passOffer(blockID: rule.id, target: target))
    }
    private func isDone(_ thing: BlockUntilThing, of rule: BlockUntilRule, on day: String) -> Bool { state(thing, of: rule, on: day).isDone }
    /// One line of the screen. Nil: the thing does not count that day.
    private func step(_ thing: BlockUntilThing, of rule: BlockUntilRule, on day: String) -> BlockUntilStep? {
        let state = self.state(thing, of: rule, on: day)
        guard state.counts, case .known(let progress) = fact(thing, of: rule) else { return nil }
        var step = BlockUntilStep(thing: thing, title: progress.title, isDone: state.isDone)
        switch state {
        case .done(let declared, let at):
            let hour = at.map { wallFrame($0) }.flatMap { civilCalendar.isDate($0, inSameDayAs: wallFrame(now)) ? " à \(GoalongUIFormat.time($0))" : nil } ?? ""
            step.detail = (thing.kind.isMeasured && declared ? "déclaré" : "fait") + hour
            return step
        case .blind(let why):
            let held = isNoWayOut(why, rule)
            step.reason = held && why == .unseen ? why.text + " Tu peux classer ton temps dans Journal." : why.text
            step.canDeclare = !held; step.canResume = why == .paused
        default: break
        }
        step.detail = progressText(thing, progress, day: day)
        if thing.kind == .habit, progress.doneDays.contains(day) { step.detail = [BlockingUntilWords.marked, step.detail].compactMap { $0 }.joined(separator: " · ") }
        else if thing.kind == .habit { step.canDeclare = canDeclare(thing, of: rule, on: day) }
        if thing.kind == .routine, !progress.doneDays.contains(day) {
            step.routineID = UUID(uuidString: thing.id); step.hasBegun = progress.place?.day == day
        }
        return step
    }
    private func untilFirstLine(_ title: String, kind: BlockUntilThing.Kind) -> String {
        guard kind == .routine, title.hasPrefix("Routine ") else { return "\(title) d’abord" }
        return "Ta " + title.prefix(1).lowercased() + String(title.dropFirst()) + " d’abord"
    }
    /// « 1 fois sur 3 cette semaine » or « étape 3 sur 7 ». Nil: once a day has nothing to count.
    private func progressText(_ thing: BlockUntilThing, _ progress: BlockUntilProgress, day: String) -> String? {
        if thing.kind.isMeasured {
            guard let civil = BlockUntilDay.civil(day, calendar: civilCalendar), thing.countsMinutes || thing.amount > 1 else { return nil }
            let value = Int(min(Double(thing.amount), thing.measured(progress, on: civil, calendar: civilCalendar).value))
            let text = thing.countsMinutes ? "\(BlockUntilThing.length(value)) sur \(BlockUntilThing.length(thing.amount))" : "\(value) sur \(thing.amount)"
            return thing.per == .week ? text + " cette semaine" : text
        }
        if thing.per != .day, let civil = BlockUntilDay.civil(day, calendar: civilCalendar) {
            let done = min(thing.amount, thing.done(progress, on: civil, calendar: civilCalendar))
            return "\(done) fois sur \(thing.amount) \(thing.per == .week ? "cette semaine" : "ce mois-ci")"
        }
        return progress.place.flatMap { $0.day == day ? "étape \($0.step) sur \(progress.steps)" : nil }
    }

    /// Every rule this build reads, for the page.
    var untilStates: [UntilState] {
        let now = self.now, today = BlockUntilDay.key(BlockUntilDay.civil(at: now, calendar: civilCalendar), calendar: civilCalendar)
        return untilRules.map { rule in
            let window = untilWindow(rule, at: now), day = window?.day ?? today
            let next = untilStarts(after: now).first { $0.id == rule.id }.map { wallFrame($0.date) }
            let moment: UntilState.Moment
            if let end = snapshot.programSkips?[rule.id], end > now { moment = .skipped(until: wallFrame(end)) }
            else {
                switch reading(rule, on: day, at: now) {
                case .broken(let why): moment = .broken(why)
                case .done: moment = .done
                case .notPlanned: moment = .notPlanned
                case .closed: moment = window.map { .running(end: wallFrame($0.end)) } ?? .waiting(next: next)
                }
            }
            var progress: String?
            let states = rule.things.map { state($0, of: rule, on: day) }, due = states.filter(\.counts)
            if rule.things.count > 1 { progress = rule.need == .all && due.count > 1 ? "\(due.filter(\.isDone).count) sur \(due.count) déjà faites" : nil }
            else if let thing = rule.things.first, case .known(let value) = fact(thing, of: rule) { progress = progressText(thing, value, day: day) }
            var value = UntilState(rule: rule, titles: rule.things.map { untilTitle($0, of: rule) }, moment: moment, progress: progress, passesLeft: rule.livePasses.map { passUse($0).left })
            if case .running = moment { value.blind = states.compactMap { (state: BlockUntilState) -> String? in
                if case .blind(let why) = state { return why.text }
                return nil
            }.first }
            return value
        }
    }

    /// One thing of a rule for a phone (T-mobile D7): the words of the page, and what is known of it. Same day, same facts as
    /// `untilStates`.
    struct UntilThing: Equatable {
        var thing: BlockUntilThing
        var title: String
        var state: BlockUntilState
        /// Done in the period, `amount` at most. Nil: not known.
        var got: Int?
    }
    func untilThings(_ rule: BlockUntilRule) -> [UntilThing] {
        let day = untilDay(of: rule, at: now), civil = BlockUntilDay.civil(day, calendar: civilCalendar)
        return rule.things.map { thing in
            var state = state(thing, of: rule, on: day), got: Int?
            // A measure not read yet closes like one at zero; it is not known for all that.
            if state == .notYet, thing.kind.isMeasured, (untilFacts?(thing) ?? .pending) == .pending { state = .pending }
            switch state {
            case .done(let declared, _): got = thing.kind.isMeasured && declared ? nil : thing.amount
            case .notYet:
                guard let civil, case .known(let progress) = fact(thing, of: rule) else { break }
                got = thing.kind.isMeasured ? Int(min(Double(thing.amount), thing.measured(progress, on: civil, calendar: civilCalendar).value))
                    : min(thing.amount, thing.done(progress, on: civil, calendar: civilCalendar))
            case .pending, .missing, .unreadable, .off, .notPlanned, .blind: break
            }
            return UntilThing(thing: thing, title: untilTitle(thing, of: rule), state: state, got: got)
        }
    }

    private func untilTitle(_ thing: BlockUntilThing, of rule: BlockUntilRule) -> String {
        if case .known(let progress) = fact(thing, of: rule) { return progress.title }
        return thing.measuredTitle ?? "Introuvable"
    }
    /// « Courir », « Courir et 1 h de travail », « Courir ou 1 h de travail ».
    func untilTitle(_ id: UUID) -> String {
        guard let rule = untilRule(id), !rule.things.isEmpty else { return "Règle" }
        return Self.untilJoined(rule.things.map { untilTitle($0, of: rule) }, rule.need)
    }
    private static func untilJoined(_ names: [String], _ need: BlockUntilRule.Need) -> String {
        names.count < 2 ? names.first ?? "" : names.dropLast().joined(separator: ", ") + (need == .all ? " et " : " ou ") + names[names.count - 1]
    }
    private func listNames(_ ids: [UUID]) -> String {
        let names = ids.compactMap { list($0)?.name }
        return names.count < 2 ? names.first ?? "Liste" : names.dropLast().joined(separator: ", ") + " et " + names[names.count - 1]
    }

    /// « tant que « Courir » n’est pas fait ».
    private func untilCondition(_ rule: BlockUntilRule) -> String {
        let what = Self.untilJoined(rule.things.map { "« \(untilTitle($0, of: rule)) »" }, rule.need)
        if rule.things.count > 1 { return "tant que \(what) \(rule.need == .all ? "ne sont pas faits" : "n’est pas fait")" }
        return "tant que \(what) \(rule.things.first?.kind == .routine ? "n’est pas finie" : "n’est pas fait")"
    }
    /// « Bloquer Jeux tant que « Courir » n’est pas fait · tu peux passer 1 fois ».
    func untilSentence(_ rule: BlockUntilRule) -> String {
        let left = rule.livePasses.map { passes -> String in
            let count = passUse(passes).left
            return count > 0 ? " · tu peux passer " + FrenchCount.count(count, "fois", "fois") : " · plus de passage"
        } ?? ""
        return "Bloquer \(listNames(rule.listIDs)) \(untilCondition(rule))\(left)"
    }

    /// When a draft would first act, once saved (wall time). Nil: not in the next eight days.
    func untilEffect(of draft: BlockUntilRule) -> Date? {
        var rule = normalized(draft)
        let old = untilRule(draft.id)
        if let old, old.sameSetting(as: rule) { return activeBlocks.first { $0.id == old.id }.map { wallFrame($0.start) } ?? untilStarts(after: now).first { $0.id == old.id }.map { wallFrame($0.date) } }
        rule.since = now; rule.kept = nil
        return untilWindows(rule, at: now).first { $0.start > now && reading(rule, on: $0.day, at: $0.start) == .closed }.map { wallFrame($0.start) }
    }
    /// « Bloqué chaque jour dès lundi, jusqu’à 3 fois. » or « À partir de demain, 04:00. »
    func untilEffectLine(_ draft: BlockUntilRule) -> String? {
        guard let date = untilEffect(of: draft) else { return nil }
        let day = untilDay(date)
        if draft.things.count == 1, let thing = draft.things.first, thing.per == .week, !thing.countsMinutes, draft.limitMinute == nil {
            let days = draft.weekdays.count == 7 ? "chaque jour" : "les jours choisis"
            return "Bloqué \(days) dès \(day), jusqu’à \(thing.amount) fois."
        }
        return "À partir \(day.hasPrefix("aujourd") ? "d’" : "de ")\(day), \(GoalongUIFormat.time(date))."
    }

    /// « aujourd’hui », « demain », « lundi », « lundi 4 janvier »: a wall date, by its civil day.
    private func untilDay(_ date: Date) -> String {
        let from = civilCalendar.startOfDay(for: wallFrame(now)), days = civilCalendar.dateComponents([.day], from: from, to: civilCalendar.startOfDay(for: date)).day ?? 0
        if days <= 0 { return "aujourd’hui" }
        return days == 1 ? "demain" : days < 7 ? untilDate(date, "EEEE") : untilDate(date)
    }
    private func untilDate(_ date: Date, _ format: String = "EEEE d MMMM") -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "fr_FR"); formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = civilCalendar.timeZone; formatter.dateFormat = format
        return formatter.string(from: date)
    }
    /// « jusqu’à 06:00 », « jusqu’à demain, 04:00 »: `date` in the trusted frame.
    private func untilHour(_ date: Date) -> String { "jusqu’à \(BlockingFormat.deadline(wallFrame(date), now: wallFrame(now)))" }
}
#endif
