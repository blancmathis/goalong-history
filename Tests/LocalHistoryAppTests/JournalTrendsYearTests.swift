#if os(macOS)
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryCore
import LocalHistoryQueryCLI

/// Journal › Tendances: the year, Apple Santé, the answers of the evening and « Comparer avec ». Dates in Paris, whatever the machine.
@MainActor final class JournalTrendsYearTests: XCTestCase {
    private var root = URL(fileURLWithPath: "/dev/null")
    private let calendar: Calendar = {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(identifier: "Europe/Paris")!; value.locale = Locale(identifier: "fr_FR"); value.firstWeekday = 2
        return value
    }()
    /// A Friday.
    private var now: Date { at(2026, 7, 17, 15) }
    private func at(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }
    private func date(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now))! }
    private var weeks: [Date?] { GoalongTrends.weekStarts(count: 12, now: now, calendar: calendar) }
    private var months: [Date?] { GoalongTrends.monthStarts(count: 12, now: now, calendar: calendar) }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("trends-year-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("events"), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    private func plain(_ text: String?) -> String? {
        text?.replacingOccurrences(of: "\u{00A0}", with: " ").replacingOccurrences(of: "\u{202F}", with: " ")
    }
    private func sentence(_ series: JournalTrendSeries) -> String? { plain(series.sentence.map { $0.before + $0.figure + $0.after }) }

    /// The bar of the durations is the same under every topic: what cannot be chosen is grey and says why.
    func testOnlyTheYearOfTheWorkoutsIsGrey() {
        XCTAssertEqual(JournalTrendsPage.greyed(.training), [.year: "Entraînement compte par semaine, 12 au plus."])
        for topic in JournalTrendsTopic.allCases where topic != .training { XCTAssertTrue(JournalTrendsPage.greyed(topic).isEmpty, topic.title) }
    }

    // MARK: The year

    func testAYearIsTwelveCalendarMonths() {
        let starts = GoalongTrends.monthStarts(count: 12, now: now, calendar: calendar)
        XCTAssertEqual(starts.first, at(2025, 8, 1)); XCTAssertEqual(starts.last, at(2026, 7, 1)); XCTAssertEqual(starts.count, 12)
        XCTAssertEqual(GoalongTrends.monthDays(from: at(2026, 7, 1), now: now, calendar: calendar).count, 17, "Not the days to come")
        // The clocks change in these two months.
        for (month, count) in [(3, 31), (2, 28)] {
            let days = GoalongTrends.monthDays(from: at(2026, month, 1), now: now, calendar: calendar)
            XCTAssertEqual(days.count, count); XCTAssertEqual(days.last, at(2026, month, count)); XCTAssertEqual(Set(days).count, count)
        }
        XCTAssertEqual(GoalongTrends.monthDays(from: at(2025, 10, 1), now: now, calendar: calendar).last, at(2025, 10, 31))
    }

    /// Fourteen heartbeats, thirty seconds apart, from 09:00. The reader of today follows the calendar of the machine.
    private func write(_ day: Date, _ local: Calendar) throws {
        let start = day.addingTimeInterval(9 * 3_600)
        let events = (0..<14).map { step -> HistoryEvent in
            let clock = start.addingTimeInterval(Double(step) * 30)
            return HistoryEvent(id: "year-\(day.timeIntervalSince1970)-\(step)", sessionID: "year", timestamp: clock, kind: step == 0 ? .applicationActivated : .heartbeat,
                                app: AppSnapshot(name: "Figma", bundleIdentifier: "fixture.Figma", processIdentifier: 7),
                                window: WindowSnapshot(title: "Accueil", role: "AXWindow", subrole: "AXStandardWindow"),
                                metadata: ForegroundUsageObservation(observedAt: clock, idleSeconds: 2, isForegroundVisible: true).metadata(at: clock))
        }
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        let lines = try events.map { String(decoding: try encoder.encode($0), as: UTF8.self) }.joined(separator: "\n") + "\n"
        let parts = local.dateComponents([.year, .month, .day], from: day)
        try Data(lines.utf8).write(to: root.appendingPathComponent(String(format: "events/%04d-%02d-%02d.jsonl", parts.year!, parts.month!, parts.day!)))
    }

    func testTheYearIsReadOnDemandAndAMonthWithoutMeasureStaysEmpty() async throws {
        let local = Calendar.current, now = local.date(from: DateComponents(year: 2026, month: 7, day: 17, hour: 15))!
        func day(_ month: Int, _ day: Int) -> Date { local.date(from: DateComponents(year: 2026, month: month, day: day))! }
        try write(day(7, 15), local); try write(day(5, 12), local); try write(day(4, 20), local)
        let reader = GoalongTrendsReader(analytics: GoalongAnalyticsReader(root: root, now: { now })), model = JournalTrendsModel(reader: reader)
        await model.load(now: now, verdicts: .init())
        XCTAssertEqual(model.monthsRead, 0, "Twelve weeks do not read the year")
        await model.load(now: now, year: true, verdicts: .init())
        let year = model.trends(.year)
        XCTAssertTrue(year.isRead); XCTAssertEqual(model.monthsRead, 12); XCTAssertEqual(model.starts(.year).last, day(7, 1))
        XCTAssertEqual(year.read.map(\.measuredDays), [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 0, 1])
        XCTAssertEqual(year.read[8].journalStart, day(4, 20), "The journal began during that month")
        XCTAssertEqual(year.read[10].value(.work), .nothing)
        let series = JournalTrendSeries(year, .work, period: .month, calendar: local)
        XCTAssertNil(series.columns[10].value); XCTAssertEqual(series.columns[10].figure, "–"); XCTAssertEqual(series.columns[10].detail, "Juin 2026 · rien d’enregistré")
        // The same day says the same in the week and in the month.
        let week = try XCTUnwrap(model.trends(.four).read.last)
        XCTAssertEqual(week.parts.total, year.read[11].parts.total, accuracy: 0.001); XCTAssertGreaterThan(week.parts.total, 0)
        XCTAssertEqual(JournalTrendsModel.inFlight, 0)
    }

    func testAYearThatIsStoppedShowsNothingOfTheMonthUnderWay() async throws {
        let local = Calendar.current, now = local.date(from: DateComponents(year: 2026, month: 7, day: 17, hour: 15))!
        try write(local.date(from: DateComponents(year: 2026, month: 7, day: 15))!, local)
        let reader = GoalongTrendsReader(analytics: GoalongAnalyticsReader(root: root, now: { now })), model = JournalTrendsModel(reader: reader)
        let task = Task { @MainActor in
            withUnsafeCurrentTask { $0?.cancel() }
            await model.load(now: now, year: true, verdicts: .init())
        }
        await task.value
        let reads = await reader.reads
        XCTAssertEqual(model.monthsRead, 0); XCTAssertEqual(reads, 0); XCTAssertFalse(model.failed); XCTAssertFalse(model.busy); XCTAssertEqual(JournalTrendsModel.inFlight, 0)
    }

    func testTheWordsOfAMonth() {
        XCTAssertEqual(JournalTrendPeriod.month.name(at(2026, 5, 1), calendar: calendar), "Mai 2026")
        XCTAssertEqual(JournalTrendsText.axis(at(2026, 6, 1), period: .month, calendar: calendar), "juin")
        XCTAssertEqual(JournalTrendsText.soFar("jusqu’ici · d’habitude 63 h", .month), "ce mois-ci pour l’instant · d’habitude 63 h")
        XCTAssertEqual(JournalTrendPeriod.month.since(12, start: at(2025, 8, 1), calendar: calendar), "qu’en août 2025")
        XCTAssertEqual(JournalTrendPeriod.week.since(12, start: at(2026, 4, 27), calendar: calendar), "qu’il y a 12 semaines")
        XCTAssertEqual(JournalTrendsRange.year.columns, 12); XCTAssertEqual(JournalTrendsRange.four.columns, 4)
    }

    // MARK: Means and sums

    func testAMeanSkipsTheDaysWithoutDataAndAnEmptyWeek() {
        // Two nights in each finished week but one; the current week has one.
        var values: [(date: Date, value: Double)] = []
        for (index, start) in weeks.compactMap({ $0 }).enumerated() where index != 4 {
            let hours = index < 6 ? 6.5 : 7.0
            values.append((date: start, value: hours * 3_600))
            if index < 11 { values.append((date: calendar.date(byAdding: .day, value: 6, to: start)!, value: hours * 3_600)) }
        }
        let series = JournalTrendSeries(.sleep, values: values, starts: weeks, now: now, calendar: calendar)
        XCTAssertEqual(series.columns.count, 12); XCTAssertEqual(series.finished, 10); XCTAssertTrue(series.canCompare)
        XCTAssertNil(series.columns[4].value); XCTAssertEqual(series.columns[4].figure, "–"); XCTAssertEqual(series.columns[4].note, "rien d’enregistré")
        XCTAssertEqual(series.columns[0].value ?? 0, 6.5 * 3_600, accuracy: 0.001)
        XCTAssertEqual(series.usual ?? 0, 6.75 * 3_600, accuracy: 0.001, "Five weeks at 6 h 30, five at 7 h; not the current one")
        XCTAssertEqual(plain(series.columns[0].measured), "2 jours mesurés sur 7")
        XCTAssertEqual(plain(series.columns[11].detail), "cette semaine · 15 min de plus que d’habitude")
        XCTAssertEqual(sentence(series), "Tu dors 30 min de plus par jour qu’il y a 12 semaines.")
    }

    func testASumIsZeroOnlyAfterItsFirstTrace() {
        let first = at(2026, 3, 10)
        let series = JournalTrendSeries(.training, values: [(date: first, value: 1), (date: at(2026, 5, 4), value: 1), (date: at(2026, 5, 6), value: 1)],
                                        starts: months, since: first, now: now, period: .month, calendar: calendar)
        XCTAssertNil(series.columns[6].value, "February: before the first session")
        XCTAssertEqual(series.columns[7...11].map(\.value), [1, 0, 2, 0, 0])
        XCTAssertFalse(series.columns[7].isWhole, "The month of the first session is only a part")
        XCTAssertEqual(series.columns[11].shortNote, "jusqu’ici")
        // An import can leave workouts out: an empty month is unknown.
        let imported = JournalTrendSeries(.workouts, values: [(date: first, value: 1)], starts: months, now: now, period: .month, calendar: calendar)
        XCTAssertNil(imported.columns[8].value)
    }

    // MARK: Compare

    private func series(_ data: JournalTrendData, _ values: [Double?]) -> JournalTrendSeries {
        let dated = zip(weeks, values).compactMap { start, value -> (date: Date, value: Double)? in
            guard let start, let value else { return nil }
            return (date: start, value: value)
        }
        return JournalTrendSeries(data, values: dated, starts: weeks, now: now, calendar: calendar)
    }
    func testTwoMeasuresAreLinkedOnlyWhenMostWeeksAgree() {
        let up: [Double?] = [1, 5, 1, 5, 1, 5, 1, 5, 1, 5, 1, 5], down = up.map { value in value.map { 6 - $0 } }
        let a = series(.energy, up), same = series(.evening, up), other = series(.evening, down)
        XCTAssertEqual(JournalTrendLink(a, same), .init(together: 11, total: 11), "Never the current week")
        XCTAssertEqual(JournalTrendLink(a, other), .init(together: 0, total: 11))
        func words(_ link: JournalTrendLink, _ period: JournalTrendPeriod = .week) -> String { let text = link.sentence(period); return text.before + text.figure + text.after }
        XCTAssertEqual(words(.init(together: 9, total: 11)), "Elles bougent ensemble : 9 semaines sur 11. Un lien, pas une preuve.")
        XCTAssertEqual(words(.init(together: 2, total: 11)), "L’une monte quand l’autre descend : 9 semaines sur 11.")
        XCTAssertEqual(words(.init(together: 7, total: 11)), "Pas de lien net : du même côté de l’habitude 7 semaines sur 11, il en faut 9.")
        XCTAssertEqual(words(.init(together: 7, total: 9), .month), "Pas de lien net : du même côté de l’habitude 7 mois sur 9, il en faut 8.")
        XCTAssertEqual(words(.init(together: 7, total: 7)), "Trop peu de semaines en commun pour le dire.")
        let short = series(.sleep, [nil, nil, nil, nil, 1, 2, 3, 4, 5, 6, 7, 8])
        XCTAssertEqual(short.finished, 7); XCTAssertFalse(short.canCompare, "Seven finished weeks: no menu")
    }

    func testOnlyWhatHasDataIsOffered() {
        var material = JournalTrendsMaterial(trends: GoalongTrends(weeks: Array(repeating: nil, count: 12)), starts: weeks, period: .week, now: now, calendar: calendar)
        XCTAssertEqual(material.available, [.work, .longest, .other]); XCTAssertFalse(material.isPresent(.work))
        material.health = [JournalHealthDay(date: date(-200), sleep: 25_000), JournalHealthDay(date: date(-3), steps: 4_000)]
        material.evenings = [JournalEvening(date: date(-1), energy: 4)]
        XCTAssertEqual(material.available, [.work, .longest, .other, .sleep, .steps, .energy])
        XCTAssertFalse(material.isPresent(.sleep), "Known, but not in these weeks"); XCTAssertTrue(material.isPresent(.steps))
    }

    func testTheHourBeforeMidnightOfAnotherNightIsNotANight() {
        var material = JournalTrendsMaterial(trends: GoalongTrends(weeks: Array(repeating: nil, count: 12)), starts: weeks, period: .week, now: now, calendar: calendar)
        material.health = [JournalHealthDay(date: date(-16), sleep: 25_000), JournalHealthDay(date: date(-9), sleep: 3_300), JournalHealthDay(date: date(-2), sleep: 25_200)]
        let sleep = material.series(.sleep)
        XCTAssertEqual(sleep.columns.compactMap(\.value), [25_000, 25_200], "No week at 55 min")
        XCTAssertEqual(material.rows(.sleep, column: nil).map(\.sleep), [25_200, 3_300, 25_000], "The day still shows what was imported")
        XCTAssertNil(JournalTrendData.sleep.difference(120), "Two minutes are not a change")
        XCTAssertNotNil(JournalTrendData.sleep.difference(-600))
    }

    // MARK: Apple Santé

    private func importHealth() throws {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX"); format.timeZone = calendar.timeZone; format.dateFormat = "yyyy-MM-dd HH:mm:ss xx"
        func record(_ type: String, _ value: String, _ unit: String, _ start: Date, _ end: Date) -> String {
            "<Record type=\"\(type)\" sourceName=\"Montre\" unit=\"\(unit)\" value=\"\(value)\" startDate=\"\(format.string(from: start))\" endDate=\"\(format.string(from: end))\"/>"
        }
        // One night over midnight, from 23:00 to 07:00.
        let body = record("HKCategoryTypeIdentifierSleepAnalysis", "HKCategoryValueSleepAnalysisAsleepCore", "", at(2026, 7, 13, 23), at(2026, 7, 14, 7))
            + record("HKQuantityTypeIdentifierRestingHeartRate", "53", "count/min", at(2026, 7, 14, 7), at(2026, 7, 14, 7, 1))
            + record("HKQuantityTypeIdentifierStepCount", "4200", "count", at(2026, 7, 14, 8), at(2026, 7, 14, 9))
        let xml = Data("<?xml version=\"1.0\"?><HealthData locale=\"fr_FR\"><ExportDate value=\"\(format.string(from: at(2026, 7, 16)))\"/>\(body)</HealthData>".utf8)
        let options = GoalongHealthImportOptions(from: at(2026, 7, 1), through: at(2026, 7, 15), timezone: calendar.timeZone)
        try GoalongHealthArchive.save(GoalongHealthImport.read(data: xml, options: options), root: root)
    }

    func testTheImportGivesSleepPerDayStepsAndPulse() async throws {
        let reader = JournalHealthReader(root: root)
        let none = try await reader.read(now: now, calendar: calendar)
        XCTAssertEqual(none, .init(), "Never imported")
        try importHealth()
        let read = try await reader.read(now: now, calendar: calendar)
        XCTAssertEqual(read.days, [JournalHealthDay(date: at(2026, 7, 13), sleep: 3_600), JournalHealthDay(date: at(2026, 7, 14), sleep: 7 * 3_600, steps: 4_200, pulse: 53)],
                       "Cut at midnight, as the import counts it")
        let first = await reader.reads
        _ = try await reader.read(now: now, calendar: calendar)
        let second = await reader.reads
        XCTAssertEqual(second, first, "Nothing changed: nothing read")

        let file = root.appendingPathComponent("health/2026-07-14.json")
        try Data("{}".utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        let damaged = try await reader.read(now: now, calendar: calendar)
        XCTAssertEqual(damaged.days.count, 1); XCTAssertEqual(damaged.unreadable, 1)
    }

    func testADayImportedBeforeItsEndIsNotAShortNight() throws {
        try importHealth()
        let data = try GoalongHealthArchive.read(day: "2026-07-14", root: root)
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(text.contains("\"completed\""))
        let cut = try JournalHealthDay.decode(Data(text.replacingOccurrences(of: "\"completed\"", with: "\"in-progress\"").utf8), date: at(2026, 7, 14))
        XCTAssertNil(cut.sleep); XCTAssertNil(cut.steps); XCTAssertEqual(cut.pulse, 53)
    }

    func testNothingOfTheImportIsReadWhileEverythingIsSuspended() async throws {
        try importHealth()
        var pause = GoalongGlobalPause()
        pause.paused = true; pause.revision = "test"; pause.changedAt = now
        try JSONEncoder().encode(pause).write(to: GoalongGlobalPause.file(in: root))
        let model = JournalHealthModel(reader: JournalHealthReader(root: root))
        await model.load(now: now, calendar: calendar)
        XCTAssertFalse(model.isImported); XCTAssertEqual(JournalHealthModel.inFlight, 0)
    }

    // MARK: The evening, the days, the lines

    func testOnlyTheAnswersOfTheEveningCount() {
        var book = CheckinBook()
        let day = HabitDay(key: "2026-07-14")!
        book.keep(.init(kind: .morning, day: day, minute: 500, answers: ["energy": .scale(5)]))
        book.keep(.init(kind: .evening, day: day, minute: 1_300, answers: ["energy": .scale(2), "day": .scale(4), "moved": .text("Le plan")]))
        book.keep(.init(kind: .evening, day: day - 1, minute: 1_300, answers: [CheckinQuestion.first: .text("Écrire")]))
        XCTAssertEqual(JournalEvening.all(book, calendar: calendar), [JournalEvening(date: at(2026, 7, 14), energy: 2, day: 4, moved: "Le plan")])
    }

    func testTheDaysAreThoseOfTheWeekChosen() {
        let material = JournalTrendsMaterial(trends: GoalongTrends(weeks: Array(repeating: nil, count: 12)), starts: weeks, period: .week, now: now,
                                             health: [JournalHealthDay(date: date(-8), sleep: 25_000), JournalHealthDay(date: date(-3), sleep: 27_000), JournalHealthDay(date: date(-2), steps: 900)],
                                             evenings: [JournalEvening(date: date(-3), energy: 4), JournalEvening(date: date(-1), day: 3)], calendar: calendar)
        XCTAssertEqual(material.rows(.sleep, column: nil).map(\.date), [date(-3), date(-8)])
        XCTAssertEqual(material.rows(.sleep, column: 10).map(\.date), [date(-8)])
        let rows = material.rows(.health, column: 11)
        XCTAssertEqual(rows.map(\.date), [date(-1), date(-2), date(-3)]); XCTAssertEqual(rows.last?.energy, 4); XCTAssertEqual(rows.last?.sleep, 27_000)
        XCTAssertEqual(JournalTrendsBodyColumn.shown(.health, rows, isNarrow: false), [.energy, .evening, .sleep, .steps])
        XCTAssertEqual(JournalTrendsBodyColumn.sort(rows, by: .sleep, ascending: true).map(\.date), [date(-3), date(-1), date(-2)], "Days without a value last")
        XCTAssertEqual(plain(JournalTrendsBodyCard.spoken(rows[2], [.energy, .sleep, .pulse], calendar: calendar)), "mardi 14 juillet, Énergie 4 sur 5, Sommeil 7 h 30")
    }

    func testTheOverviewKeepsSixLinesAtMostAndOneAtLeast() {
        let all = JournalTrendData.allCases
        var shown = JournalTrendsShown("")
        XCTAssertEqual(shown.data(all), Array(all.prefix(6))); XCTAssertFalse(shown.canChange(.pulse, all))
        shown.change(.other, all); shown.change(.pulse, all)
        XCTAssertEqual(shown.data(all), [.work, .longest, .sleep, .steps, .training, .pulse])
        XCTAssertEqual(JournalTrendsShown(shown.text), shown)
        var alone = JournalTrendsShown("work,plus-tard,sleep")
        XCTAssertEqual(alone.data([.work, .longest, .other]), [.work]); XCTAssertFalse(alone.canChange(.work, [.work, .longest, .other]))
        alone.change(.longest, [.work, .longest, .other])
        XCTAssertEqual(alone.text, "work,longest,plus-tard,sleep", "What is not known now is kept")
        XCTAssertEqual(JournalTrendsShown("plus-tard").data([.work, .longest]), [.work, .longest])
    }
}
#endif
