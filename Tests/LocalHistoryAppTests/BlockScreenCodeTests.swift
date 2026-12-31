#if os(macOS)
import Foundation
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryQueryCLI

/// T-063 points 2-3: open buttons on the block screen and the block's code typed on the cover or the veil.
/// Disposable controllers and an injected clock: no window, no file.
@MainActor final class BlockScreenCodeTests: XCTestCase {
    private final class Clock { var now = ISO8601DateFormatter().date(from: "2026-11-25T10:00:00Z")! }
    private let clock = Clock()

    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian); value.timeZone = TimeZone(identifier: "UTC")!
        return value
    }
    private func range(_ start: Int, _ end: Int, _ lock: BlockLock) -> BlockProgramRange {
        BlockProgramRange(weekdays: Set(1...7), startMinute: start * 60, endMinute: end * 60, lock: lock)
    }
    private func list(_ ranges: [BlockProgramRange]) -> BlockList {
        BlockList(name: "Nuit", sites: [.init(pattern: "video.example")], program: BlockProgram(ranges: ranges))
    }
    private func controller(_ lists: [BlockList]) throws -> BlockingController {
        let clock = clock
        let document = BlockingDocument(lists: lists, passwordLock: try XCTUnwrap(BlockPasswordLock.make("code", at: clock.now)))
        let value = BlockingController(document: document, clock: { clock.now }, store: nil, calendar: calendar,
            continuous: { clock.now.timeIntervalSince1970 }, boot: { "code-test" }, runsTimers: false, runningApps: { [] })
        addTeardownBlock { @MainActor in value.shutdown() }
        return value
    }

    // MARK: Point 3: code on the block screen

    func testFiveMinutesWithTheCodeOpensAPauseThatEndsByItself() throws {
        let night = list([range(9, 12, .password)])
        let c = try controller([night])
        XCTAssertTrue(c.offersCodeRelease(listID: night.id))
        XCTAssertNil(c.pauseEnd(of: night.id, at: clock.now))
        XCTAssertEqual(c.releaseWithPassword("code", listID: night.id, .minutes(5)), .ok)
        let end = try XCTUnwrap(c.pauseEnd(of: night.id, at: clock.now))
        XCTAssertEqual(end.timeIntervalSince(clock.now), 300, accuracy: 1)
        clock.now = clock.now.addingTimeInterval(301)
        c.refresh()
        XCTAssertNil(c.pauseEnd(of: night.id, at: clock.now), "the pass ends by itself")
        XCTAssertTrue(c.activeBlocks.contains { $0.listIDs.contains(night.id) }, "the block itself still runs")
    }

    func testAPassNeverOutlivesTheBlock() throws {
        let night = list([range(9, 11, .password)])
        clock.now = clock.now.addingTimeInterval(55 * 60)   // 10:55: the block ends at 11:00
        let c = try controller([night])
        XCTAssertEqual(c.releaseWithPassword("code", listID: night.id, .minutes(15)), .ok)
        let end = try XCTUnwrap(c.pauseEnd(of: night.id, at: clock.now))
        XCTAssertLessThanOrEqual(end.timeIntervalSince(clock.now), 5 * 60 + 1)
    }

    func testStopThisTimeEndsTheBlock() throws {
        let night = list([range(9, 12, .password)])
        let c = try controller([night])
        XCTAssertEqual(c.releaseWithPassword("code", listID: night.id, .stop), .ok)
        XCTAssertFalse(c.activeBlocks.contains { $0.listIDs.contains(night.id) })
    }

    func testAWrongCodeCountsATryAndChangesNothing() throws {
        let night = list([range(9, 12, .password)])
        let c = try controller([night])
        XCTAssertEqual(c.releaseWithPassword("nope", listID: night.id, .minutes(5)), .wrong(remaining: 4))
        XCTAssertEqual(c.snapshot.passwordLock?.failedAttempts, 1)
        XCTAssertNil(c.pauseEnd(of: night.id, at: clock.now))
        XCTAssertEqual(c.releaseWithPassword("nope", listID: night.id, .stop), .wrong(remaining: 3))
        XCTAssertTrue(c.activeBlocks.contains { $0.listIDs.contains(night.id) })
    }

    func testLockedBlocksAndMixesOfferNoField() throws {
        let locked = list([range(9, 12, .locked)])
        let c = try controller([locked])
        XCTAssertFalse(c.offersCodeRelease(listID: locked.id))
        guard case .refused = c.releaseWithPassword("code", listID: locked.id, .stop) else { return XCTFail("refused") }
        XCTAssertNil(c.pauseEnd(of: locked.id, at: clock.now))
        XCTAssertTrue(c.activeBlocks.contains { $0.listIDs.contains(locked.id) })
        let mixed = list([range(9, 12, .password), range(8, 11, .locked)])
        XCTAssertFalse(try controller([mixed]).offersCodeRelease(listID: mixed.id))
    }

    /// Six rules close the same site at night: one password opens it, not one screen after the other (D69).
    func testOnePasswordOpensTheSiteClosedByTwoRules() throws {
        let target = BlockingObservation(bundleIdentifier: "com.apple.Safari", pid: 42, isBrowser: true, url: "https://video.example/", privateWindow: false, at: clock.now)
        for release in [BlockingController.CodeRelease.stop, .minutes(5)] {
            let one = list([range(9, 12, .password)]), two = list([range(8, 13, .password)])
            var other = list([range(9, 12, .password)]); other.sites = [.init(pattern: "news.example")]
            let c = try controller([one, two, other])
            XCTAssertEqual(Set(c.listsClosing(target)), [one.id, two.id])
            XCTAssertEqual(c.releaseWithPassword("nope", listID: one.id, release, over: target), .wrong(remaining: 4))
            XCTAssertEqual(c.listsClosing(target).count, 2, "a wrong password opens nothing")
            XCTAssertEqual(c.releaseWithPassword("code", listID: one.id, release, over: target), .ok)
            XCTAssertEqual(c.listsClosing(target), [])
            XCTAssertNotNil(c.rulingBlock(for: other.id)); XCTAssertNil(c.pauseEnd(of: other.id, at: clock.now), "another site stays closed")
        }
    }

    func testOnePasswordNeverOpensALockedOrAnotherPassword() throws {
        let target = BlockingObservation(bundleIdentifier: "com.apple.Safari", pid: 42, isBrowser: true, url: "https://video.example/", privateWindow: false, at: clock.now)
        let one = list([range(9, 12, .password)]), locked = list([range(8, 13, .locked)])
        let c = try controller([one, locked])
        XCTAssertEqual(c.releaseWithPassword("code", listID: one.id, .stop, over: target), .ok)
        XCTAssertEqual(c.listsClosing(target), [locked.id])
    }

    /// D74, 2026-12-31: a rule « Libre » showed no way out on its screen.
    func testARuleWithoutALockOpensInOneClick() throws {
        let target = BlockingObservation(bundleIdentifier: "com.apple.Safari", pid: 42, isBrowser: true, url: "https://video.example/", privateWindow: false, at: clock.now)
        let free = list([range(9, 12, .free)]), also = list([range(8, 13, .free)]), kept = list([range(8, 13, .password)])
        let c = try controller([free, also, kept])
        XCTAssertTrue(c.offersFreeStop(listID: free.id)); XCTAssertFalse(c.offersCodeRelease(listID: free.id))
        XCTAssertFalse(c.offersFreeStop(listID: kept.id)); XCTAssertNotNil(c.stopFree(listID: kept.id, over: target), "a password is never skipped")
        let answer = c.answer(.stopFree, asked: BlockScreenOffer(listID: free.id, freeStop: true), target: target)
        XCTAssertNil(answer.said); XCTAssertFalse(answer.screen.freeStop)
        XCTAssertEqual(c.listsClosing(target), [kept.id], "one click opens both free rules, never the one with a password")
        clock.now = clock.now.addingTimeInterval(24 * 3_600); c.refresh()
        XCTAssertTrue(c.offersFreeStop(listID: free.id), "the rule comes back at its next hour")
        for lock in [BlockLock.typing, .locked] { let one = list([range(9, 12, .free), range(8, 13, lock)]); XCTAssertFalse(try controller([one]).offersFreeStop(listID: one.id)) }
    }

    func testThePasswordAlsoOpensAFreeRuleBesideIt() throws {
        for release in [BlockingController.CodeRelease.stop, .minutes(5)] {
            let mixed = list([range(9, 12, .free), range(8, 13, .password)]), c = try controller([mixed])
            XCTAssertTrue(c.offersCodeRelease(listID: mixed.id))
            XCTAssertEqual(c.releaseWithPassword("nope", listID: mixed.id, release), .wrong(remaining: 4))
            XCTAssertEqual(c.releaseWithPassword("code", listID: mixed.id, release), .ok)
            XCTAssertTrue(c.rulingBlock(for: mixed.id) == nil || c.pauseEnd(of: mixed.id, at: clock.now) != nil)
        }
    }

    func testOnlyTheOfferedDurationsAreAccepted() throws {
        let night = list([range(9, 12, .password)])
        let c = try controller([night])
        guard case .refused = c.releaseWithPassword("code", listID: night.id, .minutes(120)) else { return XCTFail("refused") }
        XCTAssertEqual(c.snapshot.passwordLock?.failedAttempts ?? 0, 0, "refused before any try")
    }

    func testPassesRoundTripAndAnOldFileDecodes() throws {
        var document = BlockingDocument(lists: [])
        let id = UUID(), end = clock.now.addingTimeInterval(300)
        document.passwordPasses = [id: end]
        let back = try JSONDecoder().decode(BlockingDocument.self, from: JSONEncoder().encode(document))
        XCTAssertEqual(back.passwordPasses?[id], end)
        let old = try JSONDecoder().decode(BlockingDocument.self, from: JSONEncoder().encode(BlockingDocument(lists: [])))
        XCTAssertNil(old.passwordPasses)
    }

    // MARK: Point 2: open buttons

    func testOpenActionValidation() {
        XCTAssertNil(BlockOpenAction(title: "Ouvrir Context Room", bundleIdentifier: "com.t3tools.t3code").validationError)
        XCTAssertNil(BlockOpenAction(title: "Notes", url: "https://example.com/notes").validationError)
        XCTAssertNil(BlockOpenAction(title: "Local", url: "http://127.0.0.1:5620/").validationError)
        XCTAssertNotNil(BlockOpenAction(title: "", bundleIdentifier: "com.a.b").validationError)
        XCTAssertNotNil(BlockOpenAction(title: "Deux", bundleIdentifier: "com.a.b", url: "https://a.example").validationError)
        XCTAssertNotNil(BlockOpenAction(title: "Aucun").validationError)
        XCTAssertNotNil(BlockOpenAction(title: "App", bundleIdentifier: "pas un id").validationError)
        XCTAssertNotNil(BlockOpenAction(title: "Web", url: "http://example.com").validationError, "plain http only on loopback")
        XCTAssertNotNil(BlockOpenAction(title: "Fichier", url: "file:///etc/hosts").validationError)
        XCTAssertNotNil(BlockOpenAction(title: "Secret", url: "https://user:pw@example.com").validationError)
        XCTAssertNotNil(BlockOpenAction(title: "Shell", url: "javascript:alert(1)").validationError)
    }

    func testSaveKeepsValidButtonsAndRefusesBadOnes() throws {
        var night = list([])
        let c = try controller([night])
        night.openActions = [BlockOpenAction(title: " Ouvrir Context Room ", bundleIdentifier: "com.t3tools.t3code")]
        XCTAssertNil(c.save(night))
        XCTAssertEqual(c.list(night.id)?.openActions?.first?.title, "Ouvrir Context Room")
        night.openActions = (1...5).map { BlockOpenAction(title: "B\($0)", bundleIdentifier: "com.a.b\($0)") }
        XCTAssertNotNil(c.save(night))
        night.openActions = [BlockOpenAction(title: "Web", url: "http://example.com")]
        XCTAssertNotNil(c.save(night))
        XCTAssertEqual(c.list(night.id)?.openActions?.count, 1, "a refused save changes nothing")
        night.openActions = []
        XCTAssertNil(c.save(night))
        XCTAssertNil(c.list(night.id)?.openActions)
    }

    func testListRoundTripsButtonsAndOldListsDecode() throws {
        var night = list([])
        night.openActions = [BlockOpenAction(title: "Notes", url: "https://example.com")]
        let back = try JSONDecoder().decode(BlockList.self, from: JSONEncoder().encode(night))
        XCTAssertEqual(back.openActions, night.openActions)
        let plain = try JSONDecoder().decode(BlockList.self, from: JSONEncoder().encode(list([])))
        XCTAssertNil(plain.openActions)
        let raw = #"{"title":"Sans id","bundleIdentifier":"com.a.b"}"#
        XCTAssertEqual(try JSONDecoder().decode(BlockOpenAction.self, from: Data(raw.utf8)).title, "Sans id")
    }

    func testCLIAcceptsOpenActionsAndOnlyTheirKeys() throws {
        func body(_ actions: Any) throws -> Data {
            try JSONSerialization.data(withJSONObject: ["list": ["id": UUID().uuidString, "name": "Nuit", "openActions": actions]])
        }
        XCTAssertNoThrow(try GoalongFocusCLI.validateBlockListInput(body([["title": "Ouvrir", "bundleIdentifier": "com.a.b"]])))
        XCTAssertThrowsError(try GoalongFocusCLI.validateBlockListInput(body([["title": "Ouvrir", "script": "x"]])))
        XCTAssertThrowsError(try GoalongFocusCLI.validateBlockListInput(body((1...5).map { ["title": "B\($0)"] })))
    }

    func testEditorTellsAnAddressFromAnApp() {
        XCTAssertEqual(BlockListEditor.openAction(title: " Notes ", target: "https://example.com")?.url, "https://example.com")
        XCTAssertEqual(BlockListEditor.openAction(title: "T3", target: " com.t3tools.t3code ")?.bundleIdentifier, "com.t3tools.t3code")
        XCTAssertNil(BlockListEditor.openAction(title: " ", target: "com.a.b"))
    }

    func testTheScreenOfferCarriesButtonsAndTheCodeOnlyForPasswordBlocks() throws {
        var night = list([range(9, 12, .password)])
        night.openActions = [BlockOpenAction(title: "Ouvrir", bundleIdentifier: "com.a.b")]
        XCTAssertTrue(try controller([night]).offersCodeRelease(listID: night.id))
        var locked = list([range(9, 12, .locked)]); locked.openActions = night.openActions
        XCTAssertFalse(try controller([locked]).offersCodeRelease(listID: locked.id))
    }
}
#endif
