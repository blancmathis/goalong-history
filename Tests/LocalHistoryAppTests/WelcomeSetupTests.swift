#if os(macOS)
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// « Mettre en place depuis un fichier »: what it reads, what it says, what it writes, and that a refusal writes nothing.
@MainActor final class WelcomeSetupTests: XCTestCase {
    private var root: URL!
    private let now = Date(timeIntervalSince1970: 1_798_000_000)
    private var today: HabitDay { HabitDay(now) }

    /// The rules of a Mac, filled by the real code; only the blocker and the screen are missing.
    private final class Rules {
        var list: BlockList?, red: [BlockProgramRange] = [], refused: WelcomeRule?, locked = false
        @MainActor var door: WelcomeRuleDoor {
            WelcomeRuleDoor(now: { profile in
                var found: [WelcomeRule: [WelcomeHours]] = [:]
                for rule in WelcomeRule.allCases {
                    let ids = Set(profile.ranges[rule.rawValue] ?? []), mine = (rule == .red ? self.red : self.list?.program.ranges ?? []).filter { ids.contains($0.id) }
                    if !mine.isEmpty { found[rule] = mine.map { .init(days: $0.weekdays, start: $0.startMinute, end: $0.endMinute) } }
                }
                return found
            }, isProtected: { _, _ in self.locked }, add: { proposal, profile in
                if self.refused == proposal.rule { return .init(profile: profile, refusal: "Non.") }
                if proposal.rule == .red {
                    var next = profile
                    self.red = proposal.hours.map { BlockProgramRange(weekdays: $0.days, startMinute: $0.start, endMinute: $0.end, lock: .free) }
                    next.ranges[WelcomeRule.red.rawValue] = self.red.map(\.id)
                    return .init(profile: next, refusal: nil)
                }
                let (list, next) = WelcomeRuleStore.filled(proposal, profile, current: self.list, names: [])
                self.list = list
                return .init(profile: next, refusal: nil)
            }, remove: { rule, profile in
                var next = profile
                let ids = Set(profile.ranges[rule.rawValue] ?? [])
                next.ranges[rule.rawValue] = nil
                if rule == .red { self.red = [] } else { self.list?.program.ranges.removeAll { ids.contains($0.id) } }
                if rule != .red, self.list?.program.ranges.isEmpty == true { self.list = nil; next.listID = nil }
                return .init(profile: next, refusal: nil)
            })
        }
    }
    /// A Goalong, in its own folder.
    private struct Mac { let center: ProfileCenter; let goals: GoalsCenter; let rules: Rules
        @MainActor var reply: WelcomeReply { WelcomeReply(center.profile, goals: goals.book, rules: rules.door.now(center.profile)) }
    }

    override func setUp() async throws {
        let base = FileManager.default.temporaryDirectory
        let real = realpath(base.path, nil).map { pointer -> String in defer { free(pointer) }; return String(cString: pointer) } ?? base.path
        root = URL(fileURLWithPath: real, isDirectory: true).appendingPathComponent("setup-" + UUID().uuidString, isDirectory: true)
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: root) }

    private func wait(_ done: @escaping () -> Bool) async {
        for _ in 0..<400 where !done() { try? await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertTrue(done())
    }
    private func mac(_ name: String) async -> Mac {
        let folder = root.appendingPathComponent(name, isDirectory: true), now = now
        let center = ProfileCenter(profiles: .init(directory: folder, name: "profile"), drafts: .init(directory: folder, name: "welcome"))
        center.load(); await wait { center.isLoaded }
        return Mac(center: center, goals: GoalsCenter(store: .init(directory: folder, name: "goals"), habits: nil, clock: { now }), rules: Rules())
    }
    private func setup(_ mac: Mac, _ file: WelcomeExport) async -> WelcomeSetupModel {
        let setup = WelcomeSetupModel(center: mac.center, goals: { mac.goals }, rules: mac.rules.door)
        setup.take(.success(file)); await wait { setup.phase != .reading }
        return setup
    }
    private func words(_ setup: WelcomeSetupModel) -> WelcomeSetupPlan.Words? { if case .plan(_, let plan) = setup.phase { return plan.words } else { return nil } }

    /// Every question answered, then goals filled as on their page.
    private func filled(_ name: String) async throws -> Mac {
        let mac = await mac(name), rules = mac.rules
        var system = WelcomePeople.system
        system.rules = rules.door.now; system.addRule = rules.door.add; system.removeRule = rules.door.remove
        let model = WelcomeModel(system: system, center: mac.center, isReview: false, newInterface: true, goals: { mac.goals })
        await wait { model.isLoaded }
        model.answers.firstName = "Alex"; model.advance()
        model.answers.goals = [WelcomeGoal(text: "lire 12 livres", when: .months, count: 3, why: "Parce que j’aime ça"), WelcomeGoal(text: "courir un semi", why: WelcomeModel.health),
                               WelcomeGoal(text: "écrire tous les jours", when: .open)]
        model.advance()
        model.answers.workDays = [1, 2, 4]; model.answers.day = .init(start: 570, end: 1_050); model.advance()
        model.answers.workNight = .init(start: 30, end: 450); model.advance()
        model.toggleSite("youtube.com"); model.toggleSite("whatsapp.com"); XCTAssertTrue(model.addSite("lequipe.fr")); model.advance()
        for proposal in model.proposals { model.add(proposal) }
        XCTAssertNil(model.error)
        var read = mac.goals.book.goals[0]
        read.doneWhen = "Le douzième est fini"; read.measure = .init(name: "Livres lus", unit: "livres", target: 12)
        XCTAssertTrue(mac.goals.save(read))
        let under = try XCTUnwrap(mac.goals.add("Lire le soir", under: read.id))
        XCTAssertNotNil(mac.goals.add("Ranger la table de nuit", under: under))
        mac.goals.addAction("Choisir le premier livre", to: read.id); mac.goals.addAction("Éteindre le téléphone", to: under)
        mac.goals.toggleAction(mac.goals.book.actions[0].id)
        var run = mac.goals.book.goals[1]
        run.measure = .init(name: "", unit: "min", target: 110, lowerIsBetter: true)
        XCTAssertTrue(mac.goals.save(run))
        mac.center.flush()
        return mac
    }

    /// Answers → file → a new Goalong → the same answers, the same goals, the same rules.
    func testThereAndBack() async throws {
        let first = try await filled("first"), reply = first.reply
        XCTAssertEqual(reply.goals.count, 3); XCTAssertEqual(reply.goals[0].subgoals.first?.subgoals.map(\.title), ["Ranger la table de nuit"])
        XCTAssertEqual(reply.goals[0].actions, [.init(title: "Choisir le premier livre", done: today.key)]); XCTAssertEqual(reply.rules.map(\.rule), ["work", "evening", "red"])
        let url = root.appendingPathComponent("goalong-alex.json")
        try Data(WelcomeExport([reply], now: now).text.utf8).write(to: url)
        let file = try WelcomeFile.read(url)
        XCTAssertEqual(file, WelcomeExport([reply], now: now)); XCTAssertEqual(file.version, 2)

        let second = await mac("second"), model = await setup(second, file), said = try XCTUnwrap(words(model))
        XCTAssertTrue(said.entries.allSatisfy(\.isNew)); XCTAssertEqual(said.entries.filter { $0.part == .goals }.count, 5); XCTAssertEqual(said.entries.filter { $0.part == .rules }.count, 3)
        XCTAssertEqual(second.reply, WelcomeReply(), "shown, not written")
        var placed = 0
        model.onPlaced = { placed += 1 }
        model.confirm(); model.confirm()
        XCTAssertEqual(model.phase, .placed); XCTAssertEqual(placed, 1)
        XCTAssertEqual(second.reply, reply)
        XCTAssertEqual(WelcomeAnswers(second.center.profile).sites, WelcomeAnswers(first.center.profile).sites)
        XCTAssertEqual(second.rules.list?.sites.map(\.pattern), first.rules.list?.sites.map(\.pattern)); XCTAssertEqual(second.rules.list?.apps, first.rules.list?.apps)
        XCTAssertTrue((second.rules.list!.program.ranges + second.rules.red).allSatisfy { $0.effectiveLock == .free })
        // On the disk too, and a second time changes nothing.
        let again = await mac("second")
        XCTAssertEqual(again.center.profile, second.center.profile); XCTAssertEqual(again.goals.book, second.goals.book)
        let twice = await setup(second, file)
        XCTAssertEqual(words(twice)?.entries, []); XCTAssertEqual(words(twice)?.notes[.rules]?.count, 3)
    }

    /// The file of the version installed before this one.
    func testAFileOfVersion1IsStillRead() async throws {
        let text = """
        {"exportedAt":"2027-01-01T22:30:00Z","format":"goalong-onboarding","people":[{"distractions":[{"name":"YouTube","site":"youtube.com"}],"firstName":"Zoé",
        "goals":[{"due":"2027-06-30","title":"Courir un semi","why":"Pour ma santé"},{"due":null,"title":"Lire 12 livres","why":null}],
        "rules":[{"rule":"work","times":[{"days":["lundi","mardi"],"end":"18:00","start":"09:00"}],"title":"Rien qui distrait pendant le travail"}],
        "sleepBeforeFreeDay":null,"sleepBeforeWork":{"bed":"23:00","wake":"07:00"},"workDays":["lundi","mardi"],"workHours":{"end":"18:00","start":"09:00"}}],"version":1}
        """
        let mac = await mac("one"), model = await setup(mac, try WelcomeFile.read(Data(text.utf8)))
        model.confirm()
        XCTAssertEqual(model.phase, .placed)
        let goals = mac.goals.book.goals
        XCTAssertEqual(goals.map(\.title), ["Courir un semi", "Lire 12 livres"]); XCTAssertEqual(goals.map(\.side), [.health, .time])
        XCTAssertEqual(goals[0].due?.key, "2027-06-30"); XCTAssertEqual(goals[1].measure, GoalPhrase.read("Lire 12 livres", today: today).measure)
        XCTAssertEqual(mac.center.profile.firstName, "Zoé"); XCTAssertEqual(mac.center.profile.workNight, .init(start: 1_380, end: 420)); XCTAssertNil(mac.center.profile.freeNight)
        XCTAssertEqual(mac.rules.list?.program.ranges.map(\.weekdays), [[1, 2]])
    }

    func testAFullGoalongIsNeitherDoubledNorChangedUnsaid() async throws {
        let mac = await mac("full")
        XCTAssertTrue(mac.center.change { $0.firstName = "Alex"; $0.sites = ["x.com"] })
        let run = try XCTUnwrap(mac.goals.add("Courir un semi")), read = try XCTUnwrap(mac.goals.add("Lire")), paused = try XCTUnwrap(mac.goals.add("Peindre")), mine = try XCTUnwrap(mac.goals.add("Mon objectif"))
        var goal = try XCTUnwrap(mac.goals.book.goal(run))
        goal.why = "Pour moi"; XCTAssertTrue(mac.goals.save(goal)); mac.goals.pause(paused)
        mac.goals.addAction("Acheter des chaussures", to: run)
        var reply = WelcomeReply()
        reply.goals = [.init(title: "courir  un SEMI", why: "Pour ma santé", doneWhen: "La ligne passée", kind: .finish, actions: [.init(title: "Acheter des chaussures"), .init(title: "S’inscrire")]),
                       .init(title: "Lire", kind: .finish), .init(title: "Peindre", why: "Pour rire", kind: .finish), .init(title: "Dormir", kind: .ongoing)]
        reply.distractions = [.init(name: "YouTube", site: "youtube.com")]
        let model = await setup(mac, WelcomeExport([reply], now: now)), said = try XCTUnwrap(words(model))
        XCTAssertEqual(said.entries, [
            .init(part: .you, title: "Ce qui te distrait", changes: [.init(before: "X", after: "YouTube")]),
            .init(part: .goals, title: "Courir un semi", changes: [.init(label: "Pourquoi", before: "Pour moi", after: "Pour ma santé"), .init(label: "Fini quand", after: "La ligne passée"),
                                                                    .init(label: "Actions en plus", after: "S’inscrire")]),
            .init(part: .goals, title: "Dormir", isNew: true, changes: [.init(label: "Échéance", after: "sans fin")]),
        ])
        XCTAssertEqual(said.notes[.goals], ["Déjà là, sans changement : « Lire ».", "« Peindre » est déjà là, en pause. Je n’y touche pas."])
        let before = mac.goals.book
        model.confirm()
        XCTAssertEqual(model.phase, .placed)
        XCTAssertEqual(mac.goals.book.goals.count, 5); XCTAssertEqual(mac.goals.book.goal(run)?.why, "Pour ma santé"); XCTAssertEqual(mac.goals.book.actions.count, 2)
        for id in [read, paused, mine] { XCTAssertEqual(mac.goals.book.goal(id), before.goal(id)) }
        XCTAssertEqual(mac.center.profile.firstName, "Alex", "the file said no name")
        XCTAssertNil(mac.rules.list)
    }

    /// « 21 » then « 21 » would hide it.
    func testAChangeOfUnitIsSaid() async throws {
        let mac = await mac("unit"), run = try XCTUnwrap(mac.goals.add("Courir"))
        var goal = try XCTUnwrap(mac.goals.book.goal(run))
        goal.measure = .init(name: "", unit: "km", target: 21); XCTAssertTrue(mac.goals.save(goal))
        var reply = WelcomeReply()
        reply.goals = [.init(title: "Courir", kind: goal.kind, measure: .init(name: "", unit: "sorties", target: 21))]
        let model = await setup(mac, WelcomeExport([reply], now: now)), said = try XCTUnwrap(words(model))
        XCTAssertEqual(said.entries.map(\.changes), [[.init(label: "Mesure", before: "21 km", after: "21 sorties")]])
    }

    /// Something changed between the page shown and the click: it is shown again, nothing is written.
    func testWhatIsWrittenIsWhatWasShown() async throws {
        let mac = await mac("late")
        var reply = WelcomeReply()
        reply.firstName = "Zoé"
        let model = await setup(mac, WelcomeExport([reply], now: now))
        XCTAssertTrue(mac.center.change { $0.firstName = "Alex" })
        model.confirm()
        XCTAssertEqual(mac.center.profile.firstName, "Alex"); XCTAssertNotNil(model.error); XCTAssertEqual(words(model)?.entries.first?.changes, [.init(before: "Alex", after: "Zoé")])
        model.confirm()
        XCTAssertEqual(mac.center.profile.firstName, "Zoé")
    }

    func testAProtectedRuleIsNeverTouched() async throws {
        let mac = try await filled("locked"), list = mac.rules.list
        mac.rules.locked = true
        var reply = mac.reply
        reply.distractions = [.init(name: "YouTube", site: "youtube.com")]
        reply.rules = reply.rules.map { rule in var rule = rule; rule.times[0].start = "10:10"; return rule }
        let model = await setup(mac, WelcomeExport([reply], now: now))
        XCTAssertEqual(words(model)?.entries.filter { $0.part == .rules }, []); XCTAssertEqual(words(model)?.notes[.rules]?.count, 3)
        model.confirm()
        XCTAssertEqual(mac.rules.list, list); XCTAssertEqual(mac.center.profile.chosen, ["youtube.com"], "the answer waits for « Mettre à jour »")
    }

    /// The last rule is refused: the goals, the other rules and the answers are as before.
    func testARefusalPutsEverythingBack() async throws {
        let source = try await filled("source"), file = WelcomeExport([source.reply], now: now)
        for name in ["empty", "used"] {
            let mac = await mac(name)
            if name == "used" {
                var answers = WelcomeAnswers()
                answers.sites = ["x.com"]
                let result = mac.rules.door.add(WelcomeProposal.all(answers)[0], mac.center.profile)
                XCTAssertTrue(mac.center.write(result.profile)); XCTAssertNotNil(mac.goals.add("Garder"))
            }
            let reply = mac.reply, book = mac.goals.book
            mac.rules.refused = .red
            let model = await setup(mac, file)
            model.confirm()
            XCTAssertEqual(model.error, "Non." + WelcomeSetup.untouched, name); XCTAssertNotNil(words(model))
            XCTAssertEqual(mac.reply, reply, name); XCTAssertEqual(mac.goals.book, book); XCTAssertEqual(mac.rules.list?.sites.map(\.pattern), name == "used" ? ["x.com"] : nil)
            mac.rules.refused = nil
            model.confirm()
            XCTAssertEqual(model.phase, .placed, name)
        }
    }

    func testABadFileIsSaidAndWritesNothing() async throws {
        let good = WelcomeExport([try await filled("good").reply], now: now).text
        func failure(_ data: Data) -> WelcomeFile.Failure? { do { _ = try WelcomeFile.read(data); return nil } catch { return error as? WelcomeFile.Failure } }
        func changed(_ old: String, _ new: String) -> WelcomeFile.Failure? {
            XCTAssertTrue(good.contains(old), old)
            return failure(Data(good.replacingOccurrences(of: old, with: new).utf8))
        }
        XCTAssertNil(failure(Data(good.utf8)))
        XCTAssertEqual(failure(Data("bonjour".utf8)), .notJSON); XCTAssertEqual(failure(Data()), .notJSON); XCTAssertEqual(failure(Data(good.utf8.dropLast(40))), .notJSON)
        XCTAssertEqual(failure(Data("[]".utf8)), .other); XCTAssertEqual(failure(Data("{\"version\":1}".utf8)), .other)
        XCTAssertEqual(failure(Data(count: WelcomeFile.maximumBytes + 1)), .tooBig)
        XCTAssertEqual(changed("\"version\" : 2", "\"version\" : 3"), .newer); XCTAssertEqual(changed("\"version\" : 2", "\"version\" : 0"), .damaged(nil))
        XCTAssertEqual(changed("\"people\" :", "\"peuple\" :"), .damaged(nil)); XCTAssertEqual(failure(Data(WelcomeExport([], now: now).text.utf8)), .nobody)
        for (old, new) in [("\"start\" : \"09:30\"", "\"start\" : \"9:75\""), ("\"lundi\"", "\"monday\""), ("\"rule\" : \"work\"", "\"rule\" : \"autre\""),
                           ("Courir un semi", String(repeating: "a", count: Goal.nameLimit + 1)), ("\"site\" : \"youtube.com\"", "\"site\" : \"pas un site\""), ("\"side\" : \"health\"", "\"side\" : \"autre\"")] {
            guard case .damaged? = changed(old, new) else { XCTFail(new); continue }
        }
        let mac = await mac("bad"), model = WelcomeSetupModel(center: mac.center, goals: { mac.goals }, rules: mac.rules.door)
        let url = root.appendingPathComponent("bad.json")
        try Data("{".utf8).write(to: url)
        model.read(url); await wait { model.phase != .reading }
        XCTAssertEqual(model.phase, .failed(WelcomeFile.Failure.notJSON.text))
        model.confirm()
        XCTAssertEqual(mac.reply, WelcomeReply())
    }

    func testSeveralPeopleAreAChoice() async throws {
        let mac = await mac("several")
        var zoe = WelcomeReply(), sam = WelcomeReply()
        zoe.firstName = "Zoé"; sam.firstName = "Sam"
        let model = await setup(mac, WelcomeExport([zoe, sam], now: now))
        XCTAssertEqual(model.phase, .choose)
        model.pick(zoe); model.chooseAgain(); model.pick(sam); model.confirm()
        XCTAssertEqual(mac.center.profile.firstName, "Sam")
    }

    /// A goal under one that is finished stands by itself in the file.
    func testEveryActiveGoalIsInTheFile() async throws {
        let mac = await mac("tree"), top = try XCTUnwrap(mac.goals.add("Finir", side: .health)), under = try XCTUnwrap(mac.goals.add("Rester", under: top))
        mac.goals.finish(top)
        XCTAssertEqual(mac.goals.book.goal(under)?.status, .active)
        XCTAssertEqual(mac.reply.goals.map(\.title), ["Rester"]); XCTAssertEqual(mac.reply.goals.first?.side, .health)
    }
}
#endif
