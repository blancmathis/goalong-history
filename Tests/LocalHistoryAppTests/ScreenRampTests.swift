#if os(macOS)
import BraiseCore
import Foundation
import XCTest
@testable import LocalHistoryApp

/// « Petit à petit » (T-portage T1). Fake screens and a fake gamma only: no test reads or changes this Mac's screen.
@MainActor final class ScreenRampTests: XCTestCase {
    private final class Clocks {
        var now: Date; var up: TimeInterval = 10_000; var boot = "boot-1"
        init(_ now: Date) { self.now = now }
        func pass(_ seconds: TimeInterval) { now = now.addingTimeInterval(seconds); up += seconds }
    }
    private var paris: Calendar {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "Europe/Paris")!; return calendar
    }
    /// The rule's length in the tests, 21:30 to 07:00.
    private let start = 21 * 60 + 30, end = 7 * 60
    private func utc(_ text: String) -> Date { ISO8601DateFormatter().date(from: text + ":00Z")! }
    /// Wednesday 2026-11-04, 21:30 in Paris.
    private var evening: Date { utc("2026-11-04T20:30") }

    private func root() throws -> URL {
        let url = URL(fileURLWithPath: "/private/tmp/goalong-ramp-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }; return url
    }
    private func store(_ root: URL) -> BraiseStore {
        BraiseStore(directory: root.appendingPathComponent("Braise", isDirectory: true), legacySettings: root.appendingPathComponent("missing"))
    }
    private func controller(_ clocks: Clocks, screens: FakeBrightness = FakeBrightness(), root: URL? = nil, keepsRanges: Bool = false) throws -> BraiseController {
        let c = try BraiseController(store: store(root ?? self.root()), gamma: BraiseTestGamma(), runsTimers: false, clock: { clocks.now }, calendar: paris,
                                     continuous: { clocks.up }, boot: { clocks.boot }, brightness: screens, limitsBrightness: { true },
                                     hasPassword: { true }, verifyPassword: { $0 == "ok" ? .ok : .wrong(remaining: 3) })
        c.stopGrant = RuleStopGrant(uptime: { 1_000 }, verifyPassword: { $0 == "ok" ? .ok : .wrong(remaining: 3) })
        if !keepsRanges { for range in c.ranges.program.ranges { try c.deleteRange(range.id) } }
        addTeardownBlock { @MainActor in c.shutdown() }
        return c
    }
    private func range(_ lock: BlockLock = .free, from start: Int? = nil, days: Set<Int> = Set(1...7)) -> BlockProgramRange {
        BlockProgramRange(weekdays: days, startMinute: start ?? self.start, endMinute: end, lock: lock)
    }
    /// Red at 80 %, light at 40 %.
    private func write(_ range: BlockProgramRange, _ ramp: ScreenRamp?) -> BraiseController.RangeWrite {
        .init(range: range, intensity: 0.8, brightness: .some(0.4), ramp: .some(ramp))
    }
    private func ramp(_ start: Int = 0, _ end: Int = 90, _ pace: ScreenPace = .steady) -> ScreenRamp {
        ScreenRamp(light: .init(start: start, end: end), red: .init(start: start, end: end), pace: pace)
    }
    private func step(_ c: BraiseController, _ clocks: Clocks, _ seconds: TimeInterval) { clocks.pass(seconds); c.evaluate(); c.enforceBrightnessNow() }
    /// Goalong looks every five minutes until then, and at that moment.
    private func run(_ c: BraiseController, _ clocks: Clocks, to date: Date) {
        while clocks.now < date { step(c, clocks, min(300, date.timeIntervalSince(clocks.now))) }
    }
    private func level(_ screens: FakeBrightness) -> Double { screens.brightness(of: 1) ?? -1 }

    // MARK: Curves

    func testThePacesStartAtZeroEndAtOneAndNeverGoBack() {
        for pace in ScreenPace.allCases {
            XCTAssertEqual(pace.eased(-1), 0); XCTAssertEqual(pace.eased(0), 0); XCTAssertEqual(pace.eased(1), 1); XCTAssertEqual(pace.eased(4), 1)
            for step in 0..<200 {
                let t = Double(step) / 200
                XCTAssertLessThan(pace.eased(t), pace.eased(t + 0.005))
                XCTAssertEqual(pace.time(for: pace.eased(t)), t, accuracy: 0.000_001)
            }
        }
        for step in 1..<200 {
            let t = Double(step) / 200
            XCTAssertLessThan(ScreenPace.soft.eased(t), ScreenPace.steady.eased(t)); XCTAssertLessThan(ScreenPace.steady.eased(t), ScreenPace.fast.eased(t))
        }
    }

    /// The level of each instant: the bounds, small steps, one way only, and never looser than the curve itself.
    func testTheInstantIsNeverLooserThanTheCurve() {
        for pace in ScreenPace.allCases {
            let run = ramp(0, 90, pace).run(of: range(), start: evening, end: utc("2026-11-05T06:00"), calendar: paris)
            XCTAssertEqual(run.red(full: 0.8, at: evening.addingTimeInterval(-60)), 0); XCTAssertNil(run.light(base: 0.8, full: 0.4, at: evening.addingTimeInterval(-1)))
            XCTAssertEqual(run.red(full: 0.8, at: evening), 0); XCTAssertEqual(run.light(base: 0.8, full: 0.4, at: evening) ?? -1, 0.8, accuracy: 0.000_1, "no jump at the start")
            XCTAssertEqual(run.red(full: 0.8, at: run.redEnd), 0.8); XCTAssertEqual(run.light(base: 0.8, full: 0.4, at: run.lightEnd), 0.4)
            var red = 0.0, light = 0.8
            for second in stride(from: 0.0, through: 5_500, by: 7) {
                let at = evening.addingTimeInterval(second), part = pace.eased(second / 5_400)
                let nextRed = run.red(full: 0.8, at: at), nextLight = run.light(base: 0.8, full: 0.4, at: at) ?? 1
                XCTAssertGreaterThanOrEqual(nextRed, 0.8 * part - 0.000_01); XCTAssertLessThanOrEqual(nextLight, 0.8 - 0.4 * part + 0.000_01)
                XCTAssertGreaterThanOrEqual(nextRed, red); XCTAssertLessThanOrEqual(nextLight, light)
                XCTAssertLessThan(nextRed - red, 0.011); XCTAssertLessThan(light - nextLight, 0.011)
                (red, light) = (nextRed, nextLight)
            }
            XCTAssertEqual(red, 0.8); XCTAssertEqual(light, 0.4)
            XCTAssertEqual(run.light(base: 0.2, full: 0.4, at: evening.addingTimeInterval(600)), 0.4, "a darker screen is under the final level already")
        }
    }

    func testMidnightAndTheClockChanges() {
        func dates(_ range: BlockProgramRange, _ ramp: ScreenRamp, _ from: String, _ to: String) -> ScreenRamp.Run {
            ramp.run(of: range, start: utc(from), end: utc(to), calendar: paris)
        }
        let late = range(from: 23 * 60)
        XCTAssertEqual(dates(late, ramp(30, 90), "2026-11-04T22:00", "2026-11-05T06:00").redStart, utc("2026-11-04T22:30"))
        XCTAssertEqual(dates(late, ramp(30, 90), "2026-11-04T22:00", "2026-11-05T06:00").redEnd, utc("2026-11-04T23:30"), "00:30, the next day")
        // 04:00 is 04:00: one hour later in the autumn, one hour sooner in the spring.
        XCTAssertEqual(dates(late, ramp(0, 300), "2026-10-24T21:00", "2026-10-25T06:00").lightEnd, utc("2026-10-25T03:00"))
        XCTAssertEqual(dates(late, ramp(0, 300), "2027-03-27T22:00", "2027-03-28T05:00").lightEnd, utc("2027-03-28T02:00"))
    }

    func testTheClockChangesNeverGoBack() throws {
        for (from, reached) in [("2026-10-24T21:00", "2026-10-25T03:00"), ("2027-03-27T22:00", "2027-03-28T02:00")] {
            let clocks = Clocks(utc(from)), screens = FakeBrightness(), c = try controller(clocks, screens: screens)
            try c.saveRanges([write(range(from: 23 * 60), ramp(0, 300))])
            var red = 0.0, light = 0.8
            while clocks.now < utc(reached) {
                XCTAssertGreaterThan(c.brightnessTarget ?? 0, 0.4); XCTAssertLessThan(c.appliedIntensity, 0.8)
                step(c, clocks, 600)
                XCTAssertGreaterThanOrEqual(c.appliedIntensity, red); XCTAssertLessThanOrEqual(level(screens), light + 0.000_1)
                (red, light) = (c.appliedIntensity, level(screens))
            }
            XCTAssertEqual(red, 0.8, accuracy: 0.000_1); XCTAssertEqual(light, 0.4, accuracy: 0.000_1)
        }
    }

    func testARampFitsItsRule() {
        XCTAssertEqual(ScreenRamp().fitted(60), ramp(0, 60)); XCTAssertEqual(ramp(80, 85).fitted(600), ramp(70, 85)); XCTAssertEqual(ramp(-5, 900).fitted(570), ramp(0, 570))
        XCTAssertEqual(ramp(0, 90).fitted(10), ramp(0, 10)); XCTAssertEqual(ramp(30, 90).fitted(570), ramp(30, 90))
        for track in [ScreenRamp.Track(start: 0, end: 90), .init(start: 200, end: 215)] {
            XCTAssertTrue(ScreenRamp.starts(track, in: 570).contains(track.start)); XCTAssertTrue(ScreenRamp.ends(track, in: 570).contains(track.end))
            XCTAssertTrue(ScreenRamp.ends(track, in: 570).allSatisfy { $0 >= track.start + ScreenRamp.minimumMinutes && $0 <= 570 })
        }
    }

    // MARK: The evening

    func testAWholeEveningGoesOneWayFromTheRealLevel() throws {
        let clocks = Clocks(evening.addingTimeInterval(-60)), screens = FakeBrightness(level: 0.7), c = try controller(clocks, screens: screens)
        try c.saveRanges([write(range(), ramp())])
        XCTAssertEqual(c.appliedIntensity, 0); XCTAssertNil(c.brightnessTarget); XCTAssertEqual(level(screens), 0.7)
        var red = 0.0, light = 0.7
        for index in 0..<300 {
            step(c, clocks, 20)
            XCTAssertGreaterThanOrEqual(c.appliedIntensity, red); XCTAssertLessThanOrEqual(level(screens), light + 0.000_1)
            XCTAssertLessThan(c.appliedIntensity - red, 0.011); XCTAssertLessThan(light - level(screens), 0.011, "no step to be seen")
            if index == 120 { screens.userSets(0.45); c.enforceBrightnessNow(); XCTAssertEqual(level(screens), 0.45, "darker is the person's choice") }
            (red, light) = (c.appliedIntensity, level(screens))
        }
        XCTAssertEqual(red, 0.8, accuracy: 0.000_1); XCTAssertEqual(light, 0.4, accuracy: 0.000_1)
        XCTAssertEqual(c.ranges.intensities.values.first, 0.8, "the file keeps the final levels"); XCTAssertEqual(c.ranges.brightness?.values.first, 0.4)
    }

    /// 22:00, a third of the way: the level of the hour, 2 % a pass (12 a second), not at once.
    func testOpenedInTheMiddleItGoesToTheHourInAFewSeconds() throws {
        let clocks = Clocks(evening.addingTimeInterval(1_800)), screens = FakeBrightness(), c = try controller(clocks, screens: screens)
        try c.saveRanges([write(range(), ramp())])
        XCTAssertEqual(c.appliedIntensity, 0.8 / 3, accuracy: 0.006); XCTAssertEqual(c.brightnessTarget ?? -1, 0.8 - 0.4 / 3, accuracy: 0.006)
        var last = level(screens)
        XCTAssertEqual(last, 0.8, accuracy: 0.021)
        for _ in 0..<10 { c.enforceBrightnessNow(); XCTAssertLessThan(last - level(screens), 0.021); last = level(screens) }
        XCTAssertEqual(last, c.brightnessTarget ?? -1, accuracy: BrightnessLockRules.tolerance)
    }

    func testARelaunchOrARebootGivesNothingBack() throws {
        for reboots in [false, true] {
            let folder = try root(), clocks = Clocks(evening), screens = FakeBrightness()
            let first = try controller(clocks, screens: screens, root: folder)
            try first.saveRanges([write(range(.locked), ramp())]); run(first, clocks, to: evening.addingTimeInterval(3_600))
            let red = first.appliedIntensity, light = try XCTUnwrap(first.brightnessTarget)
            first.shutdown(); screens.userSets(1); clocks.pass(60)
            if reboots { clocks.boot = "boot-2"; clocks.up = 30 }
            let second = try controller(clocks, screens: screens, root: folder, keepsRanges: true)
            second.evaluate()
            XCTAssertGreaterThanOrEqual(second.appliedIntensity, red); XCTAssertLessThanOrEqual(second.brightnessTarget ?? 1, light, "from the level of the evening, not from 100 %")
        }
    }

    /// The protected curve, whatever the clock and the person do: never more light, never less red than what was accepted.
    func testAProtectedRuleIsNeverLooserThanItsCurve() throws {
        for lock in [BlockLock.password, .locked] {
            for pace in ScreenPace.allCases {
                let clocks = Clocks(evening), screens = FakeBrightness(), c = try controller(clocks, screens: screens)
                try c.saveRanges([write(range(lock), ramp(0, 90, pace))])
                let begun = clocks.up
                for _ in 0..<60 { c.enforceBrightnessNow() }
                for index in 0..<260 {
                    clocks.pass([7, 20, 31, 45][index % 4])
                    if index % 40 == 39 { clocks.now = clocks.now.addingTimeInterval(index % 80 == 39 ? -600 : 300) }
                    if index % 3 == 0 { screens.userSets(1) }
                    c.evaluate()
                    let part = pace.eased((clocks.up - begun) / 5_400), target = try XCTUnwrap(c.brightnessTarget)
                    XCTAssertGreaterThanOrEqual(c.appliedIntensity, 0.8 * part - 0.000_5, "\(lock) \(pace) \(index)")
                    XCTAssertLessThanOrEqual(target, 0.8 - 0.4 * part + 0.000_5, "\(lock) \(pace) \(index)")
                    XCTAssertFalse(c.shortcutPressed() == .applied, "a protected red does not stop"); XCTAssertFalse(c.pause() == .applied)
                }
                for _ in 0..<60 { c.enforceBrightnessNow() }
                XCTAssertEqual(level(screens), 0.4, accuracy: BrightnessLockRules.tolerance); XCTAssertEqual(c.appliedIntensity, 0.8, accuracy: 0.000_1)
            }
        }
    }

    func testAClockSetBeforeTheRuleGivesNothingBack() throws {
        let clocks = Clocks(evening), c = try controller(clocks)
        try c.saveRanges([write(range(.locked), ramp())]); run(c, clocks, to: evening.addingTimeInterval(3_600))
        let red = c.appliedIntensity, light = try XCTUnwrap(c.brightnessTarget)
        clocks.now = clocks.now.addingTimeInterval(-3 * 3_600); step(c, clocks, 1)
        XCTAssertGreaterThanOrEqual(c.appliedIntensity, red); XCTAssertLessThanOrEqual(c.brightnessTarget ?? 1, light)
    }

    /// Between two steps where nothing moves, nothing is written.
    func testTheFileIsNotRewrittenAtEachStep() throws {
        let folder = try root(), clocks = Clocks(evening), c = try controller(clocks, root: folder), file = store(folder).rangesURL
        try c.saveRanges([write(range(.password), ramp())]); step(c, clocks, 30)
        let before = try Data(contentsOf: file), date = try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date
        for _ in 0..<20 { step(c, clocks, 30) }
        XCTAssertEqual(try Data(contentsOf: file), before); XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date, date)
        XCTAssertGreaterThan(c.appliedIntensity, 0.08)
    }

    // MARK: The end

    private func atTheEnd(_ screens: FakeBrightness) throws -> (BraiseController, Clocks) {
        let clocks = Clocks(evening), c = try controller(clocks, screens: screens)
        try c.saveRanges([write(range(), ramp())]); run(c, clocks, to: utc("2026-11-05T06:00"))
        return (c, clocks)
    }

    func testAtTheEndEverythingComesBackInNinetySeconds() throws {
        let screens = FakeBrightness(), (c, clocks) = try atTheEnd(screens)
        XCTAssertEqual(c.appliedIntensity, 0.8, accuracy: 0.000_1); XCTAssertEqual(level(screens), 0.4, accuracy: 0.01); XCTAssertNil(c.brightnessTarget)
        for _ in 0..<45 { step(c, clocks, 1) }
        XCTAssertEqual(c.appliedIntensity, 0.4, accuracy: 0.02); XCTAssertEqual(level(screens), 0.6, accuracy: 0.02)
        for _ in 0..<46 { step(c, clocks, 1) }
        XCTAssertEqual(c.appliedIntensity, 0); XCTAssertFalse(c.active); XCTAssertEqual(level(screens), 0.8, accuracy: 0.01); XCTAssertNil(c.ranges.evenings)
    }

    func testAScreenThePersonMovedIsLeftAlone() throws {
        let screens = FakeBrightness(), (c, clocks) = try atTheEnd(screens)
        for _ in 0..<20 { step(c, clocks, 1) }
        screens.userSets(0.25)
        for _ in 0..<80 { step(c, clocks, 1) }
        XCTAssertEqual(level(screens), 0.25); XCTAssertEqual(c.appliedIntensity, 0)
    }

    /// Each screen goes back to its own light, not to the brightest one's.
    func testEachScreenGoesBackToItsOwnLight() throws {
        let screens = FakeBrightness(screens: [1, 2].map { BrightnessDisplay(id: $0, builtIn: $0 == 1, controllable: true) })
        screens.userSets(0.5, of: 2)
        let (c, clocks) = try atTheEnd(screens)
        XCTAssertEqual(level(screens), 0.4, accuracy: 0.01); XCTAssertEqual(screens.brightness(of: 2) ?? -1, 0.4, accuracy: 0.01)
        for _ in 0..<92 { step(c, clocks, 1) }
        XCTAssertEqual(level(screens), 0.8, accuracy: 0.01); XCTAssertEqual(screens.brightness(of: 2) ?? -1, 0.5, accuracy: 0.01)
        XCTAssertNil(c.ranges.evenings)
    }

    /// Two rules in a row, 21:30 to midnight then midnight to 07:00: the light stays low between them, and comes back after the second.
    func testTheLightComesBackAfterTheLastOfTwoRules() throws {
        for (second, light) in [(nil, 0.4), (ramp(), 0.4), (nil, 0.2), (ramp(), 0.2)] as [(ScreenRamp?, Double)] {
            let clocks = Clocks(evening), screens = FakeBrightness(), c = try controller(clocks, screens: screens)
            let first = BlockProgramRange(weekdays: Set(1...7), startMinute: start, endMinute: 1_440, lock: .free)
            let night = BlockProgramRange(weekdays: Set(1...7), startMinute: 0, endMinute: end, lock: .free)
            try c.saveRanges([write(first, ramp()), .init(range: night, intensity: 0.8, brightness: .some(light), ramp: .some(second))])
            run(c, clocks, to: utc("2026-11-04T23:00"))
            for _ in 0..<200 { step(c, clocks, 1); XCTAssertLessThanOrEqual(level(screens), 0.41, "never brighter between the two") }
            run(c, clocks, to: utc("2026-11-05T06:00"))
            XCTAssertEqual(level(screens), light, accuracy: 0.01)
            for _ in 0..<45 { step(c, clocks, 1) }
            XCTAssertLessThan(level(screens), 0.7, "slowly")
            for _ in 0..<50 { step(c, clocks, 1) }
            XCTAssertEqual(level(screens), 0.8, accuracy: 0.01); XCTAssertEqual(c.appliedIntensity, 0); XCTAssertNil(c.ranges.evenings)
        }
    }

    /// A screen unplugged at the end gets its light back when it returns.
    func testAnUnpluggedScreenGetsItsLightWhenItReturns() throws {
        let both = [1, 2].map { BrightnessDisplay(id: $0, builtIn: $0 == 1, controllable: true) }
        let screens = FakeBrightness(screens: both), clocks = Clocks(evening), c = try controller(clocks, screens: screens)
        try c.saveRanges([write(range(), ramp())]); run(c, clocks, to: utc("2026-11-05T05:00"))
        screens.screens = [both[0]]; c.handleSystemChange(); run(c, clocks, to: utc("2026-11-05T06:00"))
        for _ in 0..<95 { step(c, clocks, 1) }
        XCTAssertEqual(level(screens), 0.8, accuracy: 0.01); XCTAssertEqual(screens.brightness(of: 2) ?? -1, 0.4, accuracy: 0.01)
        run(c, clocks, to: utc("2026-11-05T08:00")); screens.screens = both; c.handleSystemChange()
        for _ in 0..<95 { step(c, clocks, 1) }
        XCTAssertEqual(level(screens), 0.8, accuracy: 0.01); XCTAssertEqual(screens.brightness(of: 2) ?? -1, 0.8, accuracy: 0.01); XCTAssertNil(c.ranges.evenings)
    }

    /// The person lowers the light during the second rule: it stays where they put it.
    func testALightLoweredDuringTheSecondRuleStays() throws {
        let clocks = Clocks(evening), screens = FakeBrightness(), c = try controller(clocks, screens: screens)
        try c.saveRanges([write(BlockProgramRange(weekdays: Set(1...7), startMinute: start, endMinute: 1_440, lock: .free), ramp()),
                          write(BlockProgramRange(weekdays: Set(1...7), startMinute: 0, endMinute: end, lock: .free), nil)])
        run(c, clocks, to: utc("2026-11-05T02:00")); screens.userSets(0.15); run(c, clocks, to: utc("2026-11-05T06:00"))
        for _ in 0..<95 { step(c, clocks, 1) }
        XCTAssertEqual(level(screens), 0.15); XCTAssertNil(c.ranges.evenings)
    }

    /// The Mac sleeps through the end. At noon the colours are the day's and the light comes back; in the evening it is left alone.
    func testAMacOpenedAfterTheEnd() throws {
        for (seconds, back) in [(5 * 3_600.0, 0.8), (13 * 3_600.0, 0.4)] {
            let clocks = Clocks(evening), screens = FakeBrightness(), c = try controller(clocks, screens: screens)
            try c.saveRanges([write(range(), ramp())]); run(c, clocks, to: evening.addingTimeInterval(7_200))
            clocks.pass(utc("2026-11-05T06:00").timeIntervalSince(clocks.now) + seconds); c.evaluate()
            XCTAssertEqual(c.appliedIntensity, 0)
            for _ in 0..<8 { step(c, clocks, 1) }
            XCTAssertEqual(level(screens), back, accuracy: 0.01); XCTAssertNil(c.ranges.evenings)
        }
    }

    func testStoppedByThePersonNothingComesBackAlone() throws {
        let clocks = Clocks(evening), screens = FakeBrightness(), c = try controller(clocks, screens: screens)
        try c.saveRanges([write(range(), ramp())]); run(c, clocks, to: evening.addingTimeInterval(2_700))
        let light = level(screens)
        XCTAssertEqual(c.setManual(false), .applied)
        for _ in 0..<100 { step(c, clocks, 1) }
        XCTAssertEqual(c.appliedIntensity, 0); XCTAssertEqual(level(screens), light); XCTAssertNil(c.ranges.evenings)
    }

    // MARK: Protection

    func testFromAtOnceToGraduallyAsksThePassword() throws {
        let noon = Clocks(utc("2026-11-04T11:00")), c = try controller(noon), rule = range(.password)
        try c.saveRanges([write(rule, nil)])
        XCTAssertEqual(c.weakeningStop([write(rule, ramp())]), .password)
        XCTAssertThrowsError(try c.saveRanges([write(rule, ramp())])); XCTAssertNil(c.ranges.ramp(of: rule.id), "nothing is written")
        XCTAssertNil(c.stopGrant.pass(.password, proof: .password("ok")))
        try c.saveRanges([write(rule, ramp())]); XCTAssertEqual(c.ranges.ramp(of: rule.id), ramp())
        for slower in [ramp(0, 120), ramp(15, 90), ramp(0, 90, .soft), ScreenRamp(light: .init(start: 0, end: 105), red: .init(start: 0, end: 90)),
                       ScreenRamp(light: .init(start: 0, end: 90), red: .init(start: 0, end: 105))] {
            XCTAssertEqual(c.weakeningStop([write(rule, slower)]), .password, "\(slower)")
        }
        for faster in [ramp(0, 60), ramp(0, 90, .fast), nil] { XCTAssertNil(c.weakeningStop([write(rule, faster)]), "stricter needs nothing") }
        let other = try controller(noon), free = range()
        try other.saveRanges([write(free, nil)]); XCTAssertNil(other.weakeningStop([write(free, ramp())])); try other.saveRanges([write(free, ramp())])
    }

    func testARunningProtectedRuleCannotBecomeGradual() throws {
        for lock in [BlockLock.password, .locked] {
            let c = try controller(Clocks(evening.addingTimeInterval(600))), rule = range(lock)
            try c.saveRanges([write(rule, nil)])
            XCTAssertEqual(c.appliedIntensity, 0.8, accuracy: 0.000_1)
            XCTAssertNil(c.stopGrant.pass(.password, proof: .password("ok")))
            XCTAssertThrowsError(try c.saveRanges([write(rule, ramp())])); XCTAssertNil(c.ranges.ramp(of: rule.id)); XCTAssertEqual(c.appliedIntensity, 0.8, accuracy: 0.000_1)
        }
    }

    /// Free to change exactly when no minute of the evening loses any red.
    func testAChangeIsFreeOnlyWhenNoMinuteLosesAnything() {
        let rule = range(.password, days: [3]), choices: [ScreenRamp] = [0, 30].flatMap { start in [90, 180].flatMap { end in [ScreenPace.soft, .fast].map { ramp(start, end, $0) } } }
        func program(_ ramp: ScreenRamp) -> RedScreenProgram {
            var value = RedScreenProgram(); value.program.ranges = [rule]; value.intensities[rule.id] = 0.8; value.ramps = [rule.id: ramp]; return value
        }
        for old in choices {
            for new in choices {
                let from = old.run(of: rule, start: evening, end: utc("2026-11-05T06:00"), calendar: paris), to = new.run(of: rule, start: evening, end: utc("2026-11-05T06:00"), calendar: paris)
                let loses = (0...180).contains { minute in
                    let at = evening.addingTimeInterval(Double(minute) * 60); return to.red(full: 0.8, at: at) < from.red(full: 0.8, at: at) - 0.000_1
                }
                let before = program(old), after = program(new)
                XCTAssertEqual(RedScreenRules.levelWeakening(before, before.program, to: after, after.program) != nil, loses, "\(old) → \(new)")
            }
        }
    }

    // MARK: The file and the page

    /// A rule « D’un coup » is stored and applied as before: no new key, the same bytes, its levels at once.
    func testAFileWithoutARampReadsWritesAndAppliesAsBefore() throws {
        let rule = range(days: [3]), folder = try root(), file = store(folder).rangesURL
        var old = RedScreenProgram(); old.follows = true; old.fullDayPaused = true; old.program.ranges = [rule]; old.intensities[rule.id] = 0.8; old.brightness = [rule.id: 0.4]
        try FileManager.default.createDirectory(at: store(folder).directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try store(folder).saveRanges(old)
        let before = try Data(contentsOf: file), text = String(decoding: before, as: UTF8.self)
        for key in ["ramp", "evenings"] { XCTAssertFalse(text.contains(key)) }
        var read = try JSONDecoder().decode(RedScreenProgram.self, from: before); read.sanitize()
        XCTAssertEqual(read, old)
        let clocks = Clocks(evening), screens = FakeBrightness(), c = try controller(clocks, screens: screens, root: folder, keepsRanges: true)
        c.evaluate(); c.enforceBrightnessNow()
        XCTAssertEqual(c.appliedIntensity, 0.8); XCTAssertEqual(level(screens), 0.4, accuracy: 0.000_1, "at once")
        run(c, clocks, to: utc("2026-11-05T06:01"))
        XCTAssertEqual(c.appliedIntensity, 0); XCTAssertEqual(level(screens), 0.4, accuracy: 0.000_1); XCTAssertEqual(try Data(contentsOf: file), before)
    }

    func testAPaceFromANewerGoalongReadsAsSteady() throws {
        let json = #"{"light":{"start":0,"end":60},"red":{"start":15,"end":90},"pace":"waves"}"#
        XCTAssertEqual(try JSONDecoder().decode(ScreenRamp.self, from: Data(json.utf8)), ScreenRamp(light: .init(start: 0, end: 60), red: .init(start: 15, end: 90)))
        XCTAssertEqual(try JSONDecoder().decode(ScreenRamp.self, from: JSONEncoder().encode(ramp(15, 60, .soft))), ramp(15, 60, .soft))
    }

    func testTheRuleOfThePage() throws {
        let clocks = Clocks(utc("2026-11-04T11:00")), c = try controller(clocks)
        try c.saveRanges([write(range(), ramp())])
        let rule = try XCTUnwrap(BlockRules.current(blocking: nil, braise: c, now: clocks.now).first)
        XCTAssertEqual(ScreenWords.phrase(rule, lists: []), "Petit à petit, rouge à 80\u{00A0}% et lumière à 40\u{00A0}%, tous les jours, 21:30–07:00")
        var draft = BlockRuleDraft(rule); XCTAssertEqual(draft.ramp, ramp())
        XCTAssertTrue(BlockRulePlan.writes(draft, replacing: rule, lists: [], red: c.ranges).isEmpty, "an unchanged rule writes nothing")
        draft.ramp?.pace = .soft
        let slower = try XCTUnwrap(BlockRulePlan.writes(draft, replacing: rule, lists: [], red: c.ranges).red.first)
        XCTAssertEqual(slower.ramp, ScreenRamp??.some(ramp(0, 90, .soft)))
        draft.startMinute = 0; draft.endMinute = 1_440
        let always = try XCTUnwrap(BlockRulePlan.writes(draft, replacing: rule, lists: [], red: c.ranges).red.first)
        XCTAssertEqual(always.ramp, ScreenRamp??.some(nil), "« tout le temps » has no evening")
    }

    /// The drawing says what the engine does.
    func testTheDrawingFollowsTheSameCurves() {
        let chart = ScreenRampChart(ramp: ramp(0, 90, .soft), start: start, minutes: 570, red: 0.8, light: 0.4)
        XCTAssertEqual(chart.shownMinutes, 120); XCTAssertEqual(chart.redLevel(0), 0); XCTAssertEqual(chart.lightLevel(0), 1)
        XCTAssertEqual(chart.redLevel(45), 0.2, accuracy: 0.000_1); XCTAssertEqual(chart.lightLevel(45), 0.85, accuracy: 0.000_1)
        XCTAssertEqual(chart.redLevel(120), 0.8); XCTAssertEqual(chart.lightLevel(120), 0.4, accuracy: 0.000_1)
    }
}
#endif
