#if os(macOS)
import AppKit
import XCTest
@testable import LocalHistoryApp

/// T-portage, lot C5: « Entraînement », its text reader, its live session and its two files.
@MainActor final class TrainingTests: XCTestCase {
    private var folder: URL!
    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("training-" + UUID().uuidString)
        addTeardownBlock { [folder] in try? FileManager.default.removeItem(at: folder!) }
    }
    private func store() -> TrainingStore { let folder = folder!; let store = TrainingStore(folder: { folder }); store.reload(); return store }
    /// A Wednesday, at noon.
    private var wednesday: Date { Calendar.current.date(from: DateComponents(year: 2026, month: 9, day: 9, hour: 12))! }
    private func step(_ name: String, _ sets: Int, _ goal: StepGoal, _ rest: Int = 0) -> WorkoutStep { .init(name: name, sets: sets, goal: goal, restSeconds: rest) }
    private func read(_ text: String) -> [String] {
        WorkoutTextReader.read(text).steps.map { "\($0.name)|\(TrainingText.summary($0))" }
    }

    // MARK: Reading the member's words

    func testTheReaderUnderstandsFrench() {
        let cases: [(String, [String])] = [
            ("Footing 5 km", ["Footing|5 km"]),
            ("Squats 4 × 10, 90 s de repos", ["Squats|4 × 10 rép. · repos 1:30"]),
            ("5 min d’échauffement, 4 x 3 min de sac de frappe avec 1 min de repos, 3 x 12 pompes",
             ["Échauffement|5:00", "Sac de frappe|4 × 3:00 · repos 1:00", "Pompes|3 × 12 rép."]),
            ("1h30 de vélo", ["Vélo|1:30:00"]), ("1h30 vélo", ["Vélo|1:30:00"]), ("2 h de rando", ["Rando|2:00:00"]),
            ("Gainage 3 x 45 s puis étirements 5 min", ["Gainage|3 × 0:45", "Étirements|5:00"]),
            ("10 x 400 m récup 1 min 30", ["Exercice|10 × 400 m · repos 1:30"]),
            ("Boxe 4 x 3 min repos 1 min", ["Boxe|4 × 3:00 · repos 1:00"]),
            ("Développé couché 4 x 8 à 60 kg", ["Développé couché à 60 kg|4 × 8 rép."]),
            ("course 5 km en 30 min", ["Course 5 km|30:00"]), ("course 400 m", ["Course|400 m"]),
            ("3 séries de 12 squats avec 45 s de repos entre les séries", ["Squats|3 × 12 rép. · repos 0:45"]),
            ("3 séries de squats 12 rép", ["Squats|3 × 12 rép."]), ("Pompes : 4 séries de 15", ["Pompes|4 × 15 rép."]),
            ("20 min de course, puis 10 min de marche", ["Course|20:00", "Marche|10:00"]),
            ("Gainage 45 s x 3", ["Gainage|3 × 0:45"]), ("1,5 min de corde", ["Corde|1:30"]), ("corde 1:30", ["Corde|1:30"]), ("Vélo 1:05:00", ["Vélo|1:05:00"]),
            ("5 fois 2 minutes de shadow, récup 30s", ["Shadow|5 × 2:00 · repos 0:30"]),
            ("3x12 pompes et 3x10 tractions", ["Pompes|3 × 12 rép.", "Tractions|3 × 10 rép."]),
            ("60 burpees", ["Burpees|60 rép."]), ("1 min 30 de gainage", ["Gainage|1:30"]),
            ("30 s de planche; 1 min 15 s de repos", ["Planche|0:30 · repos 1:15"]),
            ("Corde 3 x 2 min\nPause 30 s\nÉtirements 5 min", ["Corde|3 × 2:00 · repos 0:30", "Étirements|5:00"]),
        ]
        XCTAssertGreaterThanOrEqual(cases.count, 25)
        for (text, expected) in cases {
            XCTAssertEqual(read(text), expected, text)
            XCTAssertEqual(WorkoutTextReader.read(text).missed, [], text)
        }
    }

    func testTheReaderUnderstandsEnglish() {
        let cases: [(String, [String])] = [
            ("5 min warm-up, 4 x 3 min heavy bag with 1 min rest, 3 x 12 push-ups", ["Warm-up|5:00", "Heavy bag|4 × 3:00 · repos 1:00", "Push-ups|3 × 12 rép."]),
            ("Run 5 km easy", ["Run easy|5 km"]), ("Squats 4 x 10, 90 s rest", ["Squats|4 × 10 rép. · repos 1:30"]),
            ("3 rounds of 2 min skipping, no rest", ["Skipping|3 × 2:00"]), ("20 minutes of rowing", ["Rowing|20:00"]),
            ("4 sets of 8 pull-ups", ["Pull-ups|4 × 8 rép."]), ("plank 45 sec then stretch 5 min", ["Plank|0:45", "Stretch|5:00"]),
            ("12 reps lunges", ["Lunges|12 rép."]), ("1 hour bike", ["Bike|1:00:00"]), ("sprint 8 x 200 meters rest 2 min", ["Sprint|8 × 200 m · repos 2:00"]),
        ]
        for (text, expected) in cases { XCTAssertEqual(read(text), expected, text) }
    }

    /// What is not understood is said, never dropped or invented.
    func testWhatIsNotUnderstoodIsSaid() {
        for text in ["Footing", "repos 2 min", "99 x 10 pompes", "0 min de course"] {
            XCTAssertEqual(WorkoutTextReader.read(text), .init(steps: [], missed: [text]), text)
        }
        let half = WorkoutTextReader.read("3 x 12 pompes, étirements")
        XCTAssertEqual(half.steps.count, 1); XCTAssertEqual(half.missed, ["étirements"])
        XCTAssertEqual(WorkoutTextReader.read("  \n , ;"), .init())
    }

    func testTheFieldsOfAStep() {
        XCTAssertEqual(WorkoutTextReader.goal("3:00"), .seconds(180)); XCTAssertEqual(WorkoutTextReader.goal("3 min"), .seconds(180))
        XCTAssertEqual(WorkoutTextReader.goal("12"), .reps(12)); XCTAssertEqual(WorkoutTextReader.goal("12 rép."), .reps(12))
        XCTAssertEqual(WorkoutTextReader.goal("5 km"), .metres(5_000)); XCTAssertEqual(WorkoutTextReader.goal("400 m"), .metres(400))
        for wrong in ["", "0", "abc", "3 min pompes"] { XCTAssertNil(WorkoutTextReader.goal(wrong), wrong) }
        XCTAssertEqual(WorkoutTextReader.rest(""), 0); XCTAssertEqual(WorkoutTextReader.rest("90"), 90); XCTAssertEqual(WorkoutTextReader.rest("1:00"), 60)
        XCTAssertNil(WorkoutTextReader.rest("12 rép.")); XCTAssertNil(WorkoutTextReader.rest("5 km"))
        XCTAssertEqual(TrainingText.inSentence("Allure facile · 30:00"), "allure facile · 30:00"); XCTAssertEqual(TrainingText.inSentence("HIIT · 1:00"), "HIIT · 1:00")
        // What a field shows is read back as the same step.
        for goal in [StepGoal.seconds(3_900), .seconds(45), .reps(1), .metres(5_500), .metres(400)] {
            XCTAssertEqual(WorkoutTextReader.goal(TrainingText.goal(goal, short: true)), goal)
        }
    }

    func testTheLengthOfAWorkout() {
        let boxing = Workout(name: "Boxe", steps: [step("Corde", 3, .seconds(120), 30), step("Shadow", 3, .seconds(180), 60), step("Sac", 4, .seconds(180), 60), step("Étirements", 1, .seconds(300))])
        XCTAssertEqual(boxing.measure, DashboardFormatters.duration(minutes: 41))
        let run = Workout(name: "Course", steps: [step("Footing", 1, .seconds(600)), step("Allure", 1, .seconds(1_800)), step("Retour", 1, .seconds(300))])
        XCTAssertEqual(run.measure, DashboardFormatters.duration(minutes: 45))
        let strength = Workout(name: "Renfo", steps: [step("Échauffement", 1, .seconds(480)), step("Squats", 4, .reps(10), 90), step("Pompes", 4, .reps(12), 60),
                                                      step("Fentes", 3, .reps(10), 90), step("Gainage", 3, .seconds(45), 45), step("Étirements", 1, .seconds(300))])
        XCTAssertEqual(strength.measure, DashboardFormatters.duration(minutes: 40))
        XCTAssertFalse(Workout(name: "x", steps: [step("a", 2, .reps(5), 30)]).segments.last!.isRest, "no rest at the end")
        XCTAssertEqual(Workout(name: "x", steps: [step("Footing", 1, .metres(5_000))]).measure, "5 km")
        XCTAssertNil(Workout(name: "x", steps: [step("Footing", 1, .metres(5_000)), step("b", 1, .seconds(60))]).measure, "no pace is known")
    }

    // MARK: The player

    func testTimersEndToTheTenthAndPausesDoNotCount() throws {
        let workout = Workout(name: "x", steps: [step("a", 2, .seconds(10), 5), step("b", 1, .reps(8))])
        var player = try XCTUnwrap(WorkoutPlayer(workout, now: 100))
        XCTAssertEqual(player.segments.count, 5)
        XCTAssertEqual(player.advance(to: 107.5), [.low]); XCTAssertEqual(player.left(107.5), 3)
        XCTAssertEqual(player.advance(to: 107.6), [], "one beep a second")
        player.pause(108)
        XCTAssertEqual(player.advance(to: 5_000), []); XCTAssertEqual(player.spent(5_000), 8, accuracy: 0.001)
        player.resume(5_000)
        XCTAssertEqual(player.advance(to: 5_002.3).first, .low, "the rest starts")
        XCTAssertEqual(player.index, 1); XCTAssertEqual(player.elapsed(5_002.3), 0.3, accuracy: 0.001)
        // A late tick catches up: the rest, then the second set.
        _ = player.advance(to: 5_008)
        XCTAssertEqual(player.index, 2); XCTAssertEqual(player.elapsed(5_008), 1, accuracy: 0.001)
        XCTAssertEqual(player.back(5_009), [.low]); XCTAssertEqual(player.index, 1); XCTAssertEqual(player.left(5_009), 5)
        _ = player.advance(to: 5_026)
        XCTAssertEqual(player.index, 3, "the rest and the second set end; then a rest before the repetitions")
        _ = player.advance(to: 5_060)
        XCTAssertEqual(player.index, 4); XCTAssertNil(player.left(5_060), "repetitions have no timer")
        XCTAssertEqual(player.done(5_061), [.high]); XCTAssertTrue(player.isOver)
        XCTAssertEqual(player.stepsDone, 2); XCTAssertTrue(player.counts(5_061))
    }

    func testSkippingEverythingCountsForNothing() throws {
        let workout = Workout(name: "x", steps: [step("a", 1, .seconds(60)), step("b", 1, .reps(8))])
        var player = try XCTUnwrap(WorkoutPlayer(workout, now: 0))
        _ = player.skip(1); _ = player.skip(2)
        XCTAssertTrue(player.isOver); XCTAssertFalse(player.counts(3)); XCTAssertEqual(player.stepsDone, 0)
        XCTAssertNil(WorkoutPlayer(Workout(name: "x", steps: []), now: 0))
    }

    func testTheBreathsOfARestAreExact() throws {
        for seconds in 8...300 {
            let all = RestBreath.breaths(seconds)
            XCTAssertEqual(all.reduce(0) { $0 + $1.inSeconds + $1.outSeconds }, seconds)
            XCTAssertTrue(all.allSatisfy { $0.inSeconds > 0 && $0.outSeconds > 0 }, "\(seconds)")
        }
        XCTAssertNil(RestBreath.moment(rest: 15, elapsed: 6, lead: 5), "too short"); XCTAssertNotNil(RestBreath.moment(rest: 16, elapsed: 6, lead: 5))
        XCTAssertNil(RestBreath.moment(rest: 60, elapsed: 4, lead: 5)); XCTAssertNil(RestBreath.moment(rest: 60, elapsed: 57, lead: 5))
        XCTAssertEqual(RestBreath.moment(rest: 60, elapsed: 5, lead: 5)?.isIn, true)
    }

    // MARK: The live session

    private final class Time { var seconds = 0.0 }
    private func live(_ store: TrainingStore, _ time: Time, links: TrainingLinks? = nil, cues: @escaping (WorkoutPlayer.Cue) -> Void = { _ in }) -> TrainingLive {
        let wednesday = wednesday
        return TrainingLive(store: store, clock: { time.seconds }, wall: { wednesday }, beep: cues, links: { links ?? TrainingLinks() })
    }

    func testTheDayIsTickedOnceAndOnlyForItsWorkout() throws {
        let store = store(), time = Time()
        let planned = Workout(name: "Boxe", steps: [step("a", 1, .reps(5))]), other = Workout(name: "Vélo", steps: [step("a", 1, .reps(5))])
        XCTAssertTrue(store.save(planned, days: [3], now: wednesday)); XCTAssertTrue(store.save(other, days: [], now: wednesday))
        XCTAssertEqual(store.due(now: wednesday)?.name, "Boxe")
        var ticked: [String] = []
        let live = live(store, time, links: TrainingLinks(plannedWorkoutDone: { name, _ in ticked.append(name) }))
        live.start(other); live.done()
        XCTAssertEqual(live.ending?.ticked, false); XCTAssertEqual(store.state(weekday: 3, now: wednesday), .none)
        live.keep(); XCTAssertNil(live.player)
        live.start(planned); live.start(other)
        XCTAssertEqual(live.player?.name, "Boxe", "one at a time")
        live.escape(); XCTAssertEqual(live.player?.isPaused, true, "Escape never loses a workout"); live.togglePause()
        live.done(); XCTAssertEqual(live.ending?.ticked, true)
        live.setEffort(4); live.setEffort(9)
        XCTAssertEqual(store.runs.count, 2); XCTAssertEqual(store.runs.last?.effort, 4)
        XCTAssertEqual(store.state(weekday: 3, now: wednesday), .done); XCTAssertNil(store.due(now: wednesday))
        live.escape(); XCTAssertNil(live.player)
        live.start(planned); live.done(); XCTAssertEqual(live.ending?.ticked, false, "already ticked"); live.keep()
        XCTAssertEqual(ticked, ["Boxe"])
        XCTAssertEqual(self.store().runs, store.runs, "kept in the file")
    }

    /// Walk of 2027-01-02, n° 9: « Terminer » always shows the summary, and the member decides.
    func testNotKeepingAWorkoutCanBeTakenBack() throws {
        let store = store(), time = Time()
        let planned = Workout(name: "Boxe", steps: [step("a", 1, .reps(5))])
        XCTAssertTrue(store.save(planned, days: [3], now: wednesday))
        var ticked: [String] = []
        let live = live(store, time, links: TrainingLinks(plannedWorkoutDone: { name, _ in ticked.append(name) }))
        live.start(planned); live.done()
        XCTAssertEqual(store.runs.count, 1, "written before the answer: a Mac that stops loses nothing"); XCTAssertTrue(ticked.isEmpty)
        live.discard()
        XCTAssertNil(live.player); XCTAssertTrue(self.store().runs.isEmpty); XCTAssertTrue(ticked.isEmpty)
        let undo = try XCTUnwrap(store.undo); undo.restore()
        XCTAssertEqual(self.store().runs.count, 1); XCTAssertEqual(ticked, ["Boxe"])
        // Goalong quits on the summary: it is kept.
        live.start(planned); live.done(); live.quit()
        XCTAssertNil(live.player); XCTAssertEqual(self.store().runs.count, 2)
    }

    /// N° 16: a run is corrected or deleted, and « Annuler » gives it back as it was.
    func testARunIsCorrectedAndDeleted() throws {
        let store = store()
        let run = TrainingRun(workoutID: UUID(), workoutName: "Vélo", startedAt: wednesday, day: "2026-09-09", activeSeconds: 125, finished: false, stepsDone: 0, stepsTotal: 2)
        XCTAssertTrue(store.record(run))
        XCTAssertTrue(store.correct(run, seconds: 2_700, effort: 4))
        XCTAssertEqual(store.runs.first?.activeSeconds, 2_700); XCTAssertEqual(store.runs.first?.effort, 4)
        XCTAssertEqual(store.runs.first?.finished, false, "a typed length never opens a rule « tant que »")
        store.undo?.restore(); XCTAssertEqual(self.store().runs, [run])
        XCTAssertTrue(store.remove(run, text: "x")); XCTAssertTrue(self.store().runs.isEmpty)
        store.undo?.restore(); XCTAssertEqual(self.store().runs, [run])
        XCTAssertEqual(TrainingText.spent(40), "moins d’une minute"); XCTAssertEqual(TrainingText.spent(125), TrainingText.length(125))
    }

    func testTenMinutesCountAndAMinuteCanBeKept() throws {
        let store = store(), time = Time()
        let run = Workout(name: "Footing", steps: [step("Footing", 1, .metres(5_000)), step("Marche", 1, .seconds(300))])
        XCTAssertTrue(store.save(run, days: [3], now: wednesday))
        let live = live(store, time)
        live.start(run); time.seconds = 59; live.end()
        XCTAssertEqual(live.ending?.canKeep, false); XCTAssertEqual(WorkoutLiveView.verdict(try XCTUnwrap(live.ending)), "Moins d’une minute : il n’y a rien à garder.")
        live.keep(); XCTAssertNil(live.player); XCTAssertTrue(store.runs.isEmpty)
        live.start(run); time.seconds += 599; live.end()
        XCTAssertEqual(live.player?.fraction(of: 1, now: time.seconds), 0, "the bar stops with the workout")
        XCTAssertEqual(live.ending?.canKeep, true); XCTAssertEqual(live.ending?.isShort, true); XCTAssertEqual(live.ending?.ticked, false)
        live.keep(); XCTAssertEqual(store.runs.map(\.finished), [false], "kept, not counted"); XCTAssertEqual(store.state(weekday: 3, now: wednesday), .none)
        store.remove(store.runs[0], text: "x")
        live.start(run); time.seconds += 600; live.end()
        XCTAssertEqual(store.runs.first?.finished, true); XCTAssertEqual(store.runs.first?.activeSeconds, 600)
        live.keep()
        // Goalong quits: what is done is kept, without ticking under ten minutes.
        live.start(run); time.seconds += 60; live.done(); time.seconds += 5; live.quit()
        XCTAssertNil(live.player); XCTAssertEqual(store.runs.last?.finished, false); XCTAssertEqual(store.runs.last?.stepsDone, 1)
        live.start(run); time.seconds += 2; live.quit(); XCTAssertEqual(store.runs.count, 2, "nothing done, nothing kept")
    }

    // MARK: The goals

    func testTheGoalsOfAWorkoutHaveTheirOwnFile() throws {
        let store = store(), workout = Workout(name: "Footing", steps: [step("Footing", 1, .seconds(600))]), goal = UUID()
        XCTAssertTrue(store.save(workout, days: [3], goals: nil, now: wednesday))
        XCTAssertNil(store.chosenGoals(workout.id)); XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("workout-goals.json").path))
        XCTAssertTrue(store.save(workout, days: [3], goals: [goal], now: wednesday))
        // What an older Goalong writes again does not carry the goals, and loses none.
        XCTAssertFalse(try String(contentsOf: folder.appendingPathComponent("workouts.json"), encoding: .utf8).contains(goal.uuidString))
        XCTAssertEqual(self.store().chosenGoals(workout.id), [goal])
        store.delete(workout.id); store.undo?.restore(); XCTAssertEqual(store.chosenGoals(workout.id), [goal])
        XCTAssertTrue(store.save(workout, days: [3], goals: [], now: wednesday)); XCTAssertEqual(self.store().chosenGoals(workout.id), [], "no goal, said by the member")
        XCTAssertTrue(store.save(workout, days: [3], goals: nil, now: wednesday)); XCTAssertNil(self.store().chosenGoals(workout.id))
    }

    func testTheHabitAnswersUntilAGoalIsChosen() {
        let today = HabitDay(key: "2026-09-09")!, run = UUID(), energy = UUID(), old = UUID()
        var book = GoalBook()
        book.goals = [Goal(id: run, title: "Semi-marathon", side: .health, created: today), Goal(id: energy, title: "Énergie", created: today),
                      Goal(id: old, title: "Fini", status: .finished, created: today)]
        let rules = GoalRules(book: book, today: today)
        XCTAssertEqual(WorkoutGoal.shown(chosen: nil, habit: [run, old, run, UUID()], rules: rules), [WorkoutGoal(id: run, name: "Semi-marathon", side: .health)])
        XCTAssertEqual(WorkoutGoal.shown(chosen: [energy], habit: [run], rules: rules).map(\.side), [.time])
        XCTAssertTrue(WorkoutGoal.shown(chosen: [], habit: [run], rules: rules).isEmpty)
    }

    func testTheBeepsFollowTheSwitch() throws {
        let store = store(), time = Time(); var cues: [WorkoutPlayer.Cue] = []
        let live = live(store, time) { cues.append($0) }
        let workout = Workout(name: "x", steps: [step("a", 1, .seconds(10))])
        live.start(workout); time.seconds = 8; live.tick(); XCTAssertEqual(cues, [.high, .low])
        store.setSilent(true); time.seconds = 9; live.tick(); time.seconds = 11; live.tick()
        XCTAssertEqual(cues, [.high, .low]); XCTAssertNotNil(live.ending); live.keep()
        XCTAssertTrue(self.store().book.silent)
        let wave = TrainingBeep.wave(hertz: 520, seconds: 0.14)
        XCTAssertEqual(wave.count, 44 + Int(44_100 * 0.14) * 2); XCTAssertNotNil(NSSound(data: wave))
    }

    // MARK: The two files

    func testTheWeekAndWhatWasMissed() throws {
        let store = store()
        let monday = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: -2, to: wednesday))
        let boxing = Workout(name: "Boxe", steps: [step("a", 1, .seconds(60))])
        XCTAssertFalse(store.hasPlan)
        XCTAssertTrue(store.save(boxing, days: [1, 2, 5], now: monday))
        XCTAssertEqual((1...7).map { store.state(weekday: $0, now: wednesday) }, [.missed, .missed, .none, .none, .none, .none, .none])
        XCTAssertEqual(store.firstDay(now: wednesday), 5); XCTAssertNil(store.due(now: wednesday))
        // A plan made today says nothing of yesterday.
        let bike = Workout(name: "Vélo", steps: [step("a", 1, .seconds(60))])
        XCTAssertTrue(store.save(bike, days: [2, 3], now: wednesday))
        XCTAssertEqual(store.state(weekday: 2, now: wednesday), .none); XCTAssertEqual(store.days(of: boxing.id), [1, 5], "the day changed hands")
        XCTAssertTrue(store.wasNotPlanned(weekday: 2, now: wednesday), "n° 7"); XCTAssertFalse(store.wasNotPlanned(weekday: 1, now: wednesday)); XCTAssertFalse(store.wasNotPlanned(weekday: 3, now: wednesday))
        // N° 13: the day says who loses it, and « Annuler » gives it back.
        XCTAssertNil(store.handover([2, 3], to: bike.id, name: "Vélo"))
        XCTAssertEqual(store.handover([1, 2, 5], to: bike.id, name: "Vélo"), "Lun., ven. passent de « Boxe » à « Vélo ».")
        XCTAssertTrue(store.save(bike, days: [2, 3, 5], goals: nil, now: wednesday))
        XCTAssertEqual(store.undo?.text, "Ven. passe de « Boxe » à « Vélo »."); XCTAssertEqual(store.days(of: boxing.id), [1])
        store.undo?.restore(); XCTAssertEqual(store.days(of: boxing.id), [1, 5]); XCTAssertEqual(store.days(of: bike.id), [2, 3])
        XCTAssertTrue(store.isNameTaken("boxe", except: nil)); XCTAssertFalse(store.isNameTaken("Boxe", except: boxing.id))
        var renamed = boxing; renamed.name = "Boxe anglaise"
        XCTAssertTrue(store.save(renamed, days: [1, 5], now: wednesday)); XCTAssertEqual(store.workout(weekday: 5)?.name, "Boxe anglaise")
        XCTAssertEqual(store.state(weekday: 1, now: wednesday), .missed, "a new name keeps the past")
        store.delete(boxing.id)
        XCTAssertNil(store.workout(weekday: 1)); XCTAssertEqual(store.book.workouts.map(\.name), ["Vélo"])
        store.undo?.restore()
        XCTAssertEqual(store.book.workouts.map(\.name), ["Boxe anglaise", "Vélo"]); XCTAssertEqual(store.days(of: boxing.id), [1, 5])
        XCTAssertEqual(self.store().book, store.book)
    }

    func testAnUnreadableFileIsKept() throws {
        XCTAssertTrue(store().isBlank); XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path), "looking writes nothing")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{ broken".utf8).write(to: folder.appendingPathComponent("workouts.json"))
        let store = store()
        XCTAssertEqual(store.notice, TrainingStore.damagedText); XCTAssertTrue(store.isBlank)
        XCTAssertTrue(store.save(Workout(name: "x", steps: [step("a", 1, .reps(1))]), days: [], now: wednesday))
        let kept = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter { (try? String(contentsOf: $0, encoding: .utf8)) == "{ broken" }
        XCTAssertEqual(kept.count, 1); XCTAssertEqual(self.store().book.workouts.count, 1)
    }

    /// A workout is not a focus session: this folder never writes to the blocking or the focus.
    func testTheSourcesStayOutOfBlocking() throws {
        let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/LocalHistoryApp/Training")
        for file in try FileManager.default.contentsOfDirectory(at: app, includingPropertiesForKeys: nil) where file.pathExtension == "swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            for word in ["BlockingController", "ConcentrationController", "BlockingRuntime", "ConcentrationRuntime", "URLSession"] { XCTAssertFalse(text.contains(word), "\(file.lastPathComponent): \(word)") }
        }
    }
}
#endif
