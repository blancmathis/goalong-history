#if os(macOS)
import Foundation

/// The rules the first launch offers. Each one is added by its own click, and is always « Libre ».
enum WelcomeRule: String, CaseIterable, Identifiable { case work, evening, red; var id: String { rawValue } }

/// When a rule holds, without the identifiers.
struct WelcomeHours: Equatable, Hashable {
    /// Monday 1 … Sunday 7, the day the range starts.
    var days: Set<Int>
    var start: Int
    var end: Int
}

struct WelcomeProposal: Equatable, Identifiable {
    let rule: WelcomeRule
    let hours: [WelcomeHours]
    let sites: [String]
    var id: WelcomeRule { rule }

    static let red = 0.6, windDown = 60

    static func all(_ answers: WelcomeAnswers) -> [WelcomeProposal] {
        var result: [WelcomeProposal] = []
        if !answers.sites.isEmpty {
            if !answers.workDays.isEmpty {
                result.append(.init(rule: .work, hours: [.init(days: Set(answers.workDays), start: answers.day.start, end: answers.day.end)], sites: answers.sites))
            }
            result.append(.init(rule: .evening, hours: nights(answers, before: windDown), sites: answers.sites))
        }
        result.append(.init(rule: .red, hours: nights(answers, before: ScreenRamp.defaultMinutes), sites: []))
        return result
    }

    /// From `before` minutes before bed to waking up, each evening of the week. The night before a day of work and the
    /// one before a free day have their own hours. After midnight, a range starts on the next day.
    static func nights(_ answers: WelcomeAnswers, before: Int) -> [WelcomeHours] {
        var found: [WelcomeHours] = []
        for evening in 1...7 {
            let next = evening % 7 + 1
            let night = answers.workDays.contains(next) ? answers.workNight : answers.freeNight
            let bed = night.start >= WelcomeStripScale.night ? night.start : night.start + 1_440
            let start = bed - before, day = start >= 1_440 ? next : evening
            let hours = WelcomeHours(days: [day], start: start % 1_440, end: night.end)
            if let same = found.firstIndex(where: { $0.start == hours.start && $0.end == hours.end }) { found[same].days.insert(day) } else { found.append(hours) }
        }
        return found
    }
}

/// What a click on a proposal did.
struct WelcomeRuleResult { var profile: MemberProfile; var refusal: String? }

/// The writes in Blocage and in Écran. It only touches the list and the ranges the first launch created itself.
@MainActor enum WelcomeRuleStore {
    static func now(_ profile: MemberProfile) -> [WelcomeRule: [WelcomeHours]] {
        var found: [WelcomeRule: [WelcomeHours]] = [:]
        let lists = profile.listID.flatMap { BlockingRuntime.shared.controller?.list($0) }?.program.ranges ?? []
        let red = BraiseRuntime.shared.controller?.ranges.program.ranges ?? []
        for rule in WelcomeRule.allCases {
            let ids = Set(profile.ranges[rule.rawValue] ?? [])
            let mine = (rule == .red ? red : lists).filter { ids.contains($0.id) }
            if !mine.isEmpty { found[rule] = mine.map { .init(days: $0.weekdays, start: $0.startMinute, end: $0.endMinute) } }
        }
        return found
    }

    static func add(_ proposal: WelcomeProposal, _ profile: MemberProfile) -> WelcomeRuleResult {
        // Both parts of « Blocage »: the hours of the red screen are on the same page.
        for part in GoalongModule.guardrailParts { GoalongModuleStore.shared.setEnabled(part, true) }
        guard let blocking = BlockingRuntime.shared.controller else { return .init(profile: profile, refusal: unavailable) }
        if proposal.rule == .red { return addRed(proposal, profile, blocking) }
        let (list, next) = filled(proposal, profile, current: profile.listID.flatMap(blocking.list), names: Set(blocking.lists.map(\.name)))
        if let refusal = blocking.save(list) { return .init(profile: profile, refusal: refusal) }
        return .init(profile: next, refusal: nil)
    }

    /// Pure: the list as it will be saved. What the person added by hand in the list stays.
    nonisolated static func filled(_ proposal: WelcomeProposal, _ profile: MemberProfile, current: BlockList?, names: Set<String>) -> (BlockList, MemberProfile) {
        var profile = profile
        var list = current ?? BlockList(id: UUID(), name: names.contains("Distractions") ? "Mes distractions" : "Distractions")
        let ranges = proposal.hours.map { BlockProgramRange(weekdays: $0.days, startMinute: $0.start, endMinute: $0.end, lock: .free) }
        let old = Set(profile.ranges[proposal.rule.rawValue] ?? [])
        list.program.ranges = list.program.ranges.filter { !old.contains($0.id) } + ranges
        let before = Set((profile.sites + proposal.sites).map { WelcomeSite.of($0).site }), chosen = proposal.sites.map(WelcomeSite.of)
        list.sites = list.sites.filter { !before.contains($0.pattern) } + chosen.map { BlockSiteRule(pattern: $0.site) }
        let apps = Set((profile.sites + proposal.sites).compactMap { WelcomeSite.of($0).app?.bundleIdentifier })
        list.apps = list.apps.filter { !apps.contains($0.bundleIdentifier) } + chosen.compactMap(\.app)
        profile.listID = list.id; profile.sites = proposal.sites; profile.ranges[proposal.rule.rawValue] = ranges.map(\.id)
        return (list, profile)
    }

    private static func addRed(_ proposal: WelcomeProposal, _ profile: MemberProfile, _ blocking: BlockingController) -> WelcomeRuleResult {
        guard let braise = BraiseRuntime.shared.ensureController() else { return .init(profile: profile, refusal: BraiseRuntime.shared.error ?? unavailable) }
        var writes = BlockRulePlan.Writes()
        for hours in proposal.hours { writes.red += BlockRulePlan.writes(redDraft(hours), replacing: nil, lists: blocking.lists, red: braise.ranges).red }
        let ids = Set(braise.ranges.program.ranges.map(\.id))
        writes.deleting = Set(profile.ranges[WelcomeRule.red.rawValue] ?? []).intersection(ids)
        if let refusal = BlockRulePlan.apply(writes, blocking: blocking, braise: braise, surveillance: .shared) { return .init(profile: profile, refusal: refusal) }
        var next = profile
        next.ranges[WelcomeRule.red.rawValue] = writes.red.map(\.range.id)
        return .init(profile: next, refusal: nil)
    }
    nonisolated static func redDraft(_ hours: WelcomeHours) -> BlockRuleDraft {
        var draft = BlockRuleDraft()
        draft.weekdays = hours.days; draft.startMinute = hours.start; draft.endMinute = hours.end
        draft.red = true; draft.intensity = WelcomeProposal.red; draft.ramp = ScreenRamp(); draft.lock = .free
        return draft
    }

    static func remove(_ rule: WelcomeRule, _ profile: MemberProfile) -> WelcomeRuleResult {
        let ids = Set(profile.ranges[rule.rawValue] ?? [])
        var next = profile
        next.ranges[rule.rawValue] = nil
        if rule == .red {
            guard let braise = BraiseRuntime.shared.controller else { return .init(profile: next, refusal: nil) }
            let here = ids.intersection(braise.ranges.program.ranges.map(\.id))
            guard !here.isEmpty else { return .init(profile: next, refusal: nil) }
            let refusal = BlockRulePlan.apply(.init(deleting: here), blocking: BlockingRuntime.shared.controller, braise: braise, surveillance: .shared)
            return .init(profile: refusal == nil ? next : profile, refusal: refusal)
        }
        guard let blocking = BlockingRuntime.shared.controller, var list = profile.listID.flatMap(blocking.list) else { return .init(profile: next, refusal: nil) }
        list.program.ranges.removeAll { ids.contains($0.id) }
        if let refusal = blocking.save(list) { return .init(profile: profile, refusal: refusal) }
        // Nothing holds it any more, and the person added nothing to it: the list goes too.
        let mine = Set(profile.sites.map { WelcomeSite.of($0).site }), apps = Set(profile.sites.compactMap { WelcomeSite.of($0).app?.bundleIdentifier })
        if list.program.ranges.isEmpty, list.sites.allSatisfy({ mine.contains($0.pattern) }), list.apps.allSatisfy({ apps.contains($0.bundleIdentifier) }) {
            blocking.delete(list.id)
            if blocking.list(list.id) == nil { next.listID = nil }
        }
        return .init(profile: next, refusal: nil)
    }

    /// « Strict », a password or « Verrouillé » was put since on what the first launch created: a file never touches it.
    static func isProtected(_ rule: WelcomeRule, _ profile: MemberProfile) -> Bool {
        if rule == .red {
            let ids = Set(profile.ranges[rule.rawValue] ?? [])
            return (BraiseRuntime.shared.controller?.ranges.program.ranges ?? []).contains { ids.contains($0.id) && $0.effectiveLock != .free }
        }
        return (profile.listID.flatMap { BlockingRuntime.shared.controller?.list($0) }?.program.ranges ?? []).contains { $0.effectiveLock != .free }
    }

    static let unavailable = "Le blocage n’a pas pu démarrer. Rien n’a été ajouté. Réessaie."
}
#endif
