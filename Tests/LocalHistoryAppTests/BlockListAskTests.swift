#if os(macOS)
import Foundation
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryQueryCLI

/// T-cli-ask: `block-list put|delete --ask`. Exactly the power of `--password-stdin`, granted by Mathis in a window.
/// Disposable controllers, an injected clock and a fake window: no test shows a window.
@MainActor final class BlockListAskTests: XCTestCase {
    private let now = ISO8601DateFormatter().date(from: "2026-11-25T10:00:00Z")!
    private var t: TimeInterval = 1_000
    private var presented: [BlockListAsk.Prompt] = []
    private var windows: [FakeWindow] = []
    private var accept: ((String) -> Void)?
    private var decline: (() -> Void)?

    final class FakeWindow: BlockListAskPresenting {
        var messages: [String] = []; var closed = false
        func show(message: String) { messages.append(message) }
        func close() { closed = true }
    }

    override func setUp() async throws {
        try await super.setUp()
        let ask = BlockListAsk.shared
        ask.resetForTesting()
        ask.runsTimer = false
        ask.uptime = { [unowned self] in self.t }
        ask.present = { [unowned self] prompt, accept, decline in
            self.presented.append(prompt); self.accept = accept; self.decline = decline
            let window = FakeWindow(); self.windows.append(window); return window
        }
    }
    override func tearDown() async throws {
        BlockListAsk.shared.resetForTesting()
        BlockListAsk.shared.uptime = { ProcessInfo.processInfo.systemUptime }
        try await super.tearDown()
    }

    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian); value.timeZone = TimeZone(identifier: "UTC")!
        return value
    }
    private func controller(_ document: BlockingDocument) -> BlockingController {
        let instant = now
        let value = BlockingController(document: document, clock: { instant }, store: nil, calendar: calendar,
            continuous: { instant.timeIntervalSince1970 }, boot: { "ask-test" }, runsTimers: false, runningApps: { [] })
        addTeardownBlock { @MainActor in value.shutdown() }
        return value
    }
    private func decoded(_ data: Data) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
    private func show(_ id: UUID, _ c: BlockingController) throws -> String {
        let data = try GoalongBlockingConfiguration.handle(GoalongFocusCLI.parse(command: "block-list", arguments: ["show", id.uuidString]), controller: c)
        return try XCTUnwrap(decoded(data)["fingerprint"] as? String)
    }
    private func range(_ start: Int, _ end: Int, _ lock: BlockLock, profile: UUID? = nil) -> BlockProgramRange {
        BlockProgramRange(weekdays: Set(1...7), startMinute: start * 60, endMinute: end * 60, lock: lock, passwordProfileID: profile)
    }
    private func list(_ name: String, _ ranges: [BlockProgramRange]) -> BlockList {
        BlockList(name: name, sites: [.init(pattern: "video.example")], program: BlockProgram(ranges: ranges))
    }
    private func document(_ lists: [BlockList]) throws -> BlockingDocument {
        BlockingDocument(lists: lists, passwordLock: try XCTUnwrap(BlockPasswordLock.make("global-word", at: now)))
    }
    private func assertError(_ expected: GoalongFocusError, file: StaticString = #filePath, line: UInt = #line, _ action: () throws -> Void) {
        XCTAssertThrowsError(try action(), file: file, line: line) { XCTAssertEqual($0 as? GoalongFocusError, expected, file: file, line: line) }
    }
    /// `mode`: "--ask", "--password-stdin" (with `password`) or nil.
    private func deleteRequest(_ id: UUID, _ c: BlockingController, _ mode: String?, password: String = "", ifMatch: String? = nil) throws -> GoalongFocusRequest {
        try GoalongFocusCLI.parse(command: "block-list", arguments: ["delete", id.uuidString, "--if-match", ifMatch ?? show(id, c)] + (mode.map { [$0] } ?? []),
                                  readSecret: { Data(password.utf8) })
    }
    private func putRequest(_ value: BlockList, _ ifMatch: String, _ mode: String?, password: String = "") throws -> GoalongFocusRequest {
        let body = try JSONSerialization.data(withJSONObject: ["list": JSONSerialization.jsonObject(with: FocusJSON.encode(value))])
        return try GoalongFocusCLI.parse(command: "block-list", arguments: ["put", "--if-match", ifMatch, "--file", "/private/tmp/list.json"] + (mode.map { [$0] } ?? []),
                                         readFile: { _ in body }, readSecret: { Data(password.utf8) })
    }
    private func send(_ request: GoalongFocusRequest, _ c: BlockingController) throws -> [String: Any] {
        try decoded(GoalongBlockingConfiguration.handle(request, controller: c))
    }
    private func pendingID(_ request: GoalongFocusRequest, _ c: BlockingController) throws -> UUID {
        let answer = try send(request, c)
        XCTAssertEqual(answer["state"] as? String, "pending")
        return try XCTUnwrap((answer["ask"] as? String).flatMap(UUID.init(uuidString:)))
    }
    private func status(_ id: UUID, _ c: BlockingController) throws -> [String: Any] {
        try send(GoalongFocusCLI.parse(command: "block-list", arguments: ["ask-status", id.uuidString]), c)
    }

    // MARK: Command line

    func testFlagsExcludeEachOtherAndTheTimeoutIsBounded() throws {
        let id = UUID().uuidString, hash = String(repeating: "a", count: 64)
        func parse(_ extra: [String]) throws -> GoalongFocusRequest {
            try GoalongFocusCLI.parse(command: "block-list", arguments: ["delete", id, "--if-match", hash] + extra, readSecret: { Data("pw".utf8) })
        }
        let ask = try parse(["--ask", "--ask-timeout", "600"])
        XCTAssertTrue(ask.flags.contains("--ask")); XCTAssertNil(ask.secret)
        XCTAssertEqual(try ask.validated(), ask, "the app re-validates the same request")
        XCTAssertNoThrow(try parse(["--ask", "--ask-timeout", "10"]))
        for bad in [["--ask", "--password-stdin"], ["--ask-timeout", "60"], ["--ask", "--ask-timeout", "9"],
                    ["--ask", "--ask-timeout", "601"], ["--ask", "--ask-timeout", "+60"], ["--ask", "--ask-timeout", "x"]] {
            assertError(.invalidArgument) { _ = try parse(bad) }
        }
        let body = Data(#"{"list":{"id":"\#(UUID().uuidString)","name":"Liste"}}"#.utf8)
        XCTAssertNoThrow(try GoalongFocusCLI.parse(command: "block-list", arguments: ["put", "--if-match", "new", "--file", "-", "--ask"], readFile: { _ in body }))
        let poll = try GoalongFocusCLI.parse(command: "block-list", arguments: ["ask-status", id])
        XCTAssertEqual(poll.options["id"], id)
        assertError(.invalidArgument) { _ = try GoalongFocusCLI.parse(command: "block-list", arguments: ["ask-cancel", "pas-un-uuid"]) }
        let syntax = try XCTUnwrap(GoalongCLIContract.definition(named: "block-list"))
        XCTAssertTrue(syntax.syntax.contains("--ask-timeout 10…600"))
        XCTAssertTrue(syntax.summary.contains("default 120 s") && syntax.summary.contains("60 s pause") && syntax.summary.contains("6 windows per hour")
                      && syntax.summary.contains("within 10 s"), "the constants are written in the help")
        XCTAssertEqual(GoalongBlockListAskCLI.defaultTimeout, BlockListAsk.defaultTimeout)
        XCTAssertEqual(GoalongBlockListAskCLI.timeoutRange, BlockListAsk.timeoutRange)
        XCTAssertEqual(Double(GoalongBlockListAskCLI.leaseSeconds), BlockListAsk.leaseSeconds)
        XCTAssertEqual(BlockListAsk.pauseSeconds, 60); XCTAssertEqual(BlockListAsk.perHour, 6)
    }

    func testTheCLIPollsUntilTheAnswerAndCancelsAtItsOwnDeadline() throws {
        let id = UUID().uuidString
        let request = try GoalongFocusCLI.parse(command: "block-list", arguments: ["delete", id, "--if-match", String(repeating: "a", count: 64), "--ask", "--ask-timeout", "10"])
        let pending = Data(#"{"schema":1,"ask":"\#(UUID().uuidString)","state":"pending","secondsLeft":10}"#.utf8)
        var sent: [String] = [], clock: TimeInterval = 0
        let applied = try GoalongBlockListAskCLI.run(request, send: { r in
            sent.append(r.command); return sent.count < 3 ? pending : Data(#"{"schema":1,"deleted":"x"}"#.utf8)
        }, uptime: { clock }, wait: { clock += 1 })
        XCTAssertEqual(String(decoding: applied, as: UTF8.self), #"{"schema":1,"deleted":"x"}"#)
        XCTAssertEqual(sent, ["block-list delete", "block-list ask-status", "block-list ask-status"])
        sent = []; clock = 0
        XCTAssertThrowsError(try GoalongBlockListAskCLI.run(request, send: { r in sent.append(r.command); return pending }, uptime: { clock }, wait: { clock += 1 })) {
            XCTAssertEqual($0 as? GoalongFocusError, .askTimeout)
        }
        XCTAssertEqual(sent.last, "block-list ask-cancel")
        XCTAssertEqual(sent.filter { $0 == "block-list ask-status" }.count, 14, "10 s + 5 s margin, one poll per second")
        // Not an ask (an unprotected change): the first answer is final.
        sent = []
        _ = try GoalongBlockListAskCLI.run(request, send: { r in sent.append(r.command); return Data(#"{"schema":1}"#.utf8) })
        XCTAssertEqual(sent, ["block-list delete"])
    }

    // MARK: Outcomes

    func testAnUnprotectedChangeAppliesAtOnceWithoutAWindow() throws {
        let free = list("Libre", [range(21, 23, .free)])
        let c = controller(try document([free]))
        let answer = try send(deleteRequest(free.id, c, "--ask"), c)
        XCTAssertEqual(answer["deleted"] as? String, free.id.uuidString)
        XCTAssertNil(c.list(free.id)); XCTAssertTrue(presented.isEmpty)
    }

    func testAcceptedWithAWrongPasswordFirstCountsATryThenApplies() throws {
        let protected = list("Soir", [range(21, 23, .password)])
        let c = controller(try document([protected]))
        let ask = try pendingID(deleteRequest(protected.id, c, "--ask"), c)
        let prompt = try XCTUnwrap(presented.first)
        XCTAssertEqual(prompt.listName, "Soir"); XCTAssertEqual(BlockListAsk.shared.currentPrompt, prompt)
        XCTAssertTrue(prompt.text.contains("Supprimer") || prompt.text.contains("supprim"), prompt.text)
        XCTAssertFalse(prompt.weaker.isEmpty, "the window says what becomes weaker")
        XCTAssertEqual(try status(ask, c)["state"] as? String, "pending")
        accept?("")
        XCTAssertEqual(windows[0].messages.last, "Entrez le mot de passe.")
        accept?("wrong")
        XCTAssertEqual(c.snapshot.passwordLock?.failedAttempts, 1, "a counted try, as with --password-stdin")
        // Mathis, 2026-12-08 (« Test123 » for « test123 »): the window says to mind capitals, and the tries left.
        XCTAssertEqual(windows[0].messages.last,
                       "Mot de passe incorrect : rien n’a changé. Attention aux majuscules. Encore 4 essais avant une attente.")
        XCTAssertEqual(c.lastWrongPasswordRemaining, 4)
        XCTAssertFalse(windows[0].closed, "the window stays open after a wrong password")
        XCTAssertNotNil(c.list(protected.id))
        accept?("global-word")
        XCTAssertTrue(windows[0].closed)
        XCTAssertNil(c.lastWrongPasswordRemaining, "a right password forgets the last refusal")
        let answer = try status(ask, c)
        XCTAssertEqual(answer["deleted"] as? String, protected.id.uuidString)
        XCTAssertNil(c.list(protected.id))
        XCTAssertFalse(String(decoding: try JSONSerialization.data(withJSONObject: answer), as: UTF8.self).contains("global-word"))
        assertError(.notFound) { _ = try self.status(ask, c) }
    }

    func testAcceptedPutAppliesExactlyTheShownChange() throws {
        let protected = list("Soir", [range(21, 23, .password)])
        let c = controller(try document([protected]))
        var weaker = protected; weaker.program.ranges[0].lock = .free
        let ask = try pendingID(putRequest(weaker, show(protected.id, c), "--ask"), c)
        XCTAssertFalse(try XCTUnwrap(presented.first).lines.isEmpty)
        accept?("global-word")
        let answer = try status(ask, c)
        XCTAssertNotNil(answer["fingerprint"], "same shape as put")
        XCTAssertEqual(c.list(protected.id)?.program.ranges.first?.lock, .free)
    }

    func testDeclinedThenPausedThenAllowedAgain() throws {
        let protected = list("Soir", [range(21, 23, .password)])
        let c = controller(try document([protected]))
        let ask = try pendingID(deleteRequest(protected.id, c, "--ask"), c)
        decline?()
        XCTAssertTrue(windows[0].closed)
        assertError(.declined) { _ = try self.status(ask, c) }
        XCTAssertNotNil(c.list(protected.id))
        assertError(.busy) { _ = try self.send(self.deleteRequest(protected.id, c, "--ask"), c) }
        XCTAssertEqual(presented.count, 1, "no window during the pause")
        t += BlockListAsk.pauseSeconds
        XCTAssertNoThrow(try pendingID(deleteRequest(protected.id, c, "--ask"), c))
    }

    func testOneAskAtATime() throws {
        let a = list("Soir", [range(21, 23, .password)]), b = list("Nuit", [range(22, 23, .password)])
        let c = controller(try document([a, b]))
        _ = try pendingID(deleteRequest(a.id, c, "--ask"), c)
        assertError(.busy) { _ = try self.send(self.deleteRequest(b.id, c, "--ask"), c) }
        XCTAssertEqual(presented.count, 1)
    }

    func testTimeoutAndDeadCLICloseTheWindowAndChangeNothing() throws {
        let protected = list("Soir", [range(21, 23, .password)])
        let c = controller(try document([protected]))
        // Time runs out while the CLI polls.
        let request = try GoalongFocusCLI.parse(command: "block-list", arguments: ["delete", protected.id.uuidString, "--if-match", show(protected.id, c), "--ask", "--ask-timeout", "10"])
        let first = try pendingID(request, c)
        for _ in 0..<9 { t += 1; XCTAssertEqual(try status(first, c)["state"] as? String, "pending") }
        t += 1
        assertError(.askTimeout) { _ = try self.status(first, c) }
        XCTAssertTrue(windows[0].closed)
        accept?("global-word")
        XCTAssertNotNil(c.list(protected.id), "a late Accepter does nothing")
        // The CLI dies: no poll for the lease, the ask ends.
        t += BlockListAsk.pauseSeconds
        let second = try pendingID(deleteRequest(protected.id, c, "--ask"), c)
        t += BlockListAsk.leaseSeconds
        BlockListAsk.shared.expire()
        XCTAssertTrue(windows[1].closed)
        XCTAssertNil(BlockListAsk.shared.currentPrompt)
        accept?("global-word")
        XCTAssertNotNil(c.list(protected.id))
        _ = second
        // The CLI's own cancel closes the window too.
        t += BlockListAsk.pauseSeconds
        let third = try pendingID(deleteRequest(protected.id, c, "--ask"), c)
        XCTAssertEqual(try send(GoalongFocusCLI.parse(command: "block-list", arguments: ["ask-cancel", third.uuidString]), c)["state"] as? String, "cancelled")
        XCTAssertTrue(windows[2].closed)
        XCTAssertNotNil(c.list(protected.id))
        XCTAssertEqual(c.snapshot.passwordLock?.failedAttempts, 0)
    }

    func testHourlyCap() throws {
        let protected = list("Soir", [range(21, 23, .password)])
        let c = controller(try document([protected]))
        for _ in 0..<BlockListAsk.perHour {
            let id = try pendingID(deleteRequest(protected.id, c, "--ask"), c)
            decline?(); assertError(.declined) { _ = try self.status(id, c) }
            t += BlockListAsk.pauseSeconds
        }
        assertError(.askLimit) { _ = try self.send(self.deleteRequest(protected.id, c, "--ask"), c) }
        XCTAssertEqual(presented.count, BlockListAsk.perHour)
        t += 3_600
        XCTAssertNoThrow(try pendingID(deleteRequest(protected.id, c, "--ask"), c))
    }

    func testAStaleFingerprintIsAConflictWithoutAWindow() throws {
        let protected = list("Soir", [range(21, 23, .password)])
        let c = controller(try document([protected]))
        let stale = String(repeating: "b", count: 64)
        assertError(.conflict) { _ = try self.send(self.deleteRequest(protected.id, c, "--ask", ifMatch: stale), c) }
        var weaker = protected; weaker.program.ranges[0].lock = .free
        assertError(.conflict) { _ = try self.send(self.putRequest(weaker, stale, "--ask"), c) }
        XCTAssertTrue(presented.isEmpty)
    }

    func testTheListChangedWhileTheWindowWasOpenIsAConflict() throws {
        let protected = list("Soir", [range(21, 23, .password)])
        let c = controller(try document([protected]))
        let ask = try pendingID(deleteRequest(protected.id, c, "--ask"), c)
        var renamed = try XCTUnwrap(c.list(protected.id)); renamed.name = "Soir 2"
        XCTAssertNil(c.save(renamed))
        accept?("global-word")
        assertError(.conflict) { _ = try self.status(ask, c) }
        XCTAssertNotNil(c.list(protected.id))
    }

    // MARK: What the window says (one explicit line per weakening)

    private func lines(_ change: (inout BlockList) -> Void, from start: (inout BlockList) -> Void = { _ in }) -> [String] {
        var current = list("Soir", [range(21, 23, .password)]); start(&current)
        var next = current; change(&next)
        return BlockListAsk.prompt(current: current, next: next, keys: [nil], profileName: { _ in nil }).lines
    }

    func testPromptNamesEachAddedOrRemovedExceptionWithItsPattern() {
        let shown = lines({ $0.exceptions = [.init(pattern: "video.example/music"), .init(pattern: "video.example/learn")] },
                          from: { $0.exceptions = [.init(pattern: "video.example/learn"), .init(pattern: "video.example/kids")] })
        XCTAssertEqual(shown, ["Exception ajoutée : video.example/music", "Exception retirée : video.example/kids"])
        XCTAssertFalse(shown.joined().contains("Autres réglages"))
    }

    func testPromptGivesTheDailyQuotaBeforeAndAfter() {
        XCTAssertEqual(lines({ $0.quotaMinutesPerDay = 60 }, from: { $0.quotaMinutesPerDay = 30 }), ["Quota par jour : 30 min → 60 min"])
        XCTAssertEqual(lines({ $0.quotaMinutesPerDay = 30 }), ["Quota par jour : sans quota → 30 min"])
        XCTAssertEqual(lines({ $0.quotaMinutesPerDay = nil }, from: { $0.quotaMinutesPerDay = 30 }), ["Quota par jour : 30 min → sans quota"])
    }

    func testPromptNamesTheModeChange() {
        XCTAssertEqual(lines({ $0.mode = .block }, from: { $0.mode = .allowOnly }),
                       ["Mode : tout bloquer sauf la liste → bloquer les sites et apps de la liste"])
    }

    func testPromptNamesTheActionChange() {
        XCTAssertEqual(lines({ $0.action = .slowDown }), ["Action : Bloquer → Ralentir"])
        XCTAssertEqual(lines({ $0.action = .cover }, from: { $0.action = .block }), ["Action : Bloquer → Recouvrir sans fermer"])
        XCTAssertEqual(lines({ $0.slowDownSeconds = 5 }, from: { $0.action = .slowDown; $0.slowDownSeconds = 20 }), ["Ralentir : 20 s → 5 s"])
    }

    func testPromptNamesUpToTwelveRemovedSitesOrAppsThenACount() {
        let sites = (1...14).map { BlockSiteRule(pattern: String(format: "site%02d.example", $0)) }
        let shown = lines({ $0.sites = [] }, from: { $0.sites = sites })
        XCTAssertEqual(shown.count, 13)
        XCTAssertEqual(shown.first, "Site retiré : site01.example"); XCTAssertEqual(shown[11], "Site retiré : site12.example")
        XCTAssertEqual(shown.last, "Site retiré : 2 autres")
        let apps = (1...12).map { BlockAppRule(bundleIdentifier: "com.example.app\($0)", name: String(format: "App %02d", $0)) }
        let removed = lines({ $0.apps = [] }, from: { $0.apps = apps })
        XCTAssertEqual(removed.count, 12, "twelve names, no count line"); XCTAssertEqual(removed.last, "App retirée : App 12")
    }

    func testPromptNamesOtherSettingsOneByOne() {
        let shown = lines({ $0.reason = "Autre raison"; $0.continueMinutes = 20 })
        XCTAssertEqual(shown, ["Continuer : 10 min → 20 min", "Réglage « raison » : modifié"])
    }

    /// T-062: an accepted put never gives back the time other devices used today.
    func testAnAcceptedPutKeepsTheOtherDevicesQuotaUse() throws {
        var protected = list("Soir", [range(21, 23, .password)]); protected.quotaMinutesPerDay = 30
        var doc = try document([protected])
        var usage = BlockDayUsage(day: "2026-11-25"); usage.quotaSecondsUsed = [protected.id: 120]; usage.otherDevicesSeconds = [protected.id: 600]
        doc.usage = usage
        let c = controller(doc)
        c.deviceUsageReader = { _ in [] }
        XCTAssertEqual(c.todayUsage().otherDevicesSeconds?[protected.id], 600, "precondition: today's usage is read")
        var weaker = protected; weaker.quotaMinutesPerDay = 60
        let ask = try pendingID(putRequest(weaker, show(protected.id, c), "--ask"), c)
        XCTAssertEqual(presented.first?.lines, ["Quota par jour : 30 min → 60 min"])
        accept?("global-word")
        XCTAssertNotNil(try status(ask, c)["fingerprint"])
        XCTAssertEqual(c.list(protected.id)?.quotaMinutesPerDay, 60)
        XCTAssertEqual(c.todayUsage().otherDevicesSeconds?[protected.id], 600, "the shared quota use is kept")
        XCTAssertEqual(BlockingRules.quotaSecondsUsedTotal(protected.id, usage: c.todayUsage()), 720)
    }

    /// Strict parity: each case --password-stdin refuses with `locked` (even with the right password) stays
    /// `locked` at once with --ask, without a window and without a counted try.
    func testParityWithPasswordStdinOnEveryLockedCase() throws {
        let typing = list("Difficile", [range(21, 23, .typing)])
        let locked = list("Verrouillé", [range(21, 23, .locked)])
        let running = list("En cours", [range(9, 12, .password)])
        // T-c1 R: « Mot de passe » beside « Difficile ». The password alone no longer weakens the list (its first range here).
        let mixed = list("Mêlée", [range(18, 20, .password), range(21, 23, .typing)])
        let c = controller(try document([typing, locked, running, mixed]))
        XCTAssertTrue(c.activeBlocks.contains { $0.listIDs.contains(running.id) }, "fixture: the range runs at 10:00")
        var cases: [(String, () throws -> GoalongFocusRequest, (String?, String) throws -> GoalongFocusRequest)] = []
        for item in [typing, locked, mixed] {
            cases.append(("delete \(item.name)", { try self.deleteRequest(item.id, c, "--ask") },
                          { mode, pw in try self.deleteRequest(item.id, c, mode, password: pw) }))
            var weaker = item; weaker.program.ranges[0].lock = .free
            cases.append(("put \(item.name)", { try self.putRequest(weaker, self.show(item.id, c), "--ask") },
                          { mode, pw in try self.putRequest(weaker, self.show(item.id, c), mode, password: pw) }))
        }
        var shorter = running; shorter.program.ranges[0].lock = .free
        cases.append(("put on a running list", { try self.putRequest(shorter, self.show(running.id, c), "--ask") },
                      { mode, pw in try self.putRequest(shorter, self.show(running.id, c), mode, password: pw) }))
        for (name, ask, stdin) in cases {
            XCTAssertThrowsError(try send(stdin("--password-stdin", "global-word"), c), name) { XCTAssertEqual($0 as? GoalongFocusError, .locked, name) }
            XCTAssertThrowsError(try send(ask(), c), name) { XCTAssertEqual($0 as? GoalongFocusError, .locked, name) }
        }
        XCTAssertTrue(presented.isEmpty)
        XCTAssertEqual(c.snapshot.passwordLock?.failedAttempts, 0)
        XCTAssertEqual(c.list(typing.id), typing); XCTAssertEqual(c.list(locked.id), locked); XCTAssertEqual(c.list(mixed.id), mixed)
        XCTAssertEqual(c.list(running.id)?.program.ranges.first?.lock, .password)
        // What makes the list stricter still passes, with or without the password.
        var stricter = mixed; stricter.program.ranges.append(range(13, 14, .password))
        _ = try send(putRequest(stricter, show(mixed.id, c), "--password-stdin", password: "global-word"), c)
        XCTAssertEqual(c.list(mixed.id)?.program.ranges.count, 3)
        XCTAssertTrue(presented.isEmpty)
    }
}
#endif
