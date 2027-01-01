#if os(macOS)
import AppleScreenTime
import Combine
import Foundation
import LocalHistoryCore

/// One question a screen. The raw values are written in the draft.
enum WelcomeStep: String, CaseIterable, Identifiable {
    case hello, goals, day, sleep, blocks, rules, calendar, window, disk, start, ready
    var id: String { rawValue }
    /// Shown again when the Mac or another page changed something.
    var follows: [GoalongCapability] {
        switch self {
        case .window: return [.localComputerHistory]
        case .disk: return [.appleScreenTime, .aiConversations]
        case .ready: return [.localComputerHistory, .appleScreenTime]
        default: return []
        }
    }
    static let ofTheMac: Set<WelcomeStep> = [.calendar, .window, .disk, .start]
    var isLive: Bool { [.calendar, .window, .disk, .start, .ready].contains(self) }
}

struct WelcomeFacts: Equatable {
    var access: [GoalongCapability: SourceAccessStatus] = [:]
    /// macOS has not answered for a while.
    var late: Set<GoalongCapability> = []
    var on: Set<GoalongCapability> = []
    var calendar: GoalongSystemSourceStatus?
    var events: [GoalongCalendarEvent]?
    var rules: [WelcomeRule: [WelcomeHours]] = [:]
    var proof = WelcomeProof()
    var isPaused = false
    /// What the recorder keeps, in words.
    var recorded: [String] = []

    func records(_ capability: GoalongCapability) -> Bool { on.contains(capability) && access[capability] == .ready }
    var hasCalendar: Bool { on.contains(.calendar) && calendar == .ready }
}

@MainActor final class WelcomeModel: ObservableObject {
    let system: WelcomeSystem
    let center: ProfileCenter
    /// « Revoir le démarrage »: the same questions, already answered or not. What is answered is written there too.
    let isReview: Bool
    /// Someone else answers on this Mac: only the questions about the person, and nothing of the Mac.
    let isGuest: Bool
    let steps: [WelcomeStep]
    private let goals: () -> GoalsCenter

    @Published var answers = WelcomeAnswers() { didSet { if answers != oldValue { error = nil; keep() } } }
    @Published private(set) var step = WelcomeStep.hello
    @Published private(set) var isLoaded = false
    @Published private(set) var facts = WelcomeFacts()
    @Published private(set) var isAskingCalendar = false
    /// Opened from the summary: « Continuer » goes back to it.
    @Published private(set) var isReturning = false
    @Published var error: String?
    private(set) var done: Set<WelcomeStep> = []
    /// The answers as they are written.
    private var written: WelcomeAnswers { WelcomeAnswers(center.profile) }
    private var armed: Set<GoalongCapability> = []
    private var checks: [GoalongCapability: Date] = [:]
    private var readsCalendar = false

    init(system: WelcomeSystem, center: ProfileCenter, isReview: Bool, newInterface: Bool, isGuest: Bool = false, goals: (() -> GoalsCenter)? = nil) {
        self.system = system; self.center = center; self.isReview = isReview; self.isGuest = isGuest; self.goals = goals ?? { GoalsCenter.current }
        // The goals have no page in the former interface: they are not asked there.
        steps = WelcomeStep.allCases.filter { ($0 != .goals || newInterface || isGuest) && !(isGuest && WelcomeStep.ofTheMac.contains($0)) }
        center.load { [weak self] in self?.begin() }
    }

    private func begin() {
        guard !isLoaded else { return }
        let draft = center.draft
        if draft.step.isEmpty { answers = written } else {
            answers = draft.answers
            done = Set(draft.done.compactMap(WelcomeStep.init))
            if let saved = WelcomeStep(rawValue: draft.step), steps.contains(saved) { step = saved }
        }
        if answers.goals.isEmpty { answers.goals = [WelcomeGoal()] }
        isLoaded = true
        refresh()
    }

    // MARK: Steps

    var index: Int { steps.firstIndex(of: step) ?? 0 }
    var proposals: [WelcomeProposal] { WelcomeProposal.all(answers) }
    var name: String { answers.firstName.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// Of the answers this step writes with « Continuer ».
    func isChanged(_ step: WelcomeStep) -> Bool {
        switch step {
        case .hello: return name.prefix(MemberProfile.nameLimit) != center.profile.firstName
        case .goals: return answers.goals.contains { !$0.title.isEmpty } || answers.goals.contains { $0.goalID != nil }
        case .day: return answers.workDays != written.workDays || answers.day != written.day
        case .sleep: return answers.workNight != written.workNight || answers.freeNight != written.freeNight
        case .blocks: return answers.sites != written.sites
        default: return false
        }
    }
    /// The hours shown are only proposed: « Continuer » writes them, « Passer » does not.
    func isProposed(_ step: WelcomeStep) -> Bool {
        switch step {
        case .day: return center.profile.day == nil && !isChanged(step)
        case .sleep: return center.profile.workNight == nil && !isChanged(step)
        default: return false
        }
    }

    func advance() {
        error = nil
        guard commit() else { return }
        done.insert(step)
        go(isReturning ? .ready : steps[min(index + 1, steps.count - 1)])
    }
    func skip() {
        error = nil
        go(isReturning ? .ready : steps[min(index + 1, steps.count - 1)])
    }
    func back() { leave(); go(isReturning ? .ready : steps[max(index - 1, 0)]) }
    /// « Retour », « Fermer », another question: what was changed here is written too. A refusal stays said, and the draft keeps the answer.
    private func leave() {
        error = nil
        if isChanged(step), commit() { done.insert(step) }
    }
    /// « Fermer »: it opens again at the same question.
    func close() {
        leave()
        if step == .ready { finish() } else { keep(); center.keepNow() }
    }
    /// From the summary.
    func open(_ step: WelcomeStep) {
        guard steps.contains(step) else { return }
        leave()
        go(step)
        isReturning = step != .ready
    }
    /// A question not reached yet waits its turn.
    func canOpen(_ next: WelcomeStep) -> Bool { isReview || (steps.firstIndex(of: next) ?? 0) <= index || done.contains(next) }
    func skipAll() { error = nil; go(.ready) }
    private func go(_ next: WelcomeStep) {
        isReturning = false
        step = next
        keep(); center.keepNow()
        refresh()
    }
    private func keep() {
        guard isLoaded else { return }
        center.keep(.init(step: step.rawValue, done: done.map(\.rawValue).sorted(), answers: answers))
    }
    func finish() { center.clearDraft() }

    // MARK: Answers

    private func commit() -> Bool {
        let answers = answers
        var saved = true
        switch step {
        case .hello:
            let name = String(name.prefix(MemberProfile.nameLimit))
            saved = center.change { $0.firstName = name }
        case .goals:
            if let refusal = saveGoals() { error = refusal; return false }
        case .day: saved = center.change { $0.workDays = answers.workDays.sorted(); $0.day = answers.day }
        case .sleep: saved = center.change { $0.workNight = answers.workNight; $0.freeNight = answers.freeNight }
        // The rules already added keep their sites until « Mettre à jour ».
        case .blocks: saved = center.change { $0.choose(answers.sites) }
        default: break
        }
        if !saved { error = center.notice ?? ProfileCenter.unsaved }
        return saved
    }

    /// Goals written before this first launch, for the person to see they are kept.
    var olderGoals: [Goal] {
        let mine = Set(answers.goals.compactMap(\.goalID))
        return goals().book.goals.filter { $0.status == .active && $0.parentID == nil && !mine.contains($0.id) }
    }
    var today: HabitDay { goals().today }

    private func saveGoals() -> String? {
        let center = goals(), unsaved = "Cet objectif n’a pas pu être enregistré. Réessaie."
        for index in answers.goals.indices {
            let row = answers.goals[index], title = String(row.title.prefix(Goal.nameLimit))
            guard !title.isEmpty else {
                if let id = row.goalID { center.drop(id); answers.goals[index].goalID = nil }
                continue
            }
            let phrase = GoalPhrase.read(title, today: center.today), known = row.goalID.flatMap(center.book.goal)?.id
            guard let id = known ?? center.add(title, phrase, side: row.why == Self.health ? .health : .time), var goal = center.book.goal(id) else {
                return center.notice ?? unsaved
            }
            answers.goals[index].goalID = id
            let before = goal
            goal.title = title.prefix(1).uppercased() + title.dropFirst()
            goal.why = row.why; goal.side = row.why == Self.health ? .health : .time
            goal.due = row.due(today: center.today)
            if row.when != nil, goal.due != nil { goal.kind = .finish }
            if goal.kind == .ongoing { goal.due = nil }
            if goal != before, !center.save(goal) { return center.notice ?? unsaved }
        }
        return nil
    }
    func addGoal() -> UUID {
        if let empty = answers.goals.first(where: { $0.title.isEmpty }) { return empty.id }
        let row = WelcomeGoal()
        answers.goals.append(row)
        return row.id
    }
    func removeGoal(_ id: UUID) {
        if let goal = answers.goals.first(where: { $0.id == id })?.goalID { goals().drop(goal) }
        answers.goals.removeAll { $0.id == id }
        if answers.goals.isEmpty { answers.goals = [WelcomeGoal()] }
    }

    func toggleDay(_ day: Int) {
        if let index = answers.workDays.firstIndex(of: day) { answers.workDays.remove(at: index) } else { answers.workDays = (answers.workDays + [day]).sorted() }
    }
    func toggleSite(_ id: String) {
        if let index = answers.sites.firstIndex(of: id) { answers.sites.remove(at: index) } else { answers.sites.append(id) }
    }
    /// « https://www.lequipe.fr/ »: the site, chosen. False: it is not one.
    func addSite(_ text: String) -> Bool {
        guard let host = BlockingRules.normalizeSite(text), host.contains(".") else { return false }
        let id = WelcomeSite.catalog.first { $0.id == host || $0.site == host }?.id ?? host
        if !answers.sites.contains(id) { answers.sites.append(id) }
        return true
    }

    static let health = "Pour ma santé"
    static let whys = ["Pour le plaisir", "Pour la liberté", health, "Pour les gens que j’aime", "Pour me prouver que je peux", "Parce qu’il le faut"]

    // MARK: Rules

    enum RuleState { case offered, added, changed }
    func state(_ proposal: WelcomeProposal) -> RuleState {
        guard let now = facts.rules[proposal.rule] else { return .offered }
        guard Set(now) == Set(proposal.hours) else { return .changed }
        return proposal.rule == .red || Set(proposal.sites) == Set(center.profile.sites) ? .added : .changed
    }
    func add(_ proposal: WelcomeProposal) { apply(system.addRule(proposal, center.profile)) }
    func remove(_ rule: WelcomeRule) { apply(system.removeRule(rule, center.profile)) }
    private func apply(_ result: WelcomeRuleResult) {
        error = result.refusal
        var next = result.profile
        next.choose(answers.sites)
        if result.refusal == nil, !center.change({ $0 = next }) { error = center.notice }
        readRules()
    }
    private func readRules() { set { $0.rules = system.rules(center.profile) } }

    // MARK: The Mac

    private func set(_ edit: (inout WelcomeFacts) -> Void) {
        var next = facts
        edit(&next)
        if next != facts { facts = next }
    }

    /// Asked every two seconds while a step that depends on the Mac is shown. Nothing here waits.
    func refresh() {
        guard isLoaded else { return }
        readRules()
        set { facts in
            facts.on = Set([GoalongCapability.localComputerHistory, .appleScreenTime, .aiConversations, .calendar].filter(system.isOn))
            facts.proof = system.proof()
            facts.recorded = system.recorded()
        }
        step.follows.forEach(check)
        if step.isLive { readCalendar() }
    }
    private func check(_ capability: GoalongCapability) {
        if let since = checks[capability] {
            if Date().throttleElapsed(since: since) > 8 { set { $0.late.insert(capability) } }
            return
        }
        checks[capability] = Date()
        system.check(capability) { [weak self] status in
            guard let self else { return }
            checks[capability] = nil
            set { $0.access[capability] = status; $0.late.remove(capability) }
            // Allowed in Réglages Système after the click on « Autoriser »: that click is the choice.
            if status == .ready, armed.contains(capability) { turnOn(capability) }
        }
    }
    private func readCalendar() {
        guard !readsCalendar else { return }
        readsCalendar = true
        Task { [weak self] in
            guard let self else { return }
            let status = await system.calendar(), paused = await system.isPaused()
            let events = status == .ready && system.isOn(.calendar) ? await system.events() : nil
            set { $0.calendar = status; $0.isPaused = paused; $0.events = events }
            if status == .ready, armed.contains(.calendar) { turnOn(.calendar) }
            readsCalendar = false
        }
    }

    /// « Autoriser »: opens the right pane, or turns on what macOS already allows.
    func allow(_ capability: GoalongCapability) {
        error = nil
        guard let status = facts.access[capability] else { return check(capability) }
        if status == .ready { return turnOn(capability) }
        armed.insert(capability)
        center.keepNow()
        system.openAccess(status, capability)
    }
    private func turnOn(_ capability: GoalongCapability) {
        armed.remove(capability)
        if !system.isOn(capability) { error = system.enable(capability) }
        refresh()
    }
    func allowCalendar() {
        error = nil
        if facts.calendar == .ready { return turnOn(.calendar) }
        if facts.calendar == .permissionDenied { armed.insert(.calendar); return system.openCalendar() }
        guard !isAskingCalendar else { return }
        isAskingCalendar = true
        Task { [weak self] in
            guard let self else { return }
            let status = await system.askCalendar()
            isAskingCalendar = false
            set { $0.calendar = status }
            if status == .ready { turnOn(.calendar) }
        }
    }
    func resume() { system.resume(); refresh() }
    func restart() {
        center.keepNow()
        system.restart { [weak self] in self?.error = $0 }
    }

    // MARK: Summary

    struct Row: Identifiable, Equatable {
        let step: WelcomeStep
        let title: String
        let detail: String
        let isDone: Bool
        var id: WelcomeStep { step }
    }
    /// `login` and `asks` are read by the view, which follows their own objects.
    func rows(login: Bool, asks: Bool) -> [Row] {
        let profile = center.profile
        var rows = [Row(step: .hello, title: "Ton prénom", detail: profile.firstName.isEmpty ? "Pas donné" : profile.firstName, isDone: !profile.firstName.isEmpty)]
        if steps.contains(.goals) {
            let all = goals().book.goals.filter { $0.status == .active && $0.parentID == nil }
            rows.append(Row(step: .goals, title: "Tes objectifs", detail: all.isEmpty ? "Aucun pour l’instant" : all.count == 1 ? all[0].title : "\(all[0].title), et \(all.count - 1) de plus", isDone: !all.isEmpty))
        }
        rows.append(Row(step: .day, title: "Ta journée", detail: profile.day.map { WelcomeText.span($0) + ", " + BlockingFormat.weekdays(Set(profile.workDays ?? [])) } ?? "Pas encore dit", isDone: profile.day != nil))
        rows.append(Row(step: .sleep, title: "Ton sommeil", detail: profile.workNight.map { WelcomeText.span($0) } ?? "Pas encore dit", isDone: profile.workNight != nil))
        let count = facts.rules.count
        rows.append(Row(step: .rules, title: "Tes règles", detail: isGuest ? count == 0 ? "Aucune choisie" : count == 1 ? "1 règle choisie" : "\(count) règles choisies" : count == 0 ? "Aucune ajoutée ici" : count == 1 ? "1 règle, libre" : "\(count) règles, libres", isDone: count > 0))
        guard !isGuest else { return rows }
        rows.append(Row(step: .calendar, title: "Ton calendrier", detail: facts.hasCalendar ? "Connecté" : "Pas connecté", isDone: facts.hasCalendar))
        let window = WelcomeText.recording(facts)
        rows.append(Row(step: .window, title: "Ce que tu fais sur ce Mac", detail: window.text, isDone: window.isGood))
        rows.append(Row(step: .disk, title: "Temps d’écran", detail: facts.records(.appleScreenTime) ? "Ajouté" : facts.on.contains(.appleScreenTime) ? "L’accès manque" : "Pas ajouté", isDone: facts.records(.appleScreenTime)))
        rows.append(Row(step: .start, title: "Au démarrage du Mac", detail: login ? asks ? "Goalong s’ouvre, et te pose ses questions" : "Goalong s’ouvre" : "Goalong ne s’ouvre pas seul", isDone: login))
        return rows
    }
}

enum WelcomeText {
    static func hour(_ minute: Int) -> String { GoalongUIFormat.time(minuteOfDay: minute) }
    static func span(_ span: WelcomeSpan) -> String { "\(hour(span.start)) – \(hour(span.end))" }
    /// « 7 h 30 ».
    static func length(_ minutes: Int) -> String { minutes % 60 == 0 ? "\(minutes / 60) h" : String(format: "%d h %02d", minutes / 60, minutes % 60) }
    static func hours(_ hours: [WelcomeHours]) -> [String] {
        hours.map { "\(sentence(BlockingFormat.weekdays($0.days))), \(hour($0.start)) – \(hour($0.end))" }
    }
    static func sentence(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }

    static func recording(_ facts: WelcomeFacts) -> (text: String, isGood: Bool) {
        guard facts.on.contains(.localComputerHistory) else { return ("Goalong n’enregistre rien encore", false) }
        guard facts.access[.localComputerHistory] == .ready else {
            return (facts.access[.localComputerHistory] == nil ? "Vérification…" : "L’accès macOS manque", false)
        }
        if facts.isPaused { return ("En pause", false) }
        if let date = [facts.proof.window, facts.proof.input].compactMap({ $0 }).max() { return ("Ça enregistre. Dernier signe à \(GoalongUIFormat.time(date))", true) }
        return ("Autorisé. J’attends le premier signe", true)
    }
}
#endif
