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

    /// 2026-12-31: a rule turned off with the password comes back by itself, unchanged, at its next hour.
    func testARuleTurnedOffThisTimeComesBackTheNextDay() throws {
        final class Clock { var now: Date; init(_ now: Date) { self.now = now } }
        let clock = Clock(now), night = list("Nuit", [range(540, 1_080, .password)])
        var document = BlockingDocument(lists: [night]); document.passwordLock = BlockPasswordLock.make("essai-fixe", at: now)
        let value = BlockingController(document: document, clock: { clock.now }, calendar: paris, continuous: { clock.now.timeIntervalSince1970 }, runningApps: { [] })
        addTeardownBlock { @MainActor in value.shutdown() }
        let one = try XCTUnwrap(try stop(value, "Nuit"))
        XCTAssertEqual(one.title, "Désactiver Nuit cette fois ?")
        XCTAssertNil(one.submit(passwords: [nil: "essai-fixe"], blocking: value)); XCTAssertTrue(value.activeBlocks.isEmpty)
        clock.now = now.addingTimeInterval(4 * 3_600); value.refresh()
        XCTAssertTrue(value.activeBlocks.isEmpty, "off until the end of its hours")
        XCTAssertEqual(value.list(night.id)?.program, night.program, "the rule itself is not touched")
        clock.now = now.addingTimeInterval(24 * 3_600); value.refresh()
        XCTAssertEqual(value.activeBlocks.map(\.lock), [.password], "back the next day, with its password")
    }

    // MARK: « Tout désactiver… »

    func testOnePasswordStopsEverythingItProtects() throws {
        let value = blocking([list("Jeux", [range(540, 1_080, .password)]), list("Nuit", [range(0, 1_440, .password)]), list("Actus", [range(540, 1_080)])])
        let all = try XCTUnwrap(BlocageStop.all(value, now: now))
        XCTAssertEqual(all.holds.count, 3); XCTAssertEqual(all.profiles, [nil]); XCTAssertFalse(all.isFree); XCTAssertEqual(all.title, "Tout désactiver cette fois ?")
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

    // MARK: One click is enough (D71)

    private func cover(_ name: String, back: String? = nil) -> CoveredAppPresentation {
        CoveredAppPresentation(appName: "Échecs", bundleIdentifier: "com.apple.Chess", listName: name, end: Date().addingTimeInterval(600),
                               lock: .password, returnName: back, screen: BlockScreenOffer(listID: UUID(), codeRelease: true))
    }

    /// The screen speaks for another rule, or knows another app to go back to: the panel and what is typed in it stay.
    func testTheCoverKeepsThePasswordBeingTypedWhenItsWordsChange() async throws {
        let backend = StandardBlockingBackend(), screen = CGRect(x: 0, y: 0, width: 900, height: 700)
        defer { backend.shutdown() }
        backend.codeRelease = { _, _, _ in .refused(reason: "essai") }
        var windows = [window(1, 7, screen)]
        backend.showCover(cover("Nuit"), over: 7, read: { windows })
        let panel = try XCTUnwrap(backend.coverPanels.first)
        func field() -> NSTextField? {
            func find(_ view: NSView) -> NSTextField? { (view as? NSTextField).flatMap { $0.isEditable ? $0 : nil } ?? view.subviews.lazy.compactMap(find).first }
            return panel.contentView.flatMap(find)
        }
        func settle() async throws { panel.contentView?.layoutSubtreeIfNeeded(); try await Task.sleep(nanoseconds: 300_000_000) }
        try await settle()
        XCTAssertNil(field())
        XCTAssertTrue(BlocageAX.press("blocking-cover-code", in: panel), "the button is on the screen")
        try await settle()
        let typing = try XCTUnwrap(field(), "one press opens the field")
        backend.showCover(cover("Sas de nuit", back: "Notes"), over: 7, read: { windows })
        try await settle()
        XCTAssertTrue(backend.coverPanels.first === panel); XCTAssertTrue(field() === typing, "the field stays open")
        windows = [window(2, 7, screen.offsetBy(dx: 900, dy: 0)), window(1, 7, screen.offsetBy(dx: 30, dy: 0))]
        try await settle()
        XCTAssertEqual(backend.coverPanels.count, 2, "a second window of the app is covered too")
        XCTAssertEqual(panel.frame.minX, 30, "the cover follows its window"); XCTAssertTrue(field() === typing)
        XCTAssertEqual(panel.contentView?.acceptsFirstMouse(for: nil), true, "the first click counts")
        windows = []
        try await settle()
        XCTAssertFalse(panel.isVisible, "a minimised window takes its cover away")
    }

    // MARK: The screen sits on the blocked window (D72)

    private func window(_ number: Int, _ pid: Int32, _ frame: CGRect, layer: Int = 0) -> BlockingScreenWindow {
        BlockingScreenWindow(number: number, pid: pid, layer: layer, frame: frame)
    }

    func testOnlyTheWindowsOfTheBlockedAppAreCovered() {
        let big = CGRect(x: 0, y: 0, width: 800, height: 600)
        let all = [window(1, 5, big), window(2, 7, big), window(3, 7, CGRect(x: 0, y: 0, width: 90, height: 20)), window(4, 7, big, layer: 101), window(5, 7, big, layer: 3)]
        XCTAssertEqual(BlockingOverlay.targets(all, pid: 7, only: nil).map(\.number), [2, 5], "no other app, no tooltip, no menu")
        XCTAssertEqual(BlockingOverlay.targets(all, pid: 7, only: 2).map(\.number), [2])
        XCTAssertTrue(BlockingOverlay.isJustAbove(1, 2, in: all)); XCTAssertFalse(BlockingOverlay.isJustAbove(2, 1, in: all)); XCTAssertFalse(BlockingOverlay.isJustAbove(1, 5, in: all))
    }

    func testThePageIsCoveredAndTheTabsStayFree() {
        let window = CGRect(x: 100, y: 50, width: 1_200, height: 800)
        XCTAssertEqual(BlockingPageInset.measured(page: CGRect(x: 100, y: 137, width: 1_200, height: 713), window: window), .init(top: 87))
        XCTAssertEqual(BlockingPageInset.measured(page: CGRect(x: 340, y: 90, width: 1_060, height: 760), window: window), .init(top: 40, left: 240), "tabs on the side")
        XCTAssertNil(BlockingPageInset.measured(page: CGRect(x: 100, y: -900, width: 1_200, height: 5_000), window: window), "a scrolled document")
        XCTAssertNil(BlockingPageInset.measured(page: CGRect(x: 1_000, y: 137, width: 300, height: 713), window: window), "a side panel")
        XCTAssertEqual(BlockingPageInset(top: 87, left: 240).area(of: window), CGRect(x: 340, y: 50, width: 960, height: 713))
        XCTAssertEqual(BlockingPageInset.usual("com.google.Chrome", window: window, screens: [window]).top, 0, "full screen: no bar to spare")
    }

    /// The real window server, with two windows nobody sees: the panel goes just above its window, not above the others.
    func testThePanelGoesJustAboveItsWindow() async throws {
        func plain() -> NSPanel {
            let panel = NSPanel(contentRect: CGRect(x: 40, y: 60, width: 200, height: 120), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false; panel.hidesOnDeactivate = false; return panel
        }
        let blocked = plain(), allowed = plain(), cover = plain()
        blocked.orderFrontRegardless(); allowed.orderFrontRegardless()
        // The windows of the tests are invisible: their alpha is not what is tried here.
        let overlay = BlockingOverlay(pid: ProcessInfo.processInfo.processIdentifier, only: blocked.windowNumber,
                                      read: { BlockingScreenWindow.read().map { var value = $0; value.alpha = 1; return value } }) { _ in cover }
        defer { overlay.stop(); blocked.close(); allowed.close() }
        overlay.start()
        // The window server may list a new window one reading late.
        try await Task.sleep(nanoseconds: 700_000_000)
        func order() -> [Int] { BlockingScreenWindow.read().map(\.number).filter { [blocked, allowed, cover].map(\.windowNumber).contains($0) } }
        XCTAssertEqual(order(), [allowed, cover, blocked].map(\.windowNumber))
        blocked.orderFrontRegardless()
        try await Task.sleep(nanoseconds: 400_000_000)
        XCTAssertEqual(order(), [cover, blocked, allowed].map(\.windowNumber), "the app came in front: its cover is over it again")
    }
}
#endif
