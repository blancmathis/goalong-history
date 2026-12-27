#if os(macOS)
import Foundation
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// T-portage K1: a rule with several limits is deleted whole, or not at all, and never more easily than its lists.
@MainActor final class BlockRuleDeletionTests: XCTestCase {
    private var now = ISO8601DateFormatter().date(from: "2026-11-25T10:00:00Z")!
    private let group = UUID()
    private var asked: [BlockLock] = []
    /// What happens while the stop is asked.
    private var meanwhile: (() -> Void)?

    /// `passes`: the person passes the stop. The password is « right ».
    private func controller(_ lists: [BlockList], passes: Bool = true, profile: BlockPasswordProfile? = nil, sessions: [BlockSession] = []) throws -> BlockingController {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "UTC")!
        var document = BlockingDocument(lists: lists, passwordLock: try XCTUnwrap(BlockPasswordLock.make("right-word", at: now)))
        if let profile { document.passwordProfiles = [profile] }
        document.sessions = sessions
        let value = BlockingController(document: document, clock: { [unowned self] in now }, calendar: calendar, continuous: { [unowned self] in now.timeIntervalSince1970 }, boot: { "rule-test" },
                                       runsTimers: false, runningApps: { [] })
        let grant = RuleStopGrant(uptime: { 1_000 }, verifyPassword: { $0 == "right-word" ? .ok : .refused(reason: "Non.") }, verifyProfile: { word, _ in word == "right-word" ? .ok : .refused(reason: "Non.") })
        value.stopGrant = grant
        value.askStop = { [unowned self] lock in
            self.asked.append(lock); self.meanwhile?()
            if lock == .typing { let text = grant.newChallenge(); return grant.pass(lock, proof: .typed(passes ? text : "", challenge: text)) == nil }
            return grant.pass(lock, proof: .password(passes ? "right-word" : "wrong")) == nil
        }
        value.askProfileStop = { [unowned self] lock, keys in
            self.asked.append(lock)
            return keys.allSatisfy { grant.pass(lock, proof: .password(passes ? "right-word" : "wrong"), key: $0) == nil }
        }
        addTeardownBlock { @MainActor in value.shutdown() }
        return value
    }
    private func list(_ name: String, _ hours: ClosedRange<Int>? = nil, _ lock: BlockLock = .free, profile: UUID? = nil, joined: Bool = true) -> BlockList {
        var value = BlockList(name: name, sites: [.init(pattern: "video.example")])
        if let hours {
            value.program = BlockProgram(ranges: [.init(weekdays: Set(1...7), startMinute: hours.lowerBound * 60, endMinute: hours.upperBound * 60, lock: lock, passwordProfileID: profile)])
        }
        if joined { value.group = group }
        return value
    }

    func testTheWholeRuleGoesAndTheOthersStay() throws {
        let a = list("Vidéo"), b = list("Vidéo le soir", 18...22), other = list("Jeux", joined: false)
        let c = try controller([a, b, other])
        XCTAssertEqual(c.ruleLists(b.id).map(\.name), ["Vidéo le soir", "Vidéo"]); XCTAssertEqual(c.ruleLists(other.id).map(\.id), [other.id])
        XCTAssertTrue(c.deleteRule(of: a.id)); XCTAssertEqual(c.lists.map(\.name), ["Jeux"]); XCTAssertTrue(asked.isEmpty); XCTAssertNil(c.error)
        XCTAssertTrue(c.deleteRule(of: other.id)); XCTAssertTrue(c.lists.isEmpty)
    }
    func testOneListAloneStillLeavesTheOther() throws {
        let a = list("Vidéo"), b = list("Vidéo le soir", 18...22), c = try controller([a, b])
        c.delete(a.id); XCTAssertEqual(c.lists.map(\.id), [b.id])
        XCTAssertTrue(BlockListEditor.joinedText([b]).contains("« Vidéo le soir »"))
    }
    func testALockedListKeepsTheWholeRuleAndNothingIsAsked() throws {
        let soon = list("Le soir", 18...22, .locked), typed = list("Demain", 14...16, .typing)
        for locked in [list("En cours", 9...12, .locked), list("En cours", 9...12, .password), list("En cours", 9...12, .typing), soon] {
            let c = try controller([list("Vidéo"), typed, locked]), before = c.snapshot
            XCTAssertFalse(c.deleteRule(of: before.lists[0].id)); XCTAssertEqual(c.snapshot.lists, before.lists); XCTAssertNil(c.snapshot.programSkips)
            XCTAssertTrue(asked.isEmpty); XCTAssertEqual(c.error?.hasPrefix("« \(locked.name) »"), true, c.error ?? "")
            c.delete(locked.id); XCTAssertNotNil(c.list(locked.id), "by itself, it is refused too")
        }
        var until = list("Programme", 18...22); until.program.lockedUntil = now.addingTimeInterval(86_400)
        let c = try controller([list("Vidéo"), until]); XCTAssertFalse(c.deleteRule(of: c.lists[0].id)); XCTAssertEqual(c.lists.count, 2)
    }
    func testABlockPlannedWithALockKeepsTheRule() throws {
        let a = list("Vidéo"), b = list("Vidéo le soir")
        let planned = BlockSession(listIDs: [b.id], start: now.addingTimeInterval(3_600), end: now.addingTimeInterval(7_200), lock: .typing)
        let c = try controller([a, b], sessions: [planned])
        XCTAssertFalse(c.deleteRule(of: a.id)); XCTAssertEqual(c.lists.count, 2); XCTAssertEqual(c.snapshot.sessions.count, 1); XCTAssertTrue(asked.isEmpty)
    }
    func testAStopNotPassedChangesNothing() throws {
        for lock in [BlockLock.typing, .password] {
            asked = []
            let c = try controller([list("Vidéo"), list("Vidéo le soir", 18...22, lock)], passes: false), before = c.snapshot
            XCTAssertFalse(c.deleteRule(of: before.lists[0].id)); XCTAssertEqual(c.snapshot.lists, before.lists); XCTAssertNil(c.snapshot.programSkips); XCTAssertEqual(asked, [lock]); XCTAssertNotNil(c.error)
        }
    }
    func testAStopPassedOnceDeletesTheRuleAndIsNotKept() throws {
        let typed = list("Le soir", 18...22, .typing), word = list("La nuit", 22...23, .password)
        let c = try controller([list("Vidéo"), typed, word, list("Autre", 18...22, .typing, joined: false)])
        XCTAssertTrue(c.deleteRule(of: typed.id)); XCTAssertEqual(c.lists.map(\.name), ["Autre"]); XCTAssertEqual(asked, [.typing, .password], "a password does not stand for the text of another list")
        XCTAssertFalse(c.stopGrant.covers(.typing)); XCTAssertFalse(c.stopGrant.covers(.password))
    }
    func testAPasswordRefusedAfterTheTextKeepsEverything() throws {
        let typed = list("Le soir", 18...22, .typing), c = try controller([typed, list("La nuit", 22...23, .password)]), before = c.snapshot
        let grant = c.stopGrant
        c.askStop = { [unowned self] lock in
            self.asked.append(lock)
            guard lock == .typing else { return false }
            let text = grant.newChallenge(); return grant.pass(lock, proof: .typed(text, challenge: text)) == nil
        }
        XCTAssertFalse(c.deleteRule(of: typed.id)); XCTAssertEqual(c.snapshot.lists, before.lists); XCTAssertNil(c.snapshot.programSkips); XCTAssertEqual(asked, [.typing, .password])
        XCTAssertFalse(grant.covers(.typing), "what was passed for nothing is not kept")
    }
    func testABlockThatStartsWhileTheStopIsAskedKeepsTheRule() throws {
        for lock in [BlockLock.typing, .password] {
            now = ISO8601DateFormatter().date(from: "2026-11-25T17:59:30Z")!
            let c = try controller([list("Vidéo"), list("Le soir", 18...22, lock)])
            meanwhile = { [unowned self] in now += 60 }
            XCTAssertFalse(c.deleteRule(of: c.lists[0].id)); XCTAssertEqual(c.lists.count, 2); XCTAssertNil(c.snapshot.programSkips)
        }
    }
    func testAnAgentStillCannotDeleteAListWithAText() throws {
        let typed = list("Le soir", 18...22, .typing), c = try controller([list("Vidéo"), typed])
        XCTAssertThrowsError(try c.applyPlan(puts: [], deletes: [typed.id], keys: nil, password: nil))
        XCTAssertThrowsError(try c.applyPlan(puts: [], deletes: [typed.id], keys: nil, password: nil, passed: c.stopGrant), "a stop that was not passed")
        XCTAssertEqual(c.lists.count, 2)
    }
    func testAnotherPasswordIsAskedByItsName() throws {
        let profile = try BlockPasswordProfile(name: "Famille", lock: XCTUnwrap(BlockPasswordLock.make("right-word", at: now)))
        let own = list("Le soir", 18...22, .password, profile: profile.id), shared = list("La nuit", 22...23, .password)
        let refused = try controller([own, shared], passes: false, profile: profile); XCTAssertFalse(refused.deleteRule(of: own.id)); XCTAssertEqual(refused.lists.count, 2)
        asked = []
        let c = try controller([own, shared], profile: profile)
        XCTAssertTrue(c.deleteRule(of: own.id), c.error ?? ""); XCTAssertTrue(c.lists.isEmpty); XCTAssertEqual(asked, [.password, .password], "one password does not stand for the other")
    }
}
#endif
