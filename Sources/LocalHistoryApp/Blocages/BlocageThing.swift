#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// One line of the card « Règles » (T-portage F2): one blocked thing with all its limits, whatever the number of lists
/// and ranges that hold it. A view of the engine's state, like `BlockRule`: nothing here is stored.
struct BlocageThing: Identifiable, Equatable {
    var id: String
    /// « YouTube »; several = things with exactly the same limits (« Réseaux, Jeux »).
    var names: [String]
    var lists: [BlockList]
    /// The rules of these lists, without what else they hold (other lists, red screen, surveillance).
    var rules: [BlockRule]

    var name: String { names.joined(separator: ", ") }
    var runsNow: Bool { rules.contains(where: \.runsNow) }
}

enum BlocageThings {
    /// What a list blocks, without its name and its limits. Two lists with the same target are one thing.
    struct Target: Hashable {
        var mode: BlockList.Mode
        var sites: Set<String>
        var apps: Set<String>
        var keywords: Set<String>
        var exceptions: Set<String>

        init?(_ list: BlockList) {
            mode = list.mode
            sites = Self.reduced(list.sites)
            apps = Set(list.apps.map { "\($0.bundleIdentifier)|\($0.windowTitle?.key ?? "")" })
            keywords = Set((list.keywords ?? []).map(BlockingRules.foldKeyword))
            exceptions = Set((list.exceptions ?? []).map(\.pattern))
            if sites.isEmpty, apps.isEmpty, keywords.isEmpty { return nil }
        }

        /// A site another line already covers changes nothing: « m.youtube.com » next to « youtube.com ».
        static func reduced(_ sites: [BlockSiteRule]) -> Set<String> {
            let all = Set(sites.map(\.pattern))
            return all.filter { one in !all.contains { $0 != one && BlockingRules.matches(BlockSiteRule(pattern: $0), url: one) } }
        }
    }

    /// The things of the lists' rules, then what the rules hold besides the lists (red screen, surveillance). Pure.
    static func split(_ rules: [BlockRule], lists: [BlockList]) -> (things: [BlocageThing], rest: [BlockRule]) {
        let used = Set(rules.flatMap { $0.lists.map(\.id) })
        var groups: [[BlockList]] = [], targets: [Target?] = []
        for list in lists where used.contains(list.id) {
            let target = Target(list)
            if let index = targets.indices.first(where: { target != nil && targets[$0] == target }) {
                groups[index].append(list)
            } else {
                groups.append([list]); targets.append(target)
            }
        }
        var things = groups.map { group -> BlocageThing in
            let ids = Set(group.map(\.id))
            return BlocageThing(id: "thing-\(group[0].id.uuidString)", names: [name(group.map(\.name))], lists: group,
                                rules: rules.compactMap { only($0, lists: ids) })
        }
        var merged: [BlocageThing] = [], seen: [Same: Int] = [:]
        for thing in things {
            if let same = Same(thing), let index = seen[same] {
                merged[index].names += thing.names
                merged[index].lists += thing.lists
                let ids = Set(merged[index].lists.map(\.id))
                merged[index].rules = rules.compactMap { only($0, lists: ids) }
            } else {
                if let same = Same(thing) { seen[same] = merged.count }
                merged.append(thing)
            }
        }
        let order = Dictionary(rules.enumerated().map { ($1.id, $0) }, uniquingKeysWith: min)
        func place(_ thing: BlocageThing) -> Int { thing.rules.compactMap { order[$0.id] }.min() ?? .max }
        things = merged.enumerated().sorted { (place($0.element), $0.offset) < (place($1.element), $1.offset) }.map(\.element)
        let rest = rules.compactMap { rule -> BlockRule? in
            if rule.lists.isEmpty { return rule.isRedOnly ? nil : rule }
            guard rule.red != nil || rule.jev != nil else { return nil }
            var rule = rule
            rule.lists = []
            rule.state = BlockRules.combined([rule.red?.state, rule.jev?.state].compactMap { $0 })
            return rule
        }
        return (things, rest)
    }

    /// The part of a rule that speaks of `lists`. The writes of such a rule touch these lists only.
    static func only(_ rule: BlockRule, lists: Set<UUID>) -> BlockRule? {
        let parts = rule.lists.filter { lists.contains($0.id) }
        guard !parts.isEmpty else { return nil }
        guard parts.count < rule.lists.count || rule.red != nil || rule.jev != nil else { return rule }
        var value = rule
        value.lists = parts; value.red = nil; value.jev = nil
        value.state = BlockRules.combined(parts.map(\.state))
        return value
    }

    /// Things without a time limit are one line only when nothing tells them apart: hours, action, stop, pauses, state.
    private struct Same: Hashable {
        struct Limit: Hashable { var key: BlockRule.Key; var action: String; var pause: PausePolicy?; var state: String }
        var limits: Set<Limit>

        init?(_ thing: BlocageThing) {
            guard thing.lists.allSatisfy({ $0.quotaMinutesPerDay == nil && $0.mode != .allowOnly }) else { return nil }
            limits = Set(thing.rules.flatMap { rule in
                rule.lists.map { part in
                    let list = thing.lists.first { $0.id == part.id }
                    let action = list?.effectiveAction == .slowDown ? "slow-\(list?.delaySeconds ?? 0)" : "\(part.kind)"
                    var pause = part.pause
                    pause?.id = UUID(uuid: UUID_NULL)
                    return Limit(key: rule.key, action: action, pause: pause, state: "\(part.state)")
                }
            })
        }
    }

    /// The common name of lists with the same target: the same name, the words they start with, else all of them.
    static func name(_ names: [String]) -> String {
        let names = names.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        guard names.count > 1 else { return names.first ?? "" }
        let words = names.map { $0.split(separator: " ").map(String.init) }
        var common: [String] = []
        for (index, word) in words[0].enumerated() {
            guard words.allSatisfy({ $0.indices.contains(index) && $0[index].caseInsensitiveCompare(word) == .orderedSame }) else { break }
            common.append(word)
        }
        let value = common.joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " –-—:(,·"))
        return value.count >= 3 ? value : BlockRule.joined(names)
    }
}

// MARK: - Words

extension BlocageThing {
    /// « YouTube », « Travail seulement ».
    var title: String { lists.allSatisfy { $0.mode == .allowOnly } ? "\(name) seulement" : name }

    /// « 1 h par jour · fermé 06:00–18:00 et 19:10–20:10 ».
    var limits: String {
        var parts: [String] = []
        func add(_ text: String) { if !parts.contains(text) { parts.append(text) } }
        for list in lists {
            guard let quota = list.quotaMinutesPerDay else { continue }
            let hours = Self.hours(list.program.ranges)
            add("\(BlockingFormat.duration(minutes: quota)) par jour" + (hours.isEmpty ? "" : ", \(hours)"))
        }
        var verbs: [String] = [], ranges: [String: [BlockProgramRange]] = [:]
        for list in lists where list.quotaMinutesPerDay == nil {
            let verb = list.mode == .allowOnly ? "le reste fermé" : list.effectiveAction == .slowDown ? "attente de \(list.delaySeconds) s" : "fermé"
            if ranges[verb] == nil { verbs.append(verb) }
            ranges[verb, default: []] += list.program.ranges
        }
        for verb in verbs {
            let hours = Self.hours(ranges[verb] ?? [])
            add(hours.isEmpty ? "\(verb) tout le temps" : "\(verb) \(hours)")
        }
        let text = parts.joined(separator: " · ")
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    /// « 06:00–18:00 et 19:10–20:10 », « lun.–ven. 09:00–18:00, sam., dim. 10:00–12:00 ». Empty = all the time.
    static func hours(_ ranges: [BlockProgramRange]) -> String {
        if ranges.contains(where: { BlockRule.Key($0).isAlways }) { return "" }
        var days: [Set<Int>] = [], hours: [Set<Int>: [(Int, Int)]] = [:]
        for range in ranges {
            if hours[range.weekdays] == nil { days.append(range.weekdays) }
            if hours[range.weekdays]?.contains(where: { $0 == (range.startMinute, range.endMinute) }) != true {
                hours[range.weekdays, default: []].append((range.startMinute, range.endMinute))
            }
        }
        days.sort { ($0.min() ?? 8, $1.count) < ($1.min() ?? 8, $0.count) }
        return days.map { day in
            let text = BlockRule.joined((hours[day] ?? []).sorted { $0 < $1 }.map { "\(BlocageWords.hour($0.0))–\(BlocageWords.hour($0.1))" })
            return day.count == 7 ? text : "\(BlocageWords.weekdays(day)) \(text)"
        }.joined(separator: ", ")
    }

    /// What holds now, in two or three words.
    @MainActor func state(blocking: BlockingController?, now: Date) -> String {
        let ids = Set(lists.map(\.id)), at = blocking?.trusted(now) ?? now, wall = { (date: Date) in blocking?.wallFrame(date) ?? date }
        let over = (blocking?.activeBlocks ?? []).filter { block in
            guard case .program = block.origin else { return false }
            return block.end > at && !ids.isDisjoint(with: block.listIDs)
        }
        let closing = over.filter { BlocageStop.closes($0, lists: lists) }
        func rests(_ block: BlockingActiveBlock) -> Date? { block.listIDs.compactMap { block.breakEnds[$0] }.filter { $0 > at }.min() }
        let pauses = (closing.isEmpty ? over : closing).map(rests)
        if !pauses.isEmpty, !pauses.contains(where: { $0 == nil }), let end = pauses.compactMap({ $0 }).min() {
            return "En pause jusqu’à \(BlocageWords.end(wall(end)))"
        }
        let quotas = Set(lists.filter { $0.quotaMinutesPerDay != nil }.map(\.id))
        let shut = closing.filter { !quotas.isSuperset(of: $0.listIDs) }
        if let end = shut.map(\.end).max() {
            let always = rules.contains { $0.runsNow && $0.key.isAlways && $0.lists.contains { !quotas.contains($0.id) } }
            return always || BlockingFormat.isOpenEnded(end) ? "En cours" : "jusqu’à \(BlocageWords.end(wall(end)))"
        }
        if !closing.isEmpty { return "Limite atteinte aujourd’hui" }
        if let left = over.flatMap({ block in block.quotaSecondsLeft.filter { quotas.contains($0.key) }.values }).min() {
            return "Encore \(BlockingFormat.remaining(left))"
        }
        switch BlockRules.combined(rules.map(\.state)) {
        case .running(let end): return BlockingFormat.isOpenEnded(end) ? "En cours" : "jusqu’à \(BlocageWords.end(end))"
        case .stopped(let end): return "Arrêté jusqu’à \(BlocageWords.end(end))"
        case .next(let start): return "Commence \(BlockingFormat.moment(start, now: now))"
        case .paused: return "Désactivé"
        case .idle: return "Inactif"
        }
    }

    /// The stop level: the strongest of what runs, else of all the limits.
    var lock: BlockRule? {
        let running = rules.filter(\.runsNow)
        return (running.isEmpty ? rules : running).max { $0.lock.strength < $1.lock.strength }
    }
}

extension BlocageStop {
    /// What closes the thing now, or its limit when only the limit counts. Nil = nothing, or one part is « Verrouillé ».
    @MainActor static func of(_ thing: BlocageThing, blocking: BlockingController?, now: Date, calendar: Calendar = .current) -> BlocageStop? {
        guard let blocking else { return nil }
        let ranges = Set(thing.lists.flatMap { $0.program.ranges.map(\.id) }), at = blocking.trusted(now)
        let over = blocking.activeBlocks.filter { block in
            guard case .program(let id) = block.origin else { return false }
            return block.end > at && ranges.contains(id)
        }
        let closing = over.filter { closes($0, lists: thing.lists) }
        return make(closing.isEmpty ? over : closing, listIDs: thing.lists.map(\.id), names: thing.names, blocking: blocking, now: now, calendar: calendar)
    }
}

// MARK: - Several rules over one thing

/// The limits of one thing that come from several rules: each opens its rule.
@MainActor struct BlocageThingSheet: View {
    let thing: BlocageThing
    let blocking: BlockingController
    let now: Date
    let onRule: (BlockRule) -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            BlocageSheetHeader(title: thing.title, onClose: onClose).padding(.bottom, 12)
            BlocageHelp(thing.limits).padding(.bottom, 14)
            BlocageFoldFrame {
                ForEach(Array(thing.rules.enumerated()), id: \.element.id) { index, rule in
                    if index > 0 { HomeLine() }
                    Button { onRule(rule) } label: {
                        HStack(spacing: 12) {
                            Text(BlocageWords.phrase(rule, lists: blocking.lists)).homeText(13, HomeTheme.ink).multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                            BlocageBadge(text: BlocageWords.level(rule.lock, passwordName: rule.key.passwordProfileID.flatMap(blocking.passwordProfileName)),
                                         locked: rule.lock == .locked)
                            HomeIcon(path: HomeIcons.chevron, size: 12, stroke: 2).foregroundStyle(HomeTheme.muted)
                        }
                        .padding(.horizontal, 14).padding(.vertical, 12).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityElement(children: .combine).accessibilityHint("Ouvre la règle")
                    .accessibilityIdentifier("blocage-thing-rule-\(index)")
                }
            }
            HStack {
                Spacer(minLength: 0)
                Button("Fermer", action: onClose).buttonStyle(HomeMainButtonStyle()).keyboardShortcut(.cancelAction).accessibilityIdentifier("blocage-thing-close")
            }
            .padding(.top, 18)
        }
        .padding(24).frame(width: BlockRuleEditor.sheetWidth).background(HomeTheme.card).foregroundStyle(HomeTheme.body)
        .accessibilityElement(children: .contain).accessibilityIdentifier("blocage-thing-sheet")
    }
}
#endif
