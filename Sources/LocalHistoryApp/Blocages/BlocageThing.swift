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

    /// Its lists, by what they block. More than one: the steps of a rule, in the order of their hours.
    var steps: [[BlockList]] {
        guard names.count == 1 else { return [lists] }
        let parts = lists.reduce(into: [[BlockList]]()) { result, list in
            if let index = result.firstIndex(where: { BlocageThings.Target($0[0]) == BlocageThings.Target(list) }) { result[index].append(list) }
            else { result.append([list]) }
        }
        guard parts.count > 1 else { return parts }
        // From noon: the evening comes before the night.
        func start(_ part: [BlockList]) -> Int { part.flatMap(\.program.ranges).map { ($0.startMinute + 720) % 1_440 }.min() ?? 1_440 }
        return parts.enumerated().sorted { (start($0.element), $0.offset) < (start($1.element), $1.offset) }.map(\.element)
    }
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
            let content = Content(mode: list.mode, sites: list.sites, apps: list.apps, keywords: list.keywords ?? [], exceptions: list.exceptions ?? [])
            guard let known = Self.known.value(for: content, { Self(content) }) else { return nil }
            self = known
        }

        /// What the target is made of: the same content gives the same target.
        private struct Content: Hashable {
            var mode: BlockList.Mode
            var sites: [BlockSiteRule]
            var apps: [BlockAppRule]
            var keywords: [String]
            var exceptions: [BlockSiteRule]
        }
        /// T-portage V1: computed when a list changes, not for each card and each second. `computed`: tests.
        private static let known = BoundedMemo<Content, Target?>(limit: 256)
        static var computed: Int { known.computed }

        private init?(_ content: Content) {
            mode = content.mode
            sites = Self.reduced(content.sites)
            apps = Set(content.apps.map { "\($0.bundleIdentifier)|\($0.windowTitle?.key ?? "")" })
            keywords = Set(content.keywords.map(BlockingRules.foldKeyword))
            exceptions = Set(content.exceptions.map(\.pattern))
            if sites.isEmpty, apps.isEmpty, keywords.isEmpty { return nil }
        }

        /// A site another line already covers changes nothing: « m.youtube.com » next to « youtube.com ».
        static func reduced(_ sites: [BlockSiteRule]) -> Set<String> {
            typealias Line = (pattern: String, address: BlockingRules.SiteAddress)
            let all = Set(sites.map(\.pattern))
            let lines = all.compactMap { pattern -> Line? in BlockingRules.SiteAddress.of(pattern: pattern).map { (pattern, $0) } }
            let byAuthority = Dictionary(grouping: lines, by: \.address.authority)
            let covered = lines.filter { line in
                // Only the same authority or a parent domain can cover it: no need to compare it with every other site.
                var authority = Substring(line.address.authority)
                while true {
                    if byAuthority[String(authority)]?.contains(where: { $0.pattern != line.pattern && $0.address.covers(line.address) }) == true { return true }
                    guard !line.address.exact, let dot = authority.firstIndex(of: ".") else { return false }
                    authority = authority[authority.index(after: dot)...]
                }
            }
            return all.subtracting(covered.map(\.pattern))
        }
    }

    /// The things of the lists' rules, then what the rules hold besides the lists (red screen, surveillance). Pure.
    /// T-portage V1: every card and every update of the page asks for it; it is computed once per change of the rules or
    /// of the lists.
    static func split(_ rules: [BlockRule], lists: [BlockList]) -> (things: [BlocageThing], rest: [BlockRule]) {
        last.value(rules, lists) { compute(rules, lists: lists) }
    }

    /// The last splits: the page, and a sheet that reads the rules without the red screen.
    private final class LastSplits: @unchecked Sendable {
        typealias Split = (things: [BlocageThing], rest: [BlockRule])
        private let lock = NSLock()
        private var kept: [(rules: [BlockRule], lists: [BlockList], split: Split)] = []
        private var misses = 0
        var computed: Int { lock.withLock { misses } }

        func value(_ rules: [BlockRule], _ lists: [BlockList], _ compute: () -> Split) -> Split {
            if let known = lock.withLock({ kept.first { $0.rules == rules && $0.lists == lists }?.split }) { return known }
            let made = compute()
            lock.withLock {
                kept.insert((rules, lists, made), at: 0)
                if kept.count > 3 { kept.removeLast() }
                misses += 1
            }
            return made
        }
    }
    private static let last = LastSplits()
    /// Real computations of `split` (tests).
    static var splitsComputed: Int { last.computed }

    private static func compute(_ rules: [BlockRule], lists: [BlockList]) -> (things: [BlocageThing], rest: [BlockRule]) {
        let used = Set(rules.flatMap { $0.lists.map(\.id) })
        var groups: [[BlockList]] = []
        for list in lists where used.contains(list.id) {
            let target = Target(list)
            // The same content, or a step of the same rule (« Soir et nuit »).
            if let index = groups.firstIndex(where: { $0.contains { (target != nil && Target($0) == target) || (list.group != nil && $0.group == list.group) } }) {
                groups[index].append(list)
            } else {
                groups.append([list])
            }
        }
        var things = groups.map { group -> BlocageThing in
            let ids = Set(group.map(\.id))
            var thing = BlocageThing(id: "thing-\(group[0].id.uuidString)", names: [""], lists: group, rules: rules.compactMap { only($0, lists: ids) })
            let steps = thing.steps
            thing.names = [name(steps.count > 1 ? steps.map { name($0.map(\.name)) } : group.map(\.name))]
            return thing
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

    /// The cards of « Listes »: the lists of one rule that block the same things are one card.
    static func cards(_ lists: [BlockList]) -> [[BlockList]] {
        var result: [[BlockList]] = []
        for list in lists {
            if let group = list.group, let target = Target(list),
               let index = result.firstIndex(where: { $0[0].group == group && Target($0[0]) == target }) { result[index].append(list) }
            else { result.append([list]) }
        }
        return result
    }

    /// How many lines of the page speak of these lists: a rule with several limits counts once.
    static func uses(_ ids: Set<UUID>, rules: [BlockRule], lists: [BlockList]) -> Int {
        split(rules, lists: lists).things.filter { $0.lists.contains { ids.contains($0.id) } }.count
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

    /// Things without a time limit are one line only when nothing tells them apart: hours, action, stop, pauses, state, banner, passes (one counter).
    private struct Same: Hashable {
        struct Limit: Hashable { var key: BlockRule.Key; var action: String; var pause: PausePolicy?; var state: String; var warnMinutes: Int?; var passes: BlockPasses? }
        var limits: Set<Limit>

        init?(_ thing: BlocageThing) {
            guard thing.steps.count == 1, thing.lists.allSatisfy({ $0.quotaMinutesPerDay == nil && $0.mode != .allowOnly }) else { return nil }
            limits = Set(thing.rules.flatMap { rule in
                rule.lists.map { part in
                    let list = thing.lists.first { $0.id == part.id }
                    let action = list?.effectiveAction == .slowDown ? "slow-\(list?.delaySeconds ?? 0)" : "\(part.kind)"
                    var pause = part.pause
                    pause?.id = UUID(uuid: UUID_NULL)
                    return Limit(key: rule.key, action: action, pause: pause, state: "\(part.state)", warnMinutes: part.warnMinutes, passes: part.passes)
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

// MARK: - Sections

/// When a thing is closed, in the member's words. The page puts its rules under these titles (D73). Nothing is stored.
enum BlocageMoment: String, CaseIterable {
    case nonStop, day, night

    struct Section: Equatable {
        /// Nil = too few rules to need a title.
        var moment: BlocageMoment?
        var things: [BlocageThing]
    }

    var title: String {
        switch self {
        case .nonStop: return "Non-stop"
        case .day: return "La journée"
        case .night: return "Le soir et la nuit"
        }
    }

    /// A limit for the day or a rule that never opens is « Non-stop ». Else, where most of its closed hours are: 06:00–18:00, or the rest.
    init(_ ranges: [BlockProgramRange]) {
        func length(_ range: BlockProgramRange) -> Int { let value = (range.endMinute - range.startMinute + 1_440) % 1_440; return value == 0 ? 1_440 : value }
        guard !ranges.isEmpty, !ranges.contains(where: { length($0) >= 1_200 }) else { self = .nonStop; return }
        var day = 0, night = 0
        for range in ranges {
            let end = range.startMinute + length(range)
            // The part inside 06:00–18:00, today and after midnight.
            let inside = [360, 1_800].reduce(0) { $0 + max(0, min(end, $1 + 720) - max(range.startMinute, $1)) }
            day += inside; night += length(range) - inside
        }
        self = day >= night ? .day : .night
    }

    /// The sections that hold something, each in the order of its hours. Under four rules, or all of one moment: one section, no title, the order given.
    static func sections(_ things: [BlocageThing]) -> [Section] {
        let groups = Dictionary(grouping: things) { BlocageMoment($0.lists.flatMap(\.program.ranges)) }
        guard things.count >= 4, groups.count > 1 else { return [Section(moment: nil, things: things)] }
        return allCases.compactMap { moment in
            guard let group = groups[moment] else { return nil }
            func start(_ thing: BlocageThing) -> Int {
                let starts = thing.lists.flatMap(\.program.ranges).map(\.startMinute)
                // From noon: the evening comes before the night.
                return moment == .nonStop ? 0 : (moment == .night ? starts.map { ($0 + 720) % 1_440 } : starts).min() ?? 0
            }
            return Section(moment: moment, things: group.enumerated().sorted { (start($0.element), $0.offset) < (start($1.element), $1.offset) }.map(\.element))
        }
    }
}

// MARK: - Words

extension BlocageThing {
    /// Under a title of moment, « Commence ce soir à 22:00 » repeats the hours, and « En cours » the lime dot.
    var waits: Bool { if case .next = BlockRules.combined(rules.map(\.state)) { return true } else { return false } }

    /// « Tout fermé sauf Musique et Podcasts », « Tout fermé sauf 9 apps et sites ».
    private static func closedExcept(_ list: BlockList) -> String {
        let names = list.apps.map(\.name) + list.sites.map(\.pattern), more = (list.keywords ?? []).count
        if names.isEmpty, more == 0 { return "tout fermé" }
        if more == 0, names.count <= 2 { return "tout fermé sauf \(BlockRule.joined(names))" }
        let what = list.sites.isEmpty && more == 0 ? "apps" : list.apps.isEmpty ? "sites" : "apps et sites"
        return "tout fermé sauf \(names.count + more) \(what)"
    }

    /// « YouTube », « Travail seulement ».
    var title: String { steps.count == 1 && lists.allSatisfy { $0.mode == .allowOnly } ? "\(name) seulement" : name }

    /// « 1 h par jour · fermé 06:00–18:00 et 19:10–20:10 ».
    var limits: String { limits(short: false) }

    /// `short`: the words under a title of moment. The rule says what stays open, not « le reste ».
    func limits(short: Bool) -> String {
        let steps = steps
        guard steps.count == 1 else { return steps.map(Self.step).joined(separator: " · ") }
        var parts: [String] = []
        func add(_ text: String) { if !parts.contains(text) { parts.append(text) } }
        for list in lists {
            guard let quota = list.quotaMinutesPerDay else { continue }
            let hours = Self.hours(list.program.ranges)
            add("\(BlockingFormat.duration(minutes: quota)) par jour" + (hours.isEmpty ? "" : ", \(hours)"))
        }
        var verbs: [String] = [], ranges: [String: [BlockProgramRange]] = [:]
        for list in lists where list.quotaMinutesPerDay == nil {
            let verb = list.mode == .allowOnly ? (short ? Self.closedExcept(list) : "le reste fermé") : list.effectiveAction == .slowDown ? "attente de \(list.delaySeconds) s" : "fermé"
            if ranges[verb] == nil { verbs.append(verb) }
            ranges[verb, default: []] += list.program.ranges
        }
        for verb in verbs {
            let hours = Self.hours(ranges[verb] ?? [])
            add(hours.isEmpty ? "\(verb) tout le temps" : "\(verb)\(verb.contains(" sauf ") ? "," : "") \(hours)")
        }
        let text = parts.joined(separator: " · ")
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    /// « 21:30–23:00 : 4 autorisés, le reste fermé »: one step of a rule.
    private static func step(_ lists: [BlockList]) -> String {
        let hours = hours(lists.flatMap(\.program.ranges)), when = hours.isEmpty ? "Tout le temps" : hours
        guard let list = lists.first else { return when }
        let count = list.sites.count + list.apps.count + (list.keywords ?? []).count
        if list.mode == .allowOnly { return "\(when) : \(FrenchCount.count(count, "autorisé", "autorisés")), le reste fermé" }
        let quota = lists.compactMap(\.quotaMinutesPerDay).min().map { ", \(BlockingFormat.duration(minutes: $0)) par jour" } ?? ""
        let open = (list.exceptions ?? []).count
        return "\(when) : \(FrenchCount.count(count, "fermé", "fermés"))" + (open == 0 ? "" : " sauf \(FrenchCount.count(open, "exception", "exceptions"))") + quota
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

    /// The ranges the member stopped until their end, that « Reprendre » closes again.
    @MainActor func stopped(_ blocking: BlockingController?) -> Set<UUID> {
        let ranges = rules.flatMap(\.lists).filter { if case .stopped = $0.state { return true } else { return false } }.flatMap(\.rangeIDs)
        return Set(ranges).intersection(blocking?.stoppedProgramRanges ?? [])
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
