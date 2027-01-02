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
        if steps.contains(.goals) { followGoals() }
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
        case .blocks: return answers.sites != written.sites || !typedSite.isEmpty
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
        guard commit(step) else { return }
        done.insert(step)
        go(isReturning ? .ready : steps[min(index + 1, steps.count - 1)])
    }
    /// « Passer » leaves the question: what was already written there is kept.
    func skip() {
        leave()
        go(isReturning ? .ready : steps[min(index + 1, steps.count - 1)])
    }
    func back() { leave(); go(isReturning ? .ready : steps[max(index - 1, 0)]) }
    /// « Retour », « Passer », « Fermer », another question: what was changed here is written too. A refusal stays said, and the draft keeps the answer.
    private func leave() {
        error = nil
        if isChanged(step), commit(step) { done.insert(step) }
    }
    /// Before something else reads the answers: what is typed on screen is one.
    func saveTyped() { if isLoaded { leave(); keep() } }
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
    func skipAll() { leave(); go(.ready) }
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
    /// The draft goes once every answer is written. One that was refused opens again at its question.
    func finish() {
        let refused = [WelcomeStep.hello, .goals, .day, .sleep, .blocks].filter { steps.contains($0) && isChanged($0) && !commit($0) }
        guard let first = refused.first else { return center.clearDraft() }
        center.keep(.init(step: first.rawValue, done: done.subtracting(refused).map(\.rawValue).sorted(), answers: answers)); center.keepNow()
    }

    // MARK: Answers

    private func commit(_ step: WelcomeStep) -> Bool {
        if step == .blocks, !takeSite() { return false }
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

    /// « Courir », as it is written.
    nonisolated static func sentence(_ title: String) -> String { title.prefix(1).uppercased() + title.dropFirst() }
    /// A draft opened again after a while: a goal changed since in « Objectifs » is shown as it is there, and one closed there is gone.
    private func followGoals() {
        let book = goals().book, today = goals().today
        answers.goals = answers.goals.compactMap { row in
            guard let id = row.goalID else { return row }
            var row = row
            guard let goal = book.goal(id), goal.status == .active else {
                if let saved = row.saved, saved.title == row.title { return nil }
                row.goalID = nil; row.saved = nil
                return row
            }
            guard let saved = row.saved else { return row }
            let isSameDay = row.due(today: today)?.key == saved.due
            if row.title == saved.title, goal.title != Self.sentence(saved.title) { row.text = goal.title; row.saved?.title = goal.title }
            if row.reason == saved.why, goal.why != saved.why { row.why = goal.why; row.saved?.why = goal.why }
            if isSameDay, goal.due?.key != saved.due {
                row.when = goal.due == nil ? .open : .date; row.date = goal.due?.key; row.saved?.due = goal.due?.key
            }
            return row
        }
    }

    private func saveGoals() -> String? {
        let center = goals(), unsaved = "Cet objectif n’a pas pu être enregistré. Réessaie."
        if answers.goals.contains(where: { $0.excess > 0 }) { return "Un objectif est trop long. Raccourcis-le pour l’enregistrer." }
        if answers.goals.contains(where: { $0.reasonExcess > 0 }) { return "Une raison est trop longue. Raccourcis-la pour l’enregistrer." }
        for index in answers.goals.indices {
            let row = answers.goals[index], title = row.title
            guard !title.isEmpty else {
                if let id = row.goalID { center.drop(id); answers.goals[index].goalID = nil; answers.goals[index].saved = nil }
                continue
            }
            let phrase = GoalPhrase.read(title, today: center.today), known = row.goalID.flatMap(center.book.goal)?.id
            guard let id = known ?? center.add(title, phrase, side: row.isHealth ? .health : .time), var goal = center.book.goal(id) else {
                return center.notice ?? unsaved
            }
            answers.goals[index].goalID = id
            // Only what was changed here: the rest may have been changed in « Objectifs ».
            let before = goal, saved = known == nil ? nil : row.saved, due = row.due(today: center.today)
            if saved?.title != title { goal.title = Self.sentence(title) }
            if saved == nil || saved?.why != row.reason {
                goal.why = row.reason
                if row.isHealth != WelcomeGoal.holds(saved?.why, Self.health) { goal.side = row.isHealth ? .health : .time }
            }
            if saved == nil || saved?.due != due?.key {
                goal.due = due
                if row.when != nil, due != nil { goal.kind = .finish }
                if goal.kind == .ongoing { goal.due = nil }
            }
            if goal != before, !center.save(goal) { return center.notice ?? unsaved }
            answers.goals[index].saved = .init(title: title, why: row.reason, due: goal.due?.key)
        }
        return nil
    }
    func addGoal() -> UUID {
        if let empty = answers.goals.first(where: { $0.title.isEmpty }) { return empty.id }
        let row = WelcomeGoal()
        answers.goals.append(row)
        return row.id
    }
    /// What is typed or pasted in a goal: a list of several lines gives one goal a line.
    func write(_ text: String, in id: UUID) {
        guard let index = answers.goals.firstIndex(where: { $0.id == id }) else { return }
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "-–•* \t")) }.filter { !$0.isEmpty }
        guard lines.count > 1 else { answers.goals[index].text = text.filter { !$0.isNewline }; return }
        var next = answers.goals
        next[index].text = lines[0]
        next.insert(contentsOf: lines.dropFirst().prefix(max(0, 100 - next.count)).map { WelcomeGoal(text: $0) }, at: index + 1)
        answers.goals = next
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
        guard let id = WelcomeSite.id(text) else { return false }
        if !answers.sites.contains(id) { answers.sites.append(id) }
        return true
    }

    var typedSite: String { (answers.otherSite ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
    /// The site typed and not added yet. False: it is not one, and it stays in its field.
    @discardableResult func takeSite() -> Bool {
        guard !typedSite.isEmpty else { return true }
        guard addSite(typedSite) else { error = "« \(typedSite) » n’est pas une adresse de site. Écris par exemple lequipe.fr."; return false }
        answers.otherSite = nil
        return true
    }

    nonisolated static let health = "Pour ma santé"
    nonisolated static let whys = ["Pour le plaisir", "Pour la liberté", health, "Pour les gens que j’aime", "Pour me prouver que je peux", "Parce qu’il le faut"]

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
