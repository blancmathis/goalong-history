#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// T-portage F2, step 1: the password in one click, and the password window over a blocked site.
@MainActor final class BlocageStopTests: XCTestCase {
    private var paris: Calendar {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "Europe/Paris")!; return calendar
    }
    /// Wednesday 2026-11-04, 10:00 in Paris.
    private let now = ISO8601DateFormatter().date(from: "2026-11-04T09:00:00Z")!
    private let everyDay = Set(1...7)

    private func blocking(_ lists: [BlockList], used: [UUID: Double] = [:], profiles: [BlockPasswordProfile] = []) -> BlockingController {
        let now = now
        var document = BlockingDocument(lists: lists)
        document.passwordLock = BlockPasswordLock.make("essai-fixe", at: now)
        if !profiles.isEmpty { document.passwordProfiles = profiles }
        var usage = BlockDayUsage(day: BlockingController.dayKey(now)); usage.quotaSecondsUsed = used
        document.usage = usage
        let value = BlockingController(document: document, clock: { now }, calendar: paris, continuous: { now.timeIntervalSince1970 }, runningApps: { [] })
        addTeardownBlock { @MainActor in value.shutdown() }
        return value
    }
    private func range(_ start: Int, _ end: Int, _ lock: BlockLock? = nil, days: Set<Int> = Set(1...7), profile: UUID? = nil) -> BlockProgramRange {
        var value = BlockProgramRange(weekdays: days, startMinute: start, endMinute: end, lock: lock)
        value.passwordProfileID = profile
        return value
    }
    private func list(_ name: String, _ ranges: [BlockProgramRange], quota: Int? = nil) -> BlockList {
        BlockList(name: name, sites: [BlockSiteRule(pattern: "\(name.lowercased()).example")], program: BlockProgram(ranges: ranges), quotaMinutesPerDay: quota)
    }
    private func rule(_ blocking: BlockingController, _ name: String) throws -> BlockRule {
        try XCTUnwrap(BlockRules.current(blocking: blocking, braise: nil, now: now, calendar: paris).first { $0.runsNow && $0.lists.contains { $0.name == name } })
    }
    private func stop(_ blocking: BlockingController, _ name: String) throws -> BlocageStop? {
        BlocageStop.of(try rule(blocking, name), blocking: blocking, now: now, calendar: paris)
    }
    private func plain(_ text: String) -> String { text.replacingOccurrences(of: "\u{00a0}", with: " ") }

    // MARK: Same proofs

    func testFreeStopsAtOnceAndLockedHasNoStop() throws {
        let free = blocking([list("Jeux", [range(540, 1_080)])])
        let value = try XCTUnwrap(try stop(free, "Jeux"))
        XCTAssertTrue(value.isFree); XCTAssertNil(value.submit(blocking: free)); XCTAssertTrue(free.activeBlocks.isEmpty)
        XCTAssertNil(try stop(blocking([list("Jeux", [range(540, 1_080, .locked)])]), "Jeux"))
    }

    func testThePasswordIsStillAskedAndCounted() throws {
        let value = blocking([list("Jeux", [range(540, 1_080, .password)])])
        let one = try XCTUnwrap(try stop(value, "Jeux"))
        XCTAssertTrue(one.asksPassword); XCTAssertTrue(one.minutes)
        XCTAssertEqual(one.submit(blocking: value), BlockingController.emptyPasswordText)
        for left in [4, 3] {
            XCTAssertEqual(one.submit(passwords: [nil: "faux"], blocking: value), BlockingPasswordHelp.wrongMessage(remaining: left))
        }
        XCTAssertEqual(value.activeBlocks.count, 1, "nothing stops without the password")
        for _ in 0..<3 { XCTAssertNotNil(one.submit(passwords: [nil: "faux"], blocking: value)) }
        XCTAssertNotNil(one.submit(passwords: [nil: "essai-fixe"], blocking: value), "the wait after five tries holds here too")
        XCTAssertEqual(value.activeBlocks.count, 1)
    }

    func testTheRightPasswordStopsAndFifteenMinutesOnlyPause() throws {
        let short = blocking([list("Jeux", [range(540, 1_080, .password)])])
        XCTAssertNil(try XCTUnwrap(try stop(short, "Jeux")).submit(.minutes(15), passwords: [nil: "essai-fixe"], blocking: short))
        let block = try XCTUnwrap(short.activeBlocks.first)
        XCTAssertEqual(block.breakEnds.values.first, now.addingTimeInterval(900), "the block stays, open for 15 minutes")
        let whole = blocking([list("Jeux", [range(540, 1_080, .password)])])
        XCTAssertNil(try XCTUnwrap(try stop(whole, "Jeux")).submit(passwords: [nil: "essai-fixe"], blocking: whole))
        XCTAssertTrue(whole.activeBlocks.isEmpty)
    }

    func testStrictAsksItsText() throws {
        let value = blocking([list("Jeux", [range(540, 1_080, .typing)])])
        let one = try XCTUnwrap(try stop(value, "Jeux"))
        XCTAssertTrue(one.asksText); XCTAssertFalse(one.minutes); XCTAssertEqual(one.challenge(value).count, 120)
        XCTAssertNotNil(one.submit(typed: "presque", blocking: value)); XCTAssertEqual(value.activeBlocks.count, 1)
        XCTAssertNil(one.submit(typed: one.challenge(value), blocking: value)); XCTAssertTrue(value.activeBlocks.isEmpty)
    }

    // MARK: « Tout arrêter… »

    func testOnePasswordStopsEverythingItProtects() throws {
        let value = blocking([list("Jeux", [range(540, 1_080, .password)]), list("Nuit", [range(0, 1_440, .password)]), list("Actus", [range(540, 1_080)])])
        let all = try XCTUnwrap(BlocageStop.all(value, now: now))
        XCTAssertEqual(all.holds.count, 3); XCTAssertEqual(all.profiles, [nil]); XCTAssertFalse(all.isFree); XCTAssertEqual(all.title, "Tout arrêter ?")
        XCTAssertTrue(all.holds.contains { $0.words == "Jeux : fermé 09:00–18:00" }, "\(all.holds.map(\.words))")
        XCTAssertEqual(all.submit(passwords: [nil: "faux"], blocking: value), BlockingPasswordHelp.wrongMessage(remaining: 4))
        XCTAssertEqual(value.activeBlocks.count, 3, "nothing stops without the password, the free one neither")
        XCTAssertNil(all.submit(passwords: [nil: "essai-fixe"], blocking: value)); XCTAssertTrue(value.activeBlocks.isEmpty)
    }

    func testStoppingEverythingLeavesLockedAndStrictAndSaysIt() throws {
        let value = blocking([list("Jeux", [range(540, 1_080, .password)]), list("Nuit", [range(0, 1_440, .password)]),
                              list("Paris", [range(540, 1_080, .locked)]), list("Achats", [range(540, 1_080, .typing)])])
        let all = try XCTUnwrap(BlocageStop.all(value, now: now))
        XCTAssertEqual(all.holds.count, 2); XCTAssertTrue(all.minutes)
        XCTAssertTrue(all.opens.hasPrefix("Tout s’ouvre, sauf ")); XCTAssertTrue(all.opens.contains("Paris") && all.opens.contains("Achats"), all.opens)
        XCTAssertNil(all.submit(passwords: [nil: "essai-fixe"], blocking: value))
        XCTAssertEqual(Set(value.activeBlocks.map(\.lock)), [.locked, .typing])
        XCTAssertNil(BlocageStop.all(blocking([list("Jeux", [range(540, 1_080, .password)])]), now: now), "one block has its own button")
        XCTAssertNil(BlocageStop.all(blocking([list("A", [range(540, 1_080, .locked)]), list("B", [range(540, 1_080, .locked)])]), now: now))
    }

    func testThePageOffersToStopEverything() {
        GoalongNewInterface.currentOverride = true
        defer { GoalongNewInterface.currentOverride = nil }
        let two = blocking([list("Jeux", [range(540, 1_080, .password)]), list("Nuit", [range(0, 1_440, .password)])])
        XCTAssertTrue(BlocageAX.read(BlocagePageNew(blocking: two, braise: nil, focus: nil, now: now), width: 1_000).contains("blocages-stop-all"))
        let one = blocking([list("Jeux", [range(540, 1_080, .password)])])
        XCTAssertFalse(BlocageAX.read(BlocagePageNew(blocking: one, braise: nil, focus: nil, now: now), width: 1_000).contains("blocages-stop-all"))
    }

    // MARK: What the window says

    func testTheWindowSaysUntilWhen() throws {
        let hours = blocking([list("YouTube", [range(360, 1_080, .password)])])
        XCTAssertEqual(plain(try XCTUnwrap(try stop(hours, "YouTube")).opens), "YouTube s’ouvre jusqu’à demain, 06:00.")
        XCTAssertEqual(try XCTUnwrap(try stop(hours, "YouTube")).holds.map(\.words), ["Fermé 06:00–18:00"])
        let evening = blocking([list("YouTube", [range(360, 1_080), range(1_150, 1_210)])])
        XCTAssertEqual(plain(try XCTUnwrap(try stop(evening, "YouTube")).opens), "YouTube s’ouvre jusqu’à 19:10.")
        // Another rule keeps it closed: the window says it before, not after.
        let kept = blocking([list("YouTube", [range(360, 1_080), range(540, 720, .locked)])])
        let first = try XCTUnwrap(BlockRules.current(blocking: kept, braise: nil, now: now, calendar: paris).first { $0.lock == .free })
        XCTAssertEqual(plain(try XCTUnwrap(BlocageStop.of(first, blocking: kept, now: now, calendar: paris)).opens),
                       "YouTube reste fermé jusqu’à 12:00 : autre chose le bloque encore.")
    }

    func testALimitSaysWhenItComesBack() throws {
        let limited = list("Actus", [range(0, 1_440, .typing)], quota: 30)
        let value = blocking([limited], used: [limited.id: 1_800])
        XCTAssertEqual(plain(try XCTUnwrap(try stop(value, "Actus")).opens), "Actus s’ouvre. La limite reprend à minuit.")
    }

    // MARK: The page

    func testTheRunningRuleHasTheButtonAndTheOthersOnlyWords() {
        GoalongNewInterface.currentOverride = true
        defer { GoalongNewInterface.currentOverride = nil }
        let value = blocking([list("Jeux", [range(540, 1_080, .password)])])
        XCTAssertTrue(BlocageAX.read(BlocagePageNew(blocking: value, braise: nil, focus: nil, now: now), width: 1_000).contains("blocages-stop-0"))
        for lists in [[list("Jeux", [range(540, 1_080, .locked)])], [list("Jeux", [range(1_200, 1_260, .password)])]] {
            let page = BlocageAX.read(BlocagePageNew(blocking: blocking(lists), braise: nil, focus: nil, now: now), width: 1_000)
            XCTAssertTrue(page.contains("blocages-rule-0")); XCTAssertFalse(page.contains("blocages-stop-0"))
        }
        let window = BlocageAX.read(BlocageStopSheet(stop: try! XCTUnwrap(try! stop(value, "Jeux")), blocking: value) { _ in }, width: 460)
        for id in ["blocking-password-prompt-field", "blocking-password-prompt-submit", "blocage-stop-minutes-5", "blocage-stop-opens"] { XCTAssertTrue(window.contains(id), id) }
    }

    // MARK: « Saisir le code… » on a blocked site

    /// Typing puts Goalong in front, and that alone lifts the veil 1.5 s later: the password window must stay.
    func testThePasswordWindowOverASiteStaysWhenTheVeilLifts() async throws {
        let backend = StandardBlockingBackend(), id = UUID(), now = Date()
        defer { backend.shutdown() }
        var asked = 0
        backend.codeRelease = { _, _, _ in asked += 1; return .refused(reason: "essai") }
        var presentation = BlockingVeilPresentation(reason: .site("exemple.fr"), listName: "Essai", start: now, end: now.addingTimeInterval(600), lock: .password)
        presentation.keepsTab = true
        presentation.screen = BlockScreenOffer(listID: id, codeRelease: true)
        backend.blockSite(BlockingObservation(bundleIdentifier: "com.apple.Safari", pid: -1, windowFrame: CGRect(x: 100, y: 100, width: 300, height: 200),
                                              isBrowser: true, url: "exemple.fr", privateWindow: false, at: now), presentation: presentation, onBreak: {})
        backend.showCodePanel(presentation.screen)
        XCTAssertTrue(backend.codePanelIsOpen)
        backend.clearSite()
        try await Task.sleep(nanoseconds: 2_300_000_000)
        XCTAssertTrue(backend.codePanelIsOpen, "the window stays while the member types")
        XCTAssertEqual(asked, 0, "nothing opens without the password")
        backend.shutdown()
        XCTAssertFalse(backend.codePanelIsOpen)
    }

    /// B1: while the member types the password, the page behind is still covered; then the veil follows the rule again.
    func testThePageStaysCoveredWhileThePasswordIsTyped() async throws {
        let backend = StandardBlockingBackend(), now = Date()
        defer { backend.shutdown() }
        final class Typing { var on = true }
        let typing = Typing()
        var asked = 0
        backend.typesIn = { _ in typing.on }
        backend.codeRelease = { _, _, _ in asked += 1; return .refused(reason: "essai") }
        var presentation = BlockingVeilPresentation(reason: .site("exemple.fr"), listName: "Essai", start: now, end: now.addingTimeInterval(600), lock: .password)
        presentation.keepsTab = true
        presentation.screen = BlockScreenOffer(listID: UUID(), codeRelease: true)
        backend.blockSite(BlockingObservation(bundleIdentifier: "com.apple.Safari", pid: -1, windowFrame: CGRect(x: 100, y: 100, width: 300, height: 200),
                                              isBrowser: true, url: "exemple.fr", privateWindow: false, at: now), presentation: presentation, onBreak: {})
        backend.showCodePanel(presentation.screen)
        backend.clearSite()
        try await Task.sleep(nanoseconds: 3_600_000_000)
        XCTAssertTrue(backend.veilIsShown, "the page is not uncovered by typing"); XCTAssertTrue(backend.codePanelIsOpen)
        // The member goes to another app: the veil leaves by itself, with no other call.
        typing.on = false
        try await Task.sleep(nanoseconds: 2_300_000_000)
        XCTAssertFalse(backend.veilIsShown); XCTAssertEqual(asked, 0, "nothing opens without the password")
    }
}
#endif
