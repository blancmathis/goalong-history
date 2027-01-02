#if os(macOS)
import BraiseCore
import LocalHistoryCore
import SwiftUI
import XCTest
@testable import LocalHistoryApp

/// R11a: what the review of « Blocage » and « Écran » changed.
@MainActor final class BlocageReviewTests: XCTestCase {
    private let now = ISO8601DateFormatter().date(from: "2026-11-04T09:00:00Z")!

    private func blocking(_ lists: [BlockList] = []) -> BlockingController {
        let now = now
        let value = BlockingController(document: BlockingDocument(lists: lists), clock: { now }, continuous: { now.timeIntervalSince1970 }, runningApps: { [] })
        addTeardownBlock { @MainActor in value.shutdown() }
        return value
    }

    // MARK: B1

    func testTheEmptyPageSaysWhereToStart() {
        GoalongNewInterface.currentOverride = true
        defer { GoalongNewInterface.currentOverride = nil }
        let page = BlocageAX.read(BlocagePageNew(blocking: blocking(), braise: nil, focus: nil, now: now), width: 1_000)
        for id in ["blocages-idle", "blocages-first-rule", "blocages-start-work", "blocages-start-limit", "blocages-start-morning"] { XCTAssertTrue(page.contains(id), id) }
    }

    func testEachStartIsFilled() {
        XCTAssertEqual(BlocageStart.limit.limits.quota, 60); XCTAssertTrue(BlocageStart.limit.limits.hours.isEmpty)
        let ranges: [(BlocageStart, ClosedRange<Int>)] = [(.work, 9...18), (.morning, 8...12)]
        for (start, hours) in ranges {
            let value = start.limits
            XCTAssertNil(value.quota); XCTAssertEqual(value.hours.count, 1); XCTAssertEqual(value.hours.first?.weekdays, Set(1...5))
            XCTAssertEqual(value.hours.first?.start, hours.lowerBound * 60); XCTAssertEqual(value.hours.first?.end, hours.upperBound * 60)
            XCTAssertEqual(value.stop, BlocageLimits.Stop(.free))
        }
    }

    // MARK: B4

    private func red(_ lock: BlockLock, _ state: BlockRule.State, enabled: Bool = true, id: UUID = UUID()) -> BlockRule {
        BlockRule(id: "r", key: .always(lock: lock), lists: [], red: .init(rangeID: id, intensity: 0.8, brightness: nil, enabled: enabled, state: state),
                  lock: lock, state: state)
    }

    func testTheLinkOfAScreenRuleSaysWhatItDoes() {
        func link(_ rule: BlockRule) -> BlockRuleSheetStop? { BlockRuleSheetStop.of(rule, canVerifyPassword: true) }
        XCTAssertEqual(link(red(.free, .running(until: now))), .thisTime(asks: false))
        XCTAssertEqual(link(red(.password, .running(until: now))), .screenPassword)
        for lock in [BlockLock.typing, .locked] { XCTAssertNil(link(red(lock, .running(until: now))), "no new way out of a protected range") }
        XCTAssertNil(link(red(.free, .next(now))), "nothing runs: the switch is enough")
        XCTAssertNil(link(red(.free, .idle, enabled: false)))
    }

    func testThisTimeKeepsTheScreenRuleOn() throws {
        let now = now, root = URL(fileURLWithPath: "/private/tmp/goalong-review-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let store = BraiseStore(directory: root.appendingPathComponent("Braise", isDirectory: true), legacySettings: root.appendingPathComponent("missing"))
        let value = try BraiseController(store: store, gamma: BraiseTestGamma(), runsTimers: false, clock: { now }, brightness: FakeBrightness(),
                                         hasPassword: { true }, verifyPassword: { _ in .wrong(remaining: 3) })
        addTeardownBlock { @MainActor in value.shutdown() }
        for range in value.ranges.program.ranges { try value.deleteRange(range.id) }
        let range = BlockProgramRange(weekdays: Set(1...7), startMinute: 0, endMinute: 1_440, lock: .free)
        try value.saveRanges([.init(range: range, intensity: 0.8, brightness: .some(nil), ramp: .some(nil))])
        let id = try XCTUnwrap(value.ranges.program.ranges.first?.id)
        XCTAssertNotNil(BlockRuleSheetStop.stopRed(red(.password, .running(until: now), id: id), braise: value), "a protected rule is refused before the engine")
        XCTAssertNil(BlockRuleSheetStop.stopRed(red(.free, .running(until: now), id: id), braise: value))
        XCTAssertFalse(value.windows.contains { $0.rangeID == id })
        XCTAssertEqual(value.ranges.program.ranges.map(\.id), [id], "still there")
        let kept = BlockRules.current(blocking: nil, braise: value, now: now).first { $0.red?.rangeID == id }
        XCTAssertEqual(kept?.red?.enabled, true, "still on")
    }

    // MARK: Words

    func testASlowListHasADotBeforeItsHours() throws {
        var list = BlockList(name: "Vidéo", sites: [BlockSiteRule(pattern: "video.example")],
                             program: BlockProgram(ranges: [BlockProgramRange(weekdays: [6, 7], startMinute: 600, endMinute: 1_320)]))
        list.action = .slowDown; list.slowDownSeconds = 15
        let value = blocking([list]), rules = BlockRules.current(blocking: value, braise: nil, now: now)
        let thing = try XCTUnwrap(BlocageThings.split(rules, lists: value.lists).things.first)
        XCTAssertTrue(thing.limits(short: false).hasPrefix("Attente de 15 s · sam., dim. "), thing.limits(short: false))
    }

    func testTheCaptionOfThePreview() {
        typealias Page = ScreenPageContent
        var red = Page.RedRow(nil, stored: 0.8), light = Page.BrightnessRow(nil, stored: 0.5)
        XCTAssertEqual(Page.previewCaption(red: red, light: light, paused: false), "Aperçu, pas encore allumé")
        XCTAssertEqual(Page.previewCaption(red: red, light: light, paused: true), "Aperçu, en pause")
        red.on = true
        XCTAssertEqual(Page.previewCaption(red: red, light: light, paused: false), "Aperçu de la luminosité, pas encore allumée")
        light.on = true
        XCTAssertNil(Page.previewCaption(red: red, light: light, paused: false))
    }

    func testTheLevelInWords() {
        var state = BlockingProtectionState()
        XCTAssertEqual(BlockingProtectionDetails.levelTitle(state), "Protection standard")
        state.level = .strict
        XCTAssertEqual(BlockingProtectionDetails.levelTitle(state), "Protection renforcée")
        XCTAssertEqual(BlockingProtectionDetails.browserWords([.init(bundleIdentifier: "a", name: "Safari", supported: true), .init(bundleIdentifier: "b", name: "Autre", supported: false)]),
                       "Sites bloqués un par un : Safari. Couverts en entier pendant un blocage de sites : Autre.")
    }
}
#endif
