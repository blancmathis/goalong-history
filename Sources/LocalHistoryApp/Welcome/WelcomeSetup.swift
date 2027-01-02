#if os(macOS)
import Foundation
import LocalHistoryCore

// MARK: - Reading

/// A file of answers (`WelcomeExport`), version 1 or 2: read whole, or refused whole.
enum WelcomeFile {
    static let maximumBytes = 1_024 * 1_024, maximumGoals = 500

    enum Failure: Error, Equatable {
        case unreadable, tooBig, notJSON, other, newer, nobody
        /// What is wrong, when it can be said.
        case damaged(String?)
        var text: String {
            switch self {
            case .unreadable: return "Goalong n’a pas pu ouvrir ce fichier. Copie-le sur ton Bureau, puis réessaie."
            case .tooBig: return "Ce fichier est trop gros pour être un fichier de réponses."
            case .notJSON: return "Ce n’est pas un fichier JSON lisible."
            case .other: return "Ce fichier JSON ne vient pas des réponses de Goalong."
            case .newer: return "Ce fichier vient d’un Goalong plus récent. Mets Goalong à jour sur ce Mac, puis réessaie."
            case .nobody: return "Il n’y a personne dans ce fichier."
            case .damaged(let detail): return "Ce fichier est abîmé ou incomplet." + (detail.map { " " + $0 } ?? "")
            }
        }
    }

    static func read(_ url: URL) throws -> WelcomeExport {
        let data: Data
        do {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            data = try handle.read(upToCount: maximumBytes + 1) ?? Data()
        } catch { throw Failure.unreadable }
        return try read(data)
    }
    static func read(_ data: Data) throws -> WelcomeExport {
        guard data.count <= maximumBytes else { throw Failure.tooBig }
        guard let top = try? JSONSerialization.jsonObject(with: data) else { throw Failure.notJSON }
        guard let object = top as? [String: Any], object["format"] as? String == WelcomeExport.name else { throw Failure.other }
        guard let version = object["version"] as? Int, version >= 1 else { throw Failure.damaged(nil) }
        guard version <= WelcomeExport.current else { throw Failure.newer }
        guard let file = try? JSONDecoder().decode(WelcomeExport.self, from: data) else { throw Failure.damaged(nil) }
        guard !file.people.isEmpty else { throw Failure.nobody }
        for person in file.people { if let problem = problem(person) { throw Failure.damaged(problem) } }
        return file
    }

    /// Nil: every answer can be written as it is. Nothing is guessed nor cut.
    private static func problem(_ person: WelcomeReply) -> String? {
        if (person.firstName ?? "").count > MemberProfile.nameLimit { return "Un prénom est trop long." }
        if let days = person.workDays, WelcomeReply.days(days) == nil { return "Les jours de travail sont illisibles." }
        for hours in [person.workHours.map { ($0.start, $0.end) }, person.sleepBeforeWork.map { ($0.bed, $0.wake) }, person.sleepBeforeFreeDay.map { ($0.bed, $0.wake) }] {
            if let hours, WelcomeReply.span(hours.0, hours.1) == nil { return "Une heure est illisible." }
        }
        if person.distractions.count > 200 || person.distractions.contains(where: { WelcomeSite.id($0.site) == nil }) { return "Un site est illisible." }
        for rule in person.rules where WelcomeRule(rawValue: rule.rule) == nil || WelcomeReply.hours(rule) == nil { return "Une règle est illisible." }
        if Set(person.rules.map(\.rule)).count != person.rules.count { return "Une règle est écrite deux fois." }
        var left = person.goals, count = 0
        while let goal = left.popLast() {
            count += 1
            let title = goal.title.trimmingCharacters(in: .whitespacesAndNewlines)
            if count > maximumGoals { return "Il y a trop d’objectifs." }
            if title.isEmpty { return "Un objectif n’a pas de nom." }
            if WelcomeModel.sentence(title).count > Goal.nameLimit { return "Un objectif est trop long : « \(title.prefix(40))… »." }
            if (goal.why ?? "").count > Goal.sentenceLimit || (goal.doneWhen ?? "").count > Goal.sentenceLimit { return "Le texte de « \(title) » est trop long." }
            if goal.due != nil && goal.due.flatMap(HabitDay.init(key:)) == nil || goal.measure?.isValid == false { return "« \(title) » a une date ou un chiffre illisible." }
            for action in goal.actions {
                let name = action.title.trimmingCharacters(in: .whitespacesAndNewlines)
                if name.isEmpty || name.count > Goal.nameLimit || action.done != nil && action.done.flatMap(HabitDay.init(key:)) == nil { return "Une action de « \(title) » est illisible." }
            }
            left += goal.subgoals
        }
        return nil
    }
}

extension WelcomeReply {
    /// « 09:00 », exactly.
    static func minute(_ text: String) -> Int? {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, parts.allSatisfy({ $0.count == 2 && $0.allSatisfy { ("0"..."9").contains($0) } }),
              let hour = Int(parts[0]), let minute = Int(parts[1]), hour < 24, minute < 60 else { return nil }
        return hour * 60 + minute
    }
    static func span(_ start: String, _ end: String) -> WelcomeSpan? {
        guard let start = minute(start), let end = minute(end) else { return nil }
        let span = WelcomeSpan(start: start, end: end)
        return span.isValid ? span : nil
    }
    static func days(_ names: [String]) -> [Int]? {
        let days = names.compactMap { name in dayNames.firstIndex(of: name).map { $0 + 1 } }
        return days.count == names.count && Set(days).count == days.count ? days.sorted() : nil
    }
    static func hours(_ rule: Rule) -> [WelcomeHours]? {
        let all = rule.times.compactMap { time -> WelcomeHours? in
            guard let days = days(time.days), !days.isEmpty, let span = span(time.start, time.end) else { return nil }
            return WelcomeHours(days: Set(days), start: span.start, end: span.end)
        }
        return all.count == rule.times.count && (1...14).contains(all.count) ? all : nil
    }
}

// MARK: - What it changes

/// What one person of the file changes here. Pure: shown first, then written as shown.
struct WelcomeSetupPlan: Equatable {
    enum Part: String, CaseIterable, Identifiable {
        case you, goals, rules
        var id: String { rawValue }
        var title: String {
            switch self {
            case .you: return "Toi"
            case .goals: return "Tes objectifs"
            case .rules: return "Tes règles"
            }
        }
    }
    struct Change: Equatable { var label = ""; var before: String?; var after: String }
    struct Entry: Equatable { var part: Part; var title: String; var isNew = false; var changes: [Change] = [] }
    struct Rule: Equatable { var proposal: WelcomeProposal; var before: WelcomeProposal? }
    /// What is on the screen: compared again at the click.
    struct Words: Equatable {
        var entries: [Entry] = []
        /// What stays as it is, and why.
        var notes: [Part: [String]] = [:]
    }

    private(set) var words = Words()
    private(set) var book: GoalBook
    private(set) var rules: [Rule] = []
    private var firstName: String?
    private var workDays: [Int]?
    private var day: WelcomeSpan?
    private var workNight: WelcomeSpan?
    private var freeNight: WelcomeSpan?
    private var sites: [String]?
    var isEmpty: Bool { words.entries.isEmpty }

    /// `file` was checked by `WelcomeFile`. `now` and `protected`: the rules the first launch created on this Mac.
    init(_ file: WelcomeReply, profile: MemberProfile, book: GoalBook, now: [WelcomeRule: [WelcomeHours]], protected: Set<WelcomeRule>, today: HabitDay) {
        self.book = book
        readPerson(file, profile)
        readGoals(file, today)
        readRules(file, profile, now, protected)
    }

    // MARK: The person

    private mutating func readPerson(_ file: WelcomeReply, _ profile: MemberProfile) {
        if let name = file.firstName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty, name != profile.firstName {
            firstName = name
            say(.you, "Ton prénom", profile.firstName.isEmpty ? nil : profile.firstName, name)
        }
        let days = file.workDays.flatMap(WelcomeReply.days) ?? profile.workDays, hours = file.workHours.flatMap { WelcomeReply.span($0.start, $0.end) } ?? profile.day
        if days != profile.workDays || hours != profile.day {
            workDays = days; day = hours
            say(.you, "Ta journée", Self.day(profile.day, profile.workDays), Self.day(hours, days) ?? "")
        }
        if let night = file.sleepBeforeWork.flatMap({ WelcomeReply.span($0.bed, $0.wake) }), night != profile.workNight {
            workNight = night
            say(.you, "Ton sommeil avant le travail", profile.workNight.map(WelcomeText.span), WelcomeText.span(night))
        }
        if let night = file.sleepBeforeFreeDay.flatMap({ WelcomeReply.span($0.bed, $0.wake) }), night != profile.freeNight {
            freeNight = night
            say(.you, "Ton sommeil avant un jour libre", profile.freeNight.map(WelcomeText.span), WelcomeText.span(night))
        }
        let before = profile.chosen ?? profile.sites
        var found: [String] = []
        for site in file.distractions.compactMap({ WelcomeSite.id($0.site) }) where !found.contains(site) { found.append(site) }
        if !found.isEmpty, Set(found) != Set(before) {
            sites = found
            say(.you, "Ce qui te distrait", before.isEmpty ? nil : Self.names(before), Self.names(found))
        }
    }
    private mutating func say(_ part: Part, _ title: String, _ before: String?, _ after: String) {
        words.entries.append(.init(part: part, title: title, isNew: before == nil, changes: [.init(before: before, after: after)]))
    }
    private static func day(_ span: WelcomeSpan?, _ days: [Int]?) -> String? {
        let parts = [span.map(WelcomeText.span), days.map { $0.isEmpty ? "aucun jour" : BlockingFormat.weekdays(Set($0)) }].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
    private static func names(_ sites: [String]) -> String { WelcomeSite.names(sites, limit: 200) }

    /// The answers of the file, over the ones already there.
    func placed(in profile: MemberProfile) -> MemberProfile {
        var next = profile
        if let firstName { next.firstName = firstName }
        if let workDays { next.workDays = workDays }
        if let day { next.day = day }
        if let workNight { next.workNight = workNight }
        if let freeNight { next.freeNight = freeNight }
        if let sites { next.choose(sites) }
        return next
    }

    // MARK: The goals

    /// Two titles said the same way are one goal.
    static func key(_ title: String) -> String {
        title.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "fr_FR")).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private mutating func readGoals(_ file: WelcomeReply, _ today: HabitDay) {
        let here = GoalRules(book: book, today: today)
        var used: Set<UUID> = [], kept: [String] = []
        for goal in file.goals { place(goal, under: nil, side: nil, here, &used, &kept) }
        if !kept.isEmpty { words.notes[.goals, default: []].insert("Déjà là, sans changement : \(kept.joined(separator: ", ")).", at: 0) }
    }
    private mutating func place(_ goal: WelcomeReply.Goal, under parent: Goal?, side: GoalSide?, _ here: GoalRules, _ used: inout Set<UUID>, _ kept: inout [String]) {
        let key = Self.key(goal.title), same = here.book.goals.filter { $0.status != .dropped && !used.contains($0.id) && Self.key($0.title) == key }
        let found = same.first { $0.status == .active && here.parent($0)?.id == parent?.id } ?? same.first { $0.status == .active } ?? same.first
        guard let found else { return create(goal, under: parent, side: side, here, &used, &kept) }
        used.insert(found.id)
        guard found.status == .active else {
            words.notes[.goals, default: []].append("« \(found.title) » est déjà là, \(found.status == .paused ? "en pause" : "terminé"). Je n’y touche pas\(goal.subgoals.isEmpty ? "" : ", ni à ce qui est dessous").")
            return
        }
        var next = found, changes: [Change] = []
        if let why = Self.text(goal.why), why != found.why { changes.append(.init(label: "Pourquoi", before: found.why, after: why)); next.why = why }
        if let when = Self.text(goal.doneWhen), when != found.doneWhen {
            changes.append(.init(label: Self.doneLabel(found.kind), before: Self.text(found.doneWhen), after: when)); next.doneWhen = when
        }
        let due = goal.due.flatMap(HabitDay.init(key:))
        next.kind = goal.kind ?? (due == nil ? found.kind : .finish)
        next.due = next.kind == .ongoing ? nil : due ?? found.due
        if next.kind != found.kind || next.due != found.due {
            changes.append(.init(label: "Échéance", before: Self.deadline(found, here.today), after: Self.deadline(next, here.today)))
        }
        if let measure = goal.measure, measure != found.measure {
            changes.append(.init(label: "Mesure", before: found.measure.map(Self.measure), after: Self.measure(measure))); next.measure = measure
        }
        // A goal under another follows it.
        if let side = goal.side, here.parent(found) == nil, parent == nil, side != found.side {
            changes.append(.init(label: "Compte pour", before: found.side.title, after: side.title)); next.side = side
        }
        let actions = Set(book.actions.filter { $0.goalID == found.id }.map { Self.key($0.title) })
        let added = goal.actions.filter { !actions.contains(Self.key($0.title)) }
        if !added.isEmpty { changes.append(.init(label: "Actions en plus", after: added.map(\.title).joined(separator: ", "))) }
        if changes.isEmpty { kept.append("« \(found.title) »") } else {
            book.update(found.id) { $0 = next }
            add(added, to: found.id)
            words.entries.append(.init(part: .goals, title: found.title, changes: changes))
        }
        for under in goal.subgoals { place(under, under: next, side: side ?? (here.parent(found) == nil ? next.side : here.side(found)), here, &used, &kept) }
    }
    private mutating func create(_ goal: WelcomeReply.Goal, under parent: Goal?, side: GoalSide?, _ here: GoalRules, _ used: inout Set<UUID>, _ kept: inout [String]) {
        let title = goal.title.trimmingCharacters(in: .whitespacesAndNewlines), due = goal.due.flatMap(HabitDay.init(key:))
        // Version 1 did not say these two: they are read in the sentence, as when it is typed.
        let phrase = goal.kind == nil ? GoalPhrase.read(title, today: here.today) : nil
        let kind = goal.kind ?? (due == nil ? phrase?.kind ?? .finish : .finish)
        let new = Goal(id: UUID(), title: WelcomeModel.sentence(title), side: side ?? goal.side ?? (WelcomeGoal.holds(goal.why, WelcomeModel.health) ? .health : .time), parentID: parent?.id,
                       kind: kind, doneWhen: Self.text(goal.doneWhen) ?? "", why: Self.text(goal.why), due: kind == .ongoing ? nil : due, created: here.today, measure: goal.measure ?? phrase?.measure)
        book.goals.append(new)
        add(goal.actions, to: new.id)
        var changes: [Change] = []
        if let parent { changes.append(.init(label: "Sous", after: "« \(parent.title) »")) }
        changes.append(.init(label: "Échéance", after: Self.deadline(new, here.today)))
        if let why = new.why { changes.append(.init(label: "Pourquoi", after: why)) }
        if !new.doneWhen.isEmpty { changes.append(.init(label: Self.doneLabel(kind), after: new.doneWhen)) }
        if let measure = new.measure { changes.append(.init(label: "Mesure", after: Self.measure(measure))) }
        if parent == nil, new.side == .health { changes.append(.init(label: "Compte pour", after: new.side.title)) }
        if !goal.actions.isEmpty { changes.append(.init(label: goal.actions.count == 1 ? "Action" : "Actions", after: goal.actions.map(\.title).joined(separator: ", "))) }
        words.entries.append(.init(part: .goals, title: new.title, isNew: true, changes: changes))
        for under in goal.subgoals { place(under, under: new, side: new.side, here, &used, &kept) }
    }
    private mutating func add(_ actions: [WelcomeReply.Goal.Action], to goal: UUID) {
        book.actions += actions.map { GoalAction(id: UUID(), goalID: goal, title: $0.title.trimmingCharacters(in: .whitespacesAndNewlines), done: $0.done.flatMap(HabitDay.init(key:))) }
    }
    private static func text(_ text: String?) -> String? {
        text.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
    }
    private static func doneLabel(_ kind: Goal.Kind) -> String { kind == .ongoing ? "Ça va bien quand" : "Fini quand" }
    private static func deadline(_ goal: Goal, _ today: HabitDay) -> String {
        goal.kind == .ongoing ? "sans fin" : goal.due.map { GoalText.day($0, today: today) } ?? "sans date"
    }
    private static func measure(_ measure: Goal.Measure) -> String {
        // `GoalText.value` leaves out the thing counted: here « 21 » alone would hide a change of unit.
        let counted = ["€", "$", "min", "%", ""].contains(measure.unit) ? "" : " " + measure.unit
        let goal = measure.target.map { GoalText.value($0, measure.unit) + counted + (measure.lowerIsBetter ? " ou moins" : "") } ?? measure.unit
        return [measure.name, goal].filter { !$0.isEmpty }.joined(separator: " : ")
    }

    // MARK: The rules

    private mutating func readRules(_ file: WelcomeReply, _ profile: MemberProfile, _ now: [WelcomeRule: [WelcomeHours]], _ protected: Set<WelcomeRule>) {
        let before = profile.sites, sites = sites ?? profile.chosen ?? profile.sites
        for written in file.rules {
            guard let rule = WelcomeRule(rawValue: written.rule), let hours = WelcomeReply.hours(written) else { continue }
            let here = now[rule], sameSites = rule == .red || Set(before) == Set(sites)
            if let here, Set(here) == Set(hours), sameSites {
                words.notes[.rules, default: []].append("« \(rule.title) » est déjà là, sans changement.")
            } else if protected.contains(rule) {
                words.notes[.rules, default: []].append("« \(rule.title) » est protégée sur ce Mac. Je n’y touche pas.")
            } else if rule != .red, sites.isEmpty {
                words.notes[.rules, default: []].append("« \(rule.title) » n’est pas ajoutée : le fichier ne dit pas quels sites bloquer.")
            } else {
                rules.append(.init(proposal: .init(rule: rule, hours: hours, sites: rule == .red ? [] : sites),
                                   before: here.map { .init(rule: rule, hours: $0, sites: rule == .red ? [] : before) }))
                var changes: [Change] = []
                if here.map({ Set($0) }) != Set(hours) { changes.append(.init(label: "Quand", before: here.map(Self.hours), after: Self.hours(hours))) }
                if rule != .red, here == nil || !sameSites { changes.append(.init(label: "Sites", before: here == nil ? nil : Self.names(before), after: Self.names(sites))) }
                words.entries.append(.init(part: .rules, title: rule.title, isNew: here == nil, changes: changes))
            }
        }
        // The two rules of the sites share one list: the other one follows, and it is said.
        guard Set(before) != Set(sites), rules.contains(where: { $0.proposal.rule != .red }) else { return }
        for other in [WelcomeRule.work, .evening] where now[other] != nil && !rules.contains(where: { $0.proposal.rule == other }) {
            words.entries.append(.init(part: .rules, title: other.title, changes: [.init(label: "Sites", before: Self.names(before), after: Self.names(sites))]))
        }
    }
    private static func hours(_ hours: [WelcomeHours]) -> String { WelcomeText.hours(hours).joined(separator: "\n") }
}

// MARK: - Writing

/// The rules of this Mac. The tests give their own.
@MainActor struct WelcomeRuleDoor {
    var now: (MemberProfile) -> [WelcomeRule: [WelcomeHours]]
    var isProtected: (WelcomeRule, MemberProfile) -> Bool
    var add: (WelcomeProposal, MemberProfile) -> WelcomeRuleResult
    var remove: (WelcomeRule, MemberProfile) -> WelcomeRuleResult
    static var live: WelcomeRuleDoor { .init(now: WelcomeRuleStore.now, isProtected: WelcomeRuleStore.isProtected, add: WelcomeRuleStore.add, remove: WelcomeRuleStore.remove) }
}

@MainActor enum WelcomeSetup {
    static let untouched = " Rien n’a été changé."

    /// All of it, or nothing: a refusal puts back what was already written. The answer is the refusal.
    static func apply(_ plan: WelcomeSetupPlan, center: ProfileCenter, goals: GoalsCenter, rules: WelcomeRuleDoor) -> String? {
        let profile = center.profile, book = goals.book
        guard center.canWrite else { return (center.notice ?? ProfileCenter.unreadable) + untouched }
        guard goals.change({ $0 = plan.book }) else { return (goals.notice ?? ProfileCenter.unsaved) + untouched }
        var next = profile, written: [WelcomeSetupPlan.Rule] = []
        func putBack(_ refusal: String) -> String {
            for rule in written.reversed() { next = (rule.before.map { rules.add($0, next) } ?? rules.remove(rule.proposal.rule, next)).profile }
            var former = profile
            former.listID = next.listID; former.ranges = next.ranges
            let isBack = goals.change { $0 = book }
            return refusal + (center.write(former) && isBack ? untouched : "")
        }
        for rule in plan.rules {
            let result = rules.add(rule.proposal, next)
            if let refusal = result.refusal { return putBack(refusal) }
            next = result.profile
            written.append(rule)
        }
        guard center.write(plan.placed(in: next)) else { return putBack(center.notice ?? ProfileCenter.unsaved) }
        return nil
    }
}

/// « Mettre en place depuis un fichier »: read, choose who, see what changes, one click.
@MainActor final class WelcomeSetupModel: ObservableObject {
    enum Phase: Equatable { case reading, failed(String), choose, plan(WelcomeReply, WelcomeSetupPlan), placed }
    @Published private(set) var phase = Phase.reading
    @Published private(set) var error: String?
    private(set) var people: [WelcomeReply] = []
    var onPlaced: () -> Void = {}
    let center: ProfileCenter
    private let goals: () -> GoalsCenter
    private let rules: WelcomeRuleDoor

    init(center: ProfileCenter, goals: @escaping () -> GoalsCenter, rules: WelcomeRuleDoor) { self.center = center; self.goals = goals; self.rules = rules }

    /// Away from the main thread: the file may be in iCloud.
    func read(_ url: URL) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try WelcomeFile.read(url) }
            DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.take(result) } }
        }
    }
    func take(_ result: Result<WelcomeExport, Error>) {
        switch result {
        case .failure(let failure): phase = .failed(((failure as? WelcomeFile.Failure) ?? .unreadable).text)
        case .success(let file):
            center.load { [weak self] in
                guard let self else { return }
                people = file.people
                if people.count == 1 { pick(people[0]) } else { phase = .choose }
            }
        }
    }
    func pick(_ person: WelcomeReply) { error = nil; phase = .plan(person, plan(person)) }
    func chooseAgain() { error = nil; phase = .choose }
    func confirm() {
        guard case .plan(let person, let shown) = phase else { return }
        error = nil
        let plan = plan(person)
        guard plan.words == shown.words else {
            phase = .plan(person, plan); error = "Quelque chose a changé entre-temps. Relis, puis confirme."
            return
        }
        if let refusal = WelcomeSetup.apply(plan, center: center, goals: goals(), rules: rules) {
            phase = .plan(person, self.plan(person)); error = refusal
            return
        }
        phase = .placed
        onPlaced()
    }
    private func plan(_ person: WelcomeReply) -> WelcomeSetupPlan {
        let profile = center.profile, goals = goals()
        return WelcomeSetupPlan(person, profile: profile, book: goals.book, now: rules.now(profile), protected: Set(WelcomeRule.allCases.filter { rules.isProtected($0, profile) }), today: goals.today)
    }
}
#endif
