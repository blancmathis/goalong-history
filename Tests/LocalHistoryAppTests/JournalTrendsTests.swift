#if os(macOS)
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// Journal › Tendances through the real readers, on a folder of its own.
@MainActor final class JournalTrendsTests: XCTestCase {
    private var root = URL(fileURLWithPath: "/dev/null")
    private let calendar = Calendar.current
    /// A Friday.
    private var now: Date { calendar.date(from: DateComponents(year: 2026, month: 7, day: 17, hour: 15))! }
    private func date(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now))! }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("trends-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("events"), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    private typealias Visit = (app: String, host: String?, title: String, minutes: Int)
    /// One heartbeat every thirty seconds from 09:00, like the recorder.
    private func write(_ offset: Int, _ visits: [Visit]) throws {
        var clock = date(offset).addingTimeInterval(9 * 3_600), events: [HistoryEvent] = []
        for visit in visits {
            for step in 0...(visit.minutes * 2) {
                events.append(HistoryEvent(id: "trends-\(offset)-\(events.count)", sessionID: "trends", timestamp: clock,
                    kind: step == 0 ? .applicationActivated : .heartbeat,
                    app: AppSnapshot(name: visit.app, bundleIdentifier: "fixture." + visit.app, processIdentifier: 7),
                    window: WindowSnapshot(title: visit.title, role: "AXWindow", subrole: "AXStandardWindow"),
                    url: visit.host.map { URLSnapshot(value: "https://\($0)/", host: $0, redactionApplied: false) },
                    metadata: ForegroundUsageObservation(observedAt: clock, idleSeconds: 2, isForegroundVisible: true).metadata(at: clock)))
                if step < visit.minutes * 2 { clock += 30 }
            }
        }
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        let lines = try events.map { String(decoding: try encoder.encode($0), as: UTF8.self) }.joined(separator: "\n") + "\n"
        try Data(lines.utf8).write(to: file(offset))
    }
    private func file(_ offset: Int) -> URL {
        let parts = calendar.dateComponents([.year, .month, .day], from: date(offset))
        return root.appendingPathComponent(String(format: "events/%04d-%02d-%02d.jsonl", parts.year!, parts.month!, parts.day!))
    }
    private func key(_ visit: Visit) -> String {
        GoalongWorkContext.Label(application: visit.app, bundleIdentifier: "fixture." + visit.app, host: visit.host,
                                 title: GoalongWorkContext.displayTitle(visit.title)).key
    }
    private func analytics() -> GoalongAnalyticsReader { let now = now; return GoalongAnalyticsReader(root: root, now: { now }) }

    private let screen: Visit = ("Figma", nil, "Accueil", 40)
    private let video: Visit = ("Safari", "youtube.com", "À regarder", 12)
    private let notes: Visit = ("Notes", nil, "Idées", 9)

    /// The rule of the page: a day says the same in « Tendances » and in « Jour ».
    func testADayHasTheSameTotalInBothTabs() async throws {
        try write(0, [screen, video, notes]); try write(-1, [video, screen]); try write(-3, [notes, screen, notes])
        let verdicts = GoalongWorkVerdicts([key(screen): .init(verdict: .work, task: "Atlas"), key(video): .init(verdict: .other)])
        let reader = analytics(), trends = GoalongTrendsReader(analytics: reader)
        let week = try await trends.week(from: date(-4), now: now, verdicts: verdicts, calendar: calendar)
        XCTAssertEqual(week.map(\.date), (-4...0).map(date))
        XCTAssertEqual(week.filter(\.isMeasured).count, 3)
        XCTAssertGreaterThan(week[4].parts.work, 0); XCTAssertGreaterThan(week[1].parts.unclassified, 0)
        try await assertSame(week, reader, verdicts)

        // A line of that day cannot be read: whatever the reader makes of it, both tabs make the same.
        try (Data(contentsOf: file(-3)) + Data("{\"illisible\"\n".utf8)).write(to: file(-3))
        let damaged = try await trends.week(from: date(-4), now: now, verdicts: verdicts, calendar: calendar)
        XCTAssertTrue(damaged[1].isPartial)
        try await assertSame(damaged, reader, verdicts)
    }
    private func assertSame(_ week: [GoalongTrendDay], _ reader: GoalongAnalyticsReader, _ verdicts: GoalongWorkVerdicts) async throws {
        for day in week {
            let payload = try await reader.read(ending: day.date, count: 1, force: false, preview: false, verdicts: verdicts)
            let journal = JournalDay(try XCTUnwrap(payload.current.days.last))
            XCTAssertEqual(day.parts.work, journal.work, accuracy: 0.001); XCTAssertEqual(day.parts.other, journal.other, accuracy: 0.001)
            XCTAssertEqual(day.parts.unclassified, journal.unclassified, accuracy: 0.001)
            XCTAssertEqual(day.parts.total, journal.blocks.activeSeconds, accuracy: 0.001)
            XCTAssertEqual(day.isPartial, journal.isIncomplete)
        }
    }

    func testAPastDayIsReadOnceUntilItsFileOrAnAnswerChanges() async throws {
        try write(-1, [screen, video]); try write(-2, [video])
        let trends = GoalongTrendsReader(analytics: analytics())
        func read(_ verdicts: GoalongWorkVerdicts) async throws -> [GoalongTrendDay] {
            try await trends.week(from: date(-4), now: now, verdicts: verdicts, calendar: calendar)
        }
        func reads() async -> Int { await trends.reads }
        var verdicts = GoalongWorkVerdicts()
        let raw = try await read(verdicts)
        XCTAssertEqual(raw[3].parts.work, 0); XCTAssertGreaterThan(raw[3].parts.unclassified, 0)
        let first = await reads()
        let again = try await read(verdicts), second = await reads()
        XCTAssertEqual(again, raw); XCTAssertEqual(second, first, "Nothing changed: nothing read")
        verdicts.contexts[key(screen)] = .init(verdict: .work, task: "Atlas")
        let classified = try await read(verdicts), third = await reads()
        XCTAssertGreaterThan(classified[3].parts.work, 0); XCTAssertEqual(third, first + 1, "Only the day that has this window")
        XCTAssertEqual(classified[3].parts.total, raw[3].parts.total, accuracy: 0.001)
        try write(-2, [video, notes])
        let grown = try await read(verdicts)
        XCTAssertGreaterThan(grown[2].parts.total, raw[2].parts.total)
    }

    func testNothingIsReadWhileEverythingIsSuspended() async throws {
        try write(-1, [screen])
        var pause = GoalongGlobalPause()
        pause.paused = true; pause.revision = "test"; pause.changedAt = now
        try JSONEncoder().encode(pause).write(to: GoalongGlobalPause.file(in: root))
        let model = JournalTrendsModel(reader: GoalongTrendsReader(analytics: analytics()))
        await model.load(now: now, force: false, verdicts: .init())
        XCTAssertTrue(model.suspended); XCTAssertFalse(model.hasFigures); XCTAssertFalse(model.failed)
        XCTAssertEqual(JournalTrendsModel.inFlight, 0)
    }

    func testTheModelReadsEveryWeekAndKeepsAbsencesEmpty() async throws {
        try write(0, [screen]); try write(-7, [screen, screen]); try write(-21, [screen])
        let model = JournalTrendsModel(reader: GoalongTrendsReader(analytics: analytics()))
        let verdicts = GoalongWorkVerdicts([key(screen): .init(verdict: .work)])
        await model.load(now: now, force: false, verdicts: verdicts)
        let four = model.trends(4)
        XCTAssertTrue(model.trends(12).isRead); XCTAssertEqual(model.firstDay, date(-21))
        XCTAssertEqual(four.read.map(\.measuredDays), [1, 0, 1, 1])
        XCTAssertEqual(JournalTrendsText.value(four.weeks[1], .work), "–"); XCTAssertNotEqual(JournalTrendsText.value(four.weeks[2], .work), "–")
        XCTAssertEqual(JournalTrendsText.note(four.weeks[1], .work, usual: nil), "rien d’enregistré")
        XCTAssertEqual(four.read[0].journalStart, date(-21), "The journal began that week")
        XCTAssertEqual(model.trends(12).read[0].value(.work), .nothing)
    }

    func testAReadThatIsCancelledShowsNothingOfItself() async throws {
        try write(-1, [screen])
        let trends = GoalongTrendsReader(analytics: analytics()), now = now, start = date(-4), calendar = calendar
        let task = Task { () -> Bool in
            withUnsafeCurrentTask { $0?.cancel() }
            do { _ = try await trends.week(from: start, now: now, verdicts: .init(), calendar: calendar); return false } catch { return true }
        }
        let stopped = await task.value, reads = await trends.reads
        XCTAssertTrue(stopped); XCTAssertEqual(reads, 0)
    }

    // MARK: Words

    private func week(_ start: Date, work: Double, other: Double = 0, current: Bool = false, firstDay: Date? = nil) -> GoalongTrendWeek {
        let noon = start.addingTimeInterval(12 * 3_600)
        var segments = [GoalongLocalAnalytics.Segment(start: noon, end: noon + work * 60, kind: .work, application: "Figma", bundleIdentifier: nil, host: nil)]
        if other > 0 {
            segments.append(.init(start: noon + work * 60, end: noon + (work + other) * 60, kind: .other, application: "Discord", bundleIdentifier: nil, host: nil))
        }
        return GoalongTrendWeek(start: start, days: [GoalongTrendDay(.init(date: start, end: start + 86_400, state: .ready, segments: segments,
                                                                           eventCount: 1, classifierVersions: []))], isCurrent: current, firstDay: firstDay)
    }
    private func plain(_ text: String?) -> String? {
        text?.replacingOccurrences(of: "\u{00A0}", with: " ").replacingOccurrences(of: "\u{202F}", with: " ")
    }

    func testTheFigureOfAWeekSaysHowItCompares() {
        let past = week(date(-11), work: 60), current = week(date(-4), work: 30, current: true)
        XCTAssertEqual(plain(JournalTrendsText.note(past, .work, usual: 5_400)), "30 min de moins que d’habitude")
        XCTAssertEqual(plain(JournalTrendsText.note(past, .work, usual: 3_610)), "comme d’habitude")
        XCTAssertNil(JournalTrendsText.note(past, .work, usual: nil))
        XCTAssertEqual(plain(JournalTrendsText.note(current, .work, usual: 5_400)), "jusqu’ici · d’habitude 1 h 30")
        XCTAssertEqual(JournalTrendsText.note(current, .work, usual: 5_400, short: true), "jusqu’ici")
        XCTAssertEqual(plain(JournalTrendsText.detail(current, .work, usual: 5_400)), "cette semaine jusqu’ici · d’habitude 1 h 30")
        XCTAssertEqual(plain(JournalTrendsText.detail(past, .work, usual: 5_400)), "Semaine du 6 juillet · 30 min de moins que d’habitude")
        XCTAssertEqual(plain(JournalTrendsText.measured(past)), nil, "Every day of that week was measured")
    }

    func testTheChangeIsSaidInWords() {
        func text(_ minutes: [Double], _ metric: GoalongTrendMetric = .work) -> String? {
            let weeks = minutes.enumerated().map { index, value in
                week(date(-4 - 7 * (minutes.count - 1 - index)), work: value, other: value, current: index == minutes.count - 1)
            }
            return plain(JournalTrendsText.change(GoalongTrends(weeks: weeks), metric).map { $0.before + $0.figure + $0.after })
        }
        XCTAssertEqual(text([60, 70, 90, 5]), "Tu travailles 30 min de plus par semaine qu’il y a 4 semaines.")
        XCTAssertEqual(text([90, 70, 60, 5], .longest), "Tu te concentres 30 min de moins sans pause qu’il y a 4 semaines.")
        XCTAssertEqual(text([90, 70, 60, 5], .other), "Tu passes 30 min de moins par semaine hors travail qu’il y a 4 semaines.")
        XCTAssertEqual(text([60, 70, 60.2, 5]), "Aucun vrai changement en 4 semaines.")
        XCTAssertEqual(text([60, 5]), "Pas encore assez de semaines pour comparer.")
        XCTAssertNil(JournalTrendsText.change(GoalongTrends(weeks: [nil]), .work))
        XCTAssertEqual(text([600, 4, 2, 5]), "Il manque des mesures pour comparer : 2 semaines ont trop peu de jours mesurés.")
        XCTAssertEqual(text([600, 4, 5]), "Il manque des mesures pour comparer : 1 semaine a trop peu de jours mesurés.")
        XCTAssertEqual(JournalTrendsText.note(week(date(-11), work: 4), .work, usual: 5_400), "trop peu de mesures pour comparer")
    }

    func testWhatKeepsTheWeeksFromBeingComparedIsSaid() {
        func text(_ thin: Int, _ unsorted: Int) -> String? { JournalTrendsText.missing(thin: thin, unsorted: unsorted, .week) }
        XCTAssertNil(text(0, 0))
        XCTAssertEqual(text(0, 1), "Pas de comparaison pour l’instant : 1 semaine a trop de temps à classer.")
        XCTAssertEqual(text(2, 3), "Pas de comparaison pour l’instant : 2 semaines ont trop peu de jours mesurés, 3 ont trop de temps à classer.")
    }

    func testAShareIsNeverRoundedToAll() {
        XCTAssertEqual(plain(JournalTrendsText.share(.init(work: 9_999, other: 1))), "99 % de travail")
        XCTAssertEqual(plain(JournalTrendsText.share(.init(work: 1, other: 9_999))), "1 % de travail")
        XCTAssertEqual(plain(JournalTrendsText.share(.init(work: 60))), "100 % de travail")
        XCTAssertEqual(JournalTrendsText.share(.init(other: 60, unclassified: 10)), "Hors travail")
        XCTAssertEqual(JournalTrendsText.share(.init(other: 10, unclassified: 60)), "À classer")
        XCTAssertEqual(plain(JournalTrendsText.share(.init(work: 1, unclassified: 99))), "99 % à classer", "« 1 % de travail » would read as a day without work")
        XCTAssertEqual(plain(JournalTrendsText.share(.init(work: 60, unclassified: 40))), "60 % de travail")
    }

    func testTheFirstCurvesComeAfterSevenDays() {
        XCTAssertEqual(JournalTrendsPage.firstCurves(firstDay: nil, now: now), date(7))
        XCTAssertEqual(JournalTrendsPage.firstCurves(firstDay: date(-6), now: now), date(1))
        XCTAssertNil(JournalTrendsPage.firstCurves(firstDay: date(-7), now: now))
    }

    func testTheFirstOfAMonthIsWrittenInFull() {
        let june = calendar.date(from: DateComponents(year: 2026, month: 6, day: 1))!
        XCTAssertEqual(JournalTrendsText.week(june), "Semaine du 1er juin")
    }
}
#endif
