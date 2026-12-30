#if os(macOS)
import Foundation
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// Contract v2 §6.7: no gesture of a phone weakens a locked block. Every action served needs its sample here: a new type
/// without one fails.
@MainActor final class PhoneLinkV2LockTests: XCTestCase {
    /// One gesture: its arguments and its `base` are read just before it is sent.
    struct Gesture {
        let type: String
        var needsMac = false
        let make: @MainActor (PhoneLinkV2World) async throws -> (args: [String: Any], base: String?)
        init(_ type: String, needsMac: Bool = false, _ make: @escaping @MainActor (PhoneLinkV2World) async throws -> (args: [String: Any], base: String?)) { self.type = type; self.needsMac = needsMac; self.make = make }
    }

    func testNoActionTouchesALockedBlock() async throws {
        let locked = BlockList(name: "Réseaux", sites: [.init(pattern: "social.example")], program: BlockProgram(ranges: [
            BlockProgramRange(weekdays: Set(1...7), startMinute: 9 * 60, endMinute: 12 * 60, lock: .locked)]), quotaMinutesPerDay: 30)
        let free = BlockList(name: "Vidéos", sites: [.init(pattern: "video.example")])
        // No session holds this one: only its own password does.
        let coded = BlockList(name: "Jeux", sites: [.init(pattern: "games.example")])
        let world = try PhoneLinkV2World(lists: [locked, free, coded])
        defer { world.end() }
        try await world.pair(sharing: PhoneLinkSharing(allowedAt: world.clock.now))
        let focus = try world.concentrate(), minute = world.minute, today = world.today, writer = CalendarPlanWriter(controller: focus)
        _ = try writer.add(.init(title: "Appel", start: minute - 70, end: minute - 10), day: today); _ = try writer.add(.init(title: "Écrire", start: minute - 5, end: minute + 60), day: today)
        let report = try focus.addPlanItem(title: "Rapport", day: today, estimateMinutes: 60).id
        try world.record([("Figma", nil, "Fenêtre secrète", 40)], from: world.clock.now.addingTimeInterval(-3_600), key: today)
        world.usesWork = true
        func plan() throws -> String { String(try focus.plan(on: today).effectiveRevision) }
        func slot(_ title: String) throws -> String { try XCTUnwrap(focus.plan(on: today).agenda?.slots.first { $0.title == title }).id.uuidString }
        /// The running session, as the phone read it.
        func session(_ world: PhoneLinkV2World, _ more: [String: Any] = [:]) async throws -> (args: [String: Any], base: String?) {
            let row = try await world.session()
            sitting = row["id"] as? String ?? ""
            return (["sessionId": try XCTUnwrap(row["id"])].merging(more) { $1 }, row["rev"] as? String)
        }
        let text = "Lire 12 livres d’ici décembre", goal = try XCTUnwrap(world.goals.add(text, GoalPhrase.read(text, today: world.goals.today)))
        world.goals.addAction("Choisir", to: goal)
        let action = try XCTUnwrap(world.goals.book.actions.first).id.uuidString
        var last = "", sitting = ""

        /// The gestures to try, in order.
        let samples: [Gesture] = [
            Gesture("goal.add") { _ in (["title": "Courir", "side": "health"], nil) },
            Gesture("goal.value") { (["goalId": goal.uuidString, "day": "2026-11-25", "value": 12], try await $0.rev(goal)) },
            Gesture("goal.action") { _ in (["goalId": goal.uuidString, "title": "Une de plus"], nil) },
            Gesture("goal.action") { (["goalId": goal.uuidString, "actionId": action, "done": true], try await $0.rev(goal)) },
            Gesture("goal.add") { _ in (["title": "Finir le mémoire", "side": "time", "why": "Tenir parole", "status": "finished", "closed": "2026-11-14"], nil) },
            Gesture("goal.action") { _ in (["goalId": goal.uuidString, "title": "Commander"], nil) },
            Gesture("goal.action") { world in
                let id = try XCTUnwrap(world.goals.book.actions.first { $0.title == "Commander" }).id.uuidString
                return (["goalId": goal.uuidString, "actionId": id, "done": true, "day": "2026-10-02"], "")
            },
            Gesture("goal.update") { (["goalId": goal.uuidString, "title": "Lire 20 livres"], try await $0.rev(goal)) },
            Gesture("goal.status") { (["goalId": goal.uuidString, "status": "paused"], try await $0.rev(goal)) },
            Gesture("habit.save") { _ in (["name": "Écrire", "kind": "simple", "target": ["weekdays": [1, 2, 3, 4, 5, 6, 7]]], nil) },
            Gesture("habit.set") { world in
                let id = try XCTUnwrap(world.habits.habits.first).id.uuidString
                return (["habitId": id, "day": "2026-11-25", "done": true], try await world.print("habits", "habits", "id", id))
            },
            Gesture("habit.delete") { world in
                let id = try XCTUnwrap(world.habits.habits.first).id.uuidString
                return (["habitId": id], try await world.print("habits", "habits", "id", id))
            },
            Gesture("habit.save") { _ in (["name": "Lire", "kind": "simple", "target": ["weekdays": [1, 2, 3, 4, 5, 6, 7]], "created": "2026-09-01"], nil) },
            Gesture("habit.set") { (["habitId": try XCTUnwrap($0.habits.habits.first).id.uuidString, "day": "2026-10-12", "done": true], "") },
            Gesture("checkin.save") { (["kind": "evening", "day": "2026-11-25", "answers": ["tomorrow": ["text": "La RFC"]]], try await $0.print("checkins", "sets", "kind", "evening")) },
            Gesture("checkin.save") { _ in (["kind": "evening", "day": "2026-10-12", "answers": ["energy": ["scale": 4]]], "") },
            Gesture("note.add") { _ in (["text": "Rappeler Léa"], nil) },
            Gesture("note.put") { (["noteId": try XCTUnwrap($0.notes.waiting.first).id.uuidString, "place": "tomorrow"], nil) },
            Gesture("action.undo") { _ in (["actionId": last], nil) },
            Gesture("plan.add") { _ in (["day": today, "title": "Relire", "start": minute + 120, "end": minute + 150], nil) },
            Gesture("plan.update") { _ in (["slotId": try slot("Relire"), "day": today, "title": "Relire deux fois"], try plan()) },
            Gesture("plan.place") { _ in (["waitingId": report.uuidString, "day": today, "start": minute + 180], try plan()) },
            Gesture("plan.finish") { _ in (["slotId": try slot("Écrire")], try plan()) },
            Gesture("otto.answer") { world in
                let now = try await world.data("/v2/now"), question = try XCTUnwrap(now["otto"] as? [String: Any])
                return (["questionId": try XCTUnwrap(question["id"]), "answer": "yes"], try plan())
            },
            Gesture("plan.remove") { _ in (["slotId": try slot("Relire deux fois"), "day": today], try plan()) },
            Gesture("focus.start") { _ in (["intent": "Écrire", "minutes": 25], nil) },
            Gesture("focus.extend") { try await session($0) },
            Gesture("focus.stop") { try await session($0, ["outcome": "partly"]) },
            Gesture("focus.outcome") { _ in (["sessionId": sitting, "outcome": "partly", "note": "Demain"], "") },
            Gesture("focus.pause") { try focus.startSession(intent: "Relire", mode: FocusMode(kind: .pomodoro, minutes: nil)); return try await session($0) },
            Gesture("focus.resume") { try await session($0) },
            Gesture("focus.stop") { try await session($0) },
            Gesture("focus.start", needsMac: true) { world in
                world.composer.lock = true
                return (["intent": "Écrire", "minutes": 25, "listIds": [locked.id.uuidString]], nil)
            },
            Gesture("focus.start") { _ in (["intent": "Écrire", "minutes": 25, "listIds": [locked.id.uuidString, free.id.uuidString], "acceptLock": true], nil) },
            Gesture("focus.stop", needsMac: true) { try await session($0) },
            Gesture("block.start") { _ in (["listIds": [locked.id.uuidString], "until": "2026-11-25T10:30:00Z", "lock": "free"], nil) },
            Gesture("block.start", needsMac: true) { _ in (["listIds": [free.id.uuidString], "until": "2026-11-25T10:30:00Z", "lock": "locked"], nil) },
            // The minutes given by the password end now: it closes (§5 ter).
            Gesture("pause.end") { world in
                XCTAssertTrue(world.blocking.start(listIDs: [coded.id], until: world.clock.now.addingTimeInterval(3_600), lock: .password))
                XCTAssertEqual(world.blocking.releaseWithPassword("code", listID: coded.id, .minutes(5)), .ok)
                XCTAssertNotNil(world.blocking.pauseEnd(of: coded.id, at: world.blocking.now))
                return (["listId": coded.id.uuidString], nil)
            },
            // A run opens nothing, received or removed (§5 bis).
            Gesture("run.add") { _ in (["run": PhoneRunSample.run()], nil) },
            Gesture("run.remove") { _ in (["runId": PhoneRunSample.id], nil) },
            Gesture("work.correct") { world in
                let rows = try await world.measured("journal", "rows"), row = try XCTUnwrap(rows.first)
                return (["day": today, "start": try XCTUnwrap(row["start"]), "class": "work", "task": "Atlas"], row["rev"] as? String)
            },
        ]
        XCTAssertEqual(Set(samples.map(\.type)), Set(world.service.v2.actions.types.keys), "each type of action has its sample")
        func held() -> [UUID: [Date]] {
            world.blocking.refresh(enforceLast: false)
            return Dictionary(grouping: world.blocking.activeBlocks.flatMap { block in block.listIDs.map { ($0, block.end) } }) { $0.0 }.mapValues { $0.map(\.1).sorted() }
        }
        /// What held still holds as long; a gesture may block more.
        func isWeaker(_ before: [UUID: [Date]]) -> Bool {
            let now = held()
            return before.contains { list, ends in (now[list]?.count ?? 0) < ends.count || (now[list]?.max() ?? .distantPast) < (ends.max() ?? .distantPast) }
        }
        var before = held()
        let lists = world.blocking.lists
        XCTAssertEqual(Array(before.keys), [locked.id])
        for sample in samples {
            let type = sample.type, (args, base) = try await sample.make(world), id = UUID()
            let response = await world.act(type, args, base: base, id: id.uuidString), said = String(decoding: response.body, as: UTF8.self)
            if sample.needsMac { XCTAssertTrue(said.contains("needsMac") || said.contains("\"locked\""), "\(type) \(said)") }
            else { XCTAssertEqual(try PhoneLinkV2World.object(response)["status"] as? String, "applied", "\(type) \(said)") }
            XCTAssertFalse(isWeaker(before), type); XCTAssertEqual(world.blocking.lists, lists, type)
            before = held()
            XCTAssertNil(world.blocking.pauseEnd(of: locked.id, at: world.blocking.now), type)
            if sample.needsMac { continue }
            // Goalong stopped after applying and before noting: the same gesture again does nothing more.
            let again = PhoneLinkAction(id: id, type: type, at: world.clock.now, base: base, args: args)
            let kind = try XCTUnwrap(world.service.v2.actions.types[type]), refusals: [String: PhoneLinkErrorCode] = ["habit.delete": .notFound, "plan.remove": .notFound, "focus.extend": .conflict]
            do {
                let second = try await kind.perform(again)
                XCTAssertFalse(second.applied, type)
            } catch let refusal as PhoneLinkRefusal { XCTAssertEqual(refusal.code, refusals[type], "\(type) \(refusal.message)") }
            XCTAssertEqual(held(), before, "\(type), twice")
            last = id.uuidString
        }
    }
}

/// Contract v2 §5: each action once, its refusals and its way back.
@MainActor final class PhoneLinkV2ActionsTests: XCTestCase {
    private var worlds: [PhoneLinkV2World] = []
    override func tearDown() async throws { worlds.forEach { $0.end() }; worlds = [] }

    private func world(_ lists: [BlockList] = []) async throws -> PhoneLinkV2World {
        let value = try PhoneLinkV2World(lists: lists)
        worlds.append(value)
        try await value.pair(sharing: PhoneLinkSharing(allowedAt: value.clock.now))
        return value
    }
    /// « 200 applied », « 409 conflict ».
    private func said(_ response: PhoneLinkResponse) -> String {
        let object = (try? PhoneLinkV2World.object(response)) ?? [:]
        return "\(response.status) \(object["status"] as? String ?? object["error"] as? String ?? "?")"
    }
    private func field(_ response: PhoneLinkResponse, _ name: String) throws -> Any? { try PhoneLinkV2World.object(response)[name] }

    // MARK: Habits

    func testAHabitFromThePhone() async throws {
        let world = try await world(), id = UUID().uuidString
        let args: [String: Any] = ["name": " Écrire ", "kind": "simple", "target": ["weekdays": [1, 2, 3, 4, 5]], "anchor": "après le café"]
        let made = await world.act("habit.save", args, id: id); XCTAssertEqual(said(made), "200 applied")
        XCTAssertEqual((try field(made, "result") as? [String: String])?["habitId"], id)
        let habit = try XCTUnwrap(world.habits.habits.first)
        XCTAssertEqual(habit.id.uuidString, id); XCTAssertEqual(habit.name, "Écrire"); XCTAssertEqual(habit.anchor, "après le café"); XCTAssertEqual(habit.target.weekdays.sorted(), [1, 2, 3, 4, 5])
        let same = await world.act("habit.save", args, id: id); XCTAssertEqual(same, made); XCTAssertEqual(world.habits.habits.count, 1)

        let base = try await world.print("habits", "habits", "id", id), tick: [String: Any] = ["habitId": id, "day": "2026-11-25", "done": true]
        let ticked = await world.act("habit.set", tick, base: base); XCTAssertEqual(said(ticked), "200 applied")
        let now = try await world.print("habits", "habits", "id", id); XCTAssertEqual(try field(ticked, "rev") as? String, now); XCTAssertNotEqual(now, base)
        // The state asked is there already; the other state from an old print is a gesture like another.
        let twice = await world.act("habit.set", tick, base: base); XCTAssertEqual(said(twice), "200 already")
        for (day, code) in [("2026-11-26", 400), ("2026-11-24", 400), ("2026-11-10", 400), ("2024-11-10", 400)] {
            let refused = await world.act("habit.set", tick.merging(["day": day]) { $1 }, base: now); XCTAssertEqual(refused.status, code, day)
        }
        let gone = await world.act("habit.set", tick.merging(["habitId": UUID().uuidString]) { $1 }, base: now); XCTAssertEqual(said(gone), "404 notFound")

        // The sheet is whole: an old print is a conflict, with the habit as it stands.
        var change = args; change["habitId"] = id; change["name"] = "Écrire un peu"
        let old = await world.act("habit.save", change, base: base); XCTAssertEqual(said(old), "409 conflict")
        XCTAssertEqual((try field(old, "current") as? [String: Any])?["rev"] as? String, now)
        let kind = await world.act("habit.save", change.merging(["kind": "count", "target": ["times": 3, "per": "week"]]) { $1 }, base: now); XCTAssertEqual(kind.status, 400, "its kind does not change")
        let saved = await world.act("habit.save", change, base: now); XCTAssertEqual(said(saved), "200 applied")
        XCTAssertEqual(world.habits.habits.first?.name, "Écrire un peu"); XCTAssertEqual(world.habits.habits.first?.anchor, "après le café")

        // Deleted, then taken back with its days.
        let last = try await world.print("habits", "habits", "id", id), book = world.habits.book, delete = UUID().uuidString
        let stale = await world.act("habit.delete", ["habitId": id], base: now); XCTAssertEqual(said(stale), "409 conflict")
        let deleted = await world.act("habit.delete", ["habitId": id], base: last, id: delete); XCTAssertEqual(said(deleted), "200 applied")
        XCTAssertTrue(world.habits.habits.isEmpty); XCTAssertEqual(try field(deleted, "undoUntil") as? String, "2026-11-25T10:10:00Z"); XCTAssertNil(world.habits.undo)
        let back = await world.act("action.undo", ["actionId": delete]); XCTAssertEqual(said(back), "200 applied")
        XCTAssertEqual(world.habits.book.habits, book.habits); XCTAssertEqual(world.habits.book.ticks(habit.id), book.ticks(habit.id))
        let unknown = await world.act("action.undo", ["actionId": UUID().uuidString]); XCTAssertEqual(said(unknown), "404 notFound")
    }

    /// A habit kept on the phone before the link: it comes with its first day and its ticks (§5 ter).
    func testAHabitThatBeganBefore() async throws {
        let world = try await world(), id = UUID().uuidString, uuid = try XCTUnwrap(UUID(uuidString: id)), first = HabitDay(key: "2026-09-01")!
        let args: [String: Any] = ["name": "Lire", "kind": "simple", "target": ["weekdays": [1, 2, 3, 4, 5, 6, 7]]]
        for day in ["2026-11-26", "2025-11-23", "hier", ""] {
            let refused = await world.act("habit.save", args.merging(["created": day]) { $1 }); XCTAssertEqual(refused.status, 400, day)
        }
        XCTAssertTrue(world.habits.habits.isEmpty)
        let made = await world.act("habit.save", args.merging(["created": first.key]) { $1 }, id: id); XCTAssertEqual(said(made), "200 applied")
        let habit = try XCTUnwrap(world.habits.habits.first); XCTAssertEqual(habit.created, first); XCTAssertEqual(habit.targets.map(\.from), [first])
        func tick(_ day: String, _ done: Bool = true) async -> String { said(await world.act("habit.set", ["habitId": id, "day": day, "done": done], base: "0000000000000000")) }
        for (day, answer) in [("2026-09-01", "200 applied"), ("2026-10-12", "200 applied"), ("2026-10-12", "200 already"), ("2026-11-25", "200 applied"), ("2026-08-31", "400 badRequest"), ("2026-11-26", "400 badRequest")] {
            let told = await tick(day); XCTAssertEqual(told, answer, day)
        }
        // An old day is ticked, never unticked.
        let old = await tick("2026-10-12", false); XCTAssertEqual(old, "400 badRequest"); let recent = await tick("2026-11-25", false); XCTAssertEqual(recent, "200 applied")
        XCTAssertEqual(Set(world.habits.book.ticks(uuid).map(\.key)), ["2026-09-01", "2026-10-12"])

        // The start of a habit that is there never moves, by a change or by the same gesture again.
        let base = try await world.print("habits", "habits", "id", id)
        let moved = await world.act("habit.save", args.merging(["habitId": id, "created": "2026-08-01"]) { $1 }, base: base); XCTAssertEqual(moved.status, 400)
        try FileManager.default.removeItem(at: world.journal); world.restart()
        let again = await world.act("habit.save", args.merging(["created": "2026-08-01"]) { $1 }, id: id); XCTAssertEqual(said(again), "200 already")
        let renamed = await world.act("habit.save", args.merging(["habitId": id, "name": "Lire un peu"]) { $1 }, base: base); XCTAssertEqual(said(renamed), "200 applied")
        XCTAssertEqual(world.habits.habits.first?.created, first); XCTAssertEqual(world.habits.habits.first?.name, "Lire un peu"); XCTAssertEqual(world.habits.habits.count, 1)
    }

    func testTheKindsOfHabits() async throws {
        let world = try await world()
        let good: [(String, [String: Any])] = [("time", ["weekdays": [1, 2], "seconds": 16_200]), ("count", ["times": 3, "per": "week"]), ("plan", ["texts": ["Jambes", "", "Dos", "", "", "", ""]])]
        for (kind, target) in good {
            let made = await world.act("habit.save", ["name": kind, "kind": kind, "target": target]); XCTAssertEqual(said(made), "200 applied", kind)
        }
        XCTAssertEqual(world.habits.habits.first { $0.kind == .time }?.target.minutes, 270)
        XCTAssertEqual(world.habits.habits.first { $0.kind == .plan }?.target.texts?[2], "Dos")
        let bad: [(String, [String: Any])] = [("time", ["weekdays": [1, 2], "seconds": 90]), ("time", ["weekdays": [Int](), "seconds": 3_600]), ("simple", ["weekdays": [8]]), ("simple", [:]),
                                              ("count", ["times": 0, "per": "week"]), ("plan", ["texts": ["Jambes"]]), ("plan", ["texts": [String](repeating: "", count: 7)]), ("fly", [:])]
        for (kind, target) in bad {
            let refused = await world.act("habit.save", ["name": "Non", "kind": kind, "target": target]); XCTAssertEqual(refused.status, 400, "\(kind) \(target)")
        }
        XCTAssertEqual(world.habits.habits.count, 3)
        let time = try XCTUnwrap(world.habits.habits.first { $0.kind == .time }).id.uuidString, base = try await world.print("habits", "habits", "id", time)
        let measured = await world.act("habit.set", ["habitId": time, "day": "2026-11-25", "done": true], base: base); XCTAssertEqual(measured.status, 400, "what the Mac measures is not ticked")
    }

    // MARK: Goals

    func testAGoalFromThePhone() async throws {
        let world = try await world(), id = UUID().uuidString, uuid = try XCTUnwrap(UUID(uuidString: id))
        let args: [String: Any] = ["title": "lire 12 livres", "side": "time", "due": "2026-12-31", "measure": ["name": "Livres", "target": 12]]
        let made = await world.act("goal.add", args, id: id); XCTAssertEqual(said(made), "200 applied")
        XCTAssertEqual(world.goals.book.goal(uuid)?.title, "Lire 12 livres"); XCTAssertEqual(world.goals.book.goal(uuid)?.measure?.target, 12)
        for change in [["title": ""], ["title": String(repeating: "a", count: Goal.nameLimit + 1)], ["side": "money"], ["due": "2026-11-25"], ["kind": "ongoing"], ["measure": 12]] as [[String: Any]] {
            let refused = await world.act("goal.add", args.merging(change) { $1 }); XCTAssertEqual(refused.status, 400, "\(change)")
        }
        let lost = await world.act("goal.add", args.merging(["parentId": UUID().uuidString]) { $1 }); XCTAssertEqual(said(lost), "404 notFound")
        let under = UUID().uuidString, child = await world.act("goal.add", ["title": "En lire un", "parentId": id], id: under); XCTAssertEqual(said(child), "200 applied")
        XCTAssertEqual(world.goals.book.goals.count, 2)

        // Another field changed on the Mac meanwhile is kept; the same one is a conflict.
        let base = try await world.rev(uuid)
        XCTAssertTrue(world.goals.change { $0.update(uuid) { $0.doneWhen = "Douze lus" } })
        let blind = await world.act("goal.update", ["goalId": id, "title": "Lire 20 livres"], base: base); XCTAssertEqual(said(blind), "409 conflict")
        let seen = await world.act("goal.update", ["goalId": id, "title": "Lire 20 livres", "was": ["title": "Lire 12 livres"]], base: base); XCTAssertEqual(said(seen), "200 applied")
        XCTAssertEqual(world.goals.book.goal(uuid)?.doneWhen, "Douze lus")
        let late = await world.act("goal.update", ["goalId": id, "title": "Lire 30 livres", "was": ["title": "Lire 12 livres"]], base: base); XCTAssertEqual(said(late), "409 conflict")
        let empty = await world.act("goal.update", ["goalId": id], base: base); XCTAssertEqual(empty.status, 400)

        let pause = UUID().uuidString, before = world.goals.book, now = try await world.rev(uuid)
        let paused = await world.act("goal.status", ["goalId": id, "status": "paused"], base: now, id: pause); XCTAssertEqual(said(paused), "200 applied")
        XCTAssertEqual(world.goals.book.goal(uuid)?.status, .paused); XCTAssertNil(world.goals.undo)
        let back = await world.act("action.undo", ["actionId": pause]); XCTAssertEqual(said(back), "200 applied"); XCTAssertEqual(world.goals.book, before)
        // What changed since is never erased.
        let again = UUID().uuidString, dropped = await world.act("goal.status", ["goalId": id, "status": "dropped"], base: now, id: again); XCTAssertEqual(said(dropped), "200 applied")
        XCTAssertTrue(world.goals.change { $0.update(uuid) { $0.doneWhen = "Vingt lus" } })
        let moved = await world.act("action.undo", ["actionId": again]); XCTAssertEqual(said(moved), "409 conflict"); XCTAssertEqual(world.goals.book.goal(uuid)?.status, .dropped)
    }

    /// A goal finished on the phone before the link goes straight among the finished ones: nothing is said, nothing counts (§5 ter).
    func testAGoalFinishedLongAgo() async throws {
        let list = BlockList(name: "Réseaux", sites: [.init(pattern: "social.example")], program: BlockProgram(ranges: [BlockProgramRange(weekdays: Set(1...7), startMinute: 0, endMinute: 1_440, lock: .free)]))
        let world = try await world([list]), id = UUID().uuidString, uuid = try XCTUnwrap(UUID(uuidString: id)); world.blocking.refresh(enforceLast: false)
        let args: [String: Any] = ["title": "finir le mémoire", "side": "time", "why": " Tenir parole ", "due": "2026-11-20", "status": "finished", "closed": "2026-11-14"]
        let blocks = world.blocking.activeBlocks; XCTAssertEqual(blocks.count, 1)
        for change in [["closed": "2026-11-26"], ["closed": "2025-11-23"], ["closed": "hier"], ["closed": NSNull()], ["status": "active"], ["status": "paused"], ["status": 1], ["why": String(repeating: "a", count: Goal.sentenceLimit + 1)], ["why": 3]] as [[String: Any]] {
            let refused = await world.act("goal.add", args.merging(change) { $1 }); XCTAssertEqual(refused.status, 400, "\(change)")
        }
        for missing in ["closed", "status"] { let refused = await world.act("goal.add", args.filter { $0.key != missing }); XCTAssertEqual(refused.status, 400, missing) }
        XCTAssertTrue(world.goals.book.goals.isEmpty)
        let made = await world.act("goal.add", args, id: id); XCTAssertEqual(said(made), "200 applied"); XCTAssertTrue(try field(made, "undoUntil") is NSNull)
        let goal = try XCTUnwrap(world.goals.book.goal(uuid)); XCTAssertEqual(goal.title, "Finir le mémoire"); XCTAssertEqual(goal.why, "Tenir parole")
        XCTAssertEqual(goal.status, .finished); XCTAssertEqual(goal.closed?.key, "2026-11-14"); XCTAssertEqual(goal.created.key, "2026-11-14"); XCTAssertEqual(goal.due?.key, "2026-11-20")
        XCTAssertNil(world.goals.undo); XCTAssertNil(world.goals.notice); XCTAssertNil(world.goals.asking); XCTAssertNil(world.goals.rules.first)
        XCTAssertEqual(world.goals.rules.drawer(.finished).map(\.id), [uuid]); world.blocking.refresh(enforceLast: false); XCTAssertEqual(world.blocking.activeBlocks, blocks)
        let row = try await world.goal(uuid); XCTAssertEqual(row["why"] as? String, "Tenir parole"); XCTAssertEqual(row["status"] as? String, "finished")
        try FileManager.default.removeItem(at: world.journal); world.restart()
        let twice = await world.act("goal.add", args.merging(["closed": "2026-11-15"]) { $1 }, id: id); XCTAssertEqual(said(twice), "200 already"); XCTAssertEqual(world.goals.book.goal(uuid)?.closed?.key, "2026-11-14")

        // A goal in progress may say why too; a file written before has none, and is read as before.
        let plain = UUID(), active = await world.act("goal.add", ["title": "Courir", "side": "health", "why": "Dormir mieux", "status": "active"], id: plain.uuidString); XCTAssertEqual(said(active), "200 applied")
        XCTAssertEqual(world.goals.book.goal(plain)?.why, "Dormir mieux"); XCTAssertEqual(world.goals.book.goal(plain)?.status, .active); XCTAssertEqual(world.goals.book.goal(plain)?.created, world.goals.today)
        let bare = Goal(id: UUID(), title: "Lire", created: world.goals.today), data = try JSONEncoder().encode(bare)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("why")); XCTAssertEqual(try JSONDecoder().decode(Goal.self, from: data), bare)
    }

    func testAWayBackLastsTenMinutes() throws {
        let undos = PhoneLinkUndos(), id = UUID(), now = Date(timeIntervalSince1970: 1_000_000_000)
        var count = 0
        XCTAssertEqual(undos.keep(id, at: now, pages: ["goals"]) { count += 1 }, now.addingTimeInterval(600))
        XCTAssertThrowsError(try undos.undo(id, at: now.addingTimeInterval(600))); XCTAssertThrowsError(try undos.undo(id, at: now.addingTimeInterval(-1)))
        XCTAssertTrue(try undos.undo(id, at: now.addingTimeInterval(599)).applied); XCTAssertFalse(try undos.undo(id, at: now.addingTimeInterval(599)).applied); XCTAssertEqual(count, 1)
        for index in 0..<60 { undos.keep(UUID(), at: now.addingTimeInterval(Double(index)), pages: []) {} }
        XCTAssertEqual(undos.entries.count, PhoneLinkUndos.maximum)
    }

    // MARK: Questions and notes

    func testTheAnswersFromThePhone() async throws {
        let world = try await world(), day = HabitDay(key: "2026-11-25")!
        func save(_ answers: [String: Any], _ base: String, kind: String = "evening", day: String = "2026-11-25", at: String? = nil) async -> PhoneLinkResponse {
            await world.act("checkin.save", ["kind": kind, "day": day, "answers": answers], base: base, at: at)
        }
        let empty = try await world.print("checkins", "sets", "kind", "evening")
        let first = await save(["energy": ["scale": 4], "tomorrow": ["text": "La RFC"]], empty); XCTAssertEqual(said(first), "200 applied")
        XCTAssertEqual(world.checkin.book.record(.evening, day)?.answers["energy"], .scale(4)); XCTAssertEqual(world.planned.lines, ["2026-11-26 La RFC"])
        // Another question from the same print is not a conflict, and the others keep their answer.
        let other = await save(["day": ["scale": 5], "moved": NSNull()], empty); XCTAssertEqual(said(other), "200 applied")
        XCTAssertEqual(world.checkin.book.record(.evening, day)?.answers.count, 3); XCTAssertEqual(world.planned.lines.count, 1)
        let same = await save(["energy": ["scale": 4]], empty); XCTAssertEqual(said(same), "200 already")
        let clash = await save(["energy": ["scale": 1]], empty); XCTAssertEqual(said(clash), "409 conflict"); XCTAssertNotNil(try field(clash, "current"))
        let changed = await save(["energy": ["scale": 1]], try await world.print("checkins", "sets", "kind", "evening")); XCTAssertEqual(said(changed), "200 applied")
        for bad in [["energy": ["scale": 6]], ["energy": ["text": "bien"]], ["other": ["scale": 1]], [:]] as [[String: Any]] {
            let refused = await save(bad, empty, kind: "evening", day: "2026-11-24"); XCTAssertEqual(refused.status, 400, "\(bad)")
        }
        // The answers of last night came late: the day they speak of has begun, its plan stays.
        let yesterday = try await world.data("/v2/checkins?day=2026-11-24"), set = try XCTUnwrap((yesterday["sets"] as? [[String: Any]])?.first { $0["kind"] as? String == "evening" })
        let late = await save(["tomorrow": ["text": "Courir"]], try XCTUnwrap(set["rev"] as? String), day: "2026-11-24", at: "2026-11-24T21:00:00Z"); XCTAssertEqual(said(late), "200 applied")
        XCTAssertEqual(world.planned.lines.count, 1)
        let ahead = await save(["energy": ["scale": 3]], empty, day: "2026-11-26"); XCTAssertEqual(ahead.status, 400)
        var sharing = PhoneLinkSharing(allowedAt: world.clock.now); sharing.checkins = false
        world.service.setSharing(sharing, for: PhoneLinkV2World.phone)
        let closed = await save(["energy": ["scale": 3]], empty); XCTAssertEqual(said(closed), "403 needsMac")
    }

    /// Answers kept on the phone before the link: an old day only when it has none (§5 ter).
    func testAnOldDayIsOnlyFilledWhenItIsEmpty() async throws {
        let world = try await world()
        func save(_ answers: [String: Any], _ day: String, kind: String = "evening") async throws -> PhoneLinkResponse {
            let read = try await world.data("/v2/checkins?day=\(day)"), set = try XCTUnwrap((read["sets"] as? [[String: Any]])?.first { $0["kind"] as? String == kind })
            return await world.act("checkin.save", ["kind": kind, "day": day, "answers": answers], base: set["rev"])
        }
        let old = HabitDay(key: "2026-10-12")!
        let first = try await save(["energy": ["scale": 4], "tomorrow": ["text": "Courir"]], old.key); XCTAssertEqual(said(first), "200 applied")
        XCTAssertEqual(world.checkin.book.record(.evening, old)?.answers, ["energy": .scale(4), "tomorrow": .text("Courir")]); XCTAssertTrue(world.planned.lines.isEmpty, "a late answer plans nothing")
        let same = try await save(["energy": ["scale": 4]], old.key); XCTAssertEqual(said(same), "200 already")
        let kept = world.checkin.book
        // Even with the right print, even for a question left without an answer.
        for answers in [["energy": ["scale": 1]], ["day": ["scale": 5]], ["energy": NSNull()]] as [[String: Any]] {
            let refused = try await save(answers, old.key); XCTAssertEqual(said(refused), "409 conflict", "\(answers)"); XCTAssertNotNil(try field(refused, "current"))
        }
        XCTAssertEqual(world.checkin.book, kept)
        let morning = try await save(["rest": ["scale": 3]], old.key, kind: "morning"); XCTAssertEqual(said(morning), "200 applied", "the other questions of that day")
        let edge = try await save(["energy": ["scale": 2]], "2026-09-24"); XCTAssertEqual(said(edge), "200 applied")
        for day in ["2026-09-23", "2026-11-26"] {
            let refused = await world.act("checkin.save", ["kind": "evening", "day": day, "answers": ["energy": ["scale": 2]]], base: "0000000000000000"); XCTAssertEqual(refused.status, 400, day)
        }
        // The last three days as before: another answer replaces the one that was seen.
        for scale in [2, 5] { let recent = try await save(["energy": ["scale": scale]], "2026-11-23"); XCTAssertEqual(said(recent), "200 applied") }
        XCTAssertEqual(world.checkin.book.record(.evening, HabitDay(key: "2026-11-23")!)?.answers["energy"], .scale(5)); XCTAssertTrue(world.planned.lines.isEmpty)
    }

    func testTheNotesFromThePhone() async throws {
        let world = try await world(), controller = try world.concentrate(), id = UUID(), args = ["text": " Rappeler  Léa "]
        let made = await world.act("note.add", args, id: id.uuidString, at: "2026-11-25T09:30:00Z"); XCTAssertEqual(said(made), "200 applied")
        XCTAssertEqual(world.notes.note(id)?.at, ISO8601DateFormatter().date(from: "2026-11-25T09:30:00Z")); XCTAssertEqual(world.notes.note(id)?.text, "Rappeler Léa")
        let twice = await world.act("note.add", args, id: id.uuidString, at: "2026-11-25T09:30:00Z"); XCTAssertEqual(twice, made); XCTAssertEqual(world.notes.waiting.count, 1)
        let long = await world.act("note.add", ["text": String(repeating: "a", count: 121)]); XCTAssertEqual(long.status, 400)

        func slots() throws -> [String] { try controller.plan(on: "2026-11-26").agenda?.slots.map(\.title) ?? [] }
        let put = UUID().uuidString, sent = await world.act("note.put", ["noteId": id.uuidString, "place": "tomorrow"], id: put); XCTAssertEqual(said(sent), "200 applied")
        XCTAssertEqual(try slots(), ["Rappeler Léa"]); XCTAssertTrue(world.notes.waiting.isEmpty)
        let again = await world.act("note.put", ["noteId": id.uuidString, "place": "tomorrow"]); XCTAssertEqual(said(again), "200 already"); XCTAssertEqual(try slots().count, 1)
        let back = await world.act("action.undo", ["actionId": put]); XCTAssertEqual(said(back), "200 applied")
        XCTAssertEqual(try slots(), []); XCTAssertEqual(world.notes.waiting.map(\.id), [id])
        let dropped = await world.act("note.put", ["noteId": id.uuidString, "place": "dropped"]); XCTAssertEqual(said(dropped), "200 applied")
        let none = await world.act("note.put", ["noteId": UUID().uuidString, "place": "later"]); XCTAssertEqual(said(none), "404 notFound")
        let nowhere = await world.act("note.put", ["noteId": id.uuidString, "place": "office"]); XCTAssertEqual(nowhere.status, 400)
    }

    // MARK: Plan

    func testThePlanFromThePhone() async throws {
        let world = try await world(), focus = try world.concentrate(), minute = world.minute, today = world.today, id = UUID(), tomorrow = FocusCalendar.dayKey(world.clock.now.addingTimeInterval(86_400), calendar: .current)
        func plan(_ day: String? = nil) throws -> FocusPlan { try focus.plan(on: day ?? today) }
        func slot(_ id: UUID, _ day: String? = nil) throws -> FocusAgendaSlot? { try plan(day).agenda?.slots.first { $0.id == id } }
        /// As the phone read it.
        func rev(_ day: String? = nil) async throws -> Any {
            let days = try await world.measured("calendar?from=\(day ?? today)&days=1", "days")
            return try XCTUnwrap(days.first?["planRev"])
        }
        let args: [String: Any] = ["day": today, "title": " Écrire la RFC ", "start": minute + 60, "end": minute + 120]
        let made = await world.act("plan.add", args, id: id.uuidString); XCTAssertEqual(said(made), "200 applied")
        XCTAssertEqual((try field(made, "result") as? [String: String])?["slotId"], id.uuidString); XCTAssertEqual(try slot(id)?.title, "Écrire la RFC")
        let twice = await world.act("plan.add", args, id: id.uuidString); XCTAssertEqual(twice, made); XCTAssertEqual(try plan().agenda?.slots.count, 1)
        let clash = await world.act("plan.add", ["day": today, "title": "Relire", "start": minute + 90, "end": minute + 150]); XCTAssertEqual(said(clash), "409 taken")
        XCTAssertEqual(try field(clash, "insteadStart") as? Int, minute + 120)
        for change in [["title": ""], ["title": String(repeating: "a", count: 141)], ["start": minute - 30], ["end": minute + 60], ["end": 1_441], ["start": "9 h"], ["day": "2025-01-01"]] as [[String: Any]] {
            let refused = await world.act("plan.add", args.merging(change) { $1 }); XCTAssertEqual(refused.status, 400, "\(change)")
        }

        // A field left out is kept; an old plan is a conflict, unless what is asked is there already.
        let old = try await rev(), later = UUID().uuidString
        let moved = await world.act("plan.update", ["slotId": id.uuidString, "day": today, "start": minute + 70, "end": minute + 130], base: old, id: later); XCTAssertEqual(said(moved), "200 applied")
        XCTAssertEqual(try slot(id)?.title, "Écrire la RFC"); XCTAssertEqual(try slot(id)?.startMinute, minute + 70)
        let stale = await world.act("plan.update", ["slotId": id.uuidString, "day": today, "title": "Autre"], base: old); XCTAssertEqual(said(stale), "409 conflict")
        XCTAssertEqual((try field(stale, "current") as? [String: Any])?["day"] as? String, today)
        let same = await world.act("plan.update", ["slotId": id.uuidString, "day": today, "start": minute + 70], base: old); XCTAssertEqual(said(same), "200 already")
        let back = await world.act("action.undo", ["actionId": later]); XCTAssertEqual(said(back), "200 applied"); XCTAssertEqual(try slot(id)?.startMinute, minute + 60)

        // To another day and back.
        let away = UUID().uuidString, sent = await world.act("plan.update", ["slotId": id.uuidString, "day": today, "toDay": tomorrow], base: try await rev(), id: away); XCTAssertEqual(said(sent), "200 applied")
        XCTAssertNil(try slot(id)); XCTAssertNotNil(try slot(id, tomorrow))
        let home = await world.act("action.undo", ["actionId": away]); XCTAssertEqual(said(home), "200 applied"); XCTAssertNotNil(try slot(id)); XCTAssertNil(try slot(id, tomorrow))

        let remove = UUID().uuidString, removed = await world.act("plan.remove", ["slotId": id.uuidString, "day": today], base: try await rev(), id: remove); XCTAssertEqual(said(removed), "200 applied")
        XCTAssertNil(try slot(id))
        let none = await world.act("plan.remove", ["slotId": id.uuidString, "day": today], base: try await rev()); XCTAssertEqual(said(none), "404 notFound")
        let again = await world.act("action.undo", ["actionId": remove]); XCTAssertEqual(said(again), "200 applied"); XCTAssertNotNil(try slot(id))

        // An action without an hour.
        let item = try focus.addPlanItem(title: "Rapport", day: today, estimateMinutes: 45).id, put = UUID()
        let placed = await world.act("plan.place", ["waitingId": item.uuidString, "day": today, "start": minute + 150], base: try await rev(), id: put.uuidString); XCTAssertEqual(said(placed), "200 applied")
        XCTAssertEqual(try slot(put)?.itemID, item); XCTAssertEqual(try slot(put)?.durationMinutes, 45)
        let gone = await world.act("plan.place", ["waitingId": UUID().uuidString, "day": today, "start": minute + 200], base: try await rev()); XCTAssertEqual(said(gone), "404 notFound")
        // What has not begun is not finished.
        let early = await world.act("plan.finish", ["slotId": put.uuidString], base: try await rev()); XCTAssertEqual(said(early), "409 conflict")
        world.clock.now += 160 * 60
        try focus.startPlannedItem(item)
        let running = await world.act("plan.finish", ["slotId": put.uuidString], base: try await rev()); XCTAssertEqual(said(running), "409 conflict", "its session is stopped first")
        try focus.stopSession()
        let finish = await world.act("plan.finish", ["slotId": id.uuidString], base: try await rev()); XCTAssertEqual(said(finish), "200 applied"); XCTAssertEqual(try slot(id)?.state, .done)
        world.concentration = nil
        let off = await world.act("plan.add", args); XCTAssertEqual(said(off), "503 off")
    }

    /// A promise with a stake: « fait » and « Compte pour » could keep its lists open.
    func testAPromiseWithAStakeIsKeptOnTheMac() async throws {
        let list = BlockList(name: "Réseaux", sites: [.init(pattern: "social.example")]), world = try await world([list]), today = world.today, minute = world.minute
        func promise(_ kind: FocusCommitment.Kind, _ target: Int, _ task: String? = nil, stake: Bool = true) throws -> ConcentrationController {
            let value = FocusCommitment(period: .init(kind: .day, key: today), kind: kind, target: target, task: task, stake: stake ? FocusStake(listIds: [list.id]) : nil, createdAt: world.clock.now)
            try FocusStore(directory: world.root.appendingPathComponent("Focus")).saveCommitments([value])
            return try world.concentrate()
        }
        var focus = try promise(.plan, 1)
        let item = try focus.addPlanItem(title: "Rapport", day: today).id
        try focus.startPlannedItem(item)
        let id = try XCTUnwrap(focus.currentSession).id
        var row = try await world.session()
        let done = await world.act("focus.stop", ["sessionId": id.uuidString, "outcome": "done"], base: row["rev"]); XCTAssertEqual(said(done), "403 needsMac"); XCTAssertEqual(focus.currentSession?.id, id)
        row = try await world.session()
        let stopped = await world.act("focus.stop", ["sessionId": id.uuidString], base: row["rev"]); XCTAssertEqual(said(stopped), "200 applied")
        let late = await world.act("focus.outcome", ["sessionId": id.uuidString, "outcome": "done"], base: ""); XCTAssertEqual(said(late), "403 needsMac")
        let partly = await world.act("focus.outcome", ["sessionId": id.uuidString, "outcome": "partly"], base: ""); XCTAssertEqual(said(partly), "200 applied")
        _ = try CalendarPlanWriter(controller: focus).add(.init(title: "Écrire", start: minute - 5, end: minute + 60), day: today)
        let slot = try XCTUnwrap(focus.plan(on: today).agenda?.slots.first { $0.title == "Écrire" }).id
        let finish = await world.act("plan.finish", ["slotId": slot.uuidString], base: String(try focus.plan(on: today).effectiveRevision)); XCTAssertEqual(said(finish), "403 needsMac")

        try world.record([("Figma", nil, "Fenêtre secrète", 40)], from: world.clock.now.addingTimeInterval(-3_600), key: today); world.usesWork = true
        for (kind, target, task, stake, code) in [(.work, 60, nil, false, 403), (.task, 60, "Atlas", true, 403), (.task, 60, "Atlas", false, 200)] as [(FocusCommitment.Kind, Int, String?, Bool, Int)] {
            focus = try promise(kind, target, task, stake: stake)
            let rows = try await world.measured("journal", "rows"), journal = try await world.data("/v2/journal")
            XCTAssertEqual(journal["canCorrect"] as? Bool, code == 200, "\(kind) \(stake)")
            let first = try XCTUnwrap(rows.first), response = await world.act("work.correct", ["day": today, "start": try XCTUnwrap(first["start"]), "class": "work", "task": "Atlas"], base: first["rev"])
            XCTAssertEqual(response.status, code, "\(kind) \(stake)"); XCTAssertEqual(world.work.corrections.count, code == 200 ? 1 : 0)
        }
    }

    // MARK: Focus and Otto

    func testTheSessionFromThePhone() async throws {
        let list = BlockList(name: "Réseaux", sites: [.init(pattern: "social.example")]), empty = BlockList(name: "Vide"), world = try await world([list, empty])
        let off = await world.act("focus.start", ["intent": "Écrire", "minutes": 25]); XCTAssertEqual(said(off), "503 off")
        let focus = try world.concentrate(), id = UUID(), args: [String: Any] = ["intent": "Écrire", "minutes": 25]
        func session() async throws -> [String: Any] { try await world.session() }
        for change in [["intent": ""], ["minutes": 4], ["minutes": 241], ["minutes": "25"], ["listIds": "tout"], ["acceptLock": 3], ["acceptLock": true]] as [[String: Any]] {
            let refused = await world.act("focus.start", args.merging(change) { $1 }); XCTAssertEqual(refused.status, 400, "\(change)")
        }
        for unknown in [UUID(), empty.id] { let refused = await world.act("focus.start", args.merging(["listIds": [unknown.uuidString]]) { $1 }); XCTAssertEqual(said(refused), "404 notFound") }
        XCTAssertNil(focus.currentSession)

        let made = await world.act("focus.start", args, id: id.uuidString); XCTAssertEqual(said(made), "200 applied"); XCTAssertEqual(focus.currentSession?.id, id)
        var row = try await session(); XCTAssertEqual(try field(made, "rev") as? String, row["rev"] as? String); XCTAssertEqual(row["phoneCan"] as? [String], ["extend", "stop"])
        let other = await world.act("focus.start", args); XCTAssertEqual(said(other), "409 conflict"); XCTAssertEqual((try field(other, "current") as? [String: Any])?["id"] as? String, id.uuidString)
        let none = await world.act("focus.pause", ["sessionId": id.uuidString], base: row["rev"]); XCTAssertEqual(said(none), "409 conflict", "a free session has no pause")
        let end = try XCTUnwrap(focus.phase?.endsAt), old = row["rev"]
        let longer = await world.act("focus.extend", ["sessionId": id.uuidString], base: old); XCTAssertEqual(said(longer), "200 applied"); XCTAssertEqual(focus.phase?.endsAt, end.addingTimeInterval(900))
        let twice = await world.act("focus.extend", ["sessionId": id.uuidString], base: old); XCTAssertEqual(said(twice), "409 conflict", "an old print adds nothing"); XCTAssertEqual(focus.phase?.endsAt, end.addingTimeInterval(900))
        let unknown = await world.act("focus.stop", ["sessionId": UUID().uuidString], base: old); XCTAssertEqual(said(unknown), "409 conflict")
        row = try await session(); world.clock.now += 600
        let stopped = await world.act("focus.stop", ["sessionId": id.uuidString], base: row["rev"]); XCTAssertEqual(said(stopped), "200 applied"); XCTAssertNil(focus.currentSession)
        let still = await world.act("focus.stop", ["sessionId": id.uuidString], base: row["rev"]); XCTAssertEqual(said(still), "200 already")
        let never = await world.act("focus.stop", ["sessionId": UUID().uuidString], base: old); XCTAssertEqual(said(never), "404 notFound")

        // « C’est fait ? », once; another answer is a conflict.
        let done = await world.act("focus.outcome", ["sessionId": id.uuidString, "outcome": "done", "note": "La fin"], base: ""); XCTAssertEqual(said(done), "200 applied")
        XCTAssertEqual(try focus.endedSession(id).outcome, .done); XCTAssertEqual(try focus.endedSession(id).note, "La fin")
        let same = await world.act("focus.outcome", ["sessionId": id.uuidString, "outcome": "done"], base: ""); XCTAssertEqual(said(same), "200 already"); XCTAssertEqual(try focus.endedSession(id).note, "La fin")
        let changed = await world.act("focus.outcome", ["sessionId": id.uuidString, "outcome": "not-done"], base: ""); XCTAssertEqual(said(changed), "409 conflict")

        // What would open a list, even a free one, is for the Mac.
        try focus.startSession(intent: "Relire", mode: FocusMode(minutes: 30), blockListIds: [list.id], pause: PausePolicy(budgetMinutes: 10))
        row = try await session(); XCTAssertEqual(row["phoneCan"] as? [String], ["extend"]); XCTAssertEqual(row["stoppable"] as? Bool, true)
        for type in ["focus.pause", "focus.stop"] { let refused = await world.act(type, ["sessionId": row["id"]!], base: row["rev"]); XCTAssertEqual(said(refused), "403 needsMac", type) }
        world.blocking.refresh(enforceLast: false); XCTAssertEqual(world.blocking.activeBlocks.flatMap(\.listIDs), [list.id]); XCTAssertNil(world.blocking.pauseEnd(of: list.id, at: world.blocking.now))
        try focus.stopSession()

        // The Mac's composer locks: the phone says yes first.
        world.composer.lock = true
        let lists = args.merging(["listIds": [list.id.uuidString]]) { $1 }
        let asked = await world.act("focus.start", lists); XCTAssertEqual(said(asked), "403 needsMac"); XCTAssertEqual(try field(asked, "willLock") as? Bool, true); XCTAssertNil(focus.currentSession)
        let locked = await world.act("focus.start", lists.merging(["acceptLock": true]) { $1 }); XCTAssertEqual(said(locked), "200 applied"); XCTAssertTrue(focus.hasLockedSessionBlock)
        row = try await session()
        let held = await world.act("focus.stop", ["sessionId": row["id"]!], base: row["rev"]); XCTAssertEqual(said(held), "403 locked")
    }

    func testASlotStartsAsOnTheMac() async throws {
        let world = try await world(), focus = try world.concentrate(), minute = world.minute, id = UUID()
        let item = try focus.addPlanItem(title: "Rapport", day: world.today, estimateMinutes: 60)
        _ = try CalendarPlanWriter(controller: focus).place(.init(id: item.id, title: item.title, minutes: 60, isSlot: false), from: world.today, to: world.today, start: minute, length: 60)
        let slot = try XCTUnwrap(focus.plan.agenda?.slots.first { $0.itemID == item.id }).id
        let none = await world.act("focus.start", ["slotId": UUID().uuidString]); XCTAssertEqual(said(none), "404 notFound")
        let made = await world.act("focus.start", ["slotId": slot.uuidString], id: id.uuidString); XCTAssertEqual(said(made), "200 applied")
        XCTAssertEqual(focus.currentSession?.id, id); XCTAssertEqual(focus.currentSession?.planItemId, item.id); XCTAssertEqual(focus.currentSession?.blockListIds, [])
    }

    func testTheAnswerToOtto() async throws {
        let world = try await world(), focus = try world.concentrate(), minute = world.minute
        _ = try CalendarPlanWriter(controller: focus).add(.init(title: "Appel", start: minute - 70, end: minute - 10), day: world.today)
        func state() throws -> FocusAgendaSlot.State? { try focus.plan(on: world.today).agenda?.slots.first?.state }
        let seen = try await world.data("/v2/now"), question = try XCTUnwrap((seen["otto"] as? [String: Any])?["id"] as? String), yes = UUID().uuidString, rev = String(try focus.plan(on: world.today).effectiveRevision)
        let other = await world.act("otto.answer", ["questionId": "slot-" + UUID().uuidString, "answer": "yes"], base: rev); XCTAssertEqual(said(other), "409 conflict")
        XCTAssertEqual((try field(other, "current") as? [String: Any])?["id"] as? String, question)
        let maybe = await world.act("otto.answer", ["questionId": question, "answer": "maybe"], base: rev); XCTAssertEqual(maybe.status, 400)
        let done = await world.act("otto.answer", ["questionId": question, "answer": "yes"], base: rev, id: yes); XCTAssertEqual(said(done), "200 applied"); XCTAssertEqual(try state(), .done)
        let twice = await world.act("otto.answer", ["questionId": question, "answer": "yes"], base: rev); XCTAssertEqual(said(twice), "200 already")
        let back = await world.act("action.undo", ["actionId": yes]); XCTAssertEqual(said(back), "200 applied"); XCTAssertNotEqual(try state(), .done)
    }

    // MARK: Blocking

    func testABlockFromThePhone() async throws {
        let list = BlockList(name: "Réseaux", sites: [.init(pattern: "social.example")]), world = try await world([list]), id = UUID()
        let args: [String: Any] = ["listIds": [list.id.uuidString], "until": "2026-11-25T11:00:00Z", "lock": "password"]
        for change in [["listIds": [String]()], ["until": "2026-11-25T09:00:00Z"], ["until": "2026-11-25T22:01:00Z"], ["until": "ce soir"], ["lock": "typing"]] as [[String: Any]] {
            let refused = await world.act("block.start", args.merging(change) { $1 }); XCTAssertEqual(refused.status, 400, "\(change)")
        }
        let locked = await world.act("block.start", args.merging(["lock": "locked"]) { $1 }); XCTAssertEqual(said(locked), "403 needsMac")
        let gone = await world.act("block.start", args.merging(["listIds": [UUID().uuidString]]) { $1 }); XCTAssertEqual(said(gone), "404 notFound")
        world.blocking.refresh(enforceLast: false); XCTAssertTrue(world.blocking.activeBlocks.isEmpty)
        let made = await world.act("block.start", args, id: id.uuidString); XCTAssertEqual(said(made), "200 applied"); XCTAssertNil(try field(made, "undoUntil") as? String)
        let twice = await world.act("block.start", args, id: id.uuidString); XCTAssertEqual(twice, made)
        XCTAssertEqual(world.blocking.activeBlocks.map(\.id), [id]); XCTAssertEqual(world.blocking.activeBlocks.first?.lock, .password)
        XCTAssertEqual(world.blocking.activeBlocks.first?.end, ISO8601DateFormatter().date(from: "2026-11-25T11:00:00Z"))
    }

    // MARK: Journal

    /// The rules « tant que je n’ai pas fait… »: the click that opens their lists is for the Mac, whatever the lock (contract
    /// §6.4). What closes, or changes nothing for them, stays allowed.
    /// Everything that opens a list before its time ends, whatever opened it; it never opens, and gives nothing back.
    func testAPauseEndsFromThePhone() async throws {
        func range(_ lock: BlockLock, _ pause: PausePolicy? = nil) -> BlockProgramRange {
            var range = BlockProgramRange(weekdays: Set(1...7), startMinute: 0, endMinute: 1_440, lock: lock); range.pause = pause; return range
        }
        let pause = PausePolicy(budgetMinutes: 10, maxPauseMinutes: 5, maxPauses: 2)
        let social = BlockList(name: "Réseaux", sites: [.init(pattern: "social.example")], program: BlockProgram(ranges: [range(.free, pause)]))
        let code = BlockList(name: "Vidéos", sites: [.init(pattern: "video.example")], program: BlockProgram(ranges: [range(.password)]))
        let games = BlockList(name: "Jeux", sites: [.init(pattern: "games.example")]), calm = BlockList(name: "Calme", sites: [.init(pattern: "calm.example")])
        let rule = BlockUntilRule(listIDs: [games.id], things: [.sessions(1)]), routine = UUID()
        let world = try PhoneLinkV2World(lists: [social, code, games, calm], waiting: [rule]); worlds.append(world)
        try await world.pair(sharing: PhoneLinkSharing(allowedAt: world.clock.now))
        let blocking = world.blocking
        blocking.untilFacts = { _ in .known(BlockUntilProgress(title: "", source: .measured)) }
        blocking.routineRules = { [BlockRoutineRule(id: routine, title: "Routine du matin", listIDs: [calm.id], weekdays: Set(1...7), startMinute: 9 * 60, minutes: 180)] }
        blocking.refresh(enforceLast: false)
        func closed(_ list: BlockList) -> Bool {
            blocking.refresh(enforceLast: false)
            return blocking.activeBlocks.contains { $0.listIDs.contains(list.id) } && blocking.pauseEnd(of: list.id, at: blocking.now) == nil
        }
        func end(_ list: BlockList) async throws -> String {
            let answer = await world.act("pause.end", ["listId": list.id.uuidString]), object = try PhoneLinkV2World.object(answer)
            XCTAssertTrue(object["undoUntil"] is NSNull); XCTAssertEqual((object["result"] as? [String: Any])?["activeNow"] as? Bool, closed(list), list.name)
            return said(answer)
        }
        func block(_ list: BlockList) throws -> UUID { try XCTUnwrap(blocking.activeBlocks.first { $0.listIDs.contains(list.id) }).id }
        for list in [social, code, games, calm] {
            XCTAssertTrue(closed(list), list.name)
            let answer = try await end(list); XCTAssertEqual(answer, "200 already", "nothing runs on \(list.name)")
        }

        // A pause of the rule: only the time used counts.
        guard case .ok = blocking.takeBreak(listID: social.id) else { return XCTFail("the pause starts") }
        world.clock.now += 60; XCTAssertFalse(closed(social))
        // Nothing goes back to the budget: what the Mac says is left is the same just before and just after.
        func budget() throws -> [String] {
            let used = try XCTUnwrap(blocking.snapshot.pauses?[pause.id])
            return [blocking.pauseBudgetText(pause, listID: social.id), "\(PauseEngine.secondsLeft(pause, usage: used, now: blocking.now))", "\(used.count)"]
        }
        let left = try budget(); XCTAssertEqual(Array(left.dropFirst()), ["540.0", "1"])
        var answer = try await end(social); XCTAssertEqual(answer, "200 applied"); XCTAssertTrue(closed(social))
        XCTAssertEqual(try budget(), left)
        XCTAssertEqual(blocking.snapshot.pauses?[pause.id]?.usedSeconds, 60)
        answer = try await end(social); XCTAssertEqual(answer, "200 already")

        // The minutes of the password, then « Arrêter cette fois », of a range, a rule « tant que » and a routine.
        XCTAssertEqual(blocking.releaseWithPassword("code", listID: code.id, .minutes(15)), .ok); XCTAssertFalse(closed(code))
        answer = try await end(code); XCTAssertEqual(answer, "200 applied"); XCTAssertTrue(closed(code)); XCTAssertNil(blocking.snapshot.passwordPasses?[try block(code)])
        XCTAssertEqual(blocking.releaseWithPassword("code", listID: code.id, .stop), .ok)
        for list in [social, games, calm] { blocking.stop(try block(list)) }
        for list in [social, code, games, calm] {
            XCTAssertFalse(closed(list), list.name)
            answer = try await end(list); XCTAssertEqual(answer, "200 applied", list.name); XCTAssertTrue(closed(list), list.name)
        }

        // A block started by hand and stopped is no longer there.
        let other = BlockList(name: "Seule", sites: [.init(pattern: "alone.example")]); blocking.save(other)
        XCTAssertTrue(blocking.start(listIDs: [other.id], until: world.clock.now.addingTimeInterval(3_600), lock: .free))
        blocking.stop(try block(other))
        answer = try await end(other); XCTAssertEqual(answer, "200 already"); XCTAssertFalse(closed(other))

        let before = blocking.snapshot
        for (args, status) in [([:], 400), (["listId": "réseaux"], 400), (["listId": UUID().uuidString], 404), (["listId": social.id.uuidString, "password": "code"], 400)] as [([String: Any], Int)] {
            let refused = await world.act("pause.end", args); XCTAssertEqual(refused.status, status, "\(args)")
        }
        XCTAssertEqual(blocking.snapshot.pauses, before.pauses); XCTAssertEqual(blocking.snapshot.programSkips, before.programSkips)
    }

    func testNoGestureOpensARuleThatWaits() async throws {
        for lock in [BlockLock.free, .locked] {
            let lists = ["Jeux", "Vidéo", "Achats"].map { BlockList(name: $0, sites: [.init(pattern: "\($0.count).example")]) }, habit = UUID(), id = habit.uuidString
            let things = [BlockUntilThing(kind: .habit, id: id), .sessions(1), .work(60)]
            let world = try PhoneLinkV2World(lists: lists, waiting: zip(lists, things).map { BlockUntilRule(listIDs: [$0.id], things: [$1], lock: lock) })
            worlds.append(world)
            try await world.pair(sharing: PhoneLinkSharing(allowedAt: world.clock.now))
            world.blocking.untilFacts = { [weak world] thing in
                thing.kind == .habit ? world?.habits.untilFact(thing.id) ?? .missing : .known(BlockUntilProgress(title: "", source: .measured))
            }
            func held() -> Set<String> {
                world.blocking.refresh(enforceLast: false)
                return Set(world.blocking.activeBlocks.flatMap(\.listIDs).compactMap { world.blocking.list($0)?.name })
            }
            func act(_ type: String, _ args: [String: Any], _ base: Any? = nil, id: String = UUID().uuidString) async -> String { said(await world.act(type, args, base: base, id: id)) }
            func rev(_ id: String) async throws -> String { try await world.print("habits", "habits", "id", id) }
            let all: Set = ["Jeux", "Vidéo", "Achats"], other = UUID().uuidString, today = "2026-11-25"
            let sheet: [String: Any] = ["name": "Courir", "kind": "simple", "target": ["weekdays": [1, 2, 3, 4, 5, 6, 7]]]
            for new in [id, other] { let made = await act("habit.save", sheet.merging(["created": "2026-11-01"]) { $1 }, id: new); XCTAssertEqual(made, "200 applied") }
            XCTAssertEqual(held(), all, "\(lock)")

            // The habit.
            var answer = await act("habit.set", ["habitId": id, "day": today, "done": true], try await rev(id)); XCTAssertEqual(answer, "403 needsMac")
            answer = await act("habit.set", ["habitId": id, "day": "2026-11-03", "done": true], try await rev(id)); XCTAssertEqual(answer, "403 needsMac", "an old day too")
            answer = await act("habit.save", sheet.merging(["habitId": id, "target": ["weekdays": [1, 2]]]) { $1 }, try await rev(id)); XCTAssertEqual(answer, "403 needsMac", "a day less")
            answer = await act("habit.delete", ["habitId": id], try await rev(id)); XCTAssertEqual(answer, "403 needsMac")
            XCTAssertEqual(held(), all); XCTAssertEqual(world.habits.book.ticks(habit), [])
            answer = await act("habit.save", sheet.merging(["habitId": id, "name": "Courir 5 km"]) { $1 }, try await rev(id)); XCTAssertEqual(answer, "200 applied")
            answer = await act("habit.set", ["habitId": other, "day": today, "done": true], try await rev(other)); XCTAssertEqual(answer, "200 applied", "no rule waits for it")
            XCTAssertEqual(held(), all)
            // Ticked on the Mac, it opens; unticked from the phone, it closes again.
            XCTAssertTrue(world.habits.change { $0.set(habit, on: HabitDay(key: today)!, done: true) }); XCTAssertEqual(held(), ["Vidéo", "Achats"])
            answer = await act("habit.set", ["habitId": id, "day": today, "done": false], try await rev(id)); XCTAssertEqual(answer, "200 applied"); XCTAssertEqual(held(), all)

            // A session: stopped, it would count at once.
            let focus = try world.concentrate()
            answer = await act("focus.start", ["intent": "Écrire", "minutes": 25]); XCTAssertEqual(answer, "200 applied")
            let row = try await world.session(); XCTAssertEqual(row["phoneCan"] as? [String], ["extend"])
            answer = await act("focus.stop", ["sessionId": row["id"]!], row["rev"]); XCTAssertEqual(answer, "403 needsMac"); XCTAssertNotNil(focus.currentSession)
            try focus.stopSession()

            // Time at work.
            try world.record([("Figma", nil, "Fenêtre", 40)], from: world.clock.now.addingTimeInterval(-3_600), key: world.today); world.usesWork = true
            let rows = try await world.measured("journal", "rows"), line = try XCTUnwrap(rows.first { $0["kind"] as? String == "block" })
            let args: [String: Any] = ["day": world.today, "start": line["start"]!, "class": "work"]
            answer = await act("work.correct", args, line["rev"]); XCTAssertEqual(answer, "403 needsMac"); XCTAssertTrue(world.work.corrections.isEmpty)
            answer = await act("work.correct", args.merging(["class": "other"]) { $1 }, line["rev"]); XCTAssertEqual(answer, "200 applied")
            XCTAssertEqual(held(), all)
        }
    }

    func testWhatARowCountsFor() async throws {
        let world = try await world(), today = world.today
        try world.record([("Figma", nil, "Fenêtre secrète", 40)], from: world.clock.now.addingTimeInterval(-3_600), key: today); world.usesWork = true
        func row() async throws -> [String: Any] {
            let rows = try await world.measured("journal", "rows")
            return try XCTUnwrap(rows.first { $0["kind"] as? String == "block" })
        }
        let first = try await row(); XCTAssertEqual(first["class"] as? String, "unclassified"); XCTAssertTrue(first["task"] is NSNull); XCTAssertEqual(first["canCorrect"] as? Bool, true)
        let args: [String: Any] = ["day": today, "start": first["start"]!, "class": "work", "task": " Atlas "]
        for change in [["class": "rest"], ["start": "tôt"], ["day": "2010-01-01"]] as [[String: Any]] {
            let refused = await world.act("work.correct", args.merging(change) { $1 }, base: first["rev"]); XCTAssertEqual(refused.status, 400, "\(change)")
        }
        let made = await world.act("work.correct", args, base: first["rev"]); XCTAssertEqual(said(made), "200 applied"); XCTAssertFalse(String(decoding: made.body, as: UTF8.self).contains("secrète"))
        let entry = try XCTUnwrap(world.work.corrections.last); XCTAssertEqual(entry.verdict, .work); XCTAssertEqual(entry.task, "Atlas")
        XCTAssertEqual(entry.label.title?.contains("secrète"), true, "the title stays on the Mac")
        let second = try await row(); XCTAssertEqual(second["class"] as? String, "work"); XCTAssertEqual(second["task"] as? String, "Atlas"); XCTAssertNotEqual(second["rev"] as? String, first["rev"] as? String)
        let page = try await world.data("/v2/journal"); XCTAssertEqual(page["tasks"] as? [String], ["Atlas"])
        // « OK »: the same again changes nothing. Another answer from an old print is a conflict.
        let same = await world.act("work.correct", args, base: first["rev"]); XCTAssertEqual(said(same), "200 already")
        let stale = await world.act("work.correct", args.merging(["class": "other"]) { $1 }, base: first["rev"]); XCTAssertEqual(said(stale), "409 conflict")
        XCTAssertEqual((try field(stale, "current") as? [String: Any])?["rev"] as? String, second["rev"] as? String)
        let other = await world.act("work.correct", ["day": today, "start": first["start"]!, "class": "other"], base: second["rev"]); XCTAssertEqual(said(other), "200 applied")
        XCTAssertEqual(world.work.corrections.map(\.verdict), [.other])
        let gone = await world.act("work.correct", args.merging(["start": PhoneLinkJSON.iso(world.clock.now.addingTimeInterval(3_600), .current)]) { $1 }, base: "0"); XCTAssertEqual(said(gone), "404 notFound")
        var sharing = PhoneLinkSharing(allowedAt: world.clock.now); sharing.journal = false
        world.service.setSharing(sharing, for: PhoneLinkV2World.phone)
        let closed = await world.act("work.correct", args, base: second["rev"]); XCTAssertEqual(said(closed), "403 needsMac")
    }
}
#endif
