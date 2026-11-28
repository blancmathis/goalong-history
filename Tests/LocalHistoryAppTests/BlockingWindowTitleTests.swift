#if os(macOS)
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryQueryCLI

/// T-060 L4: an app rule can hold only while the focused window's title matches a condition.
final class BlockingWindowTitleTests: XCTestCase {
    private let notes = BlockWindowTitleFilter(match: .prefix, pattern: "Projet A")
    private let draft = BlockWindowTitleFilter(match: .contains, pattern: "brouillon")

    private func app(_ at: Date, matches: Set<String>?, activation: Bool = false, pid: Int32 = 43101) -> BlockingObservation {
        var t = BlockingObservation(bundleIdentifier: "editor", pid: pid, windowFrame: nil, isBrowser: false, url: nil, privateWindow: false, at: at)
        t.windowTitleMatches = matches; t.isActivation = activation; return t
    }
    private func rule(_ filter: BlockWindowTitleFilter?) -> BlockAppRule {
        BlockAppRule(bundleIdentifier: "editor", name: "Editor", windowTitle: filter)
    }

    func testOlderFilesDecodeAndTheConditionRoundTrips() throws {
        let old = try JSONDecoder().decode(BlockAppRule.self, from: Data(#"{"bundleIdentifier":"editor","name":"Editor"}"#.utf8))
        XCTAssertNil(old.windowTitle)
        let data = try JSONEncoder().encode(rule(notes))
        XCTAssertEqual(try JSONDecoder().decode(BlockAppRule.self, from: data), rule(notes))
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(old), as: UTF8.self).contains("windowTitle"))
        // Several rules for one app are distinct identities (OR).
        XCTAssertEqual(Set([rule(nil), rule(notes), rule(draft)].map(\.id)).count, 3)
    }

    func testMatchingIgnoresCaseAndAccentsAndRegexIsBounded() {
        XCTAssertTrue(BlockingRules.matches(notes, title: "projet a / Thread"))
        XCTAssertFalse(BlockingRules.matches(notes, title: "Autre / Projet A"))
        XCTAssertTrue(BlockingRules.matches(.init(match: .contains, pattern: "sante"), title: "Ma Santé / Suivi"))
        let regex = BlockWindowTitleFilter(match: .regex, pattern: "^(Alpha|Beta) / ")
        XCTAssertTrue(BlockingRules.matches(regex, title: "Beta / plan"))
        XCTAssertFalse(BlockingRules.matches(regex, title: "Gamma / plan"))
        // Only the first 1024 characters are read.
        XCTAssertFalse(BlockingRules.matches(.init(match: .contains, pattern: "fin"), title: String(repeating: "x", count: 1024) + "fin"))
        XCTAssertTrue(BlockingRules.validWindowTitle(regex))
        XCTAssertFalse(BlockingRules.validWindowTitle(.init(match: .regex, pattern: "(unclosed")))
        XCTAssertFalse(BlockingRules.validWindowTitle(.init(match: .contains, pattern: "  ")))
        XCTAssertFalse(BlockingRules.validWindowTitle(.init(match: .prefix, pattern: String(repeating: "a", count: 257))))
        XCTAssertTrue(BlockingRules.validWindowTitle(.init(match: .prefix, pattern: String(repeating: "a", count: 256))))
        var list = BlockList(name: "L", apps: [rule(.init(match: .regex, pattern: "(unclosed"))])
        XCTAssertFalse(BlockingRules.validate(BlockingDocument(lists: [list])))
        list.apps = [rule(regex)]
        XCTAssertTrue(BlockingRules.validate(BlockingDocument(lists: [list])))
        // Trigger apps take no condition.
        list.apps = []; list.triggers = BlockTriggers(apps: [rule(notes)])
        XCTAssertFalse(BlockingRules.validTriggers(list.triggers!, list: list))
    }

    /// T-060 revue F3: a catastrophic pattern stops after its budget and the title reads as unreadable.
    func testARegexOutOfTimeCountsAsAnUnreadableTitle() {
        let slow = BlockWindowTitleFilter(match: .regex, pattern: "^(a+)+$")
        let title = String(repeating: "a", count: 1000) + "!"
        let start = DispatchTime.now().uptimeNanoseconds
        XCTAssertNil(BlockingRules.boundedMatch(slow, title: title))
        XCTAssertLessThan(DispatchTime.now().uptimeNanoseconds - start, 500_000_000, "stopped after its budget")
        XCTAssertFalse(BlockingRules.matches(slow, title: title))
        XCTAssertEqual(BlockingRules.boundedMatch(slow, title: "aaa"), true, "a short title still matches")
        XCTAssertNil(BlockingRules.matchingWindowTitleKeys([slow]) { title }, "no clean match: unreadable")
        let clean = BlockWindowTitleFilter(match: .contains, pattern: "aaa")
        XCTAssertEqual(BlockingRules.matchingWindowTitleKeys([slow, clean]) { title }, [clean.key], "a clean match still counts")
        let blockList = BlockList(name: "B", apps: [rule(slow)])
        XCTAssertEqual(BlockingRules.appRuleMatch(app(.distantPast, matches: nil), list: blockList, title: title), .unreadable)
        XCTAssertFalse(BlockingRules.explain(app(.distantPast, matches: nil), list: blockList, title: title).blocked)
        let allowOnly = BlockList(name: "A", mode: .allowOnly, apps: [rule(slow)])
        XCTAssertEqual(BlockingRules.explain(app(.distantPast, matches: nil), list: allowOnly, title: title).reason, .unreadableTitle)
    }

    func testBlockListBlocksOnlyMatchingTitlesAndAnUnreadableTitleIsLeftAlone() {
        let now = Date()
        let list = BlockList(name: "B", apps: [rule(notes), rule(draft)])
        XCTAssertEqual(BlockingRules.explain(app(now, matches: [notes.key]), list: list), .init(blocked: true, reason: .windowTitle("Projet A")))
        XCTAssertTrue(BlockingRules.wouldBlock(app(now, matches: [draft.key]), list: list)) // OR
        XCTAssertEqual(BlockingRules.explain(app(now, matches: []), list: list), .init(blocked: false, reason: .noMatch))
        XCTAssertEqual(BlockingRules.explain(app(now, matches: nil), list: list), .init(blocked: false, reason: .unreadableTitle))
        // A rule without condition still covers the whole app.
        let whole = BlockList(name: "W", apps: [rule(notes), rule(nil)])
        XCTAssertEqual(BlockingRules.explain(app(now, matches: nil), list: whole).reason, .appRule)
        // A direct title is evaluated, then forgotten.
        XCTAssertTrue(BlockingRules.explain(app(now, matches: nil), list: list, title: "Projet A / x").blocked)
    }

    func testAllowOnlyAllowsOnlyMatchingTitlesAndFailsClosedOnUnreadable() {
        let now = Date()
        let list = BlockList(name: "A", mode: .allowOnly, apps: [rule(notes)])
        XCTAssertFalse(BlockingRules.wouldBlock(app(now, matches: [notes.key]), list: list))
        XCTAssertEqual(BlockingRules.explain(app(now, matches: []), list: list), .init(blocked: true, reason: .unlistedWindowTitle))
        XCTAssertEqual(BlockingRules.explain(app(now, matches: nil), list: list), .init(blocked: true, reason: .unreadableTitle))
    }

    @MainActor func testUnreadableTitleBlocksAfterThreeSecondsAndActivationNeverStartsTheClock() {
        var now = Date()
        let list = BlockList(name: "A", mode: .allowOnly, apps: [rule(notes)])
        let backend = TitleBackend(), c = BlockingController(document: .init(lists: [list]), clock: { now }, backend: backend, continuous: { now.timeIntervalSince1970 })
        c.start(listIDs: [list.id], until: now.addingTimeInterval(600), lock: .free)
        XCTAssertEqual(c.activeWindowTitleFilters, ["editor": [notes]])
        c.observe(app(now, matches: nil, activation: true))
        XCTAssertEqual(backend.blocks, 0)
        XCTAssertNil(c.lastAllowedApp, "an unread title is not an allowed app")
        c.observe(app(now, matches: nil))
        now = now.addingTimeInterval(2); c.observe(app(now, matches: nil))
        XCTAssertEqual(backend.blocks, 0)
        now = now.addingTimeInterval(1.1); c.observe(app(now, matches: nil))
        XCTAssertEqual(backend.blocks, 1)
        // A matching title is allowed at once; a non-matching one is blocked at once.
        now = now.addingTimeInterval(1); c.observe(app(now, matches: [notes.key]))
        XCTAssertEqual(backend.blocks, 1)
        now = now.addingTimeInterval(1); c.observe(app(now, matches: []))
        XCTAssertEqual(backend.blocks, 2)
    }

    @MainActor func testCoverFollowsTheTitleAndAnUnreadActivationKeepsIt() {
        var now = Date()
        let list = BlockList(name: "C", apps: [rule(notes)], action: .cover)
        let backend = TitleBackend(), c = BlockingController(document: .init(lists: [list]), clock: { now }, backend: backend)
        c.start(listIDs: [list.id], until: now.addingTimeInterval(600), lock: .free)
        c.observe(app(now, matches: [notes.key]))
        XCTAssertNotNil(backend.coveredTarget)
        now = now.addingTimeInterval(1); c.observe(app(now, matches: []))
        XCTAssertNil(backend.coveredTarget, "another title of the same app lifts the cover")
        XCTAssertEqual(backend.blocks, 0, "never closed")
        // allowOnly + cover: an activation without a title leaves the existing cover in place.
        let allow = BlockList(name: "AC", mode: .allowOnly, apps: [rule(notes)], action: .cover)
        let b2 = TitleBackend(), c2 = BlockingController(document: .init(lists: [allow]), clock: { now }, backend: b2)
        c2.start(listIDs: [allow.id], until: now.addingTimeInterval(600), lock: .free)
        c2.observe(app(now, matches: []))
        XCTAssertNotNil(b2.coveredTarget)
        c2.observe(app(now, matches: nil, activation: true))
        XCTAssertNotNil(b2.coveredTarget)
    }

    func testStricterOnlyFollowsTheModeAndTheCondition() {
        func weak(_ mode: BlockList.Mode, _ old: [BlockAppRule], _ new: [BlockAppRule]) -> Bool {
            var a = BlockList(name: "L", mode: mode, apps: old); let b = { () -> BlockList in var b = a; b.apps = new; return b }()
            a.apps = old
            return BlockingController.contentWeakening(a, b, prefix: "") != nil
        }
        let wide = BlockWindowTitleFilter(match: .contains, pattern: "Projet")
        // Block: adding a condition to a listed app, or narrowing it, is weaker; widening or removing it is stricter.
        XCTAssertTrue(weak(.block, [rule(nil)], [rule(notes)]))
        XCTAssertTrue(weak(.block, [rule(wide)], [rule(notes)]))
        XCTAssertFalse(weak(.block, [rule(notes)], [rule(wide)]))
        XCTAssertFalse(weak(.block, [rule(notes)], [rule(nil)]))
        XCTAssertFalse(weak(.block, [rule(notes)], [rule(notes), rule(draft)]))
        XCTAssertTrue(weak(.block, [rule(notes), rule(draft)], [rule(notes)]))
        // allowOnly: adding or tightening a condition is stricter; widening or removing it is weaker.
        XCTAssertFalse(weak(.allowOnly, [rule(nil)], [rule(notes)]))
        XCTAssertFalse(weak(.allowOnly, [rule(wide)], [rule(notes)]))
        XCTAssertFalse(weak(.allowOnly, [rule(.init(match: .prefix, pattern: "Pro"))], [rule(notes)]))
        XCTAssertTrue(weak(.allowOnly, [rule(notes)], [rule(wide)]))
        XCTAssertTrue(weak(.allowOnly, [rule(notes)], [rule(nil)]))
        XCTAssertTrue(weak(.allowOnly, [rule(notes)], [rule(notes), rule(draft)]))
        let regex = BlockWindowTitleFilter(match: .regex, pattern: "^Projet A")
        XCTAssertTrue(weak(.allowOnly, [rule(regex)], [rule(.init(match: .regex, pattern: "^Projet"))]))
        XCTAssertFalse(weak(.allowOnly, [rule(regex)], [rule(regex)]))
    }

    @MainActor func testLockedListRefusesAWeakerCondition() {
        let now = Date()
        var list = BlockList(name: "B", apps: [rule(nil)]); list.program.lockedUntil = now.addingTimeInterval(600)
        let c = BlockingController(document: .init(lists: [list]), clock: { now })
        var next = list; next.apps = [rule(notes)]
        XCTAssertNotEqual(c.editCheck(next), .allowed)
        next.apps = [rule(nil), rule(notes)]
        XCTAssertEqual(c.editCheck(next), .allowed)
    }

    func testCLIAcceptsTheWindowTitleKeyAndRefusesMalformedConditions() throws {
        func body(_ condition: Any?) throws -> Data {
            var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(BlockList(name: "L", apps: [rule(nil)]))) as? [String: Any])
            var apps = try XCTUnwrap(object["apps"] as? [[String: Any]])
            apps[0]["windowTitle"] = condition
            object["apps"] = apps
            return try JSONSerialization.data(withJSONObject: ["list": object])
        }
        XCTAssertNoThrow(try GoalongFocusCLI.validateBlockListInput(body(["match": "prefix", "pattern": "Projet"])))
        XCTAssertNoThrow(try GoalongFocusCLI.validateBlockListInput(body(nil)))
        for bad: Any in [["match": "glob", "pattern": "x"], ["match": "regex", "pattern": String(repeating: "a", count: 257)],
                         ["match": "contains"], ["match": "contains", "pattern": ""], "Projet",
                         ["match": "contains", "pattern": "x", "extra": 1]] {
            XCTAssertThrowsError(try GoalongFocusCLI.validateBlockListInput(body(bad)))
        }
    }
}

@MainActor private final class TitleBackend: BlockingEnforcementBackend {
    var accessibilityAvailable = true; var canLockScreen = false; var browsers: [BlockingBrowserSupport] = []
    var appStillBlocked: ((BlockingObservation) -> Bool)?
    var blocks = 0
    private(set) var coveredTarget: BlockingObservation?
    func observeBrowser(_ t: BlockingObservation) {}
    func updateProtection(locked: Bool) -> BlockingProtectionState { .init() }
    func blockApp(_ t: BlockingObservation, app: BlockAppRule, block: BlockingActiveBlock, listName: String) { blocks += 1 }
    func blockSlowDownApp(_ t: BlockingObservation, app: BlockAppRule, block: BlockingActiveBlock, listName: String) {}
    func coverApp(_ t: BlockingObservation, app: BlockAppRule, block: BlockingActiveBlock, listName: String, returnTo: BlockingCoverReturn?) { coveredTarget = t }
    func clearCover() { coveredTarget = nil }
    func blockSite(_ t: BlockingObservation, presentation: BlockingVeilPresentation, onBreak: @escaping () -> Void) { blocks += 1 }
    func clearSite() {}; func updateFreeze(_ f: BlockFreeze?) {}; func returnToShield() {}; func shutdown() {}
    func slowDown(_ t: BlockingObservation, presentation: BlockingFrictionPresentation, onRenounce: @escaping () -> Void, onContinue: @escaping () -> Void) {}
    func clearSlowDown() {}; func renounceSlowDown(_ t: BlockingObservation) {}; func continueSlowDown(_ t: BlockingObservation) {}
}
#endif
