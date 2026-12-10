#if os(macOS)
import Foundation
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryQueryCLI

/// T-060: `block-list delete|put --password-stdin`. The password allows what the in-app « Supprimer » /
/// « Arrêter avec le mot de passe… » allow, through the same check and counter. Disposable controllers only.
@MainActor final class BlockListPasswordStdinTests: XCTestCase {
    private let now = ISO8601DateFormatter().date(from: "2026-11-25T10:00:00Z")!
    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian); value.timeZone = TimeZone(identifier: "UTC")!
        return value
    }
    private func controller(_ document: BlockingDocument) -> BlockingController {
        let instant = now
        let value = BlockingController(document: document, clock: { instant }, store: nil, calendar: calendar,
            continuous: { instant.timeIntervalSince1970 }, boot: { "password-stdin-test" }, runsTimers: false, runningApps: { [] })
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
    private func request(_ args: [String], _ password: String?, file: Data = Data()) throws -> GoalongFocusRequest {
        try GoalongFocusCLI.parse(command: "block-list", arguments: args + (password == nil ? [] : ["--password-stdin"]),
                                  readFile: { _ in file }, readSecret: { Data((password ?? "").utf8) })
    }
    @discardableResult
    private func delete(_ id: UUID, _ c: BlockingController, password: String?) throws -> String {
        let data = try GoalongBlockingConfiguration.handle(request(["delete", id.uuidString, "--if-match", try show(id, c)], password), controller: c)
        return String(decoding: data, as: UTF8.self)
    }
    private func assertError(_ expected: GoalongFocusError, file: StaticString = #filePath, line: UInt = #line, _ action: () throws -> Void) {
        XCTAssertThrowsError(try action(), file: file, line: line) { XCTAssertEqual($0 as? GoalongFocusError, expected, file: file, line: line) }
    }
    private func range(_ start: Int, _ end: Int, _ lock: BlockLock, profile: UUID? = nil) -> BlockProgramRange {
        BlockProgramRange(weekdays: Set(1...7), startMinute: start * 60, endMinute: end * 60, lock: lock, passwordProfileID: profile)
    }
    private func list(_ name: String, _ ranges: [BlockProgramRange]) -> BlockList {
        BlockList(name: name, sites: [.init(pattern: "video.example")], program: BlockProgram(ranges: ranges))
    }
    private func document(_ lists: [BlockList], profile: BlockPasswordProfile? = nil) throws -> BlockingDocument {
        var doc = BlockingDocument(lists: lists, passwordLock: try XCTUnwrap(BlockPasswordLock.make("global-word", at: now)))
        if let profile { doc.passwordProfiles = [profile] }
        return doc
    }

    // MARK: Command line

    func testParseCarriesTheSecretOnlyWithTheFlagAndRefusesBadInput() throws {
        let id = UUID().uuidString, hash = String(repeating: "a", count: 64)
        let plain = try request(["delete", id, "--if-match", hash], nil)
        XCTAssertNil(plain.secret); XCTAssertFalse(plain.flags.contains("--password-stdin"))
        var withSecret = try request(["delete", id, "--if-match", hash], "mot de passe é")
        XCTAssertEqual(withSecret.secret, Data("mot de passe é".utf8))
        XCTAssertFalse(withSecret.options.values.contains { $0.contains("mot de passe") }, "never in options")
        XCTAssertEqual(try withSecret.validated(), withSecret)
        withSecret.wipeSecret(); XCTAssertNil(withSecret.secret)
        let body = Data(#"{"list":{"id":"\#(UUID().uuidString)","name":"Liste"}}"#.utf8)
        let put = try request(["put", "--if-match", hash, "--file", "/private/tmp/list.json"], "pw", file: body)
        XCTAssertEqual(put.secret, Data("pw".utf8)); XCTAssertEqual(try put.validated(), put, "the app re-validates the same request")
        // Stdin cannot be both the list and the password; the password is checked before anything is sent.
        assertError(.invalidArgument) { _ = try self.request(["put", "--if-match", hash, "--file", "-"], "pw", file: body) }
        for bad in ["", String(repeating: "x", count: GoalongFocusCLI.maximumPasswordBytes + 1), "a\u{7}b", "line\nbreak"] {
            assertError(.invalidArgument) { _ = try self.request(["delete", id, "--if-match", hash], bad) }
        }
        XCTAssertNoThrow(try request(["delete", id, "--if-match", hash], String(repeating: "x", count: GoalongFocusCLI.maximumPasswordBytes)))
        XCTAssertThrowsError(try GoalongFocusCLI.parse(command: "block-list", arguments: ["show", id, "--password-stdin"], readSecret: { Data("pw".utf8) }))
        XCTAssertTrue(GoalongCLIContract.definition(named: "block-list")?.syntax.contains("--password-stdin") == true)
    }

    // MARK: delete

    func testWithoutTheFlagAProtectedListStaysRefusedAndNothingIsCounted() throws {
        let protected = list("Soir", [range(21, 23, .password)])
        let c = controller(try document([protected]))
        assertError(.locked) { try self.delete(protected.id, c, password: nil) }
        XCTAssertNotNil(c.list(protected.id)); XCTAssertEqual(c.snapshot.passwordLock?.failedAttempts, 0)
    }

    func testValidGlobalPasswordDeletesAProtectedListAndNeverEchoesIt() throws {
        let protected = list("Soir", [range(21, 23, .password), range(6, 7, .free)])
        let c = controller(try document([protected]))
        let text = try delete(protected.id, c, password: "global-word")
        XCTAssertNil(c.list(protected.id))
        XCTAssertFalse(text.contains("global-word")); XCTAssertTrue(text.contains(protected.id.uuidString))
    }

    func testWrongPasswordIsRefusedCountsAndEndsInAWait() throws {
        let protected = list("Soir", [range(21, 23, .password)])
        let c = controller(try document([protected]))
        for attempt in 1...4 {
            assertError(.wrongPassword) { try self.delete(protected.id, c, password: "wrong") }
            XCTAssertEqual(c.snapshot.passwordLock?.failedAttempts, attempt)
        }
        // The fifth wrong try starts the wait, as in the app.
        assertError(.passwordWait) { try self.delete(protected.id, c, password: "wrong") }
        XCTAssertNotNil(c.snapshot.passwordLock?.retryAfter)
        assertError(.passwordWait) { try self.delete(protected.id, c, password: "global-word") }
        XCTAssertNotNil(c.list(protected.id))
    }

    func testAPasswordRangeActiveNowIsStoppedThenTheListDeleted() throws {
        let active = list("Matin", [range(9, 12, .password)])
        let other = list("Autre", [])
        let c = controller(try document([active, other]))
        c.refresh(enforceLast: false)
        XCTAssertTrue(c.activeBlocks.contains { $0.listIDs.contains(active.id) }, "fixture: the range runs at 10:00")
        assertError(.locked) { try self.delete(active.id, c, password: nil) }
        assertError(.wrongPassword) { try self.delete(active.id, c, password: "wrong") }
        XCTAssertTrue(c.activeBlocks.contains { $0.listIDs.contains(active.id) }, "a refusal stops nothing")
        try delete(active.id, c, password: "global-word")
        XCTAssertNil(c.list(active.id)); XCTAssertNotNil(c.list(other.id))
        XCTAssertFalse(c.activeBlocks.contains { $0.listIDs.contains(active.id) })
    }

    func testAProfileRangeNeedsItsOwnPasswordAndMixedKeysNeedBoth() throws {
        let friend = BlockPasswordProfile(name: "Ami", lock: BlockPasswordLock.make("friend-word", at: now))
        let own = list("Ami", [range(21, 23, .password, profile: friend.id)])
        let mixed = list("Mixte", [range(21, 23, .password, profile: friend.id), range(6, 7, .password)])
        let c = controller(try document([own, mixed], profile: friend))
        assertError(.wrongPassword) { try self.delete(own.id, c, password: "global-word") }
        XCTAssertEqual(c.snapshot.passwordProfiles?.first?.lock?.failedAttempts, 1)
        XCTAssertEqual(c.snapshot.passwordLock?.failedAttempts, 0, "only the profile key is tried")
        try delete(own.id, c, password: "friend-word")
        XCTAssertNil(c.list(own.id))
        // One stdin password cannot open two different keys.
        assertError(.wrongPassword) { try self.delete(mixed.id, c, password: "friend-word") }
        XCTAssertNotNil(c.list(mixed.id))
    }

    func testFreeListsNeedNoPasswordAndStrongerLocksStayRefused() throws {
        let free = list("Libre", [range(21, 23, .free)])
        let typing = list("Difficile", [range(21, 23, .typing)])
        let locked = list("Verrouillé", [range(21, 23, .locked)])
        let c = controller(try document([free, typing, locked]))
        try delete(free.id, c, password: "anything")
        XCTAssertNil(c.list(free.id))
        assertError(.locked) { try self.delete(typing.id, c, password: "global-word") }
        assertError(.locked) { try self.delete(locked.id, c, password: "global-word") }
        XCTAssertNotNil(c.list(typing.id)); XCTAssertNotNil(c.list(locked.id))
        XCTAssertEqual(c.snapshot.passwordLock?.failedAttempts, 0, "a refusal by lock never spends an attempt")
    }

    /// T-c1 R: a list that mixes « Difficile » and « Mot de passe » keeps both stops. The password alone neither
    /// deletes it nor weakens it (same rule as a phone's request), and the refusal spends no try.
    func testAListWithADifficileRangeIsNeverWeakenedByThePasswordAlone() throws {
        let mixed = list("Mêlée", [range(18, 20, .password), range(21, 23, .typing)])
        let c = controller(try document([mixed]))
        assertError(.locked) { try self.delete(mixed.id, c, password: "global-word") }
        for change in [{ (value: inout BlockList) in value.program.ranges[0].lock = .free },
                       { (value: inout BlockList) in value.program.ranges.remove(at: 0) },
                       { (value: inout BlockList) in value.program.ranges[0].endMinute = 19 * 60 }] {
            var weaker = mixed; change(&weaker)
            let body = try JSONSerialization.data(withJSONObject: ["list": JSONSerialization.jsonObject(with: FocusJSON.encode(weaker))])
            let args = ["put", "--if-match", try show(mixed.id, c), "--file", "/private/tmp/list.json"]
            assertError(.locked) { _ = try GoalongBlockingConfiguration.handle(self.request(args, "global-word", file: body), controller: c) }
        }
        XCTAssertEqual(c.list(mixed.id), mixed)
        XCTAssertEqual(c.snapshot.passwordLock?.failedAttempts, 0, "a refusal by lock never spends an attempt")
        // The same list without its « Difficile » range: the password passes, as before.
        let plain = list("Soir", [range(18, 20, .password)])
        let other = controller(try document([plain]))
        try delete(plain.id, other, password: "global-word")
        XCTAssertNil(other.list(plain.id))
    }

    // MARK: put

    func testPutCanWeakenAProtectedRangeOnlyWithThePassword() throws {
        let protected = list("Soir", [range(21, 23, .password)])
        let c = controller(try document([protected]))
        var weaker = protected; weaker.program.ranges[0].lock = .free
        let list = try XCTUnwrap(JSONSerialization.jsonObject(with: FocusJSON.encode(weaker)))
        let body = try JSONSerialization.data(withJSONObject: ["list": list])
        let args = ["put", "--if-match", try show(protected.id, c), "--file", "/private/tmp/list.json"]
        XCTAssertThrowsError(try GoalongBlockingConfiguration.handle(request(args, nil, file: body), controller: c))
        assertError(.wrongPassword) { _ = try GoalongBlockingConfiguration.handle(self.request(args, "wrong", file: body), controller: c) }
        XCTAssertEqual(c.list(protected.id)?.program.ranges.first?.lock, .password)
        let text = String(decoding: try GoalongBlockingConfiguration.handle(request(args, "global-word", file: body), controller: c), as: UTF8.self)
        XCTAssertEqual(c.list(protected.id)?.program.ranges.first?.lock, .free)
        XCTAssertFalse(text.contains("global-word"))
    }
}
#endif
