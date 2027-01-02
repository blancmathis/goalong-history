#if os(macOS)
import Combine
import XCTest
@testable import LocalHistoryApp

/// T-portage C6: « Respirer », its breaths, its rules and what they start.
@MainActor final class BreatheTests: XCTestCase {
    override func tearDown() { GoalongNewInterface.currentOverride = nil; super.tearDown() }

    private var calendar: Calendar { var value = Calendar(identifier: .gregorian); value.timeZone = TimeZone(identifier: "Europe/Paris")!; return value }
    /// Friday 17 July 2026.
    private func at(_ hour: Int, _ minute: Int = 0, _ second: Int = 0, day: Int = 17) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 7, day: day, hour: hour, minute: minute, second: second))!
    }
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("breathe-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    // MARK: The breaths

    func testARunIsMadeOfWholeBreaths() {
        let totals = BreathePattern.allCases.map { pattern in BreathePlan.minuteChoices.map { BreathePlan(pattern: pattern, minutes: $0).total } }
        XCTAssertEqual(totals, [[60, 180, 300], [64, 176, 304], [57, 171, 304]])
    }

    func testTheWordAndTheNumberFollowTheSeconds() {
        let plan = BreathePlan(pattern: .sleep, minutes: 1)
        func read(_ time: Double) -> String { let beat = plan.beat(at: time); return "\(beat.step.word) \(beat.secondsLeft)" }
        XCTAssertEqual([0, 0.5, 3, 3.99, 4, 10.9, 11, 18.99, 19].map(read),
                       ["Inspire 4", "Inspire 4", "Inspire 1", "Inspire 1", "Retiens 7", "Retiens 1", "Expire 8", "Expire 1", "Inspire 4"])
        XCTAssertEqual(BreathePlan(pattern: .calm, minutes: 1).beat(at: 4).step, .exhale, "no step of no length")
        XCTAssertTrue(plan.beat(at: plan.total).ended); XCTAssertFalse(plan.beat(at: plan.total - 0.01).ended)
        XCTAssertEqual(plan.timeLeft(at: 0), "0:57"); XCTAssertEqual(plan.timeLeft(at: 56.2), "0:01"); XCTAssertEqual(plan.timeLeft(at: 80), "0:00")
        XCTAssertEqual(BreathePlan(pattern: .calm, minutes: 3).timeLeft(at: 0), "3:00")
        XCTAssertEqual(BreatheVoice.words(plan.beat(at: 5)), "Retiens, 7 secondes")
    }

    func testOttoNeverJumpsBetweenTwoMoments() {
        for pattern in BreathePattern.allCases {
            let plan = BreathePlan(pattern: pattern, minutes: 1)
            var before = BreatheFrame.at(plan.beat(at: 0))
            for tick in 1..<Int(plan.breath * 2 * 60) {
                let frame = BreatheFrame.at(plan.beat(at: Double(tick) / 60))
                let move = zip(before.points, frame.points).map { hypot($0.x - $1.x, $0.y - $1.y) }.max() ?? 0
                XCTAssertLessThan(move, 0.25, "\(pattern) at \(tick)"); XCTAssertLessThan(abs(frame.fill - before.fill), 0.05, "\(pattern) at \(tick)")
                before = frame
            }
        }
    }

    func testLessMotionShowsOneStillPictureForEachStep() {
        let plan = BreathePlan(pattern: .box, minutes: 1)
        let start = BreatheFrame.at(plan.beat(at: 0.1), still: true), end = BreatheFrame.at(plan.beat(at: 3.8), still: true)
        XCTAssertEqual(start, end); XCTAssertTrue(start.air.isEmpty); XCTAssertGreaterThan(start.fill, 0.9)
        let hold = BreatheFrame.at(plan.beat(at: 5), still: true)
        XCTAssertNil(hold.light); XCTAssertEqual(hold.points, start.points)
        XCTAssertEqual(BreatheFrame.at(plan.beat(at: 9), still: true).fill, 0)
        XCTAssertNotNil(BreatheFrame.at(plan.beat(at: 6)).light); XCTAssertEqual(BreatheFrame.at(plan.beat(at: 1)).air.count, 3)
    }

    func testARunOfThePage() {
        var time = 100.0, ended = 0
        let session = BreatheSession(runsTimers: false, uptime: { time })
        session.onEnd = { ended += 1 }
        session.choose(pattern: .box, minutes: 3)
        session.start(); time += 5
        XCTAssertEqual(session.beat?.step, .hold); XCTAssertEqual(session.timeLeft, "2:51")
        session.choose(pattern: .calm); XCTAssertEqual(session.plan.pattern, .box, "no other choice during a run")
        session.stop(); XCTAssertFalse(session.isRunning); XCTAssertFalse(session.isDone); XCTAssertEqual(ended, 0)
        session.start(); XCTAssertEqual(session.elapsed, 0)
        time += 176; session.finish(); XCTAssertTrue(session.isDone); XCTAssertEqual(ended, 1)
        session.choose(minutes: 1); XCTAssertFalse(session.isDone, "« C’est fait. » is about the run before")
    }

    // MARK: The sound

    private final class Speaker: BreatheSpeaking {
        var plays: [Double] = [], stops = 0
        func play(_ wave: Data, from seconds: Double) { plays.append(seconds) }
        func stop() { stops += 1 }
    }

    func testTheSoundIsOffAtFirstAndJoinsTheBreathUnderWay() async throws {
        let suite = "breathe-sound-" + UUID().uuidString, defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var time = 100.0
        let speaker = Speaker(), run = NSObject(), other = NSObject(), plan = BreathePlan(pattern: .box, minutes: 1)
        let sound = BreatheSound(defaults: defaults, speaker: speaker, uptime: { time })
        XCTAssertFalse(sound.isOn)
        sound.follow(plan.beat(at: 0), of: run); XCTAssertTrue(speaker.plays.isEmpty)
        time += 1; sound.toggle(); XCTAssertTrue(defaults.bool(forKey: BreatheSound.key))
        for _ in 0..<200 where speaker.plays.isEmpty { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(speaker.plays.first ?? -1, 1, accuracy: 0.001)
        sound.follow(plan.beat(at: 4.5), of: run); XCTAssertEqual(speaker.plays.count, 1, "a breath that is held is silent")
        let before = speaker.stops
        sound.stop(other); XCTAssertEqual(speaker.stops, before); sound.stop(run); XCTAssertEqual(speaker.stops, before + 1)
        sound.toggle(); XCTAssertFalse(BreatheSound(defaults: defaults, speaker: speaker).isOn)
    }

    func testTheSoundLastsTheBreathAndStaysLow() {
        for isOut in [false, true] {
            let samples = BreatheSound.samples(.init(isOut: isOut, seconds: 4))
            XCTAssertEqual(samples.count, 4 * BreatheSound.rate); XCTAssertEqual(samples.map(abs).max() ?? 0, 0.085, accuracy: 0.000_1)
            XCTAssertLessThan(abs(samples.last ?? 1), 0.01, "it ends without a click")
        }
    }

    // MARK: The rules

    func testTheSentenceAndTheStateOfARule() {
        var rule = BreatheRule()
        XCTAssertEqual(rule.phrase, "Lancer Respirer, Calme pendant 1 min, au début des séances")
        XCTAssertEqual(rule.state(session: nil, now: at(12), calendar: calendar), "Prochaine séance")
        rule.moment = .schedule
        XCTAssertEqual(rule.phrase, "Lancer Respirer, Calme pendant 1 min, tous les jours à 21:30")
        XCTAssertEqual(rule.state(session: nil, now: at(12), calendar: calendar), "21:30")
        XCTAssertEqual(rule.state(session: nil, now: at(22), calendar: calendar), "Fini pour aujourd’hui")
        rule.weekdays = [1, 2]
        XCTAssertEqual(rule.state(session: nil, now: at(12), calendar: calendar), "Pas aujourd’hui")
        rule.weekdays = []
        XCTAssertEqual(rule.problem, "Choisis au moins un jour."); XCTAssertFalse(rule.isValid)
        rule.moment = .work
        XCTAssertTrue(rule.phrase.hasSuffix("après chaque tranche de 25\u{00A0}min de concentration"))
        let session = FocusSession(intent: "", mode: FocusMode(kind: .free, minutes: nil), startedAt: at(12))
        XCTAssertEqual(rule.state(session: session, now: at(12, 13), calendar: calendar), "Dans 12\u{00A0}min")
        XCTAssertEqual(rule.state(session: nil, now: at(12, 13), calendar: calendar), "Prochaine séance")
    }

    func testTheNextFixedHour() {
        var rule = BreatheRule(); rule.moment = .schedule; rule.weekdays = [1, 5]; rule.minute = 540
        XCTAssertEqual(BreatheMoments.schedule(rule, after: at(8), calendar: calendar), at(9))
        XCTAssertEqual(BreatheMoments.schedule(rule, after: at(9), calendar: calendar), at(9, day: 20), "Monday")
        rule.weekdays = [5]
        XCTAssertEqual(BreatheMoments.schedule(rule, after: at(9), calendar: calendar), at(9, day: 24), "a week later")
    }

    func testSlicesCountTheWorkAndNotTheBreaks() {
        let tomato = FocusSession(intent: "", mode: FocusMode(kind: .pomodoro, minutes: nil), startedAt: at(9))
        XCTAssertEqual(BreatheMoments.work(every: 25, in: tomato, after: at(9)), at(9, 25))
        XCTAssertEqual(BreatheMoments.work(every: 25, in: tomato, after: at(9, 25)), at(9, 55), "five minutes of break are left out")
        XCTAssertEqual(BreatheMoments.work(every: 50, in: tomato, after: at(9)), at(9, 55))
        let short = FocusSession(intent: "", mode: FocusMode(kind: .free, minutes: 40), startedAt: at(9))
        XCTAssertEqual(BreatheMoments.work(every: 25, in: short, after: at(9, 1)), at(9, 25))
        XCTAssertNil(BreatheMoments.work(every: 25, in: short, after: at(9, 26)), "no full slice left")
    }

    func testTheRulesAreKeptAndADamagedFileIsNeverErased() throws {
        let folder = try folder(), file = folder.appendingPathComponent("rules.json"), store = BreatheRuleStore(folder: folder)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "reading writes nothing")
        var rule = BreatheRule(); rule.why = "Me poser"
        XCTAssertTrue(store.save(rule)); rule.minutes = 3; XCTAssertTrue(store.save(rule)); XCTAssertEqual(store.rules, [rule])
        XCTAssertEqual(BreatheRuleStore(folder: folder).rules, [rule])
        try Data("{".utf8).write(to: file)
        let again = BreatheRuleStore(folder: folder)
        XCTAssertEqual(again.rules.map(\.minutes), [1], "the copy before"); XCTAssertEqual(again.problem, BreatheRuleStore.damaged)
        XCTAssertTrue(again.save(BreatheRule())); XCTAssertNil(again.problem)
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertGreaterThanOrEqual(names.count, 3, "the damaged file is kept aside: \(names)")
        XCTAssertTrue(again.delete(rule.id)); XCTAssertEqual(again.rules.count, 1)
    }

    // MARK: What a rule starts

    private final class Presenter: BreathePresenting {
        var shown: [BreathePlan] = [], open = false, skip: (() -> Void)?
        func show(_ session: BreatheSession, skip: @escaping () -> Void) { shown.append(session.plan); open = true; self.skip = skip }
        func close() { open = false; skip = nil }
    }
    @MainActor private final class Bench {
        var now: Date
        var allowed = true
        let presenter = Presenter()
        init(_ now: Date) { self.now = now }
    }
    private func runtime(_ bench: Bench, _ rules: [BreatheRule]) throws -> BreatheRuntime {
        let store = BreatheRuleStore(folder: try folder())
        for rule in rules { store.save(rule) }
        return BreatheRuntime(store: store, clock: { bench.now }, calendar: calendar, canShow: { bench.allowed }, presenter: bench.presenter)
    }
    private func rule(_ moment: BreatheRule.Moment, minutes: Int = 1) -> BreatheRule { var rule = BreatheRule(); rule.moment = moment; rule.minutes = minutes; return rule }

    func testASessionThatStartsOpensTheBreathAndARestoredOneDoesNot() throws {
        let bench = Bench(at(9)), runtime = try runtime(bench, [rule(.session, minutes: 3)])
        runtime.follow(FocusSession(intent: "", mode: FocusMode(), startedAt: at(8, 30)))
        XCTAssertTrue(bench.presenter.shown.isEmpty, "a session that already ran when Goalong opened")
        runtime.follow(nil)
        let session = FocusSession(intent: "", mode: FocusMode(), startedAt: at(9))
        runtime.follow(session)
        XCTAssertEqual(bench.presenter.shown.map(\.minutes), [3]); XCTAssertNotNil(runtime.running)
        var changed = session; changed.note = "x"
        runtime.follow(changed); XCTAssertEqual(bench.presenter.shown.count, 1, "the same session")
        bench.presenter.skip?()
        XCTAssertNil(runtime.running); XCTAssertFalse(bench.presenter.open)
    }

    func testAFixedHourComesOnceAndNeverLate() throws {
        let bench = Bench(at(21)), runtime = try runtime(bench, [rule(.schedule)])
        bench.now = at(21, 29, 59); runtime.check(); XCTAssertTrue(bench.presenter.shown.isEmpty)
        bench.now = at(21, 30); runtime.check(); XCTAssertEqual(bench.presenter.shown.count, 1)
        bench.presenter.skip?()
        bench.now = at(21, 30, 20); runtime.check(); XCTAssertEqual(bench.presenter.shown.count, 1, "once")
        bench.now = at(23, day: 18); runtime.check(); XCTAssertEqual(bench.presenter.shown.count, 1, "the Mac slept: no breath of an hour ago")
        bench.now = at(21, day: 18); runtime.check(); bench.now = at(21, 31, day: 19); runtime.check()
        XCTAssertEqual(bench.presenter.shown.count, 2, "less than two minutes late")
    }

    func testNothingOpensOnALockedMacNorOverAnotherBreath() throws {
        let bench = Bench(at(9)), runtime = try runtime(bench, [rule(.session), rule(.work, minutes: 5)])
        bench.allowed = false
        let session = FocusSession(intent: "", mode: FocusMode(kind: .free, minutes: 25), startedAt: at(9))
        runtime.follow(session); XCTAssertTrue(bench.presenter.shown.isEmpty)
        bench.allowed = true
        bench.now = at(9, 25); runtime.follow(nil)
        XCTAssertEqual(bench.presenter.shown.map(\.minutes), [5], "the slice that ends with the session counts")
        runtime.follow(FocusSession(intent: "", mode: FocusMode(), startedAt: at(9, 25)))
        XCTAssertEqual(bench.presenter.shown.count, 1, "one breath at a time")
    }

    func testASliceStoppedBeforeItsEndStartsNothing() throws {
        let bench = Bench(at(9)), runtime = try runtime(bench, [rule(.work)])
        runtime.follow(FocusSession(intent: "", mode: FocusMode(kind: .free, minutes: 25), startedAt: at(9)))
        bench.now = at(9, 24, 50); runtime.follow(nil)
        XCTAssertTrue(bench.presenter.shown.isEmpty)
    }

    // MARK: The page

    func testThePageIsHiddenAtFirstAndBelongsToTheNewInterface() throws {
        let page = try XCTUnwrap(ExtraPage.of(.breathe))
        XCTAssertEqual(page.title, "Respirer"); XCTAssertFalse(page.isInMenu(modules: Set(GoalongModule.allCases), choices: [:]))
        XCTAssertTrue(page.isInMenu(modules: [], choices: ["goalong.page.breathe": true]))
        XCTAssertEqual(GoalongNewInterface.resumed(.breathe, on: false), .overview); XCTAssertEqual(GoalongNewInterface.resumed(.breathe, on: true), .breathe)
        XCTAssertFalse(DashboardSection.primarySections.contains(.breathe)); XCTAssertEqual(DashboardSection.breathe.sidebarParent, .breathe)
    }
}
#endif
