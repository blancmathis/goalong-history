#if os(macOS)
import Foundation
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// T-mobile D2: the read-only pages `/v2/habits`, `/v2/checkins`, `/v2/focus`, `/v2/blocking`, `/v2/settings`, and what
/// `/v2/now` says of the session and of the questions.
@MainActor final class PhoneLinkV2PagesTests: XCTestCase {
    private var worlds: [PhoneLinkV2World] = []
    override func tearDown() async throws { worlds.forEach { $0.end() }; worlds = [] }

    private func world(_ lists: [BlockList] = []) async throws -> PhoneLinkV2World {
        let value = try PhoneLinkV2World(lists: lists)
        worlds.append(value)
        try await value.pair(sharing: PhoneLinkSharing(allowedAt: value.clock.now))
        return value
    }
    private func hour(_ hour: Int, _ world: PhoneLinkV2World, minute: Int = 0) {
        world.clock.now = Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: world.clock.now)!
    }
    private func focus(_ world: PhoneLinkV2World) throws -> ConcentrationController {
        let clock = world.clock, blocking = world.blocking
        let controller = try ConcentrationController(store: FocusStore(directory: world.root.appendingPathComponent("Focus")), clock: { clock.now },
                                                     blocking: { blocking }, runsTimers: false)
        world.concentration = controller
        return controller
    }
    private func state(_ world: PhoneLinkV2World, _ path: String) async throws -> String? {
        try PhoneLinkV2World.object(await world.send("GET", path))["state"] as? String
    }
    private func session(_ world: PhoneLinkV2World) async throws -> [String: Any] {
        let data = try await world.data("/v2/focus")
        return try XCTUnwrap(data["session"] as? [String: Any])
    }
    private func rows(_ value: Any?) throws -> [[String: Any]] { try XCTUnwrap(value as? [[String: Any]]) }
    private func json(_ value: Any?) -> String { String(decoding: PhoneLinkJSON.data(value ?? NSNull()), as: UTF8.self) }
    /// The same after a trip through a phone's reader, where 0.55 is a Double again.
    private func read(_ value: Any) throws -> String { json(try JSONSerialization.jsonObject(with: PhoneLinkJSON.data(value))) }
    private func steps(_ routine: Routine, by: RoutineRun.By? = .you) -> [RoutineRun.Step] { routine.steps.map { .init(id: $0.id, name: $0.name, by: by) } }

    // MARK: Habits

    func testHabitsGiveTheMarksOfTheMacsPage() async throws {
        let world = try await world(), today = HabitDay(world.clock.now)
        var measures = HabitMeasures(first: today - 10, isLoaded: true)
        for back in 0...10 { measures.work[today - back] = .init(value: back == 0 ? 200 : 90) }
        let clock = world.clock
        world.habits = HabitsCenter(store: .init(directory: world.root.appendingPathComponent("Other"), name: "habits"), measures: measures, clock: { clock.now })
        let stretch = Habit.simple("S’étirer", anchor: "Après le café", from: today - 10), work = Habit.time("Travail", minutes: 360, days: Habit.everyDay, from: today - 10)
        let times = Habit.count("Séances", times: 5, per: .week, from: today - 10)
        for habit in [stretch, work, times] { XCTAssertTrue(world.habits.save(habit)) }
        world.habits.toggle(stretch.id)

        let first = await world.send("GET", "/v2/habits"), data = try await world.data("/v2/habits"), rules = world.habits.rules
        let rows = try rows(data["habits"])
        XCTAssertEqual(rows.map { $0["name"] as? String }, ["S’étirer", "Travail", "Séances"])
        for (row, habit) in zip(rows, [stretch, work, times]) {
            XCTAssertEqual(json(row["week"]), try read(today.week.map { PhoneLinkMeasures.mark(rules.mark(habit, $0)) }), habit.name)
            XCTAssertEqual((row["month"] as? [Any])?.count, 30); XCTAssertEqual(row["streak"] as? Int, rules.streak(habit)?.days)
        }
        XCTAssertEqual(rows[0]["today"] as? String, "done"); XCTAssertEqual(rows.map { $0["canTick"] as? Bool }, [true, false, false], "a measured habit is never ticked")
        XCTAssertTrue(String(decoding: first.body, as: UTF8.self).contains(#""today":{"m":"part","share":0.55}"#), "written without a binary tail")
        XCTAssertEqual(json(rows[1]["amount"]), #"{"aim":21600,"got":12000}"#); XCTAssertEqual(json(rows[1]["target"]), #"{"seconds":21600,"weekdays":[1,2,3,4,5,6,7]}"#)
        let total = try XCTUnwrap(rules.week(work, of: today)); XCTAssertEqual((rows[1]["weekTotal"] as? [String: Any])?["got"] as? Int, Int(total.got * 60))
        XCTAssertEqual(rows[2]["today"] as? String, "unmeasured"); XCTAssertTrue(rows[2]["amount"] is NSNull, "not measured is null, never 0"); XCTAssertTrue(rows[2]["weekTotal"] is NSNull)
        XCTAssertEqual((data["advice"] as? [String: Any])?["minutes"] as? Int, rules.advice?.minutes); XCTAssertNotNil(rules.advice)

        clock.now += 15
        let same = await world.send("GET", "/v2/habits", headers: ["if-none-match": PhoneLinkV2World.tag(first) ?? ""]); XCTAssertEqual(same.status, 304)
        let before = rows[0]["rev"] as? String
        world.habits.toggle(stretch.id)
        let after = try self.rows(try await world.data("/v2/habits")["habits"])
        XCTAssertNotEqual(after[0]["rev"] as? String, before); XCTAssertEqual(after[1]["rev"] as? String, rows[1]["rev"] as? String)
    }

    /// What perso added after the contract: a programme says its session, a round its steps, and nothing says « done » for nothing.
    func testAProgrammeAndARoundAreShownAsTheyAre() async throws {
        let world = try await world(), today = HabitDay(world.clock.now)
        let week = ["", "Côtes", "Fractionné", "", "", "Longue", ""], plan = Habit(name: "Course", kind: .plan, created: today - 10, targets: [HabitProgram.target(week, from: today - 10)])
        XCTAssertTrue(world.habits.save(plan))
        let round = Round(name: "Sortir une app", every: 12, start: today - 2, steps: [.init(name: "Construire"), .init(name: "Publier")])
        XCTAssertTrue(world.rounds.save(round)); XCTAssertTrue(world.rounds.save(Round(name: "Arroser", every: 5, start: today)))
        let data = try await world.data("/v2/habits"), row = try XCTUnwrap(rows(data["habits"]).first), rules = world.habits.rules
        XCTAssertEqual(row["kind"] as? String, "plan"); XCTAssertEqual(row["canTick"] as? Bool, true); XCTAssertEqual(row["session"] as? String, "Fractionné")
        XCTAssertEqual((row["target"] as? [String: Any])?["texts"] as? [String], week)
        XCTAssertEqual((data["missedSession"] as? [String: Any])?["text"] as? String, "Côtes"); XCTAssertEqual((data["missedSession"] as? [String: Any])?["to"] as? String, (today + 1).key)
        XCTAssertEqual(json(row["week"]), try read(today.week.map { PhoneLinkMeasures.mark(rules.mark(plan, $0)) }))
        let sent = try rows(data["rounds"]), look = world.rounds.rules.look(world.rounds.rounds[0])
        XCTAssertEqual(sent.map { $0["name"] as? String }, ["Sortir une app", "Arroser"]); XCTAssertEqual(sent.map { $0["simple"] as? Bool }, [false, true])
        XCTAssertEqual(sent[0]["day"] as? Int, 3); XCTAssertEqual((sent[0]["days"] as? [Any])?.count, 12); XCTAssertEqual(sent[0]["total"] as? Int, 2); XCTAssertEqual(sent[0]["dueToday"] as? Bool, look.isDue)
        XCTAssertEqual(try rows(sent[0]["steps"]).map { $0["day"] as? Int }, [1, 12])
        let home = try await world.data("/v2/home"), count = world.rounds.rules.count
        XCTAssertEqual(home["roundsToday"] as? [String: Int], ["done": count.done, "due": count.due]); XCTAssertEqual(try rows(home["rounds"]).map { $0["step"] as? String }, ["Construire", nil])

        // The round closed, and its next one due: shown begun, written by the Mac only.
        world.rounds.toggle(world.rounds.rounds[1].id); world.clock.now += 6 * 86_400
        let book = world.rounds.rules.book, later = try rows(try await world.data("/v2/habits")["rounds"])
        XCTAssertEqual(later[1]["number"] as? Int, 2); XCTAssertEqual(later[1]["dueToday"] as? Bool, true); XCTAssertEqual(world.rounds.rules.book, book)

        let folder = world.root.appendingPathComponent("NewerPrograms"), clock = world.clock
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try Data(#"{"version":99}"#.utf8).write(to: folder.appendingPathComponent("programs.json"))
        world.habits = HabitsCenter(store: .init(directory: folder, name: "habits"), clock: { clock.now })
        let value = try PhoneLinkV2World.object(await world.send("GET", "/v2/habits"))
        XCTAssertEqual(value["state"] as? String, "partial"); XCTAssertEqual((value["data"] as? [String: Any])?["programsReadable"] as? Bool, false)
    }

    func testMeasuresNotReadYetAndAFileThatCannotBeRead() async throws {
        let world = try await world(), today = HabitDay(world.clock.now), clock = world.clock
        world.habits = HabitsCenter(store: .init(directory: world.root.appendingPathComponent("Other"), name: "habits"), clock: { clock.now })
        world.habits.save(.time("Travail", minutes: 60, days: Habit.everyDay, from: today))
        let reading = try await state(world, "/v2/habits"); XCTAssertEqual(reading, "reading")
        world.paused = true
        let paused = try await state(world, "/v2/habits"); XCTAssertEqual(paused, "partial", "nothing will be measured: the phone does not wait")

        let folder = world.root.appendingPathComponent("Newer")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try Data(#"{"version":99}"#.utf8).write(to: folder.appendingPathComponent("habits.json"))
        world.habits = HabitsCenter(store: .init(directory: folder, name: "habits")); XCTAssertTrue(world.habits.isReadOnly)
        let value = try PhoneLinkV2World.object(await world.send("GET", "/v2/habits")), data = try XCTUnwrap(value["data"] as? [String: Any])
        XCTAssertEqual(value["state"] as? String, "partial"); XCTAssertTrue(data["habits"] is NSNull, "never an empty page"); XCTAssertEqual((data["routines"] as? [Any])?.count, 0)
    }

    /// The measures are read again at most once a minute, however often the phone asks.
    func testTheMeasuresAreNotReadAtEachRequest() async throws {
        final class Count: @unchecked Sendable { let lock = NSLock(); var days: [HabitDay] = []
            func add(_ day: HabitDay) { lock.withLock { days.append(day) } }
            func of(_ day: HabitDay) -> Int { lock.withLock { days.filter { $0 == day }.count } } }
        let world = try await world(), today = HabitDay(world.clock.now), count = Count(), clock = world.clock
        world.habits = HabitsCenter(store: .init(directory: world.root.appendingPathComponent("Other"), name: "habits"),
                                    reader: { day, _ in count.add(day); return .init(work: .init(value: 30)) }, clock: { clock.now })
        world.habits.save(.time("Travail", minutes: 60, days: Habit.everyDay, from: today))
        func loaded() async throws { for _ in 0..<500 where !world.habits.rules.measures.isLoaded || HabitsCenter.inFlight > 0 { try await Task.sleep(nanoseconds: 5_000_000) } }
        try await loaded()
        _ = await world.send("GET", "/v2/habits"); try await loaded()
        let start = count.of(today)
        for _ in 0..<3 { clock.now += 15; _ = await world.send("GET", "/v2/now"); try await loaded() }
        XCTAssertEqual(count.of(today), start)
        clock.now += 20; _ = await world.send("GET", "/v2/now"); try await loaded()
        XCTAssertEqual(count.of(today), start + 1)
        let ready = try await state(world, "/v2/habits"); XCTAssertEqual(ready, "ready")
    }

    func testRoutinesAreReadAndNothingIsWritten() async throws {
        let list = BlockList(name: "Réseaux", sites: [.init(pattern: "social.example")])
        let world = try await world([list]), today = HabitDay(world.clock.now)
        var morning = Routine(name: "Matin", minute: 420, days: Habit.everyDay, steps: [.init(name: "Se lever", seconds: 60), .init(name: "Lire", seconds: 600)], created: today - 20)
        morning.block = RoutineBlock(lists: [list.id])
        let evening = Routine(name: "Soir", minute: 1_320, days: Habit.everyDay, steps: [.init(name: "Lire", seconds: 600)], created: today - 20)
        XCTAssertTrue(world.routines.save(morning)); XCTAssertTrue(world.routines.save(evening))
        world.routines.finish(RoutineRun(day: today - 1, minute: 422, seconds: 700, steps: steps(morning), total: 2), of: morning.id)
        // A place left open two days ago: the Mac's own page closes it, a read of the phone does not.
        world.routines.keep(RoutinePlace(routineID: morning.id, day: today - 2, minute: 420, spent: 60, results: [steps(morning)[0]]))
        let book = world.routines.book
        let rows = try rows(try await world.data("/v2/habits")["routines"])
        XCTAssertEqual(world.routines.book, book)
        XCTAssertEqual(rows.map { $0["name"] as? String }, ["Matin", "Soir"]); XCTAssertEqual(rows.map { $0["blocksUntilDone"] as? Bool }, [true, false])
        XCTAssertEqual(json(rows[0]["last"]), #"{"day":"\#((today - 1).key)","done":2,"minute":422,"seconds":700,"total":2}"#); XCTAssertTrue(rows[1]["last"] is NSNull)
        XCTAssertEqual((rows[0]["days14"] as? [Any])?.count, 14); XCTAssertEqual(rows[0]["today"] as? String, "open"); XCTAssertEqual(rows[0]["meanSeconds"] as? Int, 700)
        XCTAssertEqual((rows[0]["steps"] as? [[String: Any]])?.map { $0["seconds"] as? Int }, [60, 600])
        XCTAssertFalse(json(rows).contains("social.example"))
    }

    // MARK: The questions of now

    func testTheEveningComesWhenThePlanOfTheDayIsOver() async throws {
        let world = try await world(), controller = try focus(world)
        hour(15, world); controller.refresh()
        var asked = try await world.data("/v2/now")["checkin"]; XCTAssertTrue(asked is NSNull, "no plan: the afternoon asks nothing")
        var plan = controller.plan
        var slot = FocusAgendaSlot(title: "Point d’équipe", startMinute: 540, endMinute: 600, fixed: true)
        plan.agenda = FocusAgenda(timeZoneID: TimeZone.current.identifier, slots: [slot])
        try controller.applyDayPlan(plan, expectedRevision: controller.plan.effectiveRevision)
        asked = try await world.data("/v2/now")["checkin"]; XCTAssertTrue(asked is NSNull, "a slot is not closed yet")
        slot.state = .done; plan = controller.plan; plan.agenda?.slots = [slot]
        try controller.applyDayPlan(plan, expectedRevision: controller.plan.effectiveRevision)
        asked = try await world.data("/v2/now")["checkin"]; XCTAssertEqual(asked as? String, "evening")
        let page = try await world.data("/v2/checkins"); XCTAssertEqual(page["asked"] as? String, "evening", "the page says the same")

        var run = CheckinRun(.evening); run.give(.scale(4)); run.next()
        XCTAssertTrue(world.checkin.finish(run))
        asked = try await world.data("/v2/now")["checkin"]; XCTAssertTrue(asked is NSNull, "answered")
    }

    func testARoutineAsksItsQuestionsItself() async throws {
        let world = try await world(), today = HabitDay(world.clock.now)
        hour(19, world)
        var asked = try await world.data("/v2/now")["checkin"]; XCTAssertEqual(asked as? String, "evening")
        let routine = Routine(name: "Soir", minute: 1_320, days: Habit.everyDay,
                              steps: [.init(name: "Lire", seconds: 600), .init(name: "Questions", seconds: 120, kind: .evening)], created: today - 3)
        world.routines.save(routine)
        for minute in [0, 40] {
            hour(minute == 0 ? 19 : 21, world, minute: minute)
            asked = try await world.data("/v2/now")["checkin"]; XCTAssertTrue(asked is NSNull, "later today, then due")
        }
        world.routines.finish(RoutineRun(day: today, minute: 1_320, seconds: 60, steps: steps(routine), total: 2), of: routine.id)
        asked = try await world.data("/v2/now")["checkin"]; XCTAssertEqual(asked as? String, "evening", "the routine is over and they were passed")
    }

    // MARK: Questions and notes

    func testCheckinsGiveTheAnswersAndTheNotes() async throws {
        let world = try await world(), today = HabitDay(world.clock.now)
        var run = CheckinRun(.morning); run.give(.scale(3)); run.next(); run.skip(); run.give(.text("Finir la RFC")); run.next()
        XCTAssertTrue(world.checkin.finish(run, on: today - 1))
        for text in ["Appeler Sam", "Plus tard", "Jetée", "Demain"] { XCTAssertTrue(world.notes.add(text)); world.clock.now += 1 }
        let ids = world.notes.document.notes.map(\.id)
        world.notes.put(ids[1], .later); world.notes.put(ids[2], .dropped); world.notes.put(ids[3], .tomorrow, day: (today + 1).key, minute: 540, slotID: UUID())

        let data = try await world.data("/v2/checkins"), sets = try rows(data["sets"])
        XCTAssertEqual(sets.map { $0["kind"] as? String }, ["morning", "evening"]); XCTAssertEqual(sets[0]["day"] as? String, today.key)
        XCTAssertEqual(try rows(sets[0]["questions"]).map { $0["id"] as? String }, CheckinKind.morning.questions.map(\.id))
        XCTAssertTrue(try rows(sets[0]["questions"]).allSatisfy { $0["answer"] is NSNull })
        XCTAssertEqual(try rows(data["notes"]).map { ($0["text"] as? String ?? "") + ":" + ($0["state"] as? String ?? "") }, ["Appeler Sam:waiting", "Demain:tomorrow", "Plus tard:later"])

        let old = try await world.data("/v2/checkins", query: ["day": (today - 1).key]), morning = try rows(old["sets"])[0]
        XCTAssertEqual(try rows(morning["questions"]).map { json($0["answer"]) }, [#"{"scale":3}"#, "null", #"{"text":"Finir la RFC"}"#])
        XCTAssertNotEqual(morning["rev"] as? String, sets[0]["rev"] as? String)
        for day in ["hier", "2026-13-01", (today + 1).key] {
            let refused = await world.send("GET", "/v2/checkins", query: ["day": day]); XCTAssertEqual(refused.status, 400, day)
        }
        var sharing = PhoneLinkSharing(allowedAt: world.clock.now); sharing.checkins = false
        world.service.setSharing(sharing, for: PhoneLinkV2World.phone)
        let denied = await world.send("GET", "/v2/checkins")
        XCTAssertEqual(try PhoneLinkV2World.object(denied)["state"] as? String, "denied"); XCTAssertFalse(String(decoding: denied.body, as: UTF8.self).contains("Sam"))
    }

    // MARK: Focus

    /// Defect 101: « Fait » was said while stopping, and the phone asked « C’est fait ? » again.
    func testASessionStoppedWithItsAnswerAsksNothing() async throws {
        let world = try await world([])
        let controller = try focus(world)
        try controller.startSession(intent: "Finir la RFC", mode: FocusMode(minutes: 45), blockListIds: [])
        try controller.stopSession(outcome: .partly)
        let answered = try await world.data("/v2/focus"); XCTAssertTrue(answered["toReview"] is NSNull)
        try controller.startSession(intent: "Écrire", mode: FocusMode(minutes: 45), blockListIds: [])
        try controller.stopSession()
        let asked = try await world.data("/v2/focus"); XCTAssertEqual((asked["toReview"] as? [String: Any])?["intent"] as? String, "Écrire")
    }

    func testTheSessionSaysWhatItAllows() async throws {
        let list = BlockList(name: "Réseaux", sites: [.init(pattern: "social.example")])
        let world = try await world([list])
        let off = try await state(world, "/v2/focus"); XCTAssertEqual(off, "off", "Concentration is off")
        let controller = try focus(world)
        let idle = try await world.data("/v2/focus"); XCTAssertTrue(idle["session"] is NSNull); XCTAssertTrue(idle["toReview"] is NSNull)
        XCTAssertEqual(json(idle["defaults"]), #"{"listIds":[],"minutes":50}"#)

        // Free, with a pause behind the password.
        try controller.startSession(intent: "Finir la RFC", mode: FocusMode(minutes: 45), blockListIds: [list.id],
                                    pause: PausePolicy(budgetMinutes: 10, maxPauseMinutes: 6, gate: .password))
        var session = try await self.session(world)
        XCTAssertEqual(json(session["pause"]), #"{"gate":"password","kind":"lists","listId":"\#(list.id.uuidString)","minutes":6,"needsPassword":true}"#)
        XCTAssertEqual(session["stoppable"] as? Bool, true); XCTAssertEqual(session["canExtend"] as? Bool, true); XCTAssertTrue(session["lockedUntil"] is NSNull)
        let now = try await world.data("/v2/now"); XCTAssertEqual(json(now["session"]), json(session), "the same in the loop")
        controller.surveillanceLock = { _ in .password }
        session = try await self.session(world); XCTAssertEqual(session["stoppable"] as? Bool, false)
        controller.surveillanceLock = { _ in .free }
        try controller.stopSession()
        let review = try await world.data("/v2/focus"); XCTAssertEqual((review["toReview"] as? [String: Any])?["intent"] as? String, "Finir la RFC")

        // Locked, with a free pause: it cannot be stopped, it can rest.
        try controller.startSession(intent: "Écrire", mode: FocusMode(minutes: 30), blockListIds: [list.id], lock: true, pause: PausePolicy(budgetMinutes: 5))
        session = try await self.session(world)
        XCTAssertEqual(session["stoppable"] as? Bool, false); XCTAssertEqual(session["lockedUntil"] as? String, session["endsAt"] as? String)
        XCTAssertEqual((session["pause"] as? [String: Any])?["needsPassword"] as? Bool, false); XCTAssertThrowsError(try controller.stopSession(), "as the Mac refuses it")
        XCTAssertNil(FocusSessionControls.takePause(controller, world.blocking))
        let resting = await world.send("GET", "/v2/focus"); session = try await self.session(world)
        XCTAssertEqual(session["resting"] as? String, "lists"); XCTAssertEqual(session["restingUntil"] as? String, "2026-11-25T10:05:00Z"); XCTAssertTrue(session["pause"] is NSNull)
        world.clock.now += 15
        let still = await world.send("GET", "/v2/focus", headers: ["if-none-match": PhoneLinkV2World.tag(resting) ?? ""]); XCTAssertEqual(still.status, 304, "a rest that runs moves nothing")
    }

    func testThePlannedSessionsAreThoseTheMacCanStart() throws {
        let item = UUID(), first = UUID(), closed = UUID()
        var plan = FocusPlan(day: "2026-11-25")
        plan.items = [(item, .open), (first, .open), (closed, .done)].map { (id: UUID, status: FocusPlanItem.Status) in
            var value = FocusPlanItem(title: "Tâche"); value.id = id; value.status = status; return value
        }
        plan.agenda = FocusAgenda(timeZoneID: "UTC", slots: [
            .init(itemID: item, title: "Deuxième", startMinute: 700, endMinute: 760), .init(itemID: first, title: "Première", startMinute: 600, endMinute: 630),
            .init(itemID: closed, title: "Tâche finie", startMinute: 800, endMinute: 830), .init(itemID: UUID(), title: "Effacée", startMinute: 840, endMinute: 860),
            .init(title: "Pause", startMinute: 640, endMinute: 650), .init(itemID: UUID(), title: "Finie", startMinute: 500, endMinute: 530, state: .done)])
        let rows = PhoneLinkFocusPage.planned(plan)
        XCTAssertEqual(rows.map { $0["title"] as? String }, ["Première", "Deuxième"]); XCTAssertEqual(rows[1]["minutes"] as? Int, 60)
        XCTAssertEqual(rows[1]["itemId"] as? String, item.uuidString); XCTAssertEqual(rows.map { $0["willLock"] as? Bool }, [false, false])
        var draft = FocusComposerDraft(); XCTAssertEqual(PhoneLinkFocusPage.minutes(draft), 50)
        draft.free = .custom; draft.customMinutes = 40; XCTAssertEqual(PhoneLinkFocusPage.minutes(draft), 40)
        draft.free = .open; XCTAssertNil(PhoneLinkFocusPage.minutes(draft))
    }

    // MARK: Blocking

    func testTheRulesAreThoseOfThePageBlocage() async throws {
        func range(_ start: Int, _ end: Int, _ lock: BlockLock, _ pause: PausePolicy? = nil) -> BlockProgramRange {
            var range = BlockProgramRange(weekdays: Set(1...7), startMinute: start * 60, endMinute: end * 60, lock: lock); range.pause = pause; return range
        }
        let pause = PausePolicy(budgetMinutes: 10, maxPauseMinutes: 5, maxPauses: 2)
        let social = BlockList(name: "Réseaux", sites: [.init(pattern: "social.example")], program: BlockProgram(ranges: [range(0, 24, .password, pause)]), reason: "Je veux finir")
        let games = BlockList(name: "Jeux", sites: [.init(pattern: "games.example")], program: BlockProgram(ranges: [range(0, 24, .password, pause)]), action: .cover)
        let empty = BlockList(name: "Vide")
        let world = try await world([social, games, empty])
        world.blocking.refresh(enforceLast: false)
        let body = await world.send("GET", "/v2/blocking"), data = try await world.data("/v2/blocking"), rows = try rows(data["rules"])
        let rules = BlockRules.current(blocking: world.blocking, braise: nil, now: world.clock.now)
        XCTAssertEqual(rows.count, rules.count); let row = try XCTUnwrap(rows.first), rule = try XCTUnwrap(rules.first)
        XCTAssertEqual(row["names"] as? [String], ["Réseaux", "Jeux"]); XCTAssertEqual(row["action"] as? String, "mixed"); XCTAssertEqual(row["actions"] as? [String], ["block", "cover"])
        XCTAssertEqual(row["lock"] as? String, rule.lock.rawValue); XCTAssertEqual(row["reason"] as? String, "Je veux finir"); XCTAssertEqual(row["weekdays"] as? [Int], Array(1...7))
        XCTAssertEqual((row["state"] as? [String: Any])?["code"] as? String, "running")
        XCTAssertEqual(json(row["pauses"]), #"{"gate":"none","left":2,"minutes":5,"minutesLeft":10,"period":"day"}"#)
        XCTAssertEqual(try self.rows(data["startable"]).map { $0["name"] as? String }, ["Réseaux", "Jeux"])
        XCTAssertFalse(String(decoding: body.body, as: UTF8.self).contains(".example"), "the content of a list stays with the v1 route")

        guard case .ok = world.blocking.takeBreak(listID: social.id) else { return XCTFail("the pause starts") }
        let taken = await world.send("GET", "/v2/blocking"); world.clock.now += 30
        let same = await world.send("GET", "/v2/blocking", headers: ["if-none-match": PhoneLinkV2World.tag(taken) ?? ""]); XCTAssertEqual(same.status, 304, "a pause that runs moves nothing")
        let after = try self.rows(try await world.data("/v2/blocking")["rules"])
        XCTAssertEqual(json(after.first?["pauses"]), #"{"gate":"none","left":1,"minutes":5,"minutesLeft":5,"period":"day"}"#)
    }

    /// The rules « tant que je n’ai pas fait… »: the words of the Mac, and « on ne sait pas » when it cannot read.
    func testTheRulesThatWaitAreReadable() async throws {
        let games = BlockList(name: "Jeux", sites: [.init(pattern: "games.example")]), video = BlockList(name: "Vidéo", sites: [.init(pattern: "video.example")])
        let habit = UUID(), today = "2026-11-25"
        let first = BlockUntilRule(listIDs: [games.id, video.id], things: [BlockUntilThing(kind: .habit, id: habit.uuidString), .work(60)], startMinute: 8 * 60, limitMinute: 22 * 60, lock: .password)
        let evening = BlockUntilRule(listIDs: [games.id], things: [.sessions(2, per: .week)], weekdays: [1, 2, 3], startMinute: 20 * 60)
        let lost = BlockUntilRule(listIDs: [video.id], things: [BlockUntilThing(kind: .habit, id: UUID().uuidString)])
        let world = try PhoneLinkV2World(lists: [games, video], waiting: [first, evening, lost]); worlds.append(world)
        try await world.pair(sharing: PhoneLinkSharing(allowedAt: world.clock.now))
        func read() async throws -> [[String: Any]] { try rows(try await world.data("/v2/blocking")["untilRules"]) }
        func state(_ row: [String: Any]) -> String { json(row["state"]) }
        func things(_ row: [String: Any]) throws -> [String] {
            try rows(row["things"]).map { "\($0["title"]!) \(json($0["got"]))/\($0["amount"]!) \($0["unit"]!) \($0["per"]!) \($0["state"]!) \(json($0["why"]))" }
        }

        // Just after launch: it closes, and nothing is known.
        var all = try await read(), row = all[0]
        XCTAssertEqual(row["closesNow"] as? Bool, true); XCTAssertEqual(state(row), "{\"code\":\"running\",\"until\":\"\(PhoneLinkJSON.iso(world.clock.now + 12 * 3_600, TimeZone(identifier: "UTC")!))\"}")
        XCTAssertEqual(try things(row).last, #"1 h de travail null/60 minutes day unknown "reading""#)

        var made = Habit.simple("Courir", from: HabitDay(world.clock.now)); made.id = habit; XCTAssertTrue(world.habits.save(made))
        var work = BlockUntilProgress(title: "", source: .measured, measures: [today: .init(value: 38)])
        world.blocking.untilFacts = { [weak world] thing in
            switch thing.kind {
            case .habit: return world?.habits.untilFact(thing.id) ?? .missing
            case .work: return .known(work)
            default: return .known(BlockUntilProgress(title: "", source: .measured, measures: [today: .init(value: 1)]))
            }
        }
        all = try await read(); row = all[0]
        XCTAssertEqual(row["names"] as? [String], ["Jeux", "Vidéo"]); XCTAssertEqual(row["listIds"] as? [String], [games.id.uuidString, video.id.uuidString])
        XCTAssertEqual(row["lock"] as? String, "password"); XCTAssertEqual(row["need"] as? String, "all"); XCTAssertEqual(row["start"] as? Int, 480); XCTAssertEqual(row["limit"] as? Int, 1_320)
        XCTAssertEqual(try things(row), ["Courir 0/1 times day open null", "1 h de travail 38/60 minutes day open null"])
        XCTAssertEqual(try rows(row["things"]).map { json($0["id"]) }, ["\"\(habit.uuidString)\"", "null"])
        XCTAssertEqual(all[1]["closesNow"] as? Bool, false); XCTAssertTrue(all[1]["limit"] is NSNull); XCTAssertEqual(all[1]["weekdays"] as? [Int], [1, 2, 3])
        XCTAssertEqual((all[1]["state"] as? [String: Any])?["code"] as? String, "next"); XCTAssertEqual(try things(all[1]), ["2 séances de concentration 1/2 times week open null"])
        XCTAssertEqual(state(all[2]), #"{"code":"broken","why":"missing"}"#); XCTAssertEqual(all[2]["closesNow"] as? Bool, false)
        XCTAssertEqual(try things(all[2]), [#"Introuvable null/1 times day unknown "missing""#])

        // The habit says it beforehand; another one does not wait.
        let other = Habit.simple("Lire", from: HabitDay(world.clock.now)); XCTAssertTrue(world.habits.save(other))
        var habits = try rows(try await world.data("/v2/habits")["habits"])
        XCTAssertEqual(habits.map { $0["macOnly"] as? Bool }, [true, false]); XCTAssertEqual(habits.map { $0["waitedBy"] as? [String] }, [["Jeux", "Vidéo"], []]); XCTAssertEqual(habits.map { $0["canTick"] as? Bool }, [true, true])
        XCTAssertNil(world.blocking.deleteUntilRule(lost.id)); XCTAssertTrue(world.blocking.saveUntilRule(BlockUntilRule(listIDs: [video.id], things: [BlockUntilThing(kind: .habit, id: other.id.uuidString)])) == nil)
        habits = try rows(try await world.data("/v2/habits")["habits"]); XCTAssertEqual(habits.map { $0["waitedBy"] as? [String] }, [["Jeux", "Vidéo"], ["Vidéo"]], "the page is computed again")

        // What the Mac cannot read is not « not done ».
        work.blind = .paused; row = try await read()[0]
        XCTAssertEqual(try things(row).last, #"1 h de travail null/60 minutes day unknown "paused""#); XCTAssertEqual(row["closesNow"] as? Bool, true)

        XCTAssertEqual(world.blocking.releaseWithPassword("code", listID: games.id, .minutes(5)), .ok); row = try await read()[0]
        XCTAssertEqual(row["closesNow"] as? Bool, false); XCTAssertEqual((row["state"] as? [String: Any])?["code"] as? String, "paused")
        XCTAssertEqual(world.blocking.releaseWithPassword("code", listID: games.id, .stop), .ok); row = try await read()[0]
        XCTAssertEqual((row["state"] as? [String: Any])?["code"] as? String, "stopped"); XCTAssertEqual(row["closesNow"] as? Bool, false)
        let ended = await world.act("pause.end", ["listId": games.id.uuidString]); XCTAssertEqual(ended.status, 200)
        row = try await read()[0]; XCTAssertEqual(row["closesNow"] as? Bool, true)

        // Done on the Mac: both.
        work = BlockUntilProgress(title: "", source: .measured, measures: [today: .init(value: 75)])
        XCTAssertTrue(world.habits.change { $0.set(habit, on: HabitDay(key: today)!, done: true) }); row = try await read()[0]
        XCTAssertEqual(try things(row), ["Courir 1/1 times day done null", "1 h de travail 60/60 minutes day done null"])
        XCTAssertEqual(state(row), #"{"code":"done"}"#); XCTAssertEqual(row["closesNow"] as? Bool, false)
    }

    /// `GET /v1/today` is what the phone's own guard reads: it closes with a rule « tant que », and opens when the thing is done.
    func testTheGuardOfThePhoneFollowsARuleThatWaits() async throws {
        for (lock, protection) in [(BlockLock.free, "none"), (.password, "password"), (.locked, "locked")] {
            let list = BlockList(name: "Jeux", sites: [.init(pattern: "games.example")], quotaMinutesPerDay: 30, softLimit: BlockSoftLimit(graceMinutes: 10)), habit = UUID()
            // « Verrouillé » always has a limit hour; the others last until 4 h.
            let rule = BlockUntilRule(listIDs: [list.id], things: [BlockUntilThing(kind: .habit, id: habit.uuidString)], limitMinute: lock == .locked ? 18 * 60 : nil, lock: lock)
            let world = try PhoneLinkV2World(lists: [list], waiting: [rule]); worlds.append(world)
            try await world.pair(sharing: PhoneLinkSharing(allowedAt: world.clock.now))
            var made = Habit.simple("Courir", from: HabitDay(world.clock.now)); made.id = habit; XCTAssertTrue(world.habits.save(made))
            world.blocking.untilFacts = { [weak world] in world?.habits.untilFact($0.id) ?? .missing }
            // A grace taken today: it opens nothing while the rule closes.
            var usage = world.blocking.todayUsage(); usage.quotaSecondsUsed[list.id] = 1_800; usage.graceStarts = [list.id: world.clock.now]
            XCTAssertTrue(world.blocking.writeDocument { $0.usage = usage })
            func today() async throws -> [String: Any] {
                let answer = try PhoneLinkV2World.object(await world.send("GET", "/v1/today"))
                return try XCTUnwrap((answer["lists"] as? [[String: Any]])?.first)
            }
            func until(_ row: [String: Any]) -> Date? { (row["activeUntil"] as? String).flatMap(PhoneLinkJSON.date) }
            let end = world.clock.now + (lock == .locked ? 8 : 18) * 3_600
            var row = try await today()
            XCTAssertEqual(row["activeNow"] as? Bool, true, protection); XCTAssertEqual(row["protection"] as? String, protection); XCTAssertEqual(row["lock"] as? String, lock.rawValue)
            XCTAssertEqual(until(row), end, protection); XCTAssertNil(row["pausedUntil"]); XCTAssertNil((row["softLimit"] as? [String: Any])?["graceUntil"], "the grace opens nothing here")

            XCTAssertTrue(world.habits.change { $0.set(habit, on: HabitDay(world.clock.now), done: true) }); row = try await today()
            XCTAssertEqual(row["activeNow"] as? Bool, false, protection); XCTAssertNil(row["activeUntil"]); XCTAssertEqual(row["protection"] as? String, "none")
            XCTAssertNotNil((row["softLimit"] as? [String: Any])?["graceUntil"])
            // Unticked, it closes again.
            XCTAssertTrue(world.habits.change { $0.set(habit, on: HabitDay(world.clock.now), done: false) }); row = try await today()
            XCTAssertEqual(row["activeNow"] as? Bool, true, protection); XCTAssertEqual(until(row), end, protection)
            // Its day is over without it: open, until the next one starts.
            world.clock.now = end; row = try await today()
            XCTAssertEqual(row["activeNow"] as? Bool, lock != .locked, protection)
        }
    }

    // MARK: Settings

    func testTheSettingsSayWhatThisPhoneMayRead() async throws {
        let world = try await world()
        world.facts = SourceFacts(enabled: [.calendar, .conversations, .screenTime], access: [.screenTime: .unavailable("/Users/x")], calendar: .permissionDenied)
        world.leaves = [.together, .jev]
        var sharing = PhoneLinkSharing(allowedAt: world.clock.now); sharing.journal = false
        world.service.setSharing(sharing, for: PhoneLinkV2World.phone)
        let data = try await world.data("/v2/settings")
        XCTAssertEqual(json(data["sources"]), #"[{"kind":"calendar","state":"denied"},{"kind":"health","state":"ready"},{"kind":"conversations","state":"linked"},{"kind":"screenTime","state":"stopped"},{"kind":"projects","state":"off"}]"#)
        XCTAssertEqual(json(data["share"]), #"{"checkins":true,"health":false,"journal":false}"#)
        XCTAssertEqual(data["leaves"] as? [String], ["together", "jev"]); XCTAssertEqual(data["recording"] as? String, "on")
        XCTAssertFalse(json(data).contains("/Users"), "a cause in words stays on the Mac")
        world.paused = true
        let paused = try await world.data("/v2/settings"); XCTAssertEqual(paused["recording"] as? String, "paused")
        world.facts.recordsMac = false
        let off = try await world.data("/v2/settings"); XCTAssertEqual(off["recording"] as? String, "off")
        // Its folder is not listed at each question of the loop.
        XCTAssertEqual(world.healthReads.count, 1)
        world.clock.now += 59; _ = await world.send("GET", "/v2/now"); XCTAssertEqual(world.healthReads.count, 1)
        world.clock.now += 1; _ = await world.send("GET", "/v2/now"); _ = await world.send("GET", "/v2/now"); XCTAssertEqual(world.healthReads.count, 2)
    }

    // MARK: Nothing moves

    /// Reading every page, over and over, changes no block and no list.
    func testReadingTouchesNoBlock() async throws {
        let locked = BlockList(name: "Réseaux", sites: [.init(pattern: "social.example")], program: BlockProgram(ranges: [
            BlockProgramRange(weekdays: Set(1...7), startMinute: 9 * 60, endMinute: 12 * 60, lock: .locked)]), quotaMinutesPerDay: 30)
        let world = try await world([locked]); _ = try focus(world)
        world.blocking.refresh(enforceLast: false)
        let blocks = world.blocking.activeBlocks, lists = world.blocking.lists
        XCTAssertFalse(blocks.isEmpty)
        for page in world.service.v2.pages.map(\.name) + ["now"] {
            let response = await world.send("GET", "/v2/" + page); XCTAssertEqual(response.status, 200, page)
            XCTAssertEqual(world.blocking.activeBlocks.map(\.id), blocks.map(\.id), page); XCTAssertEqual(world.blocking.activeBlocks.map(\.end), blocks.map(\.end), page)
            XCTAssertEqual(world.blocking.lists, lists, page)
        }
        let write = await world.send("POST", "/v2/blocking", json: [:]); XCTAssertEqual(write.status, 404, "read only")
    }
}
#endif
