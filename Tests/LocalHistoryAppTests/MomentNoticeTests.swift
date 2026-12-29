#if os(macOS)
import AppKit
import Darwin
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// T-portage K1: the banner at the hour of a routine or of questions. A throwaway folder, a clock given by the test,
/// and a presenter that shows nothing.
@MainActor final class MomentNoticeTests: XCTestCase {
    private final class Screen: MomentNoticePresenting {
        var shown: [(title: String, canWait: Bool)] = []
        var act: ((MomentNoticeAnswer) -> Void)?
        func show(_ notice: MomentNotice, canWait: Bool, act: @escaping (MomentNoticeAnswer) -> Void) { shown.append((notice.title, canWait)); self.act = act }
        func close() { act = nil }
    }
    private var directory: URL!
    private let friday = HabitDay(key: "2026-10-23")!
    private var now = Date()
    private var held = false
    private var started: [MomentNotice.What] = []
    private var routines = RoutineBook()
    private var checkin: CheckinBook?
    private var lastSlot: Int?
    private var lists: [BlockList] = []
    private var zone = TimeZone(identifier: "Europe/Paris")!
    private var calendar: Calendar { var value = Calendar(identifier: .gregorian); value.timeZone = zone; return value }

    override func setUpWithError() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("notices-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let real = try XCTUnwrap(realpath(base.path, nil)); defer { free(real) }
        directory = URL(fileURLWithPath: String(cString: real)).appendingPathComponent("Habits")
    }
    override func tearDown() { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }

    private func at(_ hour: Int, _ minute: Int = 0, day: HabitDay? = nil) -> Date { MomentNoticeRules.date(day ?? friday, hour * 60 + minute, calendar) }
    private func center(_ screen: Screen) -> MomentNoticeCenter {
        let value = MomentNoticeCenter(store: .init(directory: directory, name: "notices"), clock: { self.now }, calendar: { self.calendar }, presenter: screen,
                                       isOn: { true }, isHeld: { self.held }) { now, opened in
            MomentNoticeRules.all(at: now, calendar: self.calendar, routines: RoutineRules(book: self.routines, today: HabitDay(now, calendar: self.calendar), minute: 0),
                                  checkin: self.checkin, opened: opened) { _ in self.lastSlot }
                + ClosingNotices.all(self.lists, at: now, calendar: self.calendar)
        }
        value.onStart = { self.started.append($0) }
        return value
    }
    private func routine(_ name: String, _ minute: Int, start: Routine.Start = .time, days: [Int] = Habit.everyDay, kind: Routine.Step.Kind = .own) -> Routine {
        Routine(name: name, minute: minute, start: start, days: days, steps: [.init(name: "A", seconds: 60), .init(name: "B", seconds: 60, kind: kind)], created: friday - 200)
    }
    /// Looks at each of these moments.
    private func look(_ center: MomentNoticeCenter, _ dates: Date...) { for date in dates { now = date; center.look() } }

    func testItIsSaidAtItsHourThenOnceMoreFifteenMinutesLater() {
        routines.routines = [routine("Matin", 420)]
        let screen = Screen(), center = center(screen)
        look(center, at(6, 59)); XCTAssertTrue(screen.shown.isEmpty)
        look(center, at(7)); XCTAssertEqual(screen.shown.map(\.title), ["Routine du matin"]); XCTAssertTrue(screen.shown[0].canWait)
        now = at(7, 2); screen.act?(.later)
        look(center, at(7, 16)); XCTAssertEqual(screen.shown.count, 1)
        look(center, at(7, 17)); XCTAssertEqual(screen.shown.count, 2); XCTAssertFalse(screen.shown[1].canWait, "never a third time")
        screen.act?(.later)
        look(center, at(7, 33), at(7, 59)); XCTAssertEqual(screen.shown.count, 2)
        look(center, at(7, 0, day: friday + 1)); XCTAssertEqual(screen.shown.count, 3, "each day has its own")
    }
    func testLeavingByItselfIsTheEnd() {
        routines.routines = [routine("Matin", 420)]
        let screen = Screen(), center = center(screen)
        look(center, at(7)); screen.act?(.gone); look(center, at(7, 15), at(7, 40))
        XCTAssertEqual(screen.shown.count, 1)
    }
    func testStartingClosesItsDay() {
        let morning = routine("Matin", 420)
        routines.routines = [morning]
        let screen = Screen(), center = center(screen)
        look(center, at(7)); screen.act?(.start); XCTAssertEqual(started, [.routine(morning.id)])
        look(center, at(7, 20)); XCTAssertEqual(screen.shown.count, 1)
        center.began(.routine(morning.id), day: friday + 1)
        look(center, at(7, 0, day: friday + 1)); XCTAssertEqual(screen.shown.count, 1, "started before its hour")
    }
    func testNothingWhenDoneInProgressPausedOrNotThatDay() {
        let done = routine("Fait", 420), live = routine("En cours", 430), other = routine("Lundi", 440, days: [1]), empty = Routine(name: "Vide", minute: 450, days: Habit.everyDay, steps: [], created: friday - 9)
        routines = RoutineBook(routines: [done, live, other, empty], place: RoutinePlace(routineID: live.id, day: friday, minute: 420, spent: 0, results: []))
        routines.record(RoutineRun(day: friday, minute: 400, seconds: 60, steps: done.steps.map { .init(id: $0.id, name: $0.name, by: .you) }, total: 2), of: done.id)
        checkin = CheckinBook(paused: [.morning])
        let screen = Screen(), center = center(screen)
        look(center, at(6, 50), at(7), at(7, 10), at(7, 20), at(7, 30), at(8))
        XCTAssertTrue(screen.shown.isEmpty)
    }
    func testNeverLate() {
        routines.routines = [routine("Matin", 420)]
        let screen = Screen(), late = center(screen)
        look(late, at(8)); XCTAssertTrue(screen.shown.isEmpty, "one hour is too late")
        look(late, at(6, 0, day: friday + 1), at(7, 40, day: friday + 1)); XCTAssertEqual(screen.shown.count, 1, "asleep less than one hour")
        XCTAssertTrue(screen.shown[0].canWait); screen.act?(.gone)
        look(late, at(6, 0, day: friday + 2), at(7, 50, day: friday + 2)); XCTAssertEqual(screen.shown.map(\.canWait), [true, false], "no « Plus tard » past its hour")
    }
    func testAnHourChosenOnceItIsPastSaysNothing() {
        let screen = Screen(), center = center(screen)
        look(center, at(7, 10)); routines.routines = [routine("Matin", 420)]
        look(center, at(7, 11), at(7, 40)); XCTAssertTrue(screen.shown.isEmpty)
        let evening = routine("Soir", 1_320); routines.routines = [evening]
        XCTAssertTrue(center.set(evening.id.uuidString, notifies: false))
        look(center, at(22), at(22, 5)); center.set(evening.id.uuidString, notifies: true)
        look(center, at(22, 6)); XCTAssertTrue(screen.shown.isEmpty, "turned on after the hour")
        look(center, at(22, 0, day: friday + 1)); XCTAssertEqual(screen.shown.count, 1)
    }
    func testItWaitsForTheEndOfASessionAndNeverComesOverOne() {
        routines.routines = [routine("Matin", 420)]
        let screen = Screen(), center = center(screen)
        held = true; look(center, at(7), at(7, 30)); XCTAssertTrue(screen.shown.isEmpty)
        held = false; look(center, at(7, 31)); XCTAssertEqual(screen.shown.count, 1)
        held = true; look(center, at(7, 32)); XCTAssertNil(center.showing); XCTAssertNil(screen.act)
        held = false; look(center, at(7, 40)); XCTAssertEqual(screen.shown.count, 1)
        held = true; look(center, at(6, 59, day: friday + 1)); held = false
        look(center, at(8, 1, day: friday + 1)); XCTAssertEqual(screen.shown.count, 1, "the session was too long")
    }
    func testOneBannerForTheSameMinuteTheRoutineFirst() {
        routines.routines = [routine("Après le lever", 480)]; checkin = CheckinBook()
        let screen = Screen(), center = center(screen)
        look(center, at(7, 59), at(8)); XCTAssertEqual(screen.shown.map(\.title), ["Après le lever"])
        screen.act?(.gone); look(center, at(8, 1), at(8, 30)); XCTAssertEqual(screen.shown.count, 1)
    }
    func testTheQuestionsOfTheDay() {
        checkin = CheckinBook(); lastSlot = 17 * 60
        let screen = Screen(), center = center(screen)
        look(center, at(7), at(8)); screen.act?(.start); XCTAssertEqual(started, [.questions(.morning)])
        look(center, at(16, 59)); XCTAssertEqual(screen.shown.count, 1)
        look(center, at(17)); XCTAssertEqual(screen.shown.last?.title, "Questions du soir", "after the last slot"); screen.act?(.gone)
        lastSlot = 23 * 60 + 30; look(center, at(18, 30)); XCTAssertEqual(screen.shown.count, 2, "the plan moved: still one")
        routines.routines = [routine("Soir", 1_320, kind: .evening)]
        look(center, at(18, 0, day: friday + 1), at(18, 30, day: friday + 1)); XCTAssertEqual(screen.shown.count, 2, "the routine asks them")
    }

    // MARK: The Mac opens

    func testTheFirstUnlockAfterFive() {
        routines.routines = [routine("Lever", 420, start: .wake)]
        let screen = Screen(), center = center(screen)
        now = at(4, 30); center.opens(); center.locks(); XCTAssertTrue(screen.shown.isEmpty)
        look(center, at(7)); XCTAssertTrue(screen.shown.isEmpty, "locked")
        now = at(7, 40); center.opens(); XCTAssertEqual(screen.shown.count, 1); screen.act?(.gone)
        center.locks(); now = at(7, 50); center.opens(); XCTAssertEqual(screen.shown.count, 1, "the first one only")
        now = at(15, 0, day: friday + 1); center.opens(); XCTAssertEqual(screen.shown.count, 1, "the morning is over")
    }
    func testGoalongOpenedLateSaysNothing() {
        routines.routines = [routine("Lever", 420, start: .mac)]
        let screen = Screen(), first = center(screen)
        now = at(9); first.opens(isLaunch: true, boot: at(3, 0, day: friday - 4)); first.locks()
        now = at(9, 30); first.opens(); XCTAssertTrue(screen.shown.isEmpty, "the day had begun before Goalong")
        now = at(9, 0, day: friday + 1); center(screen).opens(isLaunch: true, boot: at(8, 58, day: friday + 1)); XCTAssertEqual(screen.shown.count, 1, "the Mac just started")
    }

    // MARK: Before a block

    /// Every day, from this hour to 07:00.
    private func night(_ start: Int, warn: Int?, end: Int = 420, lock: BlockLock? = nil, days: Set<Int> = Set(1...7)) -> BlockProgramRange {
        var range = BlockProgramRange(weekdays: days, startMinute: start, endMinute: end, lock: lock); range.warnMinutes = warn; return range
    }
    private func list(_ name: String, _ ranges: [BlockProgramRange], mode: BlockList.Mode = .block, quota: Int? = nil, action: BlockList.Action? = nil) -> BlockList {
        BlockList(name: name, mode: mode, sites: [BlockSiteRule(pattern: "example.com")], program: BlockProgram(ranges: ranges), quotaMinutesPerDay: quota, action: action)
    }

    func testABlockIsSaidOnceBeforeItsHourWithOKOnly() {
        lists = [list("Tout", [night(0, warn: 60)], mode: .allowOnly)]
        let screen = Screen(), center = center(screen)
        look(center, at(22, 59)); XCTAssertTrue(screen.shown.isEmpty)
        look(center, at(23)); XCTAssertEqual(screen.shown.map(\.title), ["Dans 1 h, le Mac se ferme"]); XCTAssertFalse(screen.shown[0].canWait, "never put off")
        screen.act?(.gone); look(center, at(23, 15), at(23, 59), at(0, 0, day: friday + 1), at(0, 30, day: friday + 1)); XCTAssertEqual(screen.shown.count, 1)
        look(center, at(23, 0, day: friday + 1)); XCTAssertEqual(screen.shown.count, 2, "each evening has its own")
        XCTAssertTrue(started.isEmpty)
    }
    func testSeenLateItSaysTheTimeLeftAndNothingOnceItHasBegun() {
        lists = [list("Tout", [night(0, warn: 60)], mode: .allowOnly)]
        let screen = Screen(), first = center(screen)
        look(first, at(22)); look(first, at(23, 40)); XCTAssertEqual(screen.shown.map(\.title), ["Dans 20 min, le Mac se ferme"]); screen.act?(.gone)
        look(first, at(0, 1, day: friday + 2)); XCTAssertEqual(screen.shown.count, 1, "it has begun")
    }
    func testWhatCloses() {
        func titles() -> [String] { ClosingNotices.all(lists, at: at(22, 45), calendar: calendar).map(\.title).sorted() }
        let set = night(1_380, warn: 15)
        lists = [list("Réseaux", [set])]; XCTAssertEqual(titles(), ["Dans 15 min, « Réseaux » se ferme"])
        lists.append(list("Vidéos", [night(1_380, warn: 15)])); XCTAssertEqual(titles(), ["Dans 15 min, 2 listes se ferment"], "one banner for one hour")
        lists.append(list("Tout", [night(1_380, warn: 15)], mode: .allowOnly)); XCTAssertEqual(titles(), ["Dans 15 min, le Mac se ferme"])
        lists = [list("Jeux", [set], action: .slowDown)]; XCTAssertEqual(titles(), ["Dans 15 min, « Jeux » commence"])
        lists = [list("Jeux", [set], quota: 45)]; XCTAssertEqual(titles(), ["Dans 15 min, « Jeux » commence"])
        lists = [list("Réseaux", [night(1_380, warn: nil)])]; XCTAssertTrue(titles().isEmpty, "off by default")
        lists = [list("Réseaux", [night(1_380, warn: 7)])]; XCTAssertTrue(titles().isEmpty, "a value it does not know")
        lists = [list("Réseaux", [night(1_380, warn: 15), night(1_200, warn: nil, end: 1_380)])]; XCTAssertTrue(titles().isEmpty, "already closed until then")
    }
    func testABlockGoesFirstAndReplacesNothing() {
        lists = [list("Tout", [night(1_380, warn: 60)], mode: .allowOnly)]; routines.routines = [routine("Matin", 1_320)]
        let screen = Screen(), center = center(screen)
        look(center, at(21, 59), at(22)); XCTAssertEqual(screen.shown.map(\.title), ["Dans 1 h, le Mac se ferme"])
        now = at(22, 1); screen.act?(.gone); look(center, at(22, 2)); XCTAssertEqual(screen.shown.count, 2); XCTAssertEqual(screen.shown.last?.title, "Routine du matin")
    }
    /// The engine never reads it, and a file without it keeps its bytes.
    func testTheFileOfTheBlocksIsTheSameWithoutAWarning() throws {
        let json = #"{"endMinute":420,"id":"00000000-0000-0000-0000-0000000000A1","lock":"password","startMinute":1380,"weekdays":[5]}"#
        let old = try JSONDecoder().decode(BlockProgramRange.self, from: Data(json.utf8)), encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        XCTAssertNil(old.warnMinutes); XCTAssertEqual(String(decoding: try encoder.encode(old), as: UTF8.self), json)

        let folder = directory.deletingLastPathComponent().appendingPathComponent("Blocking"), store = BlockingStore(directory: folder), file = folder.appendingPathComponent("blocking.json")
        var plain = old; plain.lock = nil
        let one = list("Réseaux", [plain]), document = BlockingDocument(lists: [one])
        _ = try store.save(document, now: at(12))
        let before = try Data(contentsOf: file)
        XCTAssertFalse(String(decoding: before, as: UTF8.self).contains("warnMinutes"))
        _ = try store.save(try store.load(), now: at(12)); XCTAssertEqual(try Data(contentsOf: file), before)

        let rule = try XCTUnwrap(BlockRules.rules(.init(lists: [one], red: nil, runningRanges: [], stoppedRanges: [], redWindows: [:], hasPassword: true, now: at(12), calendar: calendar)).first)
        var draft = BlockRuleDraft(rule)
        XCTAssertNil(draft.warnMinutes); XCTAssertTrue(BlockRulePlan.writes(draft, replacing: rule, lists: [one], red: nil).isEmpty)
        draft.warnMinutes = 60
        let warned = try XCTUnwrap(BlockRulePlan.writes(draft, replacing: rule, lists: [one], red: nil).lists.first)
        var expected = one; expected.program.ranges[0].warnMinutes = 60; XCTAssertEqual(warned, expected, "nothing else moves")
        for (from, to) in [(one, warned), (warned, one)] { XCTAssertNil(BlockingController.programWeakening(from.program, to.program, effectiveLock: { $0 }), "the block is the same") }
        let hours = [warned, one].map { BlockingSchedule.windows(of: $0.program, at: at(23, 30), calendar: calendar).map { [$0.start, $0.end] } }
        XCTAssertEqual(hours[0], hours[1])
    }

    // MARK: The clock

    func testTheClockChangesNeverSayItTwice() throws {
        // Paris, 25 October 2026: 02:30 comes twice. 28 March 2027: it does not come.
        routines.routines = [routine("Nuit", 150)]
        let screen = Screen(), center = center(screen), back = HabitDay(key: "2026-10-25")!, ahead = HabitDay(key: "2027-03-28")!
        let first = at(2, 30, day: back)
        look(center, first.addingTimeInterval(-60), first); screen.act?(.gone)
        look(center, first.addingTimeInterval(3_600), first.addingTimeInterval(3_660)); XCTAssertEqual(screen.shown.count, 1)
        let jumped = at(2, 30, day: ahead)
        XCTAssertEqual(calendar.component(.hour, from: jumped), 3)
        look(center, jumped.addingTimeInterval(-60), jumped); XCTAssertEqual(screen.shown.count, 2); screen.act?(.gone)
        // The clock is set back, then the Mac changes country.
        look(center, jumped.addingTimeInterval(-600), jumped, jumped.addingTimeInterval(30)); XCTAssertEqual(screen.shown.count, 2)
        zone = TimeZone(identifier: "America/New_York")!
        look(center, at(2, 29, day: ahead), at(2, 30, day: ahead)); XCTAssertEqual(screen.shown.count, 2)
    }
    func testMidnightBelongsToTheEvening() {
        routines.routines = [routine("Soir", 1_430)]
        let screen = Screen(), center = center(screen)
        held = true; look(center, at(23, 50)); held = false
        look(center, at(0, 10, day: friday + 1)); XCTAssertEqual(screen.shown.count, 1)
        now = at(0, 12, day: friday + 1); screen.act?(.later)
        look(center, at(0, 27, day: friday + 1)); XCTAssertEqual(screen.shown.count, 2)
        look(center, at(0, 49, day: friday + 1), at(0, 51, day: friday + 1)); XCTAssertEqual(screen.shown.count, 2)
    }

    // MARK: The file

    func testAnotherStartOfGoalongDoesNotSayItAgain() {
        routines.routines = [routine("Matin", 420)]
        let screen = Screen()
        look(center(screen), at(7)); look(center(screen), at(7, 5)); XCTAssertEqual(screen.shown.count, 1)
    }
    func testNothingIsShownThatCannotBeWritten() throws {
        routines.routines = [routine("Matin", 420)]
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let file = directory.appendingPathComponent("notices.json"), newer = Data("{\"version\":9}".utf8)
        try newer.write(to: file); chmod(file.path, 0o600)
        let screen = Screen(), center = center(screen)
        look(center, at(7)); XCTAssertTrue(screen.shown.isEmpty); XCTAssertFalse(center.set("morning", notifies: false))
        XCTAssertEqual(try Data(contentsOf: file), newer)
    }
    /// The setting and the log have their own file: what an older Goalong reads and writes does not move.
    func testTheRoutinesAndTheAnswersKeepTheirFiles() throws {
        let store = PageFileStore<RoutineBook>(directory: directory, name: "routines"), morning = routine("Matin", 420)
        try store.save(RoutineBook(routines: [morning]))
        let file = directory.appendingPathComponent("routines.json"), before = try Data(contentsOf: file)
        routines.routines = [morning]
        let screen = Screen(), center = center(screen)
        look(center, at(7)); center.set(morning.id.uuidString, notifies: false)
        XCTAssertEqual(try Data(contentsOf: file), before); XCTAssertEqual(try store.load().book.routines, [morning])
    }

    /// The real panel, never put on screen: no keyboard, no activation, under the screens of Blocage.
    func testThePanelNeverTakesTheKeyboard() {
        let notice = MomentNotice(what: .questions(.morning), day: friday, due: at(8), title: "Questions du matin", detail: "3 questions")
        let panel = MomentNoticePanel.make(notice, canWait: true) { _ in }
        XCTAssertFalse(panel.canBecomeKey); XCTAssertFalse(panel.canBecomeMain); XCTAssertFalse(panel.isVisible)
        XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel)); XCTAssertEqual(panel.contentView?.acceptsFirstMouse(for: nil), true)
        XCTAssertLessThan(panel.level.rawValue, NSWindow.Level.mainMenu.rawValue - 1); XCTAssertLessThanOrEqual(panel.level.rawValue, NSWindow.Level.floating.rawValue)
        panel.close()
    }
}
#endif
