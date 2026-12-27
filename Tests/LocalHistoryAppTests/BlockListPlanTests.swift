#if os(macOS)
import AppKit
import Foundation
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryCore
@testable import LocalHistoryQueryCLI

/// T-portage G1: `block-list apply`. Several invented lists, one window, one password, one write, all or none.
/// Disposable controllers and folders, an injected clock and a fake window: no test shows a window.
@MainActor final class BlockListPlanTests: XCTestCase {
    private let now = ISO8601DateFormatter().date(from: "2026-11-25T10:00:00Z")!
    private var t: TimeInterval = 1_000
    private var presented: [BlockListAsk.Prompt] = []
    private var windows: [BlockListAskTests.FakeWindow] = []
    private var accept: ((String) -> Void)?
    private var decline: (() -> Void)?

    override func setUp() async throws {
        try await super.setUp()
        let ask = BlockListAsk.shared
        ask.resetForTesting()
        ask.runsTimer = false
        ask.uptime = { [unowned self] in self.t }
        ask.present = { [unowned self] prompt, accept, decline in
            self.presented.append(prompt); self.accept = accept; self.decline = decline
            let window = BlockListAskTests.FakeWindow(); self.windows.append(window); return window
        }
    }
    override func tearDown() async throws {
        BlockListAsk.shared.resetForTesting()
        BlockListAsk.shared.uptime = { ProcessInfo.processInfo.systemUptime }
        try await super.tearDown()
    }

    // MARK: Fixtures

    private func controller(_ document: BlockingDocument, store: BlockingStore? = nil) throws -> BlockingController {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "UTC")!
        if let store { try store.save(document, now: now) }
        let instant = now
        let value = BlockingController(document: document, clock: { instant }, store: store, calendar: calendar,
            continuous: { instant.timeIntervalSince1970 }, boot: { "plan-test" }, runsTimers: false, runningApps: { [] })
        addTeardownBlock { @MainActor in value.shutdown() }
        return value
    }
    private func range(_ start: Int, _ end: Int, _ lock: BlockLock, profile: UUID? = nil) -> BlockProgramRange {
        BlockProgramRange(weekdays: Set(1...7), startMinute: start * 60, endMinute: end * 60, lock: lock, passwordProfileID: profile)
    }
    private func list(_ name: String, _ ranges: [BlockProgramRange], site: String = "video.example") -> BlockList {
        BlockList(name: name, sites: [.init(pattern: site)], program: BlockProgram(ranges: ranges))
    }
    private func document(_ lists: [BlockList], profile: BlockPasswordProfile? = nil) throws -> BlockingDocument {
        var doc = BlockingDocument(lists: lists, passwordLock: try XCTUnwrap(BlockPasswordLock.make("global-word", at: now)))
        if let profile { doc.passwordProfiles = [profile] }
        return doc
    }
    private enum Row { case put(BlockList), new(BlockList), delete(UUID), raw([String: Any]) }
    private func object(_ list: BlockList) throws -> Any { try JSONSerialization.jsonObject(with: FocusJSON.encode(list)) }
    private func body(_ rows: [Row], _ c: BlockingController) throws -> Data {
        let changes: [[String: Any]] = try rows.map { row in
            switch row {
            case .put(let list): return ["put": try object(list), "ifMatch": try GoalongBlockingConfiguration.fingerprint(XCTUnwrap(c.list(list.id)))]
            case .new(let list): return ["put": try object(list), "ifMatch": "new"]
            case .delete(let id): return ["delete": id.uuidString, "ifMatch": try GoalongBlockingConfiguration.fingerprint(XCTUnwrap(c.list(id)))]
            case .raw(let value): return value
            }
        }
        return try JSONSerialization.data(withJSONObject: ["changes": changes])
    }
    private func request(_ rows: [Row], _ c: BlockingController, ask: Bool = true) throws -> GoalongFocusRequest {
        let body = try body(rows, c)
        return try GoalongFocusCLI.parse(command: "block-list", arguments: ["apply", "--file", "/private/tmp/plan.json"] + (ask ? ["--ask"] : []), readFile: { _ in body })
    }
    private func decoded(_ data: Data) throws -> [String: Any] { try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any]) }
    private func send(_ request: GoalongFocusRequest, _ c: BlockingController) throws -> [String: Any] {
        try decoded(GoalongBlockingConfiguration.handle(request, controller: c))
    }
    private func pendingID(_ rows: [Row], _ c: BlockingController, file: StaticString = #filePath, line: UInt = #line) throws -> UUID {
        let answer = try send(request(rows, c), c)
        XCTAssertEqual(answer["state"] as? String, "pending", file: file, line: line)
        return try XCTUnwrap((answer["ask"] as? String).flatMap(UUID.init(uuidString:)), file: file, line: line)
    }
    private func status(_ id: UUID, _ c: BlockingController) throws -> [String: Any] {
        try send(GoalongFocusCLI.parse(command: "block-list", arguments: ["ask-status", id.uuidString]), c)
    }
    @discardableResult private func assertRefused(_ code: GoalongFocusError, _ name: String?, file: StaticString = #filePath, line: UInt = #line,
                                                  _ action: () throws -> Void) -> GoalongPlanRefusal? {
        var refusal: GoalongPlanRefusal?
        XCTAssertThrowsError(try action(), file: file, line: line) { error in
            refusal = error as? GoalongPlanRefusal
            XCTAssertEqual(refusal?.code, code, "\(error)", file: file, line: line)
            XCTAssertEqual(refusal?.name, name, file: file, line: line)
            XCTAssertFalse(refusal?.reason?.isEmpty ?? true, "says why", file: file, line: line)
        }
        return refusal
    }
    /// The bytes of every file under `root`.
    private func files(_ root: URL) throws -> [String: Data] {
        var result: [String: Data] = [:]
        let walker = try XCTUnwrap(FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey]))
        for case let url as URL in walker where try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true {
            result[String(url.path.dropFirst(root.path.count))] = try Data(contentsOf: url)
        }
        return result
    }
    /// A disposable data folder: `Blocking/` beside a `seals/` that nothing here may touch.
    private func folder() throws -> (root: URL, store: BlockingStore) {
        let root = URL(fileURLWithPath: "/private/tmp/goalong-block-plan-" + UUID().uuidString)
        addTeardownBlock {
            _ = chflags(root.appendingPathComponent("Blocking").path, 0)
            try? FileManager.default.removeItem(at: root)
        }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("seals"), withIntermediateDirectories: true)
        try Data("seal".utf8).write(to: root.appendingPathComponent("seals/2026-11-25.json"))
        return (root, BlockingStore(directory: root.appendingPathComponent("Blocking")))
    }
    private func freed(_ list: BlockList) -> BlockList { var value = list; value.program.ranges[0].lock = .free; return value }

    // MARK: The file and the command line

    func testThePlanIsStrictJSON() throws {
        let hash = String(repeating: "a", count: 64), id = UUID().uuidString
        let put: [String: Any] = ["id": id, "name": "Liste"]
        func parse(_ value: Any, _ extra: [String] = ["--ask"]) throws -> GoalongFocusRequest {
            let data = try JSONSerialization.data(withJSONObject: value)
            return try GoalongFocusCLI.parse(command: "block-list", arguments: ["apply", "--file", "-"] + extra, readFile: { _ in data }, readSecret: { Data("pw".utf8) })
        }
        let good = try parse(["changes": [["put": put, "ifMatch": "new"], ["delete": UUID().uuidString, "ifMatch": hash]]], ["--ask", "--ask-timeout", "60"])
        XCTAssertEqual(try good.validated(), good, "the app re-validates the same request")
        XCTAssertNil(good.secret)
        XCTAssertNoThrow(try parse(["changes": [["put": put, "ifMatch": hash]]], []))
        let many = (0..<33).map { _ in ["delete": UUID().uuidString, "ifMatch": hash] }
        XCTAssertNoThrow(try parse(["changes": Array(many.prefix(32))]))
        let bad: [Any] = [
            ["changes": [Any]()], ["changes": many], [String: Any](), ["changes": "x"], ["changes": [["put": put, "ifMatch": "new"]], "other": 1],
            ["changes": [["put": put]]], ["changes": [["put": put, "ifMatch": "abc"]]], ["changes": [["put": put, "ifMatch": "new", "extra": 1]]],
            ["changes": [["put": ["id": id, "name": "Liste", "unknown": 1], "ifMatch": "new"]]],
            ["changes": [["delete": id, "ifMatch": "new"]]], ["changes": [["delete": "x", "ifMatch": hash]]],
            ["changes": [["put": put, "delete": id, "ifMatch": hash]]],
            ["changes": [["put": put, "ifMatch": "new"], ["delete": id.lowercased(), "ifMatch": hash]]],
        ]
        for value in bad { XCTAssertThrowsError(try parse(value), "\(value)") { XCTAssertEqual($0 as? GoalongFocusError, .invalidArgument) } }
        let ok = ["changes": [["put": put, "ifMatch": "new"]]]
        for extra in [["--password-stdin"], ["--ask", "--password-stdin"], ["--ask-timeout", "60"], ["--if-match", hash], ["x"]] {
            XCTAssertThrowsError(try parse(ok, extra), "\(extra)") { XCTAssertEqual($0 as? GoalongFocusError, .invalidArgument) }
        }
    }

    // MARK: Without a password

    func testAnUnprotectedPlanAppliesAtOnceWithoutAWindow() throws {
        let free = list("Libre", [range(21, 23, .free)]), gone = list("Vide", [])
        let c = try controller(document([free, gone]))
        var renamed = free; renamed.name = "Soir"
        let made = list("Neuve", [range(6, 7, .password)], site: "news.example")
        let answer = try send(request([.put(renamed), .delete(gone.id), .new(made)], c, ask: false), c)
        let rows = try XCTUnwrap(answer["applied"] as? [[String: Any]])
        XCTAssertEqual(answer["schema"] as? Int, 1)
        XCTAssertEqual(rows.map { $0["id"] as? String }, [free.id, gone.id, made.id].map(\.uuidString))
        XCTAssertEqual(rows[0]["fingerprint"] as? String, try GoalongBlockingConfiguration.fingerprint(XCTUnwrap(c.list(free.id))))
        XCTAssertEqual(rows[1]["deleted"] as? Bool, true); XCTAssertNil(rows[1]["fingerprint"])
        XCTAssertEqual(c.lists.map(\.name), ["Soir", "Neuve"])
        XCTAssertTrue(presented.isEmpty)
        // With --ask too: nothing to accept.
        XCTAssertNotNil(try send(request([.delete(free.id)], c), c)["applied"])
        XCTAssertTrue(presented.isEmpty)
    }

    func testAProtectedPlanWithoutAskIsLockedAndNamesTheList() throws {
        let free = list("Libre", []), soir = list("Soir", [range(21, 23, .password)])
        let c = try controller(document([free, soir])), before = c.snapshot
        let refusal = assertRefused(.locked, "Soir") { _ = try self.send(self.request([.delete(free.id), .put(self.freed(soir))], c, ask: false), c) }
        XCTAssertEqual(refusal?.list, soir.id.uuidString)
        XCTAssertEqual(c.snapshot, before, "nothing, not even the free list")
    }

    // MARK: Invariant 1: no more power than each change alone

    func testAPlanIsRefusedWheneverOneChangeAloneIsRefused() throws {
        let ok = list("Bonne", [range(21, 23, .password)])
        let typing = list("Difficile", [range(21, 23, .typing)]), locked = list("Verrouillé", [range(21, 23, .locked)])
        let mixed = list("Mêlée", [range(18, 20, .password), range(21, 23, .typing)])
        let running = list("En cours", [range(9, 12, .password)]), planned = list("Prévue", [range(21, 23, .password)])
        let focus = list("Séance", [range(21, 23, .password)])
        var held = list("Programme", [range(21, 23, .password)]); held.program.lockedUntil = now.addingTimeInterval(3_600)
        var doc = try document([ok, typing, locked, mixed, running, planned, focus, held])
        doc.sessions = [BlockSession(listIDs: [planned.id], start: now.addingTimeInterval(3_600), end: now.addingTimeInterval(7_200), lock: .typing, origin: .manual)]
        let c = try controller(doc)
        c.focusSessionUsesList = { $0 == focus.id }
        c.refresh(enforceLast: false)
        XCTAssertTrue(c.isStricterOnly(running.id), "fixture: the range runs at 10:00")
        var badPause = ok; badPause.program.ranges[0].passwordProfileID = UUID()
        let bad: [(BlockList, Row, GoalongFocusError)] = [
            (typing, .delete(typing.id), .locked), (typing, .put(freed(typing)), .locked), (locked, .delete(locked.id), .locked), (locked, .put(freed(locked)), .locked),
            (mixed, .delete(mixed.id), .locked), (mixed, .put(freed(mixed)), .locked), (running, .put(freed(running)), .locked),
            (planned, .delete(planned.id), .locked), (focus, .delete(focus.id), .locked), (held, .delete(held.id), .locked), (held, .put(freed(held)), .locked),
        ]
        let before = c.snapshot
        for (list, row, code) in bad {
            // Alone, by today's routes: refused at once, without a window.
            switch row {
            case .delete(let id):
                let alone = try GoalongFocusCLI.parse(command: "block-list", arguments: ["delete", id.uuidString, "--if-match", GoalongBlockingConfiguration.fingerprint(list), "--ask"])
                XCTAssertThrowsError(try send(alone, c), list.name) { XCTAssertEqual($0 as? GoalongFocusError, code, list.name) }
            case .put(let value):
                let file = try JSONSerialization.data(withJSONObject: ["list": object(value)])
                let alone = try GoalongFocusCLI.parse(command: "block-list", arguments: ["put", "--file", "-", "--if-match", GoalongBlockingConfiguration.fingerprint(list), "--ask"], readFile: { _ in file })
                XCTAssertThrowsError(try send(alone, c), list.name) { XCTAssertEqual($0 as? GoalongFocusError, code, list.name) }
            default: XCTFail("unused")
            }
            // In a plan, first or last: the whole plan, without a window.
            assertRefused(code, list.name) { _ = try self.send(self.request([.delete(ok.id), row], c), c) }
            assertRefused(code, list.name) { _ = try self.send(self.request([row, .put(self.freed(ok))], c), c) }
            assertRefused(code, list.name) { _ = try self.send(self.request([row], c), c) }
        }
        XCTAssertTrue(presented.isEmpty)
        XCTAssertEqual(c.snapshot, before)
        // The plan the refused ones left out passes.
        XCTAssertNoThrow(try pendingID([.delete(ok.id)], c))
        XCTAssertEqual(presented.count, 1)
    }

    /// Two changes that are fine alone, not together (the same new range identifier in two lists).
    func testAPlanInvalidAsAWholeIsRefusedBeforeAWindow() throws {
        let shared = range(6, 7, .free), soir = list("Soir", [range(21, 23, .password)])
        let c = try controller(document([soir])), before = c.snapshot
        assertRefused(.invalidArgument, nil) {
            _ = try self.send(self.request([.delete(soir.id), .new(self.list("A", [shared])), .new(self.list("B", [shared], site: "news.example"))], c), c)
        }
        // A range identifier a deleted list still holds: refused alone, so refused here.
        assertRefused(.invalidArgument, "C") { _ = try self.send(self.request([.delete(soir.id), .new(self.list("C", soir.program.ranges))], c), c) }
        XCTAssertTrue(presented.isEmpty); XCTAssertEqual(c.snapshot, before)
    }

    /// The write itself keeps its own refusals, whatever its caller says.
    func testTheWriteRefusesAStrongerStopOrTwoPasswordsByItself() throws {
        let typing = list("Difficile", [range(21, 23, .typing)]), mixed = list("Mêlée", [range(18, 20, .password), range(21, 23, .typing)])
        let locked = list("Verrouillé", [range(21, 23, .locked)]), soir = list("Soir", [range(21, 23, .password)])
        let c = try controller(document([typing, mixed, locked, soir])), before = c.snapshot
        for list in [typing, mixed, locked] {
            XCTAssertThrowsError(try c.applyPlan(puts: [freed(list)], deletes: [], keys: [nil], password: "global-word"), list.name)
            XCTAssertThrowsError(try c.applyPlan(puts: [], deletes: [list.id], keys: [nil], password: "global-word"), list.name)
        }
        XCTAssertThrowsError(try c.applyPlan(puts: [], deletes: [soir.id], keys: nil, password: "global-word"), "a need nobody named")
        XCTAssertThrowsError(try c.applyPlan(puts: [freed(soir)], deletes: [], keys: nil, password: nil))
        XCTAssertThrowsError(try c.applyPlan(puts: [], deletes: [soir.id], keys: [nil, UUID()], password: "global-word"))
        XCTAssertThrowsError(try c.applyPlan(puts: [], deletes: [soir.id], keys: [nil], password: nil))
        XCTAssertEqual(c.snapshot, before)
    }

    // MARK: Invariant 2: one password

    func testTwoDifferentPasswordsAreRefusedWithoutAWindow() throws {
        let friend = BlockPasswordProfile(name: "Ami", lock: BlockPasswordLock.make("friend-word", at: now))
        let a = list("Soir", [range(21, 23, .password)]), b = list("Ami", [range(21, 23, .password, profile: friend.id)])
        let both = list("Mixte", [range(6, 7, .password), range(21, 23, .password, profile: friend.id)])
        let c = try controller(document([a, b, both], profile: friend)), before = c.snapshot
        for rows in [[Row.delete(a.id), .put(freed(b))], [.put(freed(b)), .delete(a.id)], [.delete(both.id)]] {
            XCTAssertThrowsError(try send(request(rows, c), c)) { XCTAssertEqual(($0 as? GoalongPlanRefusal)?.code, .locked) }
        }
        XCTAssertTrue(presented.isEmpty); XCTAssertEqual(c.snapshot, before)
        // One named password alone: that one is asked, by its name, and only it works.
        let ask = try pendingID([.delete(b.id), .new(list("Neuve", []))], c)
        XCTAssertTrue(presented[0].text.contains("Ami"), presented[0].text)
        accept?("global-word")
        XCTAssertEqual(c.snapshot.passwordProfiles?.first?.lock?.failedAttempts, 1)
        XCTAssertEqual(c.snapshot.passwordLock?.failedAttempts, 0)
        accept?("friend-word")
        XCTAssertNotNil(try status(ask, c)["applied"]); XCTAssertNil(c.list(b.id))
    }

    // MARK: Invariant 3: a wrong password is one try

    func testAWrongPasswordCountsOnceWritesNothingAndTheWaitIsTheSame() throws {
        let lists = (1...4).map { list("Liste \($0)", [range(21, 23, .password)], site: "site\($0).example") }
        let c = try controller(document(lists))
        let ask = try pendingID(lists.prefix(2).map { .delete($0.id) } + lists.suffix(2).map { .put(freed($0)) }, c)
        accept?("")
        XCTAssertEqual(windows[0].messages.last, "Entrez le mot de passe."); XCTAssertEqual(c.snapshot.passwordLock?.failedAttempts, 0)
        for attempt in 1...4 {
            accept?("wrong")
            XCTAssertEqual(c.snapshot.passwordLock?.failedAttempts, attempt, "one try for four lists")
            XCTAssertEqual(c.lists, lists); XCTAssertFalse(windows[0].closed)
        }
        XCTAssertEqual(windows[0].messages.last, "Mot de passe incorrect : rien n’a changé. Attention aux majuscules. Encore 1 essai avant une attente.")
        accept?("wrong")
        XCTAssertEqual(c.snapshot.passwordLock?.retryAfter, now.addingTimeInterval(60), "the fifth try starts the same wait")
        accept?("global-word")
        XCTAssertEqual(windows[0].messages.last, "Trop d’essais : rien n’a changé. Réessayez après l’attente, ou refusez.")
        XCTAssertEqual(c.snapshot.passwordLock?.failedAttempts, 5); XCTAssertEqual(c.lists, lists)
        XCTAssertEqual(try status(ask, c)["state"] as? String, "pending")
    }

    // MARK: Invariant 4: what is accepted is what was shown

    func testAListChangedMeanwhileIsAConflictForTheWholePlan() throws {
        let a = list("Soir", [range(21, 23, .password)]), b = list("Nuit", [range(22, 23, .password)], site: "news.example")
        let c = try controller(document([a, b]))
        let ask = try pendingID([.delete(a.id), .put(freed(b))], c)
        var renamed = try XCTUnwrap(c.list(b.id)); renamed.name = "Nuit 2"
        XCTAssertNil(c.save(renamed))
        let before = c.snapshot
        accept?("global-word")
        XCTAssertTrue(windows[0].closed)
        assertRefused(.conflict, "Nuit 2") { _ = try self.status(ask, c) }
        XCTAssertEqual(c.snapshot, before)
        // A list the plan only carries (same rule) has no fingerprint in the plan: its change is a conflict too.
        t += BlockListAsk.pauseSeconds
        let group = UUID()
        var one = list("Jour", [range(20, 23, .password)], site: "game.example"); one.group = group
        var two = list("Jour, matin", [range(6, 7, .password)], site: "game.example"); two.group = group
        let d = try controller(document([one, two, a]))
        var next = one; next.sites = [.init(pattern: "other.example")]
        let second = try pendingID([.put(next), .delete(a.id)], d)
        var moved = two; moved.reason = "Autre raison"
        XCTAssertNil(d.save(moved))
        let kept = d.snapshot
        accept?("global-word")
        assertRefused(.conflict, "Jour, matin") { _ = try self.status(second, d) }
        XCTAssertEqual(d.snapshot, kept)
    }

    func testAListThatStartsRunningMeanwhileIsRefused() throws {
        let a = list("Soir", [range(21, 23, .password)]), b = list("Nuit", [range(22, 23, .password)], site: "news.example")
        let c = try controller(document([a, b]))
        let ask = try pendingID([.delete(a.id), .put(freed(b))], c)
        XCTAssertTrue(c.start(listIDs: [b.id], until: now.addingTimeInterval(3_600), lock: .typing))
        let before = c.snapshot
        accept?("global-word")
        assertRefused(.locked, "Nuit") { _ = try self.status(ask, c) }
        XCTAssertEqual(c.snapshot, before); XCTAssertEqual(c.snapshot.passwordLock?.failedAttempts, 0)
    }

    // MARK: Invariant 5: a failure leaves everything as it was; a success writes once

    func testADiskFailureLeavesTheDocumentAndEveryFileIdentical() throws {
        let (root, store) = try folder()
        let running = list("Matin", [range(9, 12, .password)]), b = list("Nuit", [range(22, 23, .password)], site: "news.example")
        let c = try controller(document([running, b]), store: store)
        c.refresh(enforceLast: false)
        let ask = try pendingID([.delete(running.id), .put(freed(b)), .new(list("Neuve", [], site: "game.example"))], c)
        let before = c.snapshot, bytes = try files(root), blocks = c.activeBlocks
        XCTAssertNotNil(bytes["/Blocking/blocking.json"]); XCTAssertNotNil(bytes["/Blocking/locked-until"], "fixture: a marker is there")
        XCTAssertEqual(chflags(store.directory.path, UInt32(UF_IMMUTABLE)), 0)
        accept?("global-word")
        assertRefused(.storageFailed, nil) { _ = try self.status(ask, c) }
        XCTAssertEqual(c.snapshot, before, "the document is the one from before")
        XCTAssertEqual(try files(root), bytes, "every file, markers and seals included")
        XCTAssertEqual(c.activeBlocks, blocks, "the running block still holds")
        XCTAssertEqual(chflags(store.directory.path, 0), 0)
        XCTAssertEqual(try store.load().lists, [running, b])
    }

    func testAValidationFailureAfterAcceptChangesNoByte() throws {
        let (root, store) = try folder()
        let friend = BlockPasswordProfile(name: "Ami", lock: BlockPasswordLock.make("friend-word", at: now))
        let a = list("Soir", [range(21, 23, .password)])
        let c = try controller(document([a], profile: friend), store: store)
        let ask = try pendingID([.delete(a.id), .new(list("Neuve", [range(6, 7, .password, profile: friend.id)], site: "game.example"))], c)
        // The new list's password goes away while the window is open: the plan no longer stands.
        XCTAssertEqual(c.deletePasswordProfile(friend.id, password: "friend-word"), .ok)
        let before = c.snapshot, bytes = try files(root)
        accept?("global-word")
        assertRefused(.invalidArgument, "Neuve") { _ = try self.status(ask, c) }
        XCTAssertEqual(c.snapshot, before); XCTAssertEqual(try files(root), bytes)
    }

    func testAnAcceptedPlanIsOneWrite() throws {
        let (root, store) = try folder()
        let running = list("Matin", [range(9, 12, .password)]), b = list("Nuit", [range(22, 23, .password)], site: "news.example")
        let c = try controller(document([running, b]), store: store)
        let ask = try pendingID([.delete(running.id), .put(freed(b))], c)
        accept?("wrong")
        let after = try files(root)
        accept?("global-word")
        XCTAssertNotNil(try status(ask, c)["applied"])
        let final = try files(root)
        XCTAssertEqual(final["/Blocking/blocking.previous.json"], after["/Blocking/blocking.json"], "one write since the wrong try")
        XCTAssertEqual(final["/seals/2026-11-25.json"], after["/seals/2026-11-25.json"])
        let written = try store.load()
        XCTAssertEqual(written.lists, c.lists); XCTAssertEqual(written.lists.map(\.name), ["Nuit"])
        XCTAssertEqual(written.passwordLock?.failedAttempts, 0, "the right password resets the counter in that same write")
    }

    // MARK: Invariant 6: a running list, and the lists of one rule

    func testARunningListIsStoppedThenDeletedAsWithDeleteAsk() throws {
        let running = list("Matin", [range(9, 12, .password)]), b = list("Nuit", [range(22, 23, .password)], site: "news.example")
        let c = try controller(document([running, b])), alone = try controller(document([running, b]))
        c.refresh(enforceLast: false)
        XCTAssertFalse(c.activeBlocks.isEmpty, "fixture")
        let ask = try pendingID([.delete(running.id), .put(freed(b))], c)
        accept?("global-word")
        let rows = try XCTUnwrap(try status(ask, c)["applied"] as? [[String: Any]])
        XCTAssertEqual(rows.map { $0["id"] as? String }, [running.id.uuidString, b.id.uuidString])
        XCTAssertNil(c.list(running.id)); XCTAssertTrue(c.activeBlocks.isEmpty); XCTAssertEqual(c.list(b.id), freed(b))
        // The same end as today's delete.
        let delete = try GoalongFocusCLI.parse(command: "block-list", arguments: ["delete", running.id.uuidString, "--if-match", GoalongBlockingConfiguration.fingerprint(running), "--password-stdin"],
                                               readSecret: { Data("global-word".utf8) })
        _ = try send(delete, alone)
        XCTAssertEqual(c.snapshot.programSkips, alone.snapshot.programSkips)
        XCTAssertEqual(c.snapshot.sessions, alone.snapshot.sessions)
    }

    func testTheOtherListsOfARuleAreShownAndCountedOnce() throws {
        let group = UUID()
        var a = list("Jeux", [range(20, 23, .password)], site: "game.example"); a.group = group
        var b = list("Jeux, matin", [range(6, 7, .password)], site: "game.example"); b.group = group
        var other = list("Jeux, midi", [range(12, 13, .password)], site: "game.example"); other.group = group
        let c = try controller(document([a, b, other]))
        // Two changes of the plan carry the same third list.
        var nextA = a; nextA.sites = [.init(pattern: "play.example")]
        var nextB = b; nextB.sites = nextA.sites
        let ask = try pendingID([.put(nextA), .put(nextB)], c)
        let prompt = try XCTUnwrap(presented.first)
        XCTAssertEqual(prompt.sections.map(\.name), ["Jeux", "Jeux, matin", "Jeux, midi"])
        XCTAssertEqual(prompt.headline, "Un agent demande de modifier 3 listes.")
        for part in prompt.sections { XCTAssertEqual(part.lines, ["Site retiré : game.example", "Site ajouté : play.example"]) }
        accept?("global-word")
        let rows = try XCTUnwrap(try status(ask, c)["applied"] as? [[String: Any]])
        XCTAssertEqual(rows.map { $0["id"] as? String }, [a, b, other].map(\.id.uuidString))
        XCTAssertEqual(c.lists.map(\.sites), Array(repeating: nextA.sites, count: 3))
        XCTAssertEqual(c.lists.map(\.program), [a, b, other].map(\.program))
        // Two different contents for the same third list: refused rather than chosen.
        t += 1
        var x = try XCTUnwrap(c.list(a.id)); x.sites = [.init(pattern: "one.example")]
        var y = try XCTUnwrap(c.list(b.id)); y.sites = [.init(pattern: "two.example")]
        assertRefused(.invalidArgument, "Jeux, midi") { _ = try self.send(self.request([.put(x), .put(y)], c), c) }
        XCTAssertEqual(presented.count, 1)
    }

    /// A list of the rule that may not weaken now holds the whole plan, even when the plan does not name it.
    func testACarriedListThatRunsRefusesThePlan() throws {
        let group = UUID()
        var a = list("Jeux", [range(20, 23, .password)], site: "game.example"); a.group = group
        var b = list("Jeux, matin", [range(9, 12, .password)], site: "game.example"); b.group = group
        let c = try controller(document([a, b])); c.refresh(enforceLast: false)
        let before = c.snapshot
        var next = a; next.sites = [.init(pattern: "play.example")]
        assertRefused(.locked, "Jeux") { _ = try self.send(self.request([.put(next)], c), c) }
        XCTAssertTrue(presented.isEmpty); XCTAssertEqual(c.snapshot, before)
    }

    // MARK: The window and its budget

    func testAPlanOfOneListShowsTheWindowOfThatList() throws {
        let a = list("Soir", [range(21, 23, .password)])
        let c = try controller(document([a])), fingerprint = try GoalongBlockingConfiguration.fingerprint(a)
        _ = try pendingID([.put(freed(a))], c)
        decline?(); t += BlockListAsk.pauseSeconds
        let file = try JSONSerialization.data(withJSONObject: ["list": object(freed(a))])
        _ = try send(GoalongFocusCLI.parse(command: "block-list", arguments: ["put", "--file", "-", "--if-match", fingerprint, "--ask"], readFile: { _ in file }), c)
        XCTAssertEqual(presented.count, 2); XCTAssertEqual(presented[0], presented[1])
        XCTAssertTrue(presented[0].sections.isEmpty)
        let window = BlockListAskWindow(prompt: presented[0], onAccept: { _ in }, onDecline: {}).renderWindow
        XCTAssertFalse(window.isVisible)
        XCTAssertNil(scroll(in: window.contentView), "one list: no frame that scrolls")
    }
    /// The one-list window, to the pixel: against an alert built here the way it was before `apply` (d1e809ed).
    func testTheWindowOfOneListIsUnchangedToThePixel() throws {
        func picture(_ window: NSWindow, dark: Bool) throws -> Data {
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let content = try XCTUnwrap(window.contentView); content.layoutSubtreeIfNeeded()
            let rep = try XCTUnwrap(content.bitmapImageRepForCachingDisplay(in: content.bounds))
            window.effectiveAppearance.performAsCurrentDrawingAppearance { content.cacheDisplay(in: content.bounds, to: rep) }
            return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        }
        let prompt = BlockListAsk.Prompt(listName: "Soir", lines: ["Site retiré : video.example", "Réglage « raison » : modifié"], weaker: "le contenu ou les réglages de la liste.",
                                         passwordWords: "le mot de passe de blocage")
        let before = NSAlert()
        before.messageText = "Demande de modification"
        before.informativeText = "Un agent demande de modifier la liste « Soir ».\n\n• Site retiré : video.example\n• Réglage « raison » : modifié\n\n"
            + "Plus faible : le contenu ou les réglages de la liste.\n\n" + tu("le mot de passe de blocage") { "Entrez \($0) pour accepter. « Refuser » ne change rien." }
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 380, height: 24))
        before.accessoryView = BlockingPasswordHelp.accessory(field, note: BlockListAskWindow.makeNote())
        before.addButton(withTitle: "Accepter")
        before.addButton(withTitle: "Refuser").keyEquivalent = "\u{1b}"
        before.window.initialFirstResponder = field
        before.layout()
        for dark in [false, true] {
            let now = BlockListAskWindow(prompt: prompt, onAccept: { _ in }, onDecline: {}).renderWindow
            XCTAssertEqual(now.frame.size, before.window.frame.size)
            XCTAssertEqual(try picture(now, dark: dark), try picture(before.window, dark: dark), dark ? "dark" : "light")
        }
        var other = prompt; other.listName = "Soie"
        XCTAssertNotEqual(try picture(BlockListAskWindow(prompt: other, onAccept: { _ in }, onDecline: {}).renderWindow, dark: false),
                          try picture(before.window, dark: false), "the comparison sees one letter")
    }
    private func scroll(in view: NSView?) -> NSScrollView? {
        guard let view else { return nil }
        if let scroll = view as? NSScrollView, scroll.documentView is NSTextView, scroll.documentView?.accessibilityLabel() == "Changements demandés" { return scroll }
        return view.subviews.lazy.compactMap { self.scroll(in: $0) }.first
    }

    func testAPlanCountsOnceAnHourAndTheOtherStepsAreTheSame() throws {
        let a = list("Soir", [range(21, 23, .password)]), b = list("Nuit", [range(22, 23, .password)], site: "news.example")
        let c = try controller(document([a, b]))
        let rows: [Row] = [.delete(a.id), .put(freed(b))]
        for _ in 0..<BlockListAsk.perHour {
            let id = try pendingID(rows, c)
            XCTAssertThrowsError(try send(request(rows, c), c)) { XCTAssertEqual($0 as? GoalongFocusError, .busy, "one ask at a time") }
            decline?()
            XCTAssertThrowsError(try status(id, c)) { XCTAssertEqual($0 as? GoalongFocusError, .declined) }
            XCTAssertThrowsError(try send(request(rows, c), c)) { XCTAssertEqual($0 as? GoalongFocusError, .busy, "the pause") }
            t += BlockListAsk.pauseSeconds
        }
        XCTAssertThrowsError(try send(request(rows, c), c)) { XCTAssertEqual($0 as? GoalongFocusError, .askLimit) }
        XCTAssertEqual(presented.count, BlockListAsk.perHour)
        t += 3_600
        let last = try pendingID(rows, c)
        XCTAssertEqual(try send(GoalongFocusCLI.parse(command: "block-list", arguments: ["ask-cancel", last.uuidString]), c)["state"] as? String, "cancelled")
        XCTAssertTrue(windows.last?.closed == true); XCTAssertEqual(c.lists, [a, b])
    }

    /// A name an agent writes cannot add lines of its own to the window.
    func testNamesAndLinesStayOnOneLine() throws {
        let a = list("Soir", [range(21, 23, .password)])
        let c = try controller(document([a]))
        let trap = list("Neuve\n\nPlus faible :\n• rien\u{2028}fin" + String(repeating: "x", count: 300), [], site: "news.example")
        _ = try pendingID([.new(trap), .delete(a.id)], c)
        let prompt = try XCTUnwrap(presented.first)
        for text in prompt.sections.flatMap({ [$0.name] + $0.lines }) + prompt.weakerLines {
            XCTAssertFalse(text.contains { $0.isNewline }, text); XCTAssertLessThan(text.count, 320)
        }
        XCTAssertEqual(prompt.sections[0].lines.first, "Nouvelle liste"); XCTAssertNil(prompt.sections[0].weaker)
        XCTAssertEqual(prompt.weakerLines, ["« Soir » : plus aucun blocage de cette liste."])
    }

    // MARK: Invariant 8: the real case (invented lists)

    /// Eleven lists become eight: three deleted, hours widened, the lists of each rule tied together.
    static func realCase(_ make: (String, [BlockProgramRange], String) -> BlockList = { name, ranges, site in
        BlockList(name: name, sites: [.init(pattern: site)], program: BlockProgram(ranges: ranges))
    }) -> (before: [BlockList], after: [BlockList], deleted: [UUID]) {
        func range(_ start: Int, _ end: Int) -> BlockProgramRange { BlockProgramRange(weekdays: Set(1...7), startMinute: start * 60, endMinute: end * 60, lock: .password) }
        let names = ["Vidéos du soir", "Vidéos du matin", "Jeux le soir", "Jeux en semaine", "Achats", "Forums", "Forums, la nuit", "Actualités", "Vidéos, week-end", "Jeux, dimanche", "Anciens forums"]
        let sites = ["video.example", "video.example", "game.example", "game.example", "shop.example", "forum.example", "forum.example", "news.example", "video.example", "game.example", "forum.example"]
        let hours = [(20, 23), (6, 8), (19, 23), (12, 14), (20, 22), (17, 20), (22, 24), (6, 8), (13, 18), (13, 18), (15, 16)]
        let before = names.indices.map { make(names[$0], [range(hours[$0].0, hours[$0].1)], sites[$0]) }
        var after = Array(before.prefix(8))
        let groups = [UUID(), UUID(), UUID()]
        for (index, group) in [(0, 0), (1, 0), (2, 1), (3, 1), (5, 2), (6, 2)] { after[index].group = groups[group] }
        for (index, end) in [(0, 24), (2, 24), (4, 23), (7, 9)] { after[index].program.ranges[0].endMinute = end * 60 }
        after[0].program.ranges[0].startMinute = 18 * 60
        return (before, after, before.suffix(3).map(\.id))
    }

    func testElevenListsBecomeEightInOneRequest() throws {
        let (root, store) = try folder()
        let (before, after, deleted) = Self.realCase()
        let c = try controller(document(before), store: store)
        let rows: [Row] = deleted.map { .delete($0) } + after.map { .put($0) }
        let ask = try pendingID(rows, c)
        XCTAssertEqual(presented.count, 1)
        let prompt = presented[0]
        XCTAssertEqual(prompt.headline, "Un agent demande de modifier 11 listes.")
        XCTAssertEqual(prompt.sections.count, 11)
        XCTAssertTrue(prompt.sections[0].lines[0].hasPrefix("Liste supprimée"), prompt.sections[0].lines[0])
        XCTAssertEqual(prompt.sections[8].lines, ["Réglage « règle commune » : modifié"]); XCTAssertNil(prompt.sections[8].weaker, "tied to its rule: nothing weaker")
        XCTAssertGreaterThanOrEqual(prompt.weakerLines.count, 3)
        accept?("global-word")
        XCTAssertTrue(windows[0].closed)
        let rowsBack = try XCTUnwrap(try status(ask, c)["applied"] as? [[String: Any]])
        XCTAssertEqual(rowsBack.count, 11); XCTAssertEqual(rowsBack.filter { $0["deleted"] as? Bool == true }.count, 3)
        XCTAssertEqual(c.lists, after); XCTAssertEqual(try store.load().lists, after)
        XCTAssertNotNil(try files(root)["/Blocking/blocking.previous.json"])
        // The window: the list of changes scrolls, the field and the buttons stay inside a normal screen.
        let window = BlockListAskWindow(prompt: prompt, onAccept: { _ in }, onDecline: {}).renderWindow
        let frame = try XCTUnwrap(scroll(in: window.contentView))
        XCTAssertGreaterThan(try XCTUnwrap(frame.documentView).frame.height, frame.contentSize.height, "more than the frame: it scrolls")
        let scroller = try XCTUnwrap(frame.verticalScroller)
        XCTAssertFalse(scroller.isHidden); XCTAssertGreaterThan(scroller.frame.width, 10, "a scroller always in sight")
        XCTAssertLessThanOrEqual(try XCTUnwrap(frame.documentView).frame.width, frame.frame.width - scroller.frame.width, "no text under it")
        XCTAssertLessThanOrEqual(window.frame.height, 700)
        let single = BlockListAskWindow(prompt: .init(listName: "Soir", lines: ["Une ligne"], weaker: "x", passwordWords: "le mot de passe"), onAccept: { _ in }, onDecline: {}).renderWindow
        XCTAssertEqual(window.frame.width, single.frame.width, "the narrow layout, as for one list")
        XCTAssertFalse(window.isVisible)
    }
}
#endif
