#if os(macOS)
import EventKit
import Foundation
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryCore
@testable import LocalHistoryQueryCLI

/// T-mobile D3: the measured pages of the v2 say what the Mac's pages say, from a history written by the test.
@MainActor final class PhoneLinkMeasuresTests: XCTestCase {
    private var world: PhoneLinkV2World!
    private let calendar = Calendar.current
    private var today: Date { calendar.startOfDay(for: world.clock.now) }

    override func setUp() async throws {
        world = try PhoneLinkV2World()
        // Eleven in the morning where the test runs, a Wednesday: the readers count the days of the Mac's calendar.
        world.clock.now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 25, hour: 11))!
        try FileManager.default.createDirectory(at: world.history.appendingPathComponent("events"), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try await world.pair(sharing: PhoneLinkSharing(allowedAt: world.clock.now))
    }
    override func tearDown() async throws { GoalongToday.galleryClock = nil; world.end(); world = nil }

    // MARK: A synthetic history

    private typealias Visit = (app: String, host: String?, title: String, minutes: Int)
    private let screen: Visit = ("Figma", nil, "Fenêtre secrète", 40), video: Visit = ("Safari", "youtube.com", "Page secrète", 12), notes: Visit = ("Notes", nil, "Idées secrètes", 9)
    private func date(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: today)! }
    private func key(_ offset: Int) -> String { FocusCalendar.dayKey(date(offset), calendar: calendar) }
    /// One heartbeat every thirty seconds from 09:00, like the recorder.
    private func write(_ offset: Int, _ visits: [Visit]) throws {
        var clock = date(offset).addingTimeInterval(9 * 3_600), lines = Data()
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        var count = 0
        for visit in visits {
            for step in 0...(visit.minutes * 2) {
                lines += try encoder.encode(HistoryEvent(id: "phone-\(offset)-\(count)", sessionID: "phone", timestamp: clock, kind: step == 0 ? .applicationActivated : .heartbeat,
                    app: AppSnapshot(name: visit.app, bundleIdentifier: "fixture." + visit.app, processIdentifier: 7),
                    window: WindowSnapshot(title: visit.title, role: "AXWindow", subrole: "AXStandardWindow"),
                    url: visit.host.map { URLSnapshot(value: "https://\($0)/adresse-secrete", host: $0, redactionApplied: false) },
                    metadata: ForegroundUsageObservation(observedAt: clock, idleSeconds: 2, isForegroundVisible: true).metadata(at: clock)))
                lines += Data("\n".utf8); count += 1
                if step < visit.minutes * 2 { clock += 30 }
            }
        }
        try lines.write(to: world.history.appendingPathComponent("events/\(key(offset)).jsonl"))
    }
    private func context(_ visit: Visit) -> String {
        GoalongWorkContext.Label(application: visit.app, bundleIdentifier: "fixture." + visit.app, host: visit.host, title: GoalongWorkContext.displayTitle(visit.title)).key
    }
    private func classify() {
        world.verdicts = GoalongWorkVerdicts([context(screen): .init(verdict: .work, task: "Atlas"), context(video): .init(verdict: .other)])
    }
    private func pause() throws {
        var pause = GoalongGlobalPause()
        pause.paused = true; pause.revision = "test"; pause.changedAt = world.clock.now
        try JSONEncoder().encode(pause).write(to: GoalongGlobalPause.file(in: world.history))
    }
    /// The Mac's side reads for itself.
    private var macReader: GoalongAnalyticsReader { let now = world.clock.now; return GoalongAnalyticsReader(root: world.history, now: { now }) }
    private func page(_ path: String) async throws -> (state: String, data: [String: Any]) {
        let object = try PhoneLinkV2World.object(await world.settled(path))
        return (try XCTUnwrap(object["state"] as? String), object["data"] as? [String: Any] ?? [:])
    }
    private func seconds(_ value: TimeInterval) -> Int { Int(value.rounded()) }
    private func concentration() throws -> ConcentrationController {
        let clock = world.clock, blocking = world.blocking
        let value = try ConcentrationController(store: FocusStore(directory: world.root.appendingPathComponent("Focus")), clock: { clock.now }, blocking: { blocking }, runsTimers: false)
        world.concentration = value
        return value
    }

    // MARK: Home

    func testHomeSaysWhatAccueilSays() async throws {
        for offset in [0, -1, -2, -8, -10, -29] { try write(offset, [screen, video, notes]) }
        classify()
        let now = world.clock.now; GoalongToday.galleryClock = { now }
        for (name, period) in PhoneLinkHomePage.periods {
            let home = HomeModel(reader: macReader)
            await home.analytics.load(day: now, count: period.rawValue, verdicts: world.verdicts)
            for _ in 0..<400 where home.analytics.payload?.comparisonPending != false || HomeModel.inFlight > 0 || home.summary?.period != period { try await Task.sleep(nanoseconds: 10_000_000) }
            let summary = try XCTUnwrap(home.summary), (state, data) = try await page("/v2/home?period=\(name)")
            XCTAssertEqual(state, "ready", name)
            let time = try XCTUnwrap(data["time"] as? [String: Any]), bars = try XCTUnwrap(data["bars"] as? [[String: Any]])
            XCTAssertGreaterThan(summary.parts.work, 0)
            XCTAssertEqual(time["work"] as? Int, seconds(summary.parts.work)); XCTAssertEqual(time["other"] as? Int, seconds(summary.parts.other))
            XCTAssertEqual(time["unclassified"] as? Int, seconds(summary.parts.unclassified)); XCTAssertEqual(time["total"] as? Int, seconds(summary.parts.total))
            XCTAssertEqual(time["change"] as? Int, summary.change.map(seconds), name)
            XCTAssertEqual(bars.map { $0["work"] as? Int }, summary.bars.map { seconds($0.parts.work) }); XCTAssertEqual(data["barsTop"] as? Int, seconds(summary.top))
            XCTAssertEqual(bars.map { $0["key"] as? String }, summary.bars.map { period == .today ? String(format: "%02d", calendar.component(.hour, from: $0.id)) : FocusCalendar.dayKey($0.id, calendar: calendar) }, name)
            let usage = try XCTUnwrap(data["usage"] as? [[String: Any]])
            XCTAssertEqual(usage.map { $0["seconds"] as? Int }, summary.usage.map { seconds($0.item.seconds) })
            XCTAssertEqual(usage.first { $0["kind"] as? String == "site" }?["key"] as? String, "youtube.com")
        }
        let refused = await world.send("GET", "/v2/home?period=year"); XCTAssertEqual(refused.status, 400)
    }

    func testHomeWithoutMeasuresSaysNullNotZero() async throws {
        let (state, data) = try await page("/v2/home")
        XCTAssertEqual(state, "ready"); XCTAssertTrue(data["time"] is NSNull); XCTAssertTrue(data["score"] is NSNull); XCTAssertTrue(data["streak"] is NSNull); XCTAssertTrue(data["now"] is NSNull)
        try pause(); world.clock.now += 61
        let (paused, rest) = try await page("/v2/home")
        XCTAssertEqual(paused, "partial"); XCTAssertTrue(rest["time"] is NSNull); XCTAssertNotNil(rest["goals"] as? [Any])
    }

    func testHomeGivesTheDayTheHabitsAndTheGoals() async throws {
        let focus = try concentration(), writer = CalendarPlanWriter(controller: focus)
        _ = try writer.add(.init(title: "Écrire", start: 660, end: 720), day: key(0)); _ = try writer.add(.init(title: "Relire", start: 780, end: 840), day: key(0))
        _ = try writer.add(.init(title: "Demain", start: 540, end: 600), day: key(1))
        XCTAssertTrue(world.habits.save(.simple("Étirements", anchor: "", from: HabitDay(world.clock.now)))); world.habits.toggle(world.habits.habits[0].id)
        _ = world.goals.add("Lire 10 livres dans 3 mois", GoalPhrase.read("Lire 10 livres dans 3 mois", today: world.goals.today), under: nil)
        let (_, data) = try await page("/v2/home")
        let now = try XCTUnwrap(data["now"] as? [String: Any]), mac = HomeToday.make(plan: focus.plan, session: nil, phase: nil, lockedUntil: nil, now: world.clock.now, calendar: calendar)
        XCTAssertEqual(now["title"] as? String, mac.now?.title); XCTAssertEqual(now["start"] as? Int, 660); XCTAssertEqual(now["end"] as? Int, 720)
        XCTAssertEqual((data["slots"] as? [[String: Any]])?.map { $0["title"] as? String }, mac.slots.map(\.title))
        XCTAssertEqual((data["slots"] as? [[String: Any]])?.last?["start"] as? Int, 780)
        XCTAssertEqual((data["tomorrow"] as? [String: Any])?["title"] as? String, "Demain"); XCTAssertEqual((data["tomorrow"] as? [String: Any])?["start"] as? Int, 540)
        XCTAssertEqual((data["habits"] as? [[String: Any]])?.first?["today"] as? String, "done"); XCTAssertEqual((data["habitsToday"] as? [String: Int]), ["done": 1, "due": 1])
        XCTAssertEqual((data["score"] as? [String: Any])?["value"] as? Int, world.habits.digest.value(.today))
        XCTAssertEqual((data["goals"] as? [[String: Any]])?.map { $0["title"] as? String }, world.goals.rules.acting.prefix(4).map(\.title))
    }

    // MARK: Calendar

    func testTheCalendarSaysWhatCalendrierSays() async throws {
        let focus = try concentration(), writer = CalendarPlanWriter(controller: focus)
        _ = try writer.add(.init(title: "Écrire", start: 600, end: 690), day: key(0)); _ = try writer.add(.init(title: "Relire", start: 780, end: 840), day: key(0))
        _ = try writer.add(.init(title: "Demain", start: 540, end: 600), day: key(1)); _ = try focus.addPlanItem(title: "Rapport", day: key(0), estimateMinutes: 60)
        func event(_ id: String, _ offset: Int, _ hour: Double, allDay: Bool = false) -> GoalongRawCalendarEvent {
            .init(id: id, start: allDay ? date(offset) : date(offset).addingTimeInterval(hour * 3_600), end: allDay ? date(offset + 1) : date(offset).addingTimeInterval((hour + 1) * 3_600), allDay: allDay,
                  availability: EKEventAvailability.busy.rawValue, title: id, calendarName: "Agenda secret", attendeeCount: 0)
        }
        world.agenda.events = [event("Dentiste", 1, 14), event("Fête", 2, 0, allDay: true)]; world.readsAgenda = true
        let clock = world.clock
        let model = CalendarModel(controller: focus, directory: world.root.appendingPathComponent("Focus"), source: GoalongCalendarSource(backend: world.agenda), agendaEnabled: { true },
                                  clock: { clock.now }, calendar: calendar, span: .week, defaults: nil)
        await model.load()
        let days = try XCTUnwrap(model.days), first = try XCTUnwrap(days.first).key
        let response = await world.settled("/v2/calendar?from=\(first)&days=\(days.count)"), object = try PhoneLinkV2World.object(response)
        XCTAssertEqual(object["state"] as? String, "ready")
        let data = try XCTUnwrap(object["data"] as? [String: Any]), rows = try XCTUnwrap(data["days"] as? [[String: Any]])
        XCTAssertEqual(rows.map { $0["day"] as? String }, days.map(\.key)); XCTAssertEqual(data["access"] as? String, "ready"); XCTAssertEqual(data["canPlan"] as? Bool, true)
        for (row, day) in zip(rows, days) {
            let blocks = try XCTUnwrap(row["blocks"] as? [[String: Any]])
            XCTAssertEqual(blocks.map { "\($0["title"]!) \($0["start"]!) \($0["end"]!)" }, day.blocks.map { "\($0.title) \($0.start) \($0.end)" })
            XCTAssertEqual(row["hidden"] as? Int, day.hidden); XCTAssertEqual((row["anytime"] as? [[String: Any]])?.map { $0["title"] as? String }, day.anytime.map(\.title))
            for (value, block) in zip(blocks, day.blocks) {
                let can = Set(value["can"] as? [String] ?? [])
                XCTAssertEqual(can.contains("move"), model.canMove(block), block.title); XCTAssertEqual(can.contains("finish"), model.canFinish(block), block.title)
                XCTAssertEqual(can.contains("begin"), model.canBegin(block), block.title)
                if block.kind == .agenda { XCTAssertEqual(can, []) }
            }
        }
        XCTAssertEqual(rows.flatMap { $0["blocks"] as? [[String: Any]] ?? [] }.filter { $0["title"] as? String == "Écrire" }.map { $0["can"] as? [String] }, [["edit", "remove", "finish", "begin"]])
        XCTAssertEqual((data["waiting"] as? [[String: Any]])?.map { $0["title"] as? String }, model.waiting.map(\.title))
        XCTAssertFalse(String(decoding: response.body, as: UTF8.self).contains("Agenda secret"), "hours and titles only")
        // A change on the Mac is read at once, not a minute later.
        let looked = world.agenda.enumerations
        for (offset, titles) in [(0, ["Écrire", "Relire", "Nouveau"]), (1, ["Demain", "Dentiste", "Nouveau"])] {
            _ = try await page("/v2/calendar?from=\(key(offset))&days=1")
            _ = try writer.add(.init(title: "Nouveau", start: 900, end: 930), day: key(offset))
            let again = try await page("/v2/calendar?from=\(key(offset))&days=1").data
            XCTAssertEqual((again["days"] as? [[String: Any]])?.first.flatMap { $0["blocks"] as? [[String: Any]] }?.compactMap { $0["title"] as? String }, titles)
        }
        XCTAssertEqual(world.agenda.enumerations, looked + 2, "the calendar of macOS: once a minute for the same days")
        for query in ["days=0", "days=43", "days=x", "from=2026-13-01", "from=\(key(-63))", "from=\(key(367))"] {
            let refused = await world.send("GET", "/v2/calendar?" + query); XCTAssertEqual(refused.status, 400, query)
        }
    }

    // MARK: Journal

    func testTheJournalSaysWhatJourSaysAndNoTitle() async throws {
        try write(0, [screen, video, notes]); try write(-3, [notes, screen, notes]); classify()
        for offset in [0, -3] {
            let payload = try await macReader.read(ending: date(offset), count: 1, force: false, preview: false, verdicts: world.verdicts), mac = JournalDay(try XCTUnwrap(payload.current.days.last))
            let response = await world.settled("/v2/journal?day=\(key(offset))"), object = try PhoneLinkV2World.object(response), text = String(decoding: response.body, as: UTF8.self)
            XCTAssertEqual(object["state"] as? String, "ready"); XCTAssertEqual(object["day"] as? String, key(offset))
            let data = try XCTUnwrap(object["data"] as? [String: Any]), rows = try XCTUnwrap(data["rows"] as? [[String: Any]])
            XCTAssertGreaterThan(mac.work, 0)
            XCTAssertEqual(data["work"] as? Int, seconds(mac.work)); XCTAssertEqual(data["other"] as? Int, seconds(mac.other)); XCTAssertEqual(data["unclassified"] as? Int, seconds(mac.unclassified))
            XCTAssertEqual(data["incomplete"] as? Bool, mac.isIncomplete)
            // « The windows are still there » depends on who read the journal first: said by the reader both pages share.
            let shared = try await world.reader.read(ending: date(offset), count: 1, force: false, preview: false, verdicts: world.verdicts)
            XCTAssertEqual(data["hasDetail"] as? Bool, JournalDay(try XCTUnwrap(shared.current.days.last)).hasDetail)
            XCTAssertEqual(rows.map { $0["seconds"] as? Int }, mac.blocks.rows.map { $0.block.map { seconds($0.seconds) } })
            XCTAssertEqual(rows.compactMap { $0["title"] as? String }, mac.blocks.blocks.filter { !$0.isMixed }.map(JournalText.title))
            XCTAssertTrue(rows.contains { $0["title"] as? String == "Atlas" && $0["class"] as? String == "work" })
            for secret in ["secr", "https:"] { XCTAssertFalse(text.contains(secret), secret) }
        }
        let empty = try await page("/v2/journal?day=\(key(-5))")
        XCTAssertTrue(empty.data["work"] is NSNull, "a day without a trace is not a day at zero"); XCTAssertEqual((empty.data["rows"] as? [Any])?.count, 0)
        let tomorrow = await world.send("GET", "/v2/journal?day=\(key(1))"); XCTAssertEqual(tomorrow.status, 400)
        try pause(); world.clock.now += 61
        let paused = try await page("/v2/journal"); XCTAssertEqual(paused.state, "off")
    }

    // MARK: Trends

    func testTheTrendsSayWhatTendancesSays() async throws {
        for offset in [0, -1, -7, -9, -21, -60] { try write(offset, [screen, video, notes]) }
        try write(-30, [notes]); classify()
        let model = JournalTrendsModel(reader: GoalongTrendsReader(analytics: macReader))
        await model.load(now: world.clock.now, verdicts: world.verdicts)
        let (state, data) = try await page("/v2/trends?weeks=12"), weeks = try XCTUnwrap(data["weeks"] as? [[String: Any]]), mac = model.trends(12)
        XCTAssertEqual(state, "ready"); XCTAssertEqual(weeks.count, 12)
        for (row, week) in zip(weeks, mac.read) {
            XCTAssertEqual(row["start"] as? String, FocusCalendar.dayKey(week.start, calendar: calendar)); XCTAssertEqual(row["measuredDays"] as? Int, week.measuredDays)
            XCTAssertEqual(row["work"] as? Int, week.value(.work).seconds.map(seconds)); XCTAssertEqual(row["other"] as? Int, week.value(.other).seconds.map(seconds))
            XCTAssertEqual(row["longest"] as? Int, week.value(.longest).seconds.map(seconds))
        }
        XCTAssertEqual(weeks.last?["current"] as? Bool, true); XCTAssertGreaterThan(weeks.last?["work"] as? Int ?? 0, 0)
        XCTAssertTrue(weeks[0]["work"] is NSNull && weeks[0]["unclassified"] is NSNull, "no journal yet")
        let only = try XCTUnwrap(weeks.first { ($0["measuredDays"] as? Int) == 1 && $0["work"] is NSNull }); XCTAssertGreaterThan(only["unclassified"] as? Int ?? 0, 0)
        let days = mac.read.flatMap(\.days), apps = GoalongTrends.rows(days, by: .application), sites = GoalongTrends.rows(days, by: .website), top = try XCTUnwrap(data["top"] as? [[String: Any]])
        XCTAssertEqual(top.map { $0["seconds"] as? Int }, (apps + sites).map { seconds($0.parts.total) })
        XCTAssertEqual((data["tasks"] as? [[String: Any]])?.map { $0["name"] as? String }, ["Atlas"]); XCTAssertTrue(data["health"] is NSNull)
        let refused = await world.send("GET", "/v2/trends?weeks=5"); XCTAssertEqual(refused.status, 400)
    }

    // MARK: The window closed

    /// No page of the Mac was opened since the launch: what only a page reads or turns at midnight is read for the phone.
    func testWithTheWindowClosedTheHabitsAndTheWorkoutsAreRead() async throws {
        let written = TrainingStore(folder: { [root = world.root] in root.appendingPathComponent("Training", isDirectory: true) })
        XCTAssertTrue(written.save(Workout(name: "Course", steps: []), days: [1, 3, 5], now: date(-10)))
        let trends = try await page("/v2/trends?weeks=4").data, weeks = try XCTUnwrap(trends["weeks"] as? [[String: Any]])
        let mac = TrainingHistory(book: written.book, runs: written.runs, starts: GoalongTrends.weekStarts(count: 4, now: world.clock.now, calendar: calendar), now: world.clock.now).weeks
        XCTAssertEqual(weeks.map { ($0["workouts"] as? [String: Int])?["planned"] }, mac.map { $0?.total }); XCTAssertGreaterThan(mac.last??.total ?? 0, 0)

        XCTAssertTrue(world.habits.save(.time("Travail", minutes: 60, days: Habit.everyDay, from: HabitDay(date(-3))))); XCTAssertTrue(world.habits.save(.simple("Lire", from: HabitDay(date(-3)))))
        let home = try await page("/v2/home")
        XCTAssertEqual(home.state, "ready"); XCTAssertEqual((home.data["habits"] as? [[String: Any]])?.map { $0["today"] as? String }, ["done", "open"])
        world.clock.now = date(1).addingTimeInterval(9 * 3_600)
        let journal = try await page("/v2/journal?day=\(key(0))").data
        XCTAssertEqual((journal["habits"] as? [[String: Any]])?.map { $0["m"] as? String }, ["done", "open"], "the day turned, no page was there")
    }

    func testAPhoneThatLooksWritesNothing() async throws {
        let routine = Routine(name: "Matin", minute: 420, start: .time, days: Habit.everyDay, steps: [.init(name: "A", seconds: 60), .init(name: "B", seconds: 60)], created: HabitDay(date(-9)))
        XCTAssertTrue(world.routines.save(routine))
        let player = RoutinePlayer(centers: { [routines = world.routines, checkin = world.checkin] in (routines, checkin) }, uptime: { 0 }, flashes: 0, sound: { _, _ in })
        player.start(routine.id); player.done(); player.close()
        let book = world.routines.book; XCTAssertNotNil(book.place)
        world.clock.now = date(1).addingTimeInterval(9 * 3_600)
        for name in ["home", "calendar", "journal", "trends"] { _ = await world.settled("/v2/" + name) }
        XCTAssertEqual(world.routines.book, book, "the place left yesterday is closed by the Mac, not by a phone")
        let home = try await page("/v2/home").data; XCTAssertEqual(home["routinesToday"] as? [String: Int], ["done": 0, "due": 1])
    }

    // MARK: Rights

    func testWhatIsNotSharedIsNull() async throws {
        try write(0, [screen, video]); classify()
        XCTAssertTrue(world.service.setSharing(PhoneLinkSharing(allowedAt: world.clock.now, journal: false), for: PhoneLinkV2World.phone))
        let home = try await page("/v2/home").data
        XCTAssertTrue(home["usage"] is NSNull); XCTAssertNotNil(home["time"] as? [String: Any])
        for name in ["journal", "trends"] { let denied = try await page("/v2/" + name).state; XCTAssertEqual(denied, "denied") }
        XCTAssertTrue(world.service.setSharing(PhoneLinkSharing(allowedAt: world.clock.now, checkins: false, health: true), for: PhoneLinkV2World.phone))
        let journal = try await page("/v2/journal").data; XCTAssertTrue(journal["checkins"] is NSNull)
        let trends = try await page("/v2/trends").data, health = try XCTUnwrap(trends["health"] as? [String: [Any]])
        XCTAssertEqual(health["steps"]?.count, 4); XCTAssertTrue(health["steps"]?.allSatisfy { $0 is NSNull } == true, "not measured")
        XCTAssertTrue(world.service.setSharing(PhoneLinkSharing(allowedAt: world.clock.now), for: PhoneLinkV2World.phone))
        let answered = try await page("/v2/journal").data; XCTAssertEqual((answered["checkins"] as? [Any])?.count, 0)
    }

    // MARK: Reading

    private actor Gate {
        private var waiting: [CheckedContinuation<Void, Never>] = [], isOpen = false
        func pass() async { if !isOpen { await withCheckedContinuation { waiting.append($0) } } }
        func open() { isOpen = true; waiting.forEach { $0.resume() }; waiting = [] }
    }
    private func settle(_ reads: () -> Bool) async { for _ in 0..<400 where !reads() { try? await Task.sleep(nanoseconds: 5_000_000) } }

    func testALongReadSaysReadingAtOnceThenItsParts() async throws {
        let clock = world.clock, gate = Gate(), second = Gate(), reading = PhoneLinkReading<Int, String>(clock: { clock.now }, patience: .milliseconds(50))
        let read: PhoneLinkReading<Int, String>.Read = { publish in await gate.pass(); await publish("part"); await second.pass(); return "whole" }
        let started = ContinuousClock.now
        let quiet = await reading.answer(1, waits: false, read: read); XCTAssertTrue(quiet.isReading); XCTAssertNil(quiet.value)
        let asked = await reading.answer(1, waits: true, read: read); XCTAssertTrue(asked.isReading); XCTAssertNil(asked.value)
        XCTAssertLessThan(ContinuousClock.now - started, .seconds(5)); XCTAssertEqual(reading.reads, 1, "one read, however many ask")
        await gate.open()
        var part = await reading.answer(1, waits: true, read: read)
        for _ in 0..<100 where part.value == nil { part = await reading.answer(1, waits: true, read: read) }
        XCTAssertEqual(part.value, "part"); XCTAssertTrue(part.isReading)
        await second.open()
        var whole = await reading.answer(1, waits: true, read: read)
        for _ in 0..<100 where whole.isReading { whole = await reading.answer(1, waits: true, read: read) }
        XCTAssertEqual(whole.value, "whole"); XCTAssertEqual(reading.reads, 1)
    }

    func testAMeasureIsReadAgainAfterAMinuteOrAChangeAndOnlyWhenAsked() async throws {
        let clock = world.clock, reading = PhoneLinkReading<Int, Date>(clock: { clock.now }, patience: .seconds(5))
        func ask() async -> PhoneLinkReading<Int, Date>.Answer { let now = clock.now; return await reading.answer(1, waits: true) { _ in now } }
        let first = await ask(), start = clock.now; XCTAssertEqual(first.value, start); XCTAssertEqual(first.at, start)
        clock.now += 59; let same = await ask(); XCTAssertEqual(same.value, start); XCTAssertEqual(reading.reads, 1)
        clock.now += 1; let next = await ask(); XCTAssertEqual(next.value, start + 60); XCTAssertEqual(reading.reads, 2)
        reading.expire(); XCTAssertEqual(reading.reads, 2, "nobody asked"); _ = await ask(); XCTAssertEqual(reading.reads, 3)
        clock.now -= 3_600; _ = await ask(); XCTAssertEqual(reading.reads, 4, "the clock went back: read again")
        // A tag never waits: the last figures, while the new ones are read.
        clock.now += 61
        let gate = Gate(), kept = await reading.answer(1, waits: false) { _ in await gate.pass(); return .distantFuture }
        XCTAssertNotNil(kept.value); XCTAssertFalse(kept.isReading); await gate.open()
        await settle { reading.reads == 5 }
    }

    func testAFileThatCannotBeReadKeepsTheLastFiguresAndAPauseDoesNot() async throws {
        struct Broken: Error {}
        let clock = world.clock, reading = PhoneLinkReading<Int, String>(clock: { clock.now }, patience: .seconds(5))
        _ = await reading.answer(1, waits: true) { _ in "a" }
        clock.now += 61; let broken = await reading.answer(1, waits: true) { _ in throw Broken() }
        XCTAssertEqual(broken.value, "a"); XCTAssertEqual(broken.failure, .unreadable)
        clock.now += 61; let paused = await reading.answer(1, waits: true) { _ in throw GoalongGlobalPause.PauseError.active }
        XCTAssertNil(paused.value); XCTAssertEqual(paused.failure, .paused)
        let never = await reading.answer(2, waits: true) { _ in throw Broken() }; XCTAssertNil(never.value); XCTAssertEqual(never.failure, .unreadable)
    }

    func testTheTagsStartTheReadsAndNobodyWaits() async throws {
        try write(0, [screen]); classify()
        let first = try PhoneLinkV2World.object(await world.send("GET", "/v2/now"))
        XCTAssertEqual(Set(((first["data"] as? [String: Any])?["tags"] as? [String: String] ?? [:]).keys), ["goals", "home", "calendar", "journal", "trends"])
        var tags: [String: String] = [:]
        for name in ["home", "calendar", "journal", "trends"] { tags[name] = PhoneLinkV2World.tag(await world.settled("/v2/" + name)) }
        let second = try PhoneLinkV2World.object(await world.send("GET", "/v2/now")), said = (second["data"] as? [String: Any])?["tags"] as? [String: String] ?? [:]
        for (name, tag) in tags { XCTAssertEqual("\"\(said[name] ?? "")\"", tag, name) }
    }

    // MARK: Time

    /// Opt-in: a year of eight-hour days, about 350 000 events, in the folder of the test.
    func testTimeOfAFirstRead() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["GOALONG_PHONE_LINK_TIMING"] == "1", "Opt-in timing of the first reads on a synthetic year")
        for offset in -363...0 { try write(offset, offset == 0 ? [screen, video, notes] : (0..<8).flatMap { _ in [screen, video, notes].map { ($0.app, $0.host, $0.title, $0.minutes) } }) }
        classify()
        for (path, label) in [("/v2/home?period=month", "28 jours (accueil)"), ("/v2/trends?weeks=4", "4 semaines"), ("/v2/trends?weeks=52", "52 semaines"), ("/v2/trends?weeks=52", "52 semaines, relues")] {
            let start = ContinuousClock.now
            _ = await world.send("GET", path); let answered = ContinuousClock.now - start
            for _ in 0..<20_000 {
                if try PhoneLinkV2World.object(await world.send("GET", path))["state"] as? String != "reading" { break }
                try await Task.sleep(nanoseconds: 5_000_000)
            }
            print("PHONE-LINK-TIMING \(label) : première réponse \(answered), lecture finie \(ContinuousClock.now - start)")
            world.clock.now += 61
        }
    }
}
#endif
