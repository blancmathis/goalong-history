#if os(macOS)
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// T-portage: every « do not show » rule of Accueil, on the pure values its cards draw.
final class HomePageDigestTests: XCTestCase {
    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(identifier: "Europe/Paris")!; value.locale = Locale(identifier: "fr_FR"); value.firstWeekday = 2
        return value
    }
    /// Friday 23 October 2026.
    private func at(_ hour: Int, _ minute: Int = 0, day offset: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 10, day: 23 + offset, hour: hour, minute: minute))!
    }
    private typealias Piece = (from: Int, minutes: Int, kind: GoalongLocalAnalytics.Kind)
    private func day(_ offset: Int, _ pieces: [Piece], state: GoalongLocalAnalytics.State = .ready, detailed: Bool = true) -> GoalongLocalAnalytics.Day {
        let segments = pieces.map { piece in
            GoalongLocalAnalytics.Segment(start: at(piece.from, day: offset), end: at(piece.from, piece.minutes, day: offset), kind: piece.kind,
                                          application: "Xcode", bundleIdentifier: "com.apple.dt.Xcode", host: nil)
        }
        return .init(date: at(0, day: offset), end: at(0, day: offset + 1), state: state, segments: segments, eventCount: segments.count,
                     classifierVersions: [], hasDetailedSource: detailed)
    }
    private func summary(_ days: [GoalongLocalAnalytics.Day], previous: [GoalongLocalAnalytics.Day]? = nil, now: Date) -> HomeSummary {
        .make(.init(days: days), previous: previous.map { .init(days: $0) }, now: now, calendar: calendar)
    }

    /// French number spaces are not breakable: the tests compare the words.
    private func plain(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{202F}", with: " ").replacingOccurrences(of: "\u{00A0}", with: " ")
    }

    // MARK: Otto

    func testOttoSpeaksOnlyForHalfAnHourAndFifteenPercent() {
        XCTAssertFalse(HomeSummary.needsClassifying(.init(work: 0, other: 0, unclassified: 29 * 60)), "less than 30 min")
        XCTAssertTrue(HomeSummary.needsClassifying(.init(work: 0, other: 0, unclassified: 30 * 60)))
        XCTAssertFalse(HomeSummary.needsClassifying(.init(work: 300 * 60, other: 0, unclassified: 30 * 60)), "less than 15 %")
        XCTAssertTrue(HomeSummary.needsClassifying(.init(work: 170 * 60, other: 0, unclassified: 30 * 60)))
        XCTAssertNil(summary([day(0, [(8, 60, .work)])], now: at(12)).toClassify)
        XCTAssertEqual(summary([day(0, [(8, 60, .unclassified)])], now: at(12)).toClassify, 3_600)
    }

    // MARK: Time card

    func testTheChangeStopsAtTheSameHourAndNeedsCompleteDays() {
        // Yesterday: 2 h before 11:00, 1 h after. Today at 11:00: 1 h.
        let yesterday = day(-1, [(8, 120, .work), (14, 60, .work)]), today = day(0, [(8, 60, .work)])
        XCTAssertEqual(summary([today], previous: [yesterday], now: at(11)).change, -3_600)
        XCTAssertEqual(summary([today], previous: [yesterday], now: at(11)).changeText.map(plain), "1 h de moins qu’hier à la même heure")
        XCTAssertNil(summary([today], previous: nil, now: at(11)).change, "still being read")
        for state in [GoalongLocalAnalytics.State.incomplete, .noSource] {
            XCTAssertNil(summary([today], previous: [day(-1, [(8, 120, .work)], state: state)], now: at(11)).change)
            XCTAssertNil(summary([day(0, [(8, 60, .work)], state: state)], previous: [yesterday], now: at(11)).change)
        }
        XCTAssertNil(summary([today], previous: [day(-1, [(8, 120, .work)], detailed: false)], now: at(11)).change, "no hours to cut at")
        XCTAssertNil(summary([today], previous: [day(-1, [])], now: at(11)).change, "nothing to compare with")
    }

    func testAnEmptyPeriodHasNoNumber() {
        let value = summary((-6...0).map { day($0, []) }, previous: (-13 ... -7).map { day($0, []) }, now: at(9))
        XCTAssertEqual(value.bars.map(\.measure), Array(repeating: .none, count: 7), "a journal without activity is not a zero")
        XCTAssertEqual(Set(value.bars.map { HomeChart.caption($0, inEmptyPeriod: true) }), ["–"])
        XCTAssertEqual(HomeTimeCard.total(value), "Rien de mesuré")
        XCTAssertNotEqual(HomeTimeCard.bare(isWaiting: true), HomeTimeCard.bare(isWaiting: false), "paused by hand, nothing fills by itself")
        XCTAssertTrue(value.isEmpty); XCTAssertNil(value.changeText); XCTAssertNil(value.toClassify); XCTAssertTrue(value.usage.isEmpty)
    }

    func testAnIncompleteDayIsNamedAndADayWithoutSourceHasNoMeasure() {
        let days = [day(-2, [], state: .noSource), day(-1, [(8, 60, .work)], state: .incomplete), day(0, [(8, 60, .work)])]
        let value = summary(days, now: at(11))
        XCTAssertEqual(value.bars.map(\.measure), [.none, .incomplete, .complete])
        XCTAssertEqual(value.incompleteText, "Mesure incomplète : jeu. 22")
        XCTAssertEqual(HomeChart.spoken(value.bars[0]), "mercredi 21 octobre : non mesuré")
        XCTAssertNil(summary([day(0, [(8, 60, .work)])], now: at(11)).incompleteText)
        XCTAssertEqual(summary([day(0, [(8, 60, .work)], state: .incomplete)], now: at(11)).incompleteText, "Mesure incomplète")
    }

    func testTheScaleGrowsWithTheLongestDayAndHoursStartEarlier() {
        XCTAssertEqual(HomeSummary.dayScale(maximum: 5 * 3_600).topLabel, "8 h")
        XCTAssertEqual(HomeSummary.dayScale(maximum: 8 * 3_600).topLabel, "8 h")
        let long = HomeSummary.dayScale(maximum: 8.5 * 3_600)
        XCTAssertEqual(long.topLabel, "10 h"); XCTAssertEqual(long.halfLabel, "5 h")
        let morning = summary([day(0, [(8, 60, .work)])], now: at(9, 30))
        XCTAssertEqual(morning.bars.count, 18); XCTAssertEqual(morning.bars.first?.id, at(6))
        XCTAssertEqual(morning.bars.first { $0.isCurrent }?.id, at(9)); XCTAssertEqual(morning.bars.last?.measure, .future)
        XCTAssertEqual(summary([day(0, [(4, 30, .work)])], now: at(9)).bars.first?.id, at(4))
        XCTAssertEqual(morning.topLabel, "1 h")
        XCTAssertTrue(summary([day(0, [(8, 60, .work)], detailed: false)], now: at(9)).bars.isEmpty)
    }

    func testActivityKeepsTheSevenLongest() {
        let segments = (0..<10).map { index in
            GoalongLocalAnalytics.Segment(start: at(8 + index), end: at(8 + index, 10 + index), kind: .work, application: "App \(index)",
                                          bundleIdentifier: "test.app\(index)", host: nil)
        }
        let full = GoalongLocalAnalytics.Day(date: at(0), end: at(0, day: 1), state: .ready, segments: segments, eventCount: 10, classifierVersions: [])
        let value = summary([full], now: at(23))
        XCTAssertEqual(value.usage.map(\.item.name), (3..<10).reversed().map { "App \($0)" })
        XCTAssertEqual(value.usage.first?.share, 1)
    }

    func testWithoutDataTheChartKeepsItsShape() {
        for (period, count) in [(HomePeriod.today, 18), (.week, 7), (.month, 28)] {
            let value = HomeSummary.unmeasured(period, now: at(9, 41), calendar: calendar)
            XCTAssertEqual(value.period, period); XCTAssertEqual(value.bars.count, count); XCTAssertTrue(value.isEmpty)
            XCTAssertTrue(value.bars.allSatisfy { $0.measure == .none || $0.measure == .future }, "no tube reads as a zero")
            XCTAssertTrue(value.bars.contains { $0.isCurrent }); XCTAssertNil(value.incompleteText)
        }
        let week = HomeSummary.unmeasured(.week, now: at(9, 41), calendar: calendar)
        XCTAssertEqual(week.bars.map(\.label), ["sam.", "dim.", "lun.", "mar.", "mer.", "jeu.", "Auj."]); XCTAssertEqual(week.topLabel, "8 h")
        XCTAssertEqual(HomePeriod.allCases.map(\.title), ["Aujourd’hui", "Semaine", "Mois"]); XCTAssertEqual(HomePeriod.month.caption, "28 derniers jours")
        let mixed = summary([day(-1, []), day(0, [(8, 60, .work)])], now: at(11))
        XCTAssertEqual(mixed.bars.map { HomeChart.caption($0, inEmptyPeriod: mixed.isEmpty) }.map(plain), ["Non mesuré", "1 h"])
        XCTAssertEqual(summary([day(-1, [(8, 5, .idle)]), day(0, [(8, 60, .work)])], now: at(11)).bars.first?.measure, .complete, "seen, and idle")
    }

    // MARK: Pause

    private func journal(_ days: [String: [String]]) throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("goalong-home-pause-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        for (day, lines) in days {
            try Data(lines.map { $0 + "\n" }.joined().utf8).write(to: directory.appendingPathComponent(day + ".jsonl"))
        }
        return directory
    }
    private func line(_ kind: String, _ time: String) -> String { #"{"kind":"\#(kind)","timestamp":"\#(time)"}"# }

    func testThePauseBeginsAfterTheLastThingMeasured() throws {
        let worked = line("typingBurst", "2026-10-12T20:00:00Z"), paused = line("recordingPaused", "2026-10-13T21:58:14Z")
        let opened = line("recorderStarted", "2026-10-20T06:00:00Z"), again = line("recordingPaused", "2026-10-20T06:00:01Z")
        let expected = ISO8601DateFormatter().date(from: "2026-10-13T21:58:14Z")
        XCTAssertEqual(HomePause.since(in: try journal(["2026-10-13": [worked, paused], "2026-10-20": [opened]])), expected)
        XCTAssertEqual(HomePause.since(in: try journal(["2026-10-13": [worked, paused], "2026-10-20": [opened, again]])), expected,
                       "Goalong opened again says the pause again: it began before")
        XCTAssertNil(HomePause.since(in: try journal(["2026-10-13": [paused], "2026-10-20": [opened, worked]])), "something was measured since")
        XCTAssertNil(HomePause.since(in: try journal(["2026-10-13": [paused], "2026-10-20": ["illisible"]])), "not sure: no date")
        XCTAssertNil(HomePause.since(in: try journal([:])))
        XCTAssertNil(HomePause.since(in: URL(fileURLWithPath: "/nonexistent/goalong")))
        let filler = Array(repeating: opened, count: 2_000)
        XCTAssertNil(HomePause.since(in: try journal(["2026-10-13": [paused], "2026-10-20": filler])), "a long file is not read to its start")
        XCTAssertEqual(HomePause.since(in: try journal(["2026-10-13": filler + [paused]])), expected)
    }

    func testThePauseSaysSinceWhen() {
        func said(_ date: Date?) -> String { HomePause.sentence(since: date, now: at(17), calendar: calendar) }
        XCTAssertEqual(said(nil), "Rien n’est enregistré pour l’instant.")
        XCTAssertEqual(said(at(16, 40)), "Rien n’est enregistré depuis 16:40.")
        XCTAssertEqual(said(at(23, 58, day: -1)), "Rien n’est enregistré depuis hier, 23:58.")
        XCTAssertEqual(said(at(9, day: -10)), "Rien n’est enregistré depuis le 13 octobre.")
        XCTAssertEqual(said(at(9, day: -22)), "Rien n’est enregistré depuis le 1er octobre.")
        XCTAssertEqual(said(calendar.date(byAdding: .year, value: -1, to: at(9))), "Rien n’est enregistré depuis le 23 octobre 2025.")
    }

    func testTheFiguresOfYesterdayAreNotTodays() {
        let value = summary([day(0, [(8, 60, .work)])], now: at(12))
        XCTAssertTrue(value.isAbout(at(23), calendar: calendar)); XCTAssertFalse(value.isAbout(at(0, 1, day: 1), calendar: calendar))
    }

    func testAFailedReadKeepsTheFiguresOfItsOwnPeriodOnly() {
        let read = summary([day(0, [(8, 60, .work)])], now: at(12)), empty = summary([day(0, [])], now: at(12))
        func shown(_ value: HomeSummary?, _ period: HomePeriod = .today, paused: Bool = false, error: String? = "Illisible.") -> HomeTimeCard.Shown {
            HomeTimeCard.shown(value, period: period, paused: paused, error: error)
        }
        XCTAssertEqual(shown(read, error: nil), .figures(note: nil)); XCTAssertEqual(shown(empty, error: nil), .figures(note: nil))
        guard case .figures(.some) = shown(read) else { return XCTFail("the figures stay, the failure is under them") }
        XCTAssertEqual(shown(read, .week), .nothing("Illisible."), "the figures of another period do not stay")
        XCTAssertEqual(shown(nil), .nothing("Illisible."))
        for value in [shown(empty), shown(read, paused: true, error: nil)] {
            guard case .nothing = value else { return XCTFail("no total over nothing read") }
        }
    }

    // MARK: Today

    private func plan(_ slots: [FocusAgendaSlot], items: [FocusPlanItem] = []) -> FocusPlan {
        var agenda = FocusAgenda(timeZoneID: "Europe/Paris"); agenda.slots = slots
        return FocusPlan(day: "2026-10-23", items: items, agenda: agenda)
    }
    private func make(_ plan: FocusPlan, session: FocusSession? = nil, phase: FocusPhase? = nil, locked: Date? = nil, now: Date) -> HomeToday {
        .make(plan: plan, session: session, phase: phase, lockedUntil: locked, now: now, calendar: calendar)
    }

    func testTheDayWithItsSlotOfNow() {
        let item = FocusPlanItem(title: "Écran du planning", project: "Atlas")
        let current = FocusAgendaSlot(itemID: item.id, title: item.title, startMinute: 540, endMinute: 660, instructions: "  Sans messages. ")
        let done = FocusAgendaSlot(title: "Revue", startMinute: 480, endMinute: 510, state: .done)
        let later = FocusAgendaSlot(title: "Point", startMinute: 720, endMinute: 750)
        let value = make(plan([later, current, done], items: [item]), now: at(10))
        XCTAssertEqual(value.now?.title, item.title); XCTAssertEqual(value.now?.project, "Atlas"); XCTAssertEqual(value.now?.note, "Sans messages.")
        XCTAssertEqual(value.now?.action, .focus(current.id)); XCTAssertEqual(value.now.map { plain($0.remaining) }, "Encore 1 h 00"); XCTAssertEqual(value.now?.fraction, 0.5)
        XCTAssertEqual(value.slots.map(\.id), [done.id, later.id]); XCTAssertEqual(value.slots.map(\.stateText), ["Fait", nil])
        XCTAssertTrue(value.canReplan)
        let pause = make(plan([FocusAgendaSlot(title: "Marche", startMinute: 540, endMinute: 660)]), now: at(10))
        XCTAssertNotEqual(pause.now?.action, .focus(pause.now!.finishes!), "no action, no focus session")
        XCTAssertNil(pause.now?.project); XCTAssertNil(pause.now?.note)
        let between = make(plan([done, later]), now: at(11))
        XCTAssertNil(between.now); XCTAssertEqual(between.slots.count, 2)
    }

    func testPastItsEndNothingIsLeft() {
        let late = FocusAgendaSlot(title: "Écran", startMinute: 540, endMinute: 600, state: .active)
        XCTAssertEqual(make(plan([late]), now: at(10, 20)).now?.remaining, "Fin prévue à 10:00")
        var session = FocusSession(intent: "Écran", planItemId: nil, mode: FocusMode(), startedAt: at(9))
        session.plannedEndAt = at(10)
        XCTAssertEqual(make(plan([]), session: session, now: at(10, 20)).now?.remaining, "Fin prévue à 10:00")
        XCTAssertEqual(make(plan([]), session: session, now: at(9, 50)).now?.remaining, "Encore 10 min")
    }

    func testAnEmptyDayAndAPlanWithoutHours() {
        XCTAssertTrue(make(FocusPlan(day: "2026-10-23"), now: at(10)).isEmpty)
        XCTAssertFalse(make(FocusPlan(day: "2026-10-23"), now: at(10)).canReplan)
        let items = [FocusPlanItem(title: "A"), FocusPlanItem(title: "B", status: .done), FocusPlanItem(title: "C", status: .dropped)]
        let value = make(FocusPlan(day: "2026-10-23", items: items), now: at(10))
        XCTAssertEqual(value.slots.map(\.title), ["A", "B"]); XCTAssertEqual(value.slots.map(\.time), [nil, nil]); XCTAssertFalse(value.canReplan)
        XCTAssertFalse(value.slots.contains(where: \.canFinish))
    }

    func testARunningSessionHidesReplanAndSaysWhenItIsLocked() {
        let item = FocusPlanItem(title: "Écran", project: "Atlas")
        let slot = FocusAgendaSlot(itemID: item.id, title: item.title, startMinute: 540, endMinute: 660, state: .active)
        var session = FocusSession(intent: "Écran", planItemId: item.id, mode: FocusMode(), startedAt: at(9, 30))
        session.plannedEndAt = at(10, 30)
        let value = make(plan([slot], items: [item]), session: session, phase: .init(kind: .work, cycle: 1, startedAt: at(9, 30), endsAt: at(10, 30)),
                         locked: at(10, 30), now: at(10))
        XCTAssertTrue(value.sessionRuns); XCTAssertFalse(value.canReplan); XCTAssertEqual(value.now?.action, .stop); XCTAssertNil(value.now?.finishes)
        XCTAssertEqual(value.now?.remaining, "Encore 30 min"); XCTAssertEqual(value.now?.lock, "Verrouillée jusqu’à 10:30"); XCTAssertTrue(value.slots.isEmpty)
        session.plannedEndAt = nil
        let open = make(plan([slot], items: [item]), session: session, now: at(10))
        XCTAssertNil(open.now?.fraction); XCTAssertEqual(open.now?.time, "Depuis 09:30"); XCTAssertNil(open.now?.lock)
        let pause = make(plan([slot], items: [item]), session: session, phase: .init(kind: .shortBreak, cycle: 1, startedAt: at(9, 58), endsAt: at(10, 3)), now: at(10))
        XCTAssertEqual(pause.now?.heading, "Pause"); XCTAssertEqual(pause.now?.remaining, "Encore 3 min")
    }

    func testTomorrowIsShownOnlyWithAPlan() {
        XCTAssertNil(HomeTomorrow.make(nil)); XCTAssertNil(HomeTomorrow.make(FocusPlan(day: "2026-10-24")))
        let value = plan([FocusAgendaSlot(title: "B", startMinute: 750, endMinute: 780), FocusAgendaSlot(title: "A", startMinute: 540, endMinute: 600)])
        XCTAssertEqual(HomeTomorrow.make(value), HomeTomorrow(title: "A", time: "09:00"))
        XCTAssertEqual(HomeTomorrow.make(FocusPlan(day: "2026-10-24", items: [FocusPlanItem(title: "Écrire")])), HomeTomorrow(title: "Écrire", time: nil))
    }

    // MARK: Commitments, blocks, limits

    private func card(_ period: FocusCommitmentPeriod.Kind, series: Int, measured: Double) -> FocusCommitmentCard {
        let value = FocusCommitment(period: .init(kind: period, key: period == .day ? "2026-10-23" : "2026-W43"), kind: .work, target: 360, createdAt: at(8))
        return FocusCommitmentCard(commitment: value, progress: .init(measured: measured), series: series, jokersLeft: 0, canUseJoker: false,
                                   canDeclare: false, editMode: "free", editUntil: at(9))
    }
    func testCommitmentsAndSeries() {
        XCTAssertNil(HomeCommitment.series(today: nil, week: nil)); XCTAssertNil(HomeCommitment.series(today: card(.day, series: 0, measured: 0), week: nil))
        XCTAssertEqual(HomeCommitment.series(today: card(.day, series: 1, measured: 0), week: card(.week, series: 5, measured: 0)), "1 jour")
        XCTAssertEqual(HomeCommitment.series(today: nil, week: card(.week, series: 2, measured: 0)), "2 semaines")
        let half = HomeCommitment.make(card(.day, series: 0, measured: 180), now: at(12), calendar: calendar)
        XCTAssertEqual(half.fraction, 0.5); XCTAssertEqual(plain(half.progress), "3 h sur 6 h"); XCTAssertEqual(half.period, "Aujourd’hui"); XCTAssertFalse(half.isDone)
        XCTAssertTrue(HomeCommitment.make(card(.day, series: 0, measured: 400), now: at(12), calendar: calendar).isDone)
    }

    func testOnlyListsThatReallyBlockAreNamedWithTheirWallEnd() {
        let a = BlockList(name: "A"), b = BlockList(name: "B"), c = BlockList(name: "C"), lists = [a, b, c]
        var session = BlockingActiveBlock(id: UUID(), listIDs: [a.id, b.id, c.id], start: at(9), end: at(12), lock: .free, origin: .manual)
        session.quotaSecondsLeft = [b.id: 120]
        func make(_ blocks: [BlockingActiveBlock], paused: Set<UUID> = [], shift: TimeInterval = 0) -> [HomeBlock] {
            HomeBlock.make(blocks, list: { id in lists.first { $0.id == id } }, paused: { paused.contains($0) },
                           wallFrame: { $0.addingTimeInterval(shift) }, now: at(10), calendar: calendar)
        }
        XCTAssertEqual(make([session], paused: [c.id]).map(\.names), ["A"], "time left and pause: not blocked")
        XCTAssertEqual(make([session]).map(\.text), ["Bloqué jusqu’à 12:00"])
        XCTAssertEqual(make([session], shift: 1_800).map(\.text), ["Bloqué jusqu’à 12:30"], "the end is the wall clock’s")
        let locked = BlockingActiveBlock(id: UUID(), listIDs: [a.id], start: at(9), end: at(18), lock: .locked, origin: .manual)
        XCTAssertEqual(make([session, locked]).map(\.text), ["Bloqué jusqu’à 12:00", "Verrouillé jusqu’à 18:00"])
        XCTAssertEqual(make([session, locked]).map(\.names), ["C", "A"], "each list once, with its latest end")
        XCTAssertTrue(make([]).isEmpty)
    }

    func testAGraceOpensTheWholeListOrItsSites() {
        let whole = BlockList(name: "Vidéo", quotaMinutesPerDay: 30, softLimit: BlockSoftLimit(graceMinutes: 10))
        let some = BlockList(name: "Vidéo", quotaMinutesPerDay: 30, softLimit: BlockSoftLimit(graceMinutes: 10, graceSites: [BlockSiteRule(pattern: "youtube.com")]))
        for (list, opens) in [(whole, true), (some, false)] {
            var usage = BlockDayUsage(day: "2026-10-23")
            usage.quotaSecondsUsed[list.id] = 30 * 60
            XCTAssertFalse(HomeBlock.graceOpens(list, usage: usage, at: at(10)), "no grace taken")
            usage.graceStarts = [list.id: at(10)]
            XCTAssertEqual(HomeBlock.graceOpens(list, usage: usage, at: at(10, 5)), opens)
            XCTAssertFalse(HomeBlock.graceOpens(list, usage: usage, at: at(10, 11)), "the grace is over")
        }
    }

    func testLimitsNeedAQuota() {
        let free = BlockList(name: "Libre"), limited = BlockList(name: "Vidéo", quotaMinutesPerDay: 30)
        var usage = BlockDayUsage(day: "2026-10-23")
        XCTAssertTrue(HomeLimit.make([free], usage: usage).isEmpty)
        usage.quotaSecondsUsed[limited.id] = 18 * 60 + 40
        let value = HomeLimit.make([free, limited], usage: usage)
        XCTAssertEqual(value.map { plain($0.usedText) }, ["18 min"]); XCTAssertEqual(value.first.map { plain($0.limitText) }, "30 min"); XCTAssertEqual(value.first?.isOver, false)
        usage.quotaSecondsUsed[limited.id] = 45 * 60
        XCTAssertEqual(HomeLimit.make([limited], usage: usage).first?.isOver, true); XCTAssertEqual(HomeLimit.make([limited], usage: usage).first?.fraction, 1)
    }

    // MARK: Widths

    func testWidths() {
        XCTAssertTrue(HomeLayout(width: 900 - 64).isNarrow); XCTAssertTrue(HomeLayout(width: 1_080 - 240).isNarrow); XCTAssertFalse(HomeLayout(width: 1_081 - 240).isNarrow)
        XCTAssertFalse(HomeLayout(width: 1_239 - 240).isWide); XCTAssertTrue(HomeLayout(width: 1_240 - 240).isWide)
        XCTAssertEqual(HomeLayout(width: 901 - 240).limitColumns, 1); XCTAssertEqual(HomeLayout(width: 900 - 64).limitColumns, 1); XCTAssertEqual(HomeLayout(width: 1_100 - 240).limitColumns, 3)
    }

    /// D20: « Maintenant » and « 09:00 » were written one over the other.
    func testTheHourBesideNowSaysNothing() {
        func label(_ hour: Int, now: Int) -> String? { summary([day(0, [(8, 60, .work)])], now: at(now, 30)).bars.first { $0.id == at(hour) }?.label }
        XCTAssertEqual(label(10, now: 10), "Maintenant"); XCTAssertEqual(label(9, now: 10), "")
        XCTAssertEqual(label(12, now: 10), GoalongUIFormat.time(minuteOfDay: 12 * 60)); XCTAssertEqual(label(12, now: 11), ""); XCTAssertEqual(label(12, now: 12), "Maintenant")
    }
}
#endif
