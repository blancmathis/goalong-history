#if os(macOS)
import AppKit
import Foundation
import LocalHistoryCore
import LocalHistoryQueryCLI

/// The password-dependent point of a guarded write, reached in probe mode: nothing was tried nor written.
enum BlockListAskProbe: Error { case needsPassword(Set<UUID?>) }

/// T-cli-ask: `block-list put|delete|apply --ask`. An agent asks; Mathis accepts in Goalong with his password.
/// No new power: the request runs the very path of `--password-stdin` (same checks, tries and waits); only the
/// password source changes, and the password never leaves the app. Before a window opens:
/// 1. the request runs without a password: an unprotected change is applied at once;
/// 2. a probe runs the `--password-stdin` path up to its password check: any other refusal (typing, Verrouillé,
///    sessions, running blocks, a running list, conflict) is returned at once, without a window.
/// One ask at a time (`busy`), a pause after a refusal, an expiry or a cancel (`busy`), at most `perHour` windows
/// per rolling hour (`askLimit`). The CLI polls; without a poll for `leaseSeconds` the ask is cancelled.
@MainActor final class BlockListAsk {
    static let shared = BlockListAsk()
    static let defaultTimeout = 120
    static let timeoutRange = 10...600
    static let leaseSeconds: TimeInterval = 10
    static let pauseSeconds: TimeInterval = 60
    static let perHour = 6

    struct Prompt: Equatable {
        var listName: String
        var lines: [String]
        var weaker: String
        var passwordWords: String
        /// Who asks: an agent (the CLI), or a linked phone named by the link (T-c1 M).
        var requester = "Un agent"
        /// T-portage G1: one part per list of a plan (`BlockListPlan`), two or more. Empty = one list, the window above.
        struct Section: Equatable {
            var name: String
            var lines: [String]
            /// What this list loses; nil = nothing.
            var weaker: String?
        }
        var sections: [Section] = []
        var headline: String { "\(requester) demande de modifier \(FrenchCount.count(sections.count, "liste", "listes"))." }
        var footer: String { tu(passwordWords) { "Entrez \($0) pour accepter. « Refuser » ne change rien." } }
        var weakerLines: [String] { sections.compactMap { part in part.weaker.map { "« \(part.name) » : \($0)" } } }
        /// The whole request in words (a plan's window lays the same words out in a frame that scrolls).
        var text: String {
            guard sections.isEmpty else {
                return ([headline] + sections.map { "« \($0.name) »\n" + $0.lines.map { "• " + $0 }.joined(separator: "\n") }
                    + (weakerLines.isEmpty ? [] : ["Plus faible :\n" + weakerLines.map { "• " + $0 }.joined(separator: "\n")]) + [footer]).joined(separator: "\n\n")
            }
            return (["\(requester) demande de modifier la liste « \(listName) ».", lines.map { "• " + $0 }.joined(separator: "\n"),
              "Plus faible : " + weaker,
              tu(passwordWords) { "Entrez \($0) pour accepter. « Refuser » ne change rien." }]).joined(separator: "\n\n")
        }
    }
    private enum Outcome { case applied(Data), failed(Error) }
    private final class Pending {
        let id: UUID
        let request: GoalongFocusRequest
        weak var controller: BlockingController?
        let prompt: Prompt
        let deadline: TimeInterval
        var lastSeen: TimeInterval
        var outcome: Outcome?
        var presenter: BlockListAskPresenting?
        /// A phone's ask (T-c1 M): no poll keeps it alive (the phone may sleep), and its end goes to the link at once.
        let onEnd: (@MainActor (UUID, GoalongFocusError?) -> Void)?
        /// T-portage G1: the plan the window shows; « Accepter » applies this one or nothing.
        var plan: BlockListPlan.Review?
        init(id: UUID, request: GoalongFocusRequest, controller: BlockingController, prompt: Prompt, deadline: TimeInterval, now: TimeInterval,
             onEnd: (@MainActor (UUID, GoalongFocusError?) -> Void)? = nil) {
            self.id = id; self.request = request; self.controller = controller; self.prompt = prompt
            self.deadline = deadline; self.lastSeen = now; self.onEnd = onEnd
        }
    }

    var uptime: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    /// Opens the window (or the banner over a full-screen app). Tests replace it: they never show a window.
    var present: @MainActor (Prompt, _ accept: @escaping @MainActor (String) -> Void, _ decline: @escaping @MainActor () -> Void) -> BlockListAskPresenting? = { prompt, accept, decline in
        if NSClassFromString("XCTestCase") != nil { return nil }
        let window = BlockListAskWindow(prompt: prompt, onAccept: accept, onDecline: decline)
        window.present()
        return window
    }
    var runsTimer = NSClassFromString("XCTestCase") == nil
    private var pending: Pending?
    private var shown: [TimeInterval] = []
    private var pauseUntil: TimeInterval = -.infinity
    private var timer: Timer?

    /// The open ask's prompt (tests and diagnostics; never the password).
    var currentPrompt: Prompt? { pending?.outcome == nil ? pending?.prompt : nil }

    func start(_ request: GoalongFocusRequest, controller: BlockingController) throws -> Data {
        let timeout = request.options["--ask-timeout"].flatMap(Int.init) ?? Self.defaultTimeout
        guard Self.timeoutRange.contains(timeout) else { throw GoalongFocusError.invalidArgument }
        var plain = request
        plain.flags.remove("--ask"); plain.options["--ask-timeout"] = nil; plain.wipeSecret()
        let begun = plain.command == "block-list apply" ? try beginPlan(plain, controller: controller, timeout: timeout)
            : try begin(plain, original: request, controller: controller, timeout: timeout, requester: nil, onEnd: nil)
        switch begun {
        case .applied(let data): return data
        case .asked(let ask): return try Self.pendingPayload(ask, now: uptime())
        }
    }

    /// T-c1 M: the same ask for a linked phone (`POST /v1/requests`, kind `change`). `plain` is a `block-list put`
    /// without `--ask` nor a password, built by the link from the phone's change. Same steps, same window (it names
    /// the phone), same budget of windows as the agents'. The phone holds no lease: the ask lives until its deadline,
    /// and `onEnd` (ask id, nil = applied) gives its end to the link.
    enum PhoneStart: Equatable { case applied, pending(id: UUID, secondsLeft: Int) }
    static let phoneTimeout = 300
    func start(phone name: String, _ plain: GoalongFocusRequest, controller: BlockingController,
               onEnd: @escaping @MainActor (UUID, GoalongFocusError?) -> Void) throws -> PhoneStart {
        guard plain.command == "block-list put", !plain.flags.contains("--ask"), plain.secret == nil else { throw GoalongFocusError.invalidArgument }
        let short = String(name.prefix(40))
        switch try begin(plain, original: plain, controller: controller, timeout: Self.phoneTimeout,
                         requester: "Le téléphone « \(short) »", onEnd: onEnd) {
        case .applied: return .applied
        case .asked(let ask): return .pending(id: ask.id, secondsLeft: max(0, Int((ask.deadline - uptime()).rounded(.up))))
        }
    }

    /// Seconds before a new ask can open its window: another ask is open, the pause after a refusal, the hourly cap.
    var secondsBeforeNextAsk: Int {
        expire()
        let now = uptime()
        var wait = max(0, pauseUntil - now)
        if let ask = pending { wait = max(wait, ask.outcome == nil ? ask.deadline - now : Self.leaseSeconds - (now - ask.lastSeen)) }
        let recent = shown.filter { now - $0 < 3_600 }
        if recent.count >= Self.perHour, let oldest = recent.min() { wait = max(wait, 3_600 - (now - oldest)) }
        return max(1, Int(wait.rounded(.up)))
    }

    private enum Begin { case applied(Data), asked(Pending) }
    private func begin(_ plain: GoalongFocusRequest, original request: GoalongFocusRequest, controller: BlockingController, timeout: Int,
                       requester: String?, onEnd: (@MainActor (UUID, GoalongFocusError?) -> Void)?) throws -> Begin {
        // 1. A change no stop protects: applied now, as without --ask.
        do { return .applied(try GoalongBlockingConfiguration.handle(plain, controller: controller)) }
        catch GoalongFocusError.locked {}
        // 2. What `--password-stdin` could do, without trying a password.
        let keys: Set<UUID?>
        do {
            _ = try GoalongBlockingConfiguration.handle(plain, controller: controller, probe: true)
            throw GoalongFocusError.locked
        } catch BlockListAskProbe.needsPassword(let value) { keys = value }
        // A phone weakens a list only when « Mot de passe » is its one protection (contract T-c1 M): with a
        // « Difficile » or « Verrouillé » range in the list, the change is made on the Mac. Since T-c1 R the probe
        // above refuses the same lists for the agents' ask; this second check keeps the phone's rule in its own words.
        if onEnd != nil, let list = Self.envelopeList(plain.body).flatMap({ controller.list($0.id) }),
           list.program.ranges.contains(where: { $0.effectiveLock == .typing || $0.effectiveLock == .locked }) {
            throw GoalongFocusError.locked
        }
        let now = try admit()
        let id = request.options["id"].flatMap(UUID.init(uuidString:))
        let current = id.flatMap(controller.list) ?? Self.envelopeList(plain.body).flatMap { controller.list($0.id) }
        guard let current else { throw GoalongFocusError.locked }
        let next = plain.command == "block-list delete" ? nil : Self.envelopeList(plain.body)
        var prompt = Self.prompt(current: current, next: next, keys: keys, profileName: controller.passwordProfileName)
        let others = next.map { BlockListGroup.carried($0, lists: controller.lists) } ?? []
        if !others.isEmpty { prompt.lines.append("Change aussi, pour la même règle : \(BlockRule.joined(others.map { "« \($0.name) »" }))") }
        if let requester { prompt.requester = requester }
        return .asked(open(Pending(id: UUID(), request: plain, controller: controller, prompt: prompt, deadline: now + Double(timeout), now: now, onEnd: onEnd), at: now))
    }

    /// T-portage G1: a plan of several lists. Same steps: applied at once when nothing protected becomes weaker, every
    /// refusal before a window, then one window counted once.
    private func beginPlan(_ plain: GoalongFocusRequest, controller: BlockingController, timeout: Int) throws -> Begin {
        let review = try BlockListPlan.review(BlockListPlan.changes(plain.body), controller: controller)
        guard review.keys != nil else { return .applied(try BlockListPlan.handle(plain, controller: controller, probe: false)) }
        let now = try admit()
        let ask = Pending(id: UUID(), request: plain, controller: controller,
                          prompt: BlockListPlan.prompt(review, profileName: controller.passwordProfileName), deadline: now + Double(timeout), now: now)
        ask.plan = review
        return .asked(open(ask, at: now))
    }

    /// One ask at a time, the pause after a refusal, the hourly cap.
    private func admit() throws -> TimeInterval {
        expire()
        let now = uptime()
        guard pending == nil, now >= pauseUntil else { throw GoalongFocusError.busy }
        shown.removeAll { now - $0 >= 3_600 }
        guard shown.count < Self.perHour else { throw GoalongFocusError.askLimit }
        return now
    }

    private func open(_ ask: Pending, at now: TimeInterval) -> Pending {
        pending = ask; shown.append(now)
        let askID = ask.id
        ask.presenter = present(ask.prompt, { [weak self] in self?.accept(askID, password: $0) }, { [weak self] in self?.decline(askID) })
        if runsTimer, timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in MainActor.assumeIsolated { BlockListAsk.shared.expire() } }
        }
        return ask
    }

    /// `block-list ask-status ID`: pending, or the final answer once (then the ask is gone).
    func status(_ id: UUID) throws -> Data {
        expire()
        guard let ask = pending, ask.id == id else { throw GoalongFocusError.notFound }
        let now = uptime()
        ask.lastSeen = now
        guard let outcome = ask.outcome else { return try Self.pendingPayload(ask, now: now) }
        pending = nil; stopTimerIfIdle()
        switch outcome {
        case .applied(let data): return data
        case .failed(let error): throw error
        }
    }

    /// `block-list ask-cancel ID`: the CLI gave up (its own time limit). The window closes; nothing changes.
    func cancel(_ id: UUID) throws -> Data {
        if let ask = pending, ask.id == id {
            if ask.outcome == nil { finish(ask, .failed(GoalongFocusError.askTimeout), pause: true) }
            pending = nil; stopTimerIfIdle()
        }
        return try JSONSerialization.data(withJSONObject: ["schema": 1, "ask": id.uuidString, "state": "cancelled"], options: [.sortedKeys])
    }

    /// « Accepter »: the `--password-stdin` path with the typed password. Nil = done (window closed); else the
    /// line the window shows (wrong password = a counted try, as in the app).
    @discardableResult func accept(_ id: UUID, password: String) -> String? {
        expire()
        guard let ask = pending, ask.id == id, ask.outcome == nil else { return nil }
        guard let controller = ask.controller else { finish(ask, .failed(GoalongFocusError.storageFailed), pause: false); return nil }
        guard !password.isEmpty else { return show(ask, tu("Entrez le mot de passe.")) }
        var request = ask.request
        request.flags.insert("--password-stdin"); request.secret = Data(password.utf8)
        defer { request.wipeSecret() }
        do {
            if let plan = ask.plan {
                finish(ask, .applied(try BlockListPlan.accept(ask.request.body, shown: plan, password: password, controller: controller)), pause: false)
                return nil
            }
            finish(ask, .applied(try GoalongBlockingConfiguration.handle(request, controller: controller)), pause: false)
            return nil
        } catch GoalongFocusError.wrongPassword {
            // The try counts, as in the app: the tries left before a wait are said.
            return show(ask, BlockingPasswordHelp.wrongMessage(remaining: controller.lastWrongPasswordRemaining ?? 0,
                                                               lead: "Mot de passe incorrect : rien n’a changé"))
        } catch GoalongFocusError.passwordWait {
            return show(ask, tu("Trop d’essais : rien n’a changé. Réessayez après l’attente, ou refusez."))
        } catch {
            finish(ask, .failed(error is GoalongPlanRefusal ? error : error as? GoalongFocusError ?? .storageFailed), pause: false)
            return nil
        }
    }

    func decline(_ id: UUID) {
        guard let ask = pending, ask.id == id, ask.outcome == nil else { return }
        finish(ask, .failed(GoalongFocusError.declined), pause: true)
    }

    /// Ends an ask past its deadline (`askTimeout`) or without a poll for `leaseSeconds` (the CLI died), and
    /// forgets an answer nobody came to read.
    func expire() {
        guard let ask = pending else { stopTimerIfIdle(); return }
        let now = uptime()
        if ask.outcome == nil, now >= ask.deadline || (ask.onEnd == nil && now - ask.lastSeen >= Self.leaseSeconds) {
            finish(ask, .failed(GoalongFocusError.askTimeout), pause: true)
        }
        if ask.outcome != nil, now - ask.lastSeen >= Self.leaseSeconds { pending = nil }
        stopTimerIfIdle()
    }

    /// Tests: a fresh state.
    func resetForTesting() {
        pending?.presenter?.close(); pending = nil; shown = []; pauseUntil = -.infinity
        timer?.invalidate(); timer = nil
    }

    private func show(_ ask: Pending, _ line: String) -> String { ask.presenter?.show(message: line); return line }
    private func finish(_ ask: Pending, _ outcome: Outcome, pause: Bool) {
        ask.outcome = outcome
        ask.presenter?.close(); ask.presenter = nil
        if pause { pauseUntil = uptime() + Self.pauseSeconds }
        // A phone's ask: nobody polls this side, the link keeps the answer.
        guard let onEnd = ask.onEnd else { return }
        if pending === ask { pending = nil }
        stopTimerIfIdle()
        if case .failed(let error) = outcome { onEnd(ask.id, error as? GoalongFocusError ?? .storageFailed) } else { onEnd(ask.id, nil) }
    }
    private func stopTimerIfIdle() {
        if pending == nil { timer?.invalidate(); timer = nil }
    }
    private static func pendingPayload(_ ask: Pending, now: TimeInterval) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["schema": 1, "ask": ask.id.uuidString, "state": "pending",
                                                    "secondsLeft": max(0, Int((ask.deadline - now).rounded(.up)))], options: [.sortedKeys])
    }
    private static func envelopeList(_ body: Data?) -> BlockList? {
        struct Envelope: Decodable { var list: BlockList }
        return body.flatMap { try? FocusJSON.decode(Envelope.self, from: $0).list }
    }

    // MARK: What the window says

    static func rangeText(_ range: BlockProgramRange) -> String {
        "Plage \(BlockingFormat.range(range)), \(BlockingFormat.weekdays(range.weekdays).lowercased()), « \(range.effectiveLock.title) »"
    }

    /// The change in plain French, computed by the app from its own list and the exact requested one.
    static func prompt(current: BlockList, next: BlockList?, keys: Set<UUID?>, profileName: (UUID) -> String?) -> Prompt {
        let words = (keys.isEmpty ? [nil] : keys).sorted { ($0?.uuidString ?? "") < ($1?.uuidString ?? "") }.map { key -> String in
            guard let key else { return "le mot de passe de blocage" }
            return profileName(key).map { "le mot de passe « \($0) »" } ?? "le mot de passe de cette règle"
        }.joined(separator: " et ")
        guard let next else {
            let count = current.program.ranges.count
            return Prompt(listName: current.name,
                          lines: ["Liste supprimée, avec \(FrenchCount.count(count, "plage", "plages")) :"]
                            + current.program.ranges.map { rangeText($0) + " : supprimée" },
                          weaker: "plus aucun blocage de cette liste.", passwordWords: words)
        }
        var lines: [String] = []
        if next.name != current.name { lines.append("Nom : « \(current.name) » → « \(next.name) »") }
        for old in current.program.ranges {
            guard let new = next.program.ranges.first(where: { $0.id == old.id }) else { lines.append(rangeText(old) + " : supprimée"); continue }
            if new.weekdays != old.weekdays || new.startMinute != old.startMinute || new.endMinute != old.endMinute
                || new.effectiveLock != old.effectiveLock || new.passwordProfileID != old.passwordProfileID {
                lines.append(rangeText(old) + " : devient " + String(rangeText(new).dropFirst("Plage ".count)))
            } else if new.pause != old.pause { lines.append(rangeText(old) + " : pauses changées") }
        }
        for new in next.program.ranges where !current.program.ranges.contains(where: { $0.id == new.id }) {
            lines.append(rangeText(new) + " : ajoutée")
        }
        let oldSites = Set(current.sites.map(\.pattern)), newSites = Set(next.sites.map(\.pattern))
        lines += named("Site retiré", oldSites.subtracting(newSites)) + named("Site ajouté", newSites.subtracting(oldSites))
        let oldApps = Dictionary(current.apps.map { ($0.bundleIdentifier, $0.name) }, uniquingKeysWith: { a, _ in a })
        let newApps = Dictionary(next.apps.map { ($0.bundleIdentifier, $0.name) }, uniquingKeysWith: { a, _ in a })
        lines += named("App retirée", Set(oldApps.filter { newApps[$0.key] == nil }.values))
            + named("App ajoutée", Set(newApps.filter { oldApps[$0.key] == nil }.values))
        lines += settingLines(current, next)
        if lines.isEmpty { lines.append("Aucun changement visible.") }
        let weaker = BlockingController.programWeakening(current.program, next.program, rangeLock: { $0.effectiveLock })
            ?? "le contenu ou les réglages de la liste."
        return Prompt(listName: current.name, lines: lines, weaker: weaker, passwordWords: words)
    }
    /// Names shown one per line before « N autres ».
    static let namedLimit = 12
    private static func named(_ label: String, _ values: Set<String>) -> [String] {
        let sorted = values.sorted()
        var lines = sorted.prefix(namedLimit).map { "\(label) : \($0)" }
        if sorted.count > namedLimit { lines.append("\(label) : \(FrenchCount.count(sorted.count - namedLimit, "autre", "autres"))") }
        return lines
    }
    static func quotaText(_ minutes: Int?) -> String { minutes.map { "\($0) min" } ?? "sans quota" }
    static func modeText(_ mode: BlockList.Mode) -> String {
        switch mode { case .block: return "bloquer les sites et apps de la liste"; case .allowOnly: return "tout bloquer sauf la liste" }
    }
    static func actionText(_ action: BlockList.Action) -> String {
        switch action { case .block: return "Bloquer"; case .cover: return "Recouvrir sans fermer"; case .slowDown: return "Ralentir" }
    }
    /// One explicit line per changed setting: never a vague « other settings changed ».
    static func settingLines(_ current: BlockList, _ next: BlockList) -> [String] {
        var lines: [String] = []
        let oldExceptions = Set((current.exceptions ?? []).map(\.pattern)), newExceptions = Set((next.exceptions ?? []).map(\.pattern))
        lines += named("Exception ajoutée", newExceptions.subtracting(oldExceptions)) + named("Exception retirée", oldExceptions.subtracting(newExceptions))
        let oldWords = Set(current.keywords ?? []), newWords = Set(next.keywords ?? [])
        lines += named("Mot-clé retiré", oldWords.subtracting(newWords)) + named("Mot-clé ajouté", newWords.subtracting(oldWords))
        if current.quotaMinutesPerDay != next.quotaMinutesPerDay {
            lines.append("Quota par jour : \(quotaText(current.quotaMinutesPerDay)) → \(quotaText(next.quotaMinutesPerDay))")
        }
        if current.mode != next.mode { lines.append("Mode : \(modeText(current.mode)) → \(modeText(next.mode))") }
        if current.effectiveAction != next.effectiveAction {
            lines.append("Action : \(actionText(current.effectiveAction)) → \(actionText(next.effectiveAction))")
        }
        if current.delaySeconds != next.delaySeconds {
            lines.append("Ralentir : \(current.delaySeconds) s → \(next.delaySeconds) s")
        }
        if current.allowanceMinutes != next.allowanceMinutes { lines.append("Continuer : \(current.allowanceMinutes) min → \(next.allowanceMinutes) min") }
        for label in otherSettings(current, next) { lines.append("Réglage « \(label) » : modifié") }
        return lines
    }
    private static let labels = ["reason": "raison", "triggers": "déclencheurs", "earn": "pauses gagnées",
                                 "breaks": "pauses", "softLimit": "limite souple", "group": "règle commune", "program": "verrou du programme"]
    /// Settings without a line of their own above.
    private static let explicitKeys: Set<String> = ["id", "name", "sites", "apps", "exceptions", "keywords", "quotaMinutesPerDay", "mode",
                                                    "action", "cover", "slowDownSeconds", "continueMinutes"]
    private static func otherSettings(_ current: BlockList, _ next: BlockList) -> [String] {
        func object(_ list: BlockList) -> [String: Any] {
            var value = list; value.program.ranges = []
            return ((try? FocusJSON.encode(value)).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]) ?? [:]
        }
        let a = object(current), b = object(next)
        var names: [String] = []
        for key in Set(a.keys).union(b.keys).sorted() where !explicitKeys.contains(key) {
            let left = a[key].map { "\($0)" }, right = b[key].map { "\($0)" }
            if left != right, let label = labels[key] ?? Optional(key), !names.contains(label) { names.append(label) }
        }
        return names
    }
}
#endif
