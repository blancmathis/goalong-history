#if os(macOS)
import BraiseCore
import LocalHistoryCore
import SwiftUI
import XCTest
@testable import LocalHistoryApp

/// « Écran » of the new interface (T-portage C2a). Fake screens and a fake keyboard only: nothing real is touched.
@MainActor final class ScreenPageTests: XCTestCase {
    private var paris: Calendar {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "Europe/Paris")!; return calendar
    }
    /// Wednesday 2026-11-04, 22:00 in Paris.
    private let night = ISO8601DateFormatter().date(from: "2026-11-04T21:00:00Z")!
    private final class Clocks {
        var now: Date; var up: TimeInterval = 1_000
        init(_ now: Date) { self.now = now }
        func pass(_ seconds: TimeInterval) { now = now.addingTimeInterval(seconds); up += seconds }
    }
    private func root() throws -> URL {
        let url = URL(fileURLWithPath: "/private/tmp/goalong-screen-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }; return url
    }
    private func controller(_ clocks: Clocks, screens: FakeBrightness = FakeBrightness(), root: URL? = nil, limits: Bool = true) throws -> BraiseController {
        let folder = try root ?? self.root()
        let store = BraiseStore(directory: folder.appendingPathComponent("Braise", isDirectory: true), legacySettings: folder.appendingPathComponent("missing"))
        let c = try BraiseController(store: store, gamma: BraiseTestGamma(), runsTimers: false, clock: { clocks.now }, calendar: paris,
                                     continuous: { clocks.up }, boot: { "boot-1" }, brightness: screens, limitsBrightness: { limits },
                                     hasPassword: { true }, verifyPassword: { $0 == "ok" ? .ok : .wrong(remaining: 3) })
        addTeardownBlock { @MainActor in c.shutdown() }
        return c
    }
    private func range(_ lock: BlockLock) -> BlockProgramRange {
        BlockProgramRange(weekdays: Set(1...7), startMinute: 21 * 60 + 30, endMinute: 7 * 60, lock: lock)
    }
    override func setUp() async throws { await MainActor.run { GoalongNewInterface.currentOverride = true } }
    override func tearDown() async throws { await MainActor.run { GoalongNewInterface.currentOverride = nil } }

    // MARK: Opening

    func testOpeningThePageStartsNothing() throws {
        var prepared = 0
        let host = NSHostingView(rootView: ScreenPageContent(braise: nil, now: night, prepare: { prepared += 1; return nil }))
        host.frame = NSRect(x: 0, y: 0, width: 1_000, height: 900); host.layoutSubtreeIfNeeded()
        XCTAssertEqual(prepared, 0)
        let red = ScreenPageContent.RedRow(nil, stored: nil), light = ScreenPageContent.BrightnessRow(nil, stored: 0.8)
        XCTAssertFalse(red.on); XCTAssertEqual(red.level, 0.8); XCTAssertFalse(light.on); XCTAssertNil(light.unavailable)
    }

    func testTheFirstActionStartsTheEngineOffAtEightyPercent() throws {
        let clocks = Clocks(night), name = "goalong-screen-" + UUID().uuidString, made = try controller(clocks)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name)); addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        let runtime = BraiseRuntime(registersShortcut: false, defaults: defaults, factory: { made })
        XCTAssertTrue(runtime.neverSetIntensity); XCTAssertEqual(runtime.factoryCalls, 0)
        let c = try XCTUnwrap(runtime.prepareScreen())
        XCTAssertFalse(c.active); XCTAssertNil(c.brightnessLock); XCTAssertEqual(c.preferences.intensity, 0.8)
        c.update { $0.intensity = 1 }
        XCTAssertEqual(runtime.prepareScreen()?.preferences.intensity, 1, "a chosen level is kept")
    }

    // MARK: Brightness is a limit

    func testTheLimitNeverMakesAScreenBrighter() throws {
        let clocks = Clocks(night), screens = FakeBrightness(level: 0.3), c = try controller(clocks, screens: screens)
        try c.setBrightnessLock(BrightnessLockState(level: 0.6)); c.enforceBrightnessNow()
        XCTAssertEqual(try XCTUnwrap(screens.brightness(of: 1)), 0.3, accuracy: 0.0001, "a darker screen stays as it is")
        screens.userSets(0.9); c.enforceBrightnessNow()
        XCTAssertEqual(try XCTUnwrap(screens.brightness(of: 1)), 0.6, accuracy: 0.0001)
        screens.userSets(0.1); c.enforceBrightnessNow()
        XCTAssertEqual(try XCTUnwrap(screens.brightness(of: 1)), 0.1, accuracy: 0.0001)
    }

    func testTheOldInterfaceStillHoldsTheExactLevel() throws {
        let screens = FakeBrightness(level: 0.3), c = try controller(Clocks(night), screens: screens, limits: false)
        try c.setBrightnessLock(BrightnessLockState(level: 0.6)); c.enforceBrightnessNow()
        XCTAssertEqual(try XCTUnwrap(screens.brightness(of: 1)), 0.6, accuracy: 0.0001)
    }

    func testAProtectedLockKeepsItsExactLevel() throws {
        let screens = FakeBrightness(level: 0.3), c = try controller(Clocks(night), screens: screens)
        try c.setBrightnessLock(BrightnessLockState(level: 0.6, lock: .locked, end: night.addingTimeInterval(3_600))); c.enforceBrightnessNow()
        XCTAssertEqual(try XCTUnwrap(screens.brightness(of: 1)), 0.6, accuracy: 0.0001, "a protection in progress never changes its meaning")
    }

    func testTheManualLimitIsStillManualAfterARelaunch() throws {
        let clocks = Clocks(night), folder = try root(), first = try controller(clocks, root: folder)
        let ranges = first.ranges.program.ranges.count
        try first.setBrightnessLock(BrightnessLockState(level: 0.5)); first.shutdown()
        let second = try controller(clocks, root: folder)
        XCTAssertEqual(second.brightnessLock?.level, 0.5); XCTAssertEqual(second.ranges.program.ranges.count, ranges, "no rule was made of it")
    }

    // MARK: Protection

    func testAProtectedRangeRefusesTheSwitchThePauseAndTheSlider() throws {
        let c = try controller(Clocks(night))
        try c.saveRange(range(.password), intensity: 0.8)
        XCTAssertTrue(c.active)
        c.setManual(false); XCTAssertTrue(c.active); XCTAssertNotNil(c.pendingStop); c.cancelStop()
        c.pause(); XCTAssertFalse(c.isPaused); XCTAssertTrue(c.active); c.cancelStop()
        c.shortcutPressed(); XCTAssertTrue(c.active); XCTAssertFalse(c.isPaused); c.cancelStop()
        c.slideIntensity(0.2); XCTAssertGreaterThanOrEqual(c.appliedIntensity, 0.8)
        let row = ScreenPageContent.RedRow(c, stored: nil)
        XCTAssertTrue(row.on); XCTAssertEqual(row.window?.isProtected, true)
    }

    func testTheShortcutIsAPauseThatEnds() throws {
        let clocks = Clocks(night), c = try controller(clocks)
        c.setManual(true); XCTAssertTrue(c.active)
        c.shortcutPressed()
        XCTAssertTrue(c.isPaused); XCTAssertFalse(c.active); XCTAssertFalse(ScreenPageContent.RedRow(c, stored: nil).on)
        clocks.pass(15 * 60 + 1); c.evaluate()
        XCTAssertTrue(c.active, "the red comes back by itself")
        c.setManual(false); c.shortcutPressed()
        XCTAssertFalse(c.isPaused, "nothing on: nothing to pause")
    }

    func testAPauseHidesAFreeRuleButNotAProtectedOne() throws {
        let c = try controller(Clocks(night))
        try c.saveRange(range(.free), intensity: 0.8); c.pause()
        let rule = try XCTUnwrap(BlockRules.current(blocking: nil, braise: c, now: night).first)
        XCTAssertEqual(ScreenWords.state(rule, paused: true, now: night, calendar: paris), "Coupé pour l’instant")
    }

    // MARK: Words

    func testSentencesAndStates() throws {
        func rule(_ draft: BlockRuleDraft, _ state: BlockRule.State) -> BlockRule {
            let range = draft.newRange
            return BlockRule(id: "r", key: draft.key, lists: [], red: .init(rangeID: range.id, intensity: draft.red ? draft.intensity : 0, brightness: draft.brightness, enabled: true, state: state),
                             lock: draft.lock, state: state)
        }
        var red = ScreenRuleEdit.newRule.draft
        let nb = "\u{00A0}"
        XCTAssertEqual(ScreenWords.phrase(rule(red, .idle), lists: []), "Passer l’écran en rouge à 80\(nb)%, tous les jours, 21:30–07:00")
        let noon = ISO8601DateFormatter().date(from: "2026-11-04T11:00:00Z")!, start = ISO8601DateFormatter().date(from: "2026-11-04T20:30:00Z")!
        XCTAssertEqual(ScreenWords.state(rule(red, .stopped(until: night)), paused: false, now: night, calendar: paris), "Fini pour aujourd’hui")
        XCTAssertEqual(ScreenWords.state(rule(red, .next(start.addingTimeInterval(86_400))), paused: false, now: noon, calendar: paris), "Fini pour aujourd’hui")
        red.weekdays = [5]
        XCTAssertEqual(ScreenWords.state(rule(red, .next(start.addingTimeInterval(2 * 86_400))), paused: false, now: noon, calendar: paris), "Pas aujourd’hui")
        red.weekdays = Set(1...7); red.red = false; red.brightness = 0.4; red.startMinute = 0; red.endMinute = 1_440
        XCTAssertEqual(ScreenWords.phrase(rule(red, .idle), lists: []), "Limiter la luminosité à 40\(nb)%, tout le temps")
        XCTAssertEqual(ScreenWords.keyboardPhrase(.init(enabled: true, scheduled: true, startMinute: 1_290, endMinute: 420)), "Limiter le rétroéclairage à 1\(nb)%, tous les jours, 21:30–07:00")
        XCTAssertEqual(ScreenWords.keyboardPhrase(.init(enabled: true, scheduled: true, startMinute: 0, endMinute: 0)), "Limiter le rétroéclairage à 1\(nb)%, tout le temps")
    }

    /// The keyboard's rule keeps its form: opened then saved, nothing moves.
    func testTheKeyboardRuleKeepsItsForm() {
        for limit in [KeyboardBacklightLimit(enabled: true, maximum: 0.02, scheduled: true, startMinute: 1_380, endMinute: 420),
                      KeyboardBacklightLimit(enabled: false, maximum: 0, scheduled: true, startMinute: 480, endMinute: 0),
                      KeyboardBacklightLimit(enabled: true, maximum: 0.05, scheduled: true, startMinute: 0, endMinute: 0)] {
            let edit = ScreenRuleEdit(action: .keyboard, maximum: limit.maximum, keyboard: limit)
            let editor = BlockRuleEditor(subject: .preset(ScreenRuleEdit.keyboardRule(limit)), blocking: nil, braise: nil, focus: nil, now: night,
                                         sessionDraft: FocusComposerDraft(), screen: edit, onClose: {})
            XCTAssertEqual(editor.keyboardLimit(edit), limit)
        }
    }

    func testThePreviewMultipliesTheLevels() {
        let tint = ScreenPreview.tint(red: 0.8, brightness: 0.8)
        XCTAssertEqual(tint.red, 0.8, accuracy: 0.001); XCTAssertEqual(tint.green, 0.16, accuracy: 0.001); XCTAssertEqual(tint.blue, 0.16, accuracy: 0.001)
        XCTAssertTrue(ScreenPageContent.stacks(790)); XCTAssertFalse(ScreenPageContent.stacks(836))
    }
}
#endif
