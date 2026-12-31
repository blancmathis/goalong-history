#if os(macOS)
import XCTest
@testable import LocalHistoryApp

/// T-060 L1 « Recouvrir sans fermer »: the app stays open, Goalong covers it; a site keeps its tab.
final class BlockingCoverTests: XCTestCase {
    private func app(_ at: Date, _ bundle: String = "editor", pid: Int32 = 42101, foreground: Bool = true) -> BlockingObservation {
        var t = BlockingObservation(bundleIdentifier: bundle, pid: pid, windowFrame: nil, isBrowser: false, url: nil, privateWindow: false, at: at)
        t.isForeground = foreground; return t
    }
    private func site(_ at: Date, _ url: String = "example.org/a") -> BlockingObservation {
        .init(bundleIdentifier: "browser", pid: 42102, windowFrame: nil, isBrowser: true, url: url, privateWindow: false, at: at)
    }
    private func goalong(_ at: Date) -> BlockingObservation {
        .init(bundleIdentifier: "goalong.self", pid: ProcessInfo.processInfo.processIdentifier, windowFrame: nil, isBrowser: false, url: nil, privateWindow: false, at: at)
    }
    private func coverList(_ name: String = "Couvrir") -> BlockList {
        BlockList(name: name, sites: [.init(pattern: "example.org")], apps: [.init(bundleIdentifier: "editor", name: "Editor")], action: .cover)
    }

    func testCoverIsSavedAsBlockForOlderBuildsAndReadBack() throws {
        let list = coverList()
        let data = try JSONEncoder().encode(list)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(json["action"] as? String, "block"); XCTAssertEqual(json["cover"] as? Bool, true)
        XCTAssertEqual(try JSONDecoder().decode(BlockList.self, from: data).effectiveAction, .cover)
        // The CLI form « "action":"cover" » reads too; an old file without the key stays a block.
        var raw = json; raw["action"] = "cover"; raw["cover"] = nil
        XCTAssertEqual(try JSONDecoder().decode(BlockList.self, from: JSONSerialization.data(withJSONObject: raw)).effectiveAction, .cover)
        raw["action"] = nil
        XCTAssertEqual(try JSONDecoder().decode(BlockList.self, from: JSONSerialization.data(withJSONObject: raw)).effectiveAction, .block)
        // « cover » never rides on a slow-down: an ambiguous file is refused, not guessed.
        raw["action"] = "slowDown"; raw["cover"] = true
        XCTAssertThrowsError(try JSONDecoder().decode(BlockList.self, from: JSONSerialization.data(withJSONObject: raw)))
        // Other lists keep their exact old encoding.
        let plain = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(BlockList(name: "B"))) as? [String: Any])
        XCTAssertNil(plain["cover"]); XCTAssertNil(plain["action"])
    }

    @MainActor func testStrengthOrderAndLockOnlyAcceptsStronger() {
        XCTAssertLessThan(BlockList.Action.slowDown.strength, BlockList.Action.cover.strength)
        XCTAssertLessThan(BlockList.Action.cover.strength, BlockList.Action.block.strength)
        let now = Date()
        var cover = coverList(); cover.program.lockedUntil = now.addingTimeInterval(600)
        var block = BlockList(name: "Bloc", sites: [.init(pattern: "example.org")]); block.program.lockedUntil = now.addingTimeInterval(600)
        var slow = BlockList(name: "Lent", sites: [.init(pattern: "example.org")], action: .slowDown); slow.program.lockedUntil = now.addingTimeInterval(600)
        let c = BlockingController(document: .init(lists: [cover, block, slow]), clock: { now })
        var next = cover; next.action = .slowDown; XCTAssertNotEqual(c.editCheck(next), .allowed)
        next = cover; next.action = nil; XCTAssertEqual(c.editCheck(next), .allowed)
        next = block; next.action = .cover; XCTAssertNotEqual(c.editCheck(next), .allowed)
        next = slow; next.action = .cover; XCTAssertEqual(c.editCheck(next), .allowed)
    }

    @MainActor func testCoveredAppIsCoveredNeverClosedAndGoalongInFrontKeepsTheCover() {
        let now = Date(); let list = coverList()
        let backend = CoverBackend(), c = BlockingController(document: .init(lists: [list]), clock: { now }, backend: backend)
        c.start(listIDs: [list.id], until: now.addingTimeInterval(600), lock: .free)
        c.observe(app(now, "allowed.app", pid: 42199))
        XCTAssertEqual(c.lastAllowedApp, BlockingCoverReturn(bundleIdentifier: "allowed.app", pid: 42199))
        c.observe(app(now))
        XCTAssertEqual(backend.covers, 1); XCTAssertEqual(backend.blocks, 0); XCTAssertEqual(backend.held, 0)
        XCTAssertEqual(backend.coverReturn?.bundleIdentifier, "allowed.app"); XCTAssertEqual(backend.coverList, "Couvrir")
        // Goalong takes the keyboard: its own activation does not lift the cover.
        c.observe(goalong(now)); XCTAssertNotNil(backend.coveredTarget)
        // A background sample of the covered app does nothing more.
        c.observe(app(now, foreground: false)); XCTAssertEqual(backend.covers, 1)
        // An allowed app goes in front; the cover stays on the windows of its app, behind (D72).
        c.observe(app(now, "allowed.app", pid: 42199)); XCTAssertNotNil(backend.coveredTarget)
        for block in c.activeBlocks { c.stop(block.id) }
        c.observe(app(now, "allowed.app", pid: 42199)); XCTAssertNil(backend.coveredTarget, "no rule any more")
    }

    @MainActor func testCoverFallsWhenTheRangeEndsWhileGoalongIsInFront() {
        let now = Date(); let list = coverList()
        let backend = CoverBackend(), c = BlockingController(document: .init(lists: [list]), clock: { now }, backend: backend)
        c.start(listIDs: [list.id], until: now.addingTimeInterval(600), lock: .free)
        c.observe(app(now)); c.observe(goalong(now)); XCTAssertNotNil(backend.coveredTarget)
        XCTAssertTrue(c.coverStillRequired(app(now)))
        for block in c.activeBlocks { c.stop(block.id) }
        XCTAssertFalse(c.coverStillRequired(app(now)))
        c.observe(goalong(now)); XCTAssertNil(backend.coveredTarget)
    }

    @MainActor func testBlockBeatsCoverAndCoverBeatsSlowDown() {
        let now = Date()
        let cover = coverList(), block = BlockList(name: "Bloc", apps: [.init(bundleIdentifier: "editor", name: "Editor")])
        let slow = BlockList(name: "Lent", apps: [.init(bundleIdentifier: "editor", name: "Editor")], action: .slowDown)
        let backend = CoverBackend(), c = BlockingController(document: .init(lists: [slow, cover, block]), clock: { now }, backend: backend)
        c.start(listIDs: [slow.id, cover.id, block.id], until: now.addingTimeInterval(600), lock: .free)
        c.observe(app(now)); XCTAssertEqual(backend.blocks, 1); XCTAssertEqual(backend.covers, 0)
        let softer = BlockingController(document: .init(lists: [slow, cover]), clock: { now }, backend: backend)
        softer.start(listIDs: [slow.id, cover.id], until: now.addingTimeInterval(600), lock: .free)
        softer.observe(app(now)); XCTAssertEqual(backend.covers, 1); XCTAssertNil(softer.friction)
    }

    @MainActor func testAllowOnlyCoverCoversAnyUnlistedApp() {
        let now = Date()
        let list = BlockList(name: "Seulement", mode: .allowOnly, apps: [.init(bundleIdentifier: "allowed.app", name: "Allowed")], action: .cover)
        let backend = CoverBackend(), c = BlockingController(document: .init(lists: [list]), clock: { now }, backend: backend)
        c.start(listIDs: [list.id], until: now.addingTimeInterval(600), lock: .free)
        c.observe(app(now, "allowed.app", pid: 42199)); XCTAssertEqual(backend.covers, 0)
        c.observe(app(now, "other.app", pid: 42198)); XCTAssertEqual(backend.covers, 1); XCTAssertEqual(backend.blocks, 0)
    }

    @MainActor func testCoveredSiteKeepsItsTabAndNoCloseIsScheduled() {
        let now = Date(); let list = coverList()
        let backend = CoverBackend(), c = BlockingController(document: .init(lists: [list]), clock: { now }, backend: backend)
        c.start(listIDs: [list.id], until: now.addingTimeInterval(600), lock: .free)
        c.observe(site(now)); XCTAssertEqual(backend.veil?.keepsTab, true); XCTAssertEqual(backend.covers, 0)
        XCTAssertNil(c.siteActionDeadline(site(now)))
        c.observe(site(now, "allowed.org/a")); XCTAssertEqual(backend.cleared, true)
    }

    /// One stop for all the rules of a screen is one write: a write per rule put the screen of the next rule up in between,
    /// and the field and the click went with the old one (D71).
    @MainActor func testStoppingSeveralRulesNeverShowsTheNextOne() throws {
        for release in [BlockingController.CodeRelease.stop, .minutes(15)] {
            let now = Date()
            let lists = ["Nuit", "Sas de nuit", "Coupure"].map { name in
                BlockList(name: name, apps: [.init(bundleIdentifier: "blocked.app", name: "Blocked")],
                          program: BlockProgram(ranges: [BlockProgramRange(weekdays: Set(1...7), startMinute: 0, endMinute: 1_440, lock: .password)]),
                          action: .cover)
            }
            let backend = CoverBackend()
            let c = BlockingController(document: .init(lists: lists, passwordLock: try XCTUnwrap(BlockPasswordLock.make("code", at: now))), clock: { now }, backend: backend)
            let target = app(now, "blocked.app", pid: 42197)
            c.observe(target); XCTAssertNotNil(backend.coveredTarget)
            let first = try XCTUnwrap(backend.names.last), id = try XCTUnwrap(lists.first { $0.name == first }).id
            XCTAssertEqual(c.releaseWithPassword("code", listID: id, release, over: target), .ok)
            XCTAssertEqual(Set(backend.names), [first], "no other rule shows its screen in between")
            XCTAssertNil(backend.coveredTarget, "one click opens the app")
        }
    }
}

private final class CoverBackend: BlockingEnforcementBackend {
    var accessibilityAvailable = true; var canLockScreen = false; var browsers: [BlockingBrowserSupport] = []
    var appStillBlocked: ((BlockingObservation) -> Bool)?
    var blocks = 0, held = 0, covers = 0, cleared = false
    var veil: BlockingVeilPresentation?, coverReturn: BlockingCoverReturn?, coverList: String?
    private(set) var coveredTarget: BlockingObservation?
    private(set) var names: [String] = []
    func observeBrowser(_ t: BlockingObservation) {}
    func updateProtection(locked: Bool) -> BlockingProtectionState { .init() }
    func blockApp(_ t: BlockingObservation, app: BlockAppRule, block: BlockingActiveBlock, listName: String) { blocks += 1 }
    func blockSlowDownApp(_ t: BlockingObservation, app: BlockAppRule, block: BlockingActiveBlock, listName: String) { held += 1 }
    func coverApp(_ t: BlockingObservation, app: BlockAppRule, block: BlockingActiveBlock, listName: String, returnTo: BlockingCoverReturn?) {
        if coveredTarget?.pid != t.pid { covers += 1 }
        coveredTarget = t; coverReturn = returnTo; coverList = listName; names.append(listName)
    }
    func clearCover() { coveredTarget = nil }
    func blockSite(_ t: BlockingObservation, presentation: BlockingVeilPresentation, onBreak: @escaping () -> Void) { blocks += 1; veil = presentation; cleared = false }
    func clearSite() { cleared = true }; func updateFreeze(_ f: BlockFreeze?) {}; func returnToShield() {}; func shutdown() {}
    func slowDown(_ t: BlockingObservation, presentation: BlockingFrictionPresentation, onRenounce: @escaping () -> Void, onContinue: @escaping () -> Void) {}
    func clearSlowDown() {}; func renounceSlowDown(_ t: BlockingObservation) {}; func continueSlowDown(_ t: BlockingObservation) {}
}
#endif
