#if os(macOS)
import Ambiance
import AppKit
import BraiseCore
import SwiftUI
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// T-portage C7: what the menu bar panel and the covers of the new interface say and do.
final class MenuBarNewPanelTests: XCTestCase {
    private var cleanups: [() -> Void] = []
    override func setUp() { super.setUp(); GoalongNewInterface.currentOverride = true }
    override func tearDown() {
        GoalongNewInterface.currentOverride = nil
        cleanups.forEach { $0() }; cleanups = []
        super.tearDown()
    }

    private static let calendar: Calendar = {
        var value = Calendar(identifier: .gregorian); value.timeZone = TimeZone(secondsFromGMT: 0)!
        return value
    }()
    /// Friday 2026-10-16, 14:12 (UTC).
    private static let now = calendar.date(from: DateComponents(year: 2026, month: 10, day: 16, hour: 14, minute: 12))!
    private static func at(_ hour: Int, _ minute: Int = 0) -> Date { calendar.date(bySettingHour: hour, minute: minute, second: 0, of: now)! }

    @MainActor private func defaults() -> UserDefaults {
        let name = "menubar-new-" + UUID().uuidString, value = UserDefaults(suiteName: name)!
        cleanups.append { value.removePersistentDomain(forName: name) }
        return value
    }
    @MainActor private func model(red: GalleryRedScreen? = nil, played: @escaping (AmbianceSource) -> Void = { _ in }) -> MenuBarPanelModel {
        let defaults = defaults(), root = URL(fileURLWithPath: "/private/tmp/menubar-new-" + UUID().uuidString)
        let model = MenuBarPanelModel(
            state: CaptureState(isGloballyPaused: { false }), modules: GoalongModuleStore(defaults: defaults), concentration: { nil },
            ambianceModule: AmbianceModule(settings: AmbianceSettings(defaults: defaults), supportDirectory: { root }), blocking: { nil },
            clock: { Self.now }, calendar: Self.calendar, playAmbiance: { _, source in played(source) },
            onTogglePause: {}, onOpenSection: { _ in }, onOpenDay: {}, onShowClassicMenu: {}, redScreen: red)
        model.tracking = .active; model.concentrationEnabled = true; model.focusAvailable = true
        return model
    }
    private func source(_ id: String, _ kind: AmbianceSource.Kind, _ available: Bool = true) -> AmbianceSource {
        AmbianceSource(id: id, title: id, kind: kind, isAvailable: available)
    }

    @MainActor func testTheMainRoomShowsOneThingToDo() {
        let model = model()
        XCTAssertEqual(model.face, MenuBarFace(eyebrow: "Vendredi après-midi", title: MenuBarPanelModel.question, act: .start))
        XCTAssertEqual(model.face.button, "Se concentrer")
        model.dayAction = .init(itemID: UUID(), slotID: nil, title: "Finir la RFC", nextAction: " ", time: "14:00", active: false)
        model.slotHours = DateInterval(start: Self.at(14), end: Self.at(15))
        XCTAssertEqual(model.face.eyebrow, "Maintenant, encore 48 min"); XCTAssertNil(model.face.step, "a blank step is no step")
        model.slotHours = DateInterval(start: Self.at(16), end: Self.at(17)); model.dayAction?.time = "16:00"
        XCTAssertEqual(model.face.eyebrow, "Ensuite, à 16:00")
        model.slotHours = nil; model.dayAction?.time = nil
        XCTAssertEqual(model.face.eyebrow, "À suivre")
        model.dayAction = .init(itemID: nil, slotID: UUID(), title: "Trier", nextAction: nil, time: nil, active: false)
        XCTAssertEqual(model.face.button, "Commencer")
        model.dayAction?.active = true
        XCTAssertEqual(model.face.button, "C’est fait")
        model.dayAction = nil; model.dayPlanEvening = true
        XCTAssertEqual(model.face.act, .start, "no plan today: no recap")
        model.dayPlanSummary = DayPlanSummary(nextTime: nil, nextTitle: nil, done: 1, total: 1)
        XCTAssertEqual(model.face.act, .recap)
        XCTAssertEqual(model.face.title, "C’est fini pour aujourd’hui.", "no figure before the day is known")
        model.concentrationEnabled = false
        XCTAssertEqual(model.face.act, .modules)
    }

    /// What is blocked is said as soon as the panel opens; its buttons stay in « Aujourd’hui ».
    @MainActor func testTheMainRoomSaysWhatIsBlocked() {
        let model = model()
        func item(_ name: String, until end: Date?, blocks: Bool = true) -> MenuBarPanelModel.LiveItem {
            .init(id: name, title: "Bloque \(name)", detail: "En cours", lock: .locked, stop: .none, blocks: blocks, end: end)
        }
        XCTAssertNil(model.blocksNow)
        model.live = [item("Écran rouge", until: Self.at(22), blocks: false)]
        XCTAssertNil(model.blocksNow, "A red screen or a watch blocks nothing")
        model.live.append(item("Actualités", until: Self.at(15)))
        XCTAssertEqual(model.blocksNow?.title, "Bloque Actualités"); XCTAssertEqual(model.blocksNow?.detail, "En cours")
        model.live.append(item("Jeux", until: Self.at(18)))
        XCTAssertEqual(model.blocksNow?.title, "2 blocages en cours")
        XCTAssertEqual(model.blocksNow?.detail, "Jusqu’à \(BlockingFormat.endTime(Self.at(18))) au plus tard")
        model.live.append(item("Vidéo", until: nil))
        XCTAssertEqual(model.blocksNow?.detail, "Voir jusqu’à quand", "One has no sure hour: none is said")
    }

    @MainActor func testTheSessionSaysUntilWhen() {
        let model = model()
        var run = MenuBarPanelModel.FocusRun(phaseTitle: "Concentration", remaining: 48 * 60, elapsed: 0, isPaused: false)
        XCTAssertEqual(model.eyebrow(of: run), "En séance jusqu’à \(GoalongUIFormat.time(Self.at(15)))"); XCTAssertNil(model.cycleLine(of: run))
        run.cycle = 2; run.cycles = 4; run.nextBreak = Self.at(14, 30)
        XCTAssertEqual(model.eyebrow(of: run), "En séance")
        XCTAssertEqual(model.cycleLine(of: run), "Cycle 2 sur 4, repos à \(GoalongUIFormat.time(Self.at(14, 30)))")
        run.cycle = 4
        XCTAssertEqual(model.cycleLine(of: run), "Cycle 4 sur 4, fin à \(GoalongUIFormat.time(Self.at(14, 30)))")
        run.lockedUntil = Self.at(18)
        XCTAssertEqual(model.eyebrow(of: run), "En séance jusqu’à \(GoalongUIFormat.time(Self.at(18)))")
    }

    @MainActor func testTheCalmLineKeepsEveryState() {
        let model = model()
        XCTAssertNil(model.calm)
        model.updateReady = "0.7.0"
        XCTAssertEqual(model.calm?.act, .update)
        model.tracking = .paused(since: nil)
        XCTAssertEqual(model.calm?.button, "Reprendre"); XCTAssertEqual(model.face.eyebrow, "L’enregistrement est suspendu")
        model.globalPaused = true
        XCTAssertEqual(model.calm?.title, "Tout est suspendu"); XCTAssertEqual(model.calm?.act, .togglePause)
        model.globalPaused = false; model.tracking = .attention("Autorisation requise"); model.attentionFix = .permissions
        XCTAssertEqual(model.calm?.kind, .access); XCTAssertEqual(model.calm?.act, .fix(.permissions))
        model.attentionFix = nil
        XCTAssertNil(model.calm?.button, "nothing to repair: no button"); XCTAssertEqual(model.calm?.title, "Autorisation requise")
        XCTAssertNil(model.inboxLine)
        model.waitingProcessCount = 2; model.reviewProcessCount = 1
        XCTAssertEqual(model.inboxLine, "2 questions · 1 à relire")
    }

    @MainActor func testEscapeGoesBackOneStepThenClosesThePanel() {
        let model = model()
        XCTAssertFalse(model.stepBack(), "the main room: Esc closes the panel")
        model.show(.sounds); model.menuOpen = true
        XCTAssertTrue(model.stepBack()); XCTAssertFalse(model.menuOpen); XCTAssertEqual(model.room, .sounds)
        XCTAssertTrue(model.stepBack()); XCTAssertEqual(model.room, .main); XCTAssertEqual(model.turn, -14)
        model.show(.today); model.resetRooms()
        XCTAssertEqual(model.room, .main); XCTAssertEqual(model.turn, 0, "the panel opens without motion")
        model.room = .today; GoalongNewInterface.currentOverride = false
        XCTAssertFalse(model.stepBack(), "the former panel closes at once")
    }

    @MainActor func testTheEscapeKeyAsksThePanelFirst() throws {
        var handlers: [(NSEvent) -> NSEvent?] = [], closes = 0
        let model = model()
        let hooks = MenuBarPanelDismissal.Hooks(
            addGlobalMonitor: { _, _ in 1 }, addLocalMonitor: { _, handler in handlers.append(handler); return 2 }, removeMonitor: { _ in },
            isInsidePanel: { _ in true }, consumeEscape: { model.stepBack() }, activate: {}, frontIsFullScreen: { _ in false }, frontmostOther: { nil })
        let dismissal = MenuBarPanelDismissal(hooks: hooks) { closes += 1 }
        let escape = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                                    characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
        dismissal.begin(); model.show(.sounds)
        for handler in handlers { XCTAssertNil(handler(escape)) }
        XCTAssertEqual(closes, 0); XCTAssertEqual(model.room, .main)
        for handler in handlers { XCTAssertNil(handler(escape)) }
        XCTAssertEqual(closes, 1)
        dismissal.end()
    }

    @MainActor func testTheWidthFollowsTheInterface() {
        XCTAssertEqual(MenuBarPanelView.width, 392)
        GoalongNewInterface.currentOverride = nil
        XCTAssertEqual(MenuBarPanelView.width, 340)
    }

    @MainActor func testPreviousSoundStaysInItsKindAndOnThisMac() {
        var played: [String] = []
        let model = model { played.append($0.id) }
        model.ambianceSources = [source("a", .focus), source("b", .focus, false), source("c", .focus), source("d", .relax)]
        model.ambianceCurrent = model.ambianceSources[2]
        XCTAssertTrue(model.canSkipSound)
        XCTAssertEqual(MenuBarPanelModel.previousSource(in: model.ambianceSources, before: model.ambianceCurrent)?.id, "a")
        XCTAssertEqual(MenuBarPanelModel.previousSource(in: model.ambianceSources, before: model.ambianceSources[0])?.id, "c")
        model.ambianceCurrent = model.ambianceSources[3]
        XCTAssertFalse(model.canSkipSound, "alone in its kind")
    }

    // MARK: Light

    @MainActor func testTheRedLampNeverTurnsAProtectedRangeOff() {
        let red = GalleryRedScreen(RedScreenState(on: true, intensity: 0.8)), model = model(red: red)
        model.setLamp(.red, 0)
        XCTAssertFalse(red.redScreen.on)
        model.setLamp(.red, 0.5)
        XCTAssertTrue(red.redScreen.on); XCTAssertEqual(red.redScreen.intensity, 0.5)
        let held = GalleryRedScreen(RedScreenState(on: true, intensity: 0.8, isProtected: true)), other = self.model(red: held)
        other.setLamp(.red, 0)
        XCTAssertTrue(held.redScreen.on, "off is never asked: the engine keeps its floor")
        other.light = GalleryLamps(); other.refreshLight()
        XCTAssertFalse(other.lightIsChanged)
        other.toggleEveningLight(); other.toggleEveningLight()
        XCTAssertTrue(held.redScreen.on)
    }

    @MainActor func testEveningLightAndBack() {
        let red = GalleryRedScreen(RedScreenState()), lamps = GalleryLamps(), model = model(red: red)
        model.light = lamps; model.refreshLight()
        model.toggleEveningLight()
        XCTAssertEqual(lamps.lamps.screen.level, 0.7); XCTAssertEqual(lamps.lamps.keys.level, 0.1); XCTAssertTrue(red.redScreen.on)
        XCTAssertTrue(model.lightIsChanged)
        lamps.lamps.screen.enabled = false; model.refreshLight()
        model.toggleEveningLight()
        XCTAssertEqual(lamps.lamps.screen.level, 0.7, "a held limit does not move"); XCTAssertEqual(lamps.lamps.keys, MenuBarLamp()); XCTAssertFalse(red.redScreen.on)
    }

    /// The real adapter on fake screens: the same calls as the page « Écran », and never a protected level.
    @MainActor private func braise(protected: Bool = false) throws -> BraiseController {
        let root = URL(fileURLWithPath: "/private/tmp/menubar-lamps-" + UUID().uuidString), now = Self.now
        let controller = try BraiseController(store: BraiseStore(directory: root, legacySettings: root.appendingPathComponent("missing")),
                                              gamma: BraiseTestGamma(), runsTimers: false, clock: { now }, brightness: FakeBrightness(),
                                              hasPassword: { true }, verifyPassword: { _ in .wrong(remaining: 3) })
        cleanups.append { MainActor.assumeIsolated { controller.shutdown() }; try? FileManager.default.removeItem(at: root) }
        for range in controller.ranges.program.ranges { try controller.deleteRange(range.id) }
        if protected {
            try controller.saveRange(BlockProgramRange(weekdays: Set(1...7), startMinute: 0, endMinute: 1_440, lock: .password), intensity: 0.8, brightness: .some(0.4))
        }
        return controller
    }

    @MainActor func testTheScreenLampSetsAndRemovesTheLimitOfThePage() throws {
        let controller = try braise(), defaults = defaults()
        let light = MenuBarLight(braise: { controller }, prepare: { controller }, defaults: defaults, keyboardAvailable: { true })
        XCTAssertEqual(light.lamps.screen, MenuBarLamp())
        light.setScreen(0.7)
        XCTAssertEqual(controller.brightnessLock?.level ?? 0, 0.7, accuracy: 0.001); XCTAssertTrue(light.lamps.screen.limited)
        light.setScreen(1)
        XCTAssertNil(controller.brightnessLock); XCTAssertEqual(defaults.double(forKey: ScreenPageContent.brightnessLevelKey), 0.7, accuracy: 0.001)
        let started = MenuBarLight(braise: { nil }, prepare: { XCTFail("reading starts no engine"); return nil }, defaults: defaults, keyboardAvailable: { nil })
        _ = started.lamps; started.setScreen(1)
    }

    @MainActor func testAProtectedScreenLevelNeverMovesFromThePanel() throws {
        let controller = try braise(protected: true)
        let light = MenuBarLight(braise: { controller }, prepare: { controller }, defaults: defaults(), keyboardAvailable: { true })
        let before = controller.brightnessLock, target = light.lamps.screen
        XCTAssertFalse(target.enabled); XCTAssertEqual(target.level, 0.4, accuracy: 0.001)
        light.setScreen(1); light.setScreen(0.9)
        XCTAssertEqual(controller.brightnessLock, before); XCTAssertEqual(light.lamps.screen, target)
    }

    @MainActor func testTheKeyboardLampWritesTheSettingOfThePage() {
        let defaults = defaults(), light = MenuBarLight(braise: { nil }, prepare: { nil }, defaults: defaults, keyboardAvailable: { true })
        light.setKeys(0.4)
        let limit = KeyboardBacklightLimit(defaults: defaults)
        XCTAssertTrue(limit.enabled); XCTAssertEqual(limit.maximum, 0.1, accuracy: 0.0001); XCTAssertEqual(light.lamps.keys.level, 0.4, accuracy: 0.001)
        light.setKeys(1)
        XCTAssertFalse(KeyboardBacklightLimit(defaults: defaults).enabled); XCTAssertEqual(light.lamps.keys, MenuBarLamp())
        defaults.set(true, forKey: KeyboardBacklightLimit.scheduledKey); defaults.set(true, forKey: KeyboardBacklightLimit.enabledKey)
        light.setKeys(1)
        XCTAssertTrue(KeyboardBacklightLimit(defaults: defaults).enabled, "a limit with hours is changed in the page")
        let none = MenuBarLight(braise: { nil }, prepare: { nil }, defaults: defaults, keyboardAvailable: { false })
        XCTAssertFalse(none.lamps.keys.enabled)
    }
}
#endif
