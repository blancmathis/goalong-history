#if os(macOS)
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// The first launch: what it writes, what it never writes, and where it starts again.
@MainActor final class WelcomeTests: XCTestCase {
    private var folder: URL!
    /// The Mac of a test: what it allows, and what was asked of it.
    private final class Mac {
        var status: [GoalongCapability: SourceAccessStatus] = [:]
        var on: Set<GoalongCapability> = []
        var opened: [SourceAccessStatus] = [], enabled: [GoalongCapability] = [], added: [WelcomeProposal] = [], removed: [WelcomeRule] = []
        var calendar = GoalongSystemSourceStatus.noData, refusal: String?
        var rules: [WelcomeRule: [WelcomeHours]] = [:]
    }
    private let mac = Mac()
    private let now = Date(timeIntervalSince1970: 1_798_000_000)

    override func setUp() async throws {
        let base = FileManager.default.temporaryDirectory
        let real = realpath(base.path, nil).map { pointer -> String in defer { free(pointer) }; return String(cString: pointer) } ?? base.path
        folder = URL(fileURLWithPath: real, isDirectory: true).appendingPathComponent("welcome-" + UUID().uuidString, isDirectory: true)
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    private func center() -> ProfileCenter {
        ProfileCenter(profiles: .init(directory: folder, name: "profile"), drafts: .init(directory: folder, name: "welcome"))
    }
    private func system() -> WelcomeSystem {
        let mac = mac
        return WelcomeSystem(check: { capability, done in done(mac.status[capability] ?? .accessibility) }, openAccess: { status, _ in mac.opened.append(status) },
                             isOn: { mac.on.contains($0) }, enable: { mac.enabled.append($0); mac.on.insert($0); return nil }, restart: { _ in }, proof: { WelcomeProof() },
                             isPaused: { false }, resume: {}, calendar: { mac.calendar }, askCalendar: { mac.calendar }, events: { [] }, openCalendar: {},
                             rules: { _ in mac.rules },
                             addRule: { proposal, profile in
                                 guard mac.refusal == nil else { return .init(profile: profile, refusal: mac.refusal) }
                                 mac.added.append(proposal); mac.rules[proposal.rule] = proposal.hours
                                 var next = profile
                                 next.sites = proposal.sites.isEmpty ? profile.sites : proposal.sites; next.ranges[proposal.rule.rawValue] = [UUID()]
                                 if proposal.rule != .red { next.listID = profile.listID ?? UUID() }
                                 return .init(profile: next, refusal: nil)
                             },
                             removeRule: { rule, profile in
                                 mac.removed.append(rule); mac.rules[rule] = nil
                                 var next = profile
                                 next.ranges[rule.rawValue] = nil
                                 if next.ranges["work"] == nil, next.ranges["evening"] == nil { next.listID = nil }
                                 return .init(profile: next, refusal: nil)
                             })
    }
    private func goals() -> GoalsCenter { GoalsCenter(store: .init(directory: folder, name: "goals"), habits: nil, clock: { [now] in now }) }
    private func model(_ center: ProfileCenter, review: Bool = false, newInterface: Bool = true, goals: GoalsCenter? = nil) async -> WelcomeModel {
        let goals = goals ?? self.goals()
        let model = WelcomeModel(system: system(), center: center, isReview: review, newInterface: newInterface, goals: { goals })
        await wait { model.isLoaded }
        return model
    }
    private func wait(_ done: @escaping () -> Bool) async {
        for _ in 0..<400 where !done() { try? await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertTrue(done())
    }
    private func written() throws -> MemberProfile { try PageFileStore<MemberProfile>(directory: folder, name: "profile").load().book }

    func testEveryAnswerIsWrittenAndEveryStepCanBePassed() async throws {
        let center = center(), goals = goals(), model = await model(center, goals: goals)
        XCTAssertEqual(model.step, .hello)
        model.answers.firstName = "  Alex "
        model.advance()
        XCTAssertEqual(model.step, .goals)
        model.answers.goals = [WelcomeGoal(text: "lire 12 livres", when: .months, count: 3, why: "Pour le plaisir"), WelcomeGoal(text: "courir", why: WelcomeModel.health), WelcomeGoal()]
        model.advance()
        XCTAssertEqual(goals.book.goals.map(\.title), ["Lire 12 livres", "Courir"])
        XCTAssertEqual(goals.book.goals[0].why, "Pour le plaisir")
        XCTAssertEqual(goals.book.goals[0].due, GoalPhrase.after(goals.today, months: 3))
        XCTAssertEqual(goals.book.goals.map(\.side), [.time, .health])
        XCTAssertNil(goals.book.goals[1].due)
        model.answers.day = .init(start: 600, end: 1_080); model.advance()
        model.answers.workNight = .init(start: 30, end: 450); model.advance()
        model.toggleSite("youtube.com"); XCTAssertTrue(model.addSite("https://www.lequipe.fr/foot")); XCTAssertFalse(model.addSite("pas un site"))
        model.advance()
        XCTAssertEqual(model.step, .rules)
        for step in [WelcomeStep.calendar, .window, .disk, .start, .ready] { model.skip(); XCTAssertEqual(model.step, step) }
        center.flush()
        let profile = try written()
        XCTAssertEqual(profile.firstName, "Alex")
        XCTAssertEqual(profile.day, .init(start: 600, end: 1_080)); XCTAssertEqual(profile.workDays, [1, 2, 3, 4, 5])
        XCTAssertEqual(profile.workNight, .init(start: 30, end: 450))
        XCTAssertEqual(profile.sites.first, "youtube.com"); XCTAssertEqual(profile.sites.count, 2)
        // Nothing of the Mac was turned on by going through.
        XCTAssertTrue(mac.enabled.isEmpty && mac.added.isEmpty && mac.opened.isEmpty)
    }

    func testPassingWritesNothingThatWasNotTyped() async throws {
        let center = center(), goals = goals(), model = await model(center, goals: goals)
        while model.step != .ready { model.skip() }
        center.flush()
        XCTAssertEqual(try written(), MemberProfile())
        XCTAssertTrue(goals.book.goals.isEmpty)
        XCTAssertTrue(model.rows(login: false, asks: false).allSatisfy { !$0.isDone })
    }

    /// « Passer » and « Tout passer » lost what was typed at the end, when the draft went.
    func testWhatWasTypedIsKeptWhateverTheButton() async throws {
        let center = center(), goals = goals(), model = await model(center, goals: goals)
        model.answers.firstName = "Alex"; model.skip()
        model.answers.goals = [WelcomeGoal(text: "courir", why: " Parce que j’aime ça ")]; model.skip()
        model.answers.day.end = 1_000; model.skip()
        model.skip()
        model.answers.otherSite = "https://www.lequipe.fr/"; model.skipAll()
        XCTAssertEqual(model.step, .ready)
        model.finish(); center.flush()
        let profile = try written()
        XCTAssertEqual(profile.firstName, "Alex"); XCTAssertEqual(profile.day?.end, 1_000); XCTAssertNil(profile.workNight); XCTAssertEqual(profile.sites, ["lequipe.fr"])
        XCTAssertEqual(goals.book.goals.map(\.title), ["Courir"]); XCTAssertEqual(goals.book.goals.first?.why, "Parce que j’aime ça")
        XCTAssertEqual(goals.book.goals.first?.side, .time)
    }

    // MARK: Goals

    func testAGoalTooLongIsSaidAndNeverCut() async throws {
        let center = center(), goals = goals(), model = await model(center, goals: goals), long = String(repeating: "a", count: Goal.nameLimit + 12)
        model.advance()
        model.write("lire", in: model.answers.goals[0].id)
        let id = model.addGoal()
        model.write(long, in: id)
        XCTAssertEqual(model.answers.goals[1].text, long); XCTAssertEqual(model.answers.goals[1].excess, 12)
        model.advance()
        XCTAssertEqual(model.step, .goals); XCTAssertNotNil(model.error); XCTAssertTrue(goals.book.goals.isEmpty, "all of them, or none")
        model.skip(); model.skipAll(); model.finish(); center.flush()
        let again = await self.model(self.center(), goals: goals)
        XCTAssertEqual(again.step, .goals, "it opens again where something is missing"); XCTAssertEqual(again.answers.goals.map(\.text), ["lire", long])
        again.write(String(long.dropLast(12)), in: id); again.advance()
        XCTAssertEqual(goals.book.goals.count, 2)
        again.back(); again.answers.goals[0].why = String(repeating: "b", count: Goal.sentenceLimit + 1); again.advance()
        XCTAssertEqual(again.step, .goals); XCTAssertNotNil(again.error)
    }

    func testTenGoalsInOnePaste() async throws {
        let goals = goals(), model = await model(center(), goals: goals)
        model.advance()
        model.write((1...10).map { "- objectif \($0)" }.joined(separator: "\n"), in: model.answers.goals[0].id)
        model.advance()
        XCTAssertEqual(goals.book.goals.map(\.title), (1...10).map { "Objectif \($0)" })
    }

    func testAProposedReasonKeepsTheWordsTyped() {
        let health = WelcomeModel.health, free = "Pour la liberté"
        XCTAssertEqual(WelcomeGoal.toggled(nil, health), health); XCTAssertNil(WelcomeGoal.toggled(health, health))
        XCTAssertEqual(WelcomeGoal.toggled("Je dors mal", free), "Je dors mal, pour la liberté")
        XCTAssertEqual(WelcomeGoal.toggled("Je dors mal, pour la liberté", free), "Je dors mal")
        XCTAssertEqual(WelcomeGoal.toggled("Pour la liberté, pour ma santé", free), health)
        XCTAssertTrue(WelcomeGoal(why: "Je dors mal, pour ma santé").isHealth); XCTAssertFalse(WelcomeGoal(why: "Je dors mal").isHealth)
    }

    /// The questions left open, the goal changed in « Objectifs », then the questions again: that change stays.
    func testAGoalChangedSinceIsNotWrittenOver() async throws {
        let center = center(), goals = goals(), model = await model(center, goals: goals)
        model.advance()
        model.answers.goals = [WelcomeGoal(text: "courir"), WelcomeGoal(text: "lire"), WelcomeGoal(text: "dormir")]; model.advance()
        var run = goals.book.goals[0]
        run.title = "Courir un semi"; run.why = "Pour voir"; run.side = .health; run.doneWhen = "La ligne passée"; run.due = goals.today + 30
        XCTAssertTrue(goals.save(run)); goals.finish(goals.book.goals[1].id)
        model.close(); center.flush()
        let again = await self.model(self.center(), goals: goals)
        XCTAssertEqual(again.answers.goals.map(\.title), ["Courir un semi", "dormir"], "the finished one is not asked again")
        again.open(.goals); again.answers.goals[1].why = "Pour tenir"; again.advance()
        XCTAssertEqual(goals.book.goal(run.id), run)
        XCTAssertEqual(goals.book.goals[2].why, "Pour tenir"); XCTAssertEqual(goals.book.goals.count, 3)
    }

    func testASiteTypedAndNotAddedIsKept() async throws {
        let center = center(), model = await model(center, review: true)
        model.open(.blocks)
        model.answers.otherSite = "pas un site"
        model.advance()
        XCTAssertEqual(model.step, .blocks); XCTAssertNotNil(model.error); XCTAssertEqual(model.answers.otherSite, "pas un site")
        model.answers.otherSite = "lequipe.fr"; model.advance()
        XCTAssertEqual(center.profile.sites, ["lequipe.fr"]); XCTAssertNil(model.answers.otherSite)
    }

    func testItStartsAgainAtTheSameQuestionWithWhatWasTyped() async throws {
        let center = center(), goals = goals(), first = await model(center, goals: goals)
        first.answers.firstName = "Alex"; first.advance()
        first.answers.goals = [WelcomeGoal(text: "courir")]; first.advance(); first.back()
        first.answers.goals.append(WelcomeGoal(text: "lire"))
        center.flush()
        let again = self.center(), second = await model(again, goals: goals)
        XCTAssertEqual(second.step, .goals)
        XCTAssertEqual(second.answers, first.answers)
        // The goal already written is not written twice.
        second.advance()
        XCTAssertEqual(goals.book.goals.map(\.title), ["Courir", "Lire"])
        second.finish(); again.flush()
        let left = try PageFileStore<WelcomeDraft>(directory: folder, name: "welcome").load().book
        XCTAssertTrue(left.step.isEmpty && left.done.isEmpty && left.answers.firstName.isEmpty)
        XCTAssertEqual(left.answers.goals.map(\.title), [""])
    }

    func testReviewWritesTheAnswersAndNothingElse() async throws {
        let center = center(), goals = goals()
        XCTAssertNotNil(goals.add("Garder mon objectif"))
        let before = goals.book, model = await model(center, review: true, goals: goals)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("profile.json").path), "looking is not answering")
        while model.step != .ready {
            XCTAssertFalse(model.isChanged(model.step)); XCTAssertEqual(model.isProposed(model.step), [.day, .sleep].contains(model.step))
            model.advance()
        }
        center.flush()
        // « Enregistrer et continuer » on the hours proposed: they are the answer.
        let profile = try written()
        XCTAssertEqual(profile.day, WelcomeAnswers().day); XCTAssertEqual(profile.workNight, WelcomeAnswers().workNight)
        XCTAssertTrue(profile.firstName.isEmpty && profile.sites.isEmpty && profile.ranges.isEmpty)
        XCTAssertEqual(goals.book, before)
        XCTAssertEqual(model.olderGoals.map(\.title), ["Garder mon objectif"])
        XCTAssertTrue(mac.enabled.isEmpty && mac.added.isEmpty)
        model.open(.day)
        model.answers.day.end = 1_000
        XCTAssertTrue(model.isChanged(.day))
        model.advance()
        XCTAssertEqual(model.step, .ready)
        XCTAssertEqual(center.profile.day?.end, 1_000)
        XCTAssertEqual(center.profile.firstName, "")
    }

    /// 2027-01-01: a whole « Revoir le démarrage », and only the first name was there afterwards.
    func testReviewClosedOnTheWayLosesNothing() async throws {
        let center = center(), goals = goals(), model = await model(center, review: true, goals: goals)
        model.answers.firstName = "Alex"; model.advance()
        model.answers.goals = [WelcomeGoal(text: "courir")]; model.back()
        XCTAssertEqual(goals.book.goals.map(\.title), ["Courir"], "« Retour » keeps what was typed")
        model.open(.day); model.answers.day.end = 1_000
        model.open(.blocks); model.toggleSite("youtube.com")
        model.close(); center.flush()
        var profile = try written()
        XCTAssertEqual(profile.firstName, "Alex"); XCTAssertEqual(profile.day?.end, 1_000); XCTAssertEqual(profile.sites, ["youtube.com"])
        XCTAssertNil(profile.workNight, "never shown, never written")
        let again = self.center(), second = await self.model(again, review: true, goals: goals)
        XCTAssertEqual(second.step, .blocks); XCTAssertEqual(second.answers, model.answers)
        second.open(.sleep); second.skip()
        XCTAssertNil(again.profile.workNight, "« Passer » writes nothing")
        second.open(.goals); second.advance()
        XCTAssertEqual(goals.book.goals.count, 1)
        while second.step != .ready { second.advance() }
        second.close(); again.flush()
        profile = try written()
        XCTAssertEqual(profile.day?.end, 1_000)
        XCTAssertTrue(try PageFileStore<WelcomeDraft>(directory: folder, name: "welcome").load().book.step.isEmpty)
    }

    /// A list that already holds the former sites is not touched, and the new choice is not lost.
    func testSitesChosenAfterARuleAreKeptApart() async throws {
        let center = center(), model = await model(center, review: true)
        model.answers.sites = ["youtube.com"]; model.add(model.proposals[0])
        model.open(.blocks); model.toggleSite("x.com"); model.advance()
        XCTAssertFalse(model.isChanged(.blocks))
        XCTAssertEqual(center.profile.sites, ["youtube.com"]); XCTAssertEqual(center.profile.chosen, ["youtube.com", "x.com"])
        XCTAssertEqual(mac.added.count, 1); XCTAssertEqual(model.state(model.proposals[0]), .changed)
        model.finish(); center.flush()
        let second = await self.model(self.center(), review: true)
        XCTAssertEqual(second.answers.sites, ["youtube.com", "x.com"])
        second.add(second.proposals[0])
        XCTAssertNil(second.center.profile.chosen); XCTAssertEqual(second.center.profile.sites, ["youtube.com", "x.com"])
        XCTAssertEqual(second.state(second.proposals[0]), .added)
    }

    func testARefusedWriteIsSaidAndDoneAgain() async throws {
        let center = center(), model = await model(center, review: true)
        model.answers.firstName = "Alex"
        try? FileManager.default.removeItem(at: folder); try Data().write(to: folder)
        model.advance(); center.flush()
        await wait { center.notice != nil }
        try FileManager.default.removeItem(at: folder)
        XCTAssertTrue(center.change { _ in }); center.flush()
        XCTAssertNil(center.notice); XCTAssertEqual(try written().firstName, "Alex")
    }

    // MARK: Several people

    func testSomeoneElseAnswersApartAndTheFileHasEveryAnswer() async throws {
        let people = WelcomePeople(root: folder)
        people.start()
        let seat = try XCTUnwrap(people.seat)
        let model = WelcomeModel(system: WelcomePeople.system, center: seat.center, isReview: false, newInterface: false, isGuest: true, goals: { seat.goals })
        await wait { model.isLoaded }
        XCTAssertEqual(model.steps, [.hello, .goals, .day, .sleep, .blocks, .rules, .ready])
        model.answers.firstName = "Zoé"; model.advance()
        model.answers.goals = [WelcomeGoal(text: "courir", when: .months, count: 3, why: WelcomeModel.health)]; model.advance()
        model.advance(); model.skip()
        model.toggleSite("youtube.com"); model.advance()
        model.add(model.proposals[0]); XCTAssertEqual(model.state(model.proposals[0]), .added)
        model.advance(); XCTAssertEqual(model.step, .ready)
        XCTAssertEqual(model.rows(login: false, asks: false).map(\.step), [.hello, .goals, .day, .sleep, .rules])
        model.close(); people.leave(isDone: true)
        XCTAssertNil(people.seat)
        // Nothing of the person of this Mac was written.
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("profile.json").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("goals.json").path))

        let again = WelcomePeople(root: folder), person = try XCTUnwrap(again.people.first), reply = person.reply
        XCTAssertTrue(person.isDone); XCTAssertEqual(again.people.count, 1)
        XCTAssertEqual(reply.firstName, "Zoé"); XCTAssertEqual(reply.goals.map(\.title), ["Courir"]); XCTAssertEqual(reply.goals[0].why, WelcomeModel.health)
        XCTAssertNotNil(reply.goals[0].due)
        XCTAssertEqual(reply.workHours, .init(start: "09:00", end: "18:00")); XCTAssertEqual(reply.workDays?.first, "lundi")
        XCTAssertNil(reply.sleepBeforeWork); XCTAssertEqual(reply.distractions, [.init(name: "YouTube", site: "youtube.com")])
        XCTAssertEqual(reply.rules.map(\.title), [WelcomeRule.work.title])

        let file = WelcomeExport([reply, WelcomeReply()], now: now)
        XCTAssertEqual(try JSONDecoder().decode(WelcomeExport.self, from: Data(file.text.utf8)), file)
        XCTAssertTrue(file.text.contains("\"sleepBeforeWork\" : null"), "not answered is said")
        XCTAssertEqual(file.fileName, "goalong-2-personnes.json"); XCTAssertEqual(WelcomeExport([reply]).fileName, "goalong-zoe.json")
        again.share()
        XCTAssertNotNil(again.sheet); XCTAssertNil(again.sheet?.file, "nobody at the keyboard: the list")
        again.remove(person.id)
        XCTAssertTrue(again.people.isEmpty)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent("people").path), [])
    }

    func testSomeoneWhoAnsweredNothingLeavesNoLine() async throws {
        let people = WelcomePeople(root: folder)
        people.start(); people.leave()
        XCTAssertTrue(people.people.isEmpty)
        people.start()
        let seat = try XCTUnwrap(people.seat)
        let model = WelcomeModel(system: WelcomePeople.system, center: seat.center, isReview: false, newInterface: true, isGuest: true, goals: { seat.goals })
        await wait { model.isLoaded }
        model.answers.goals = [WelcomeGoal(text: "courir")]
        people.leave()
        XCTAssertEqual(people.people.count, 1, "typed and not confirmed: kept to go on")
    }

    func testTheSummaryLeadsToWhatIsMissingAndBack() async throws {
        let model = await model(center())
        model.skipAll()
        XCTAssertEqual(model.rows(login: false, asks: false).map(\.step), [.hello, .goals, .day, .sleep, .rules, .calendar, .window, .disk, .start])
        model.open(.sleep)
        XCTAssertTrue(model.isReturning)
        model.advance()
        XCTAssertEqual(model.step, .ready)
        XCTAssertEqual(model.rows(login: true, asks: true).filter(\.isDone).map(\.step), [.sleep, .start])
    }

    func testTheFormerInterfaceDoesNotAskForGoals() async throws {
        let model = await model(center(), newInterface: false)
        XCTAssertFalse(model.steps.contains(.goals))
        XCTAssertFalse(model.rows(login: false, asks: false).contains { $0.step == .goals })
    }

    // MARK: Rules

    func testTheProposedRulesAreNeverLocked() {
        var answers = WelcomeAnswers()
        answers.sites = ["youtube.com", "whatsapp.com"]
        let proposals = WelcomeProposal.all(answers)
        XCTAssertEqual(proposals.map(\.rule), WelcomeRule.allCases)
        var profile = MemberProfile(), list: BlockList?
        for proposal in proposals where proposal.rule != .red {
            let (next, kept) = WelcomeRuleStore.filled(proposal, profile, current: list, names: [])
            list = next; profile = kept
        }
        XCTAssertEqual(list?.program.ranges.map(\.effectiveLock), Array(repeating: .free, count: list?.program.ranges.count ?? 0))
        XCTAssertEqual(list?.sites.map(\.pattern), ["youtube.com", "web.whatsapp.com"])
        XCTAssertEqual(list?.apps.map(\.bundleIdentifier), ["net.whatsapp.WhatsApp"])
        for hours in proposals.last!.hours {
            let draft = WelcomeRuleStore.redDraft(hours)
            XCTAssertEqual(draft.lock, .free); XCTAssertTrue(draft.red); XCTAssertNotNil(draft.ramp)
        }
        answers.sites = []
        XCTAssertEqual(WelcomeProposal.all(answers).map(\.rule), [.red])
    }

    /// Two nights, one of them after midnight: the ranges start on the right day.
    func testEveningsFollowTheNightThatComes() {
        var answers = WelcomeAnswers()
        XCTAssertEqual(WelcomeProposal.nights(answers, before: 60), [
            .init(days: [7, 1, 2, 3, 4], start: 22 * 60, end: 7 * 60), .init(days: [5, 6], start: 23 * 60, end: 8 * 60 + 30),
        ])
        answers.workNight = .init(start: 90, end: 8 * 60)
        XCTAssertEqual(WelcomeProposal.nights(answers, before: 60).first, .init(days: [1, 2, 3, 4, 5], start: 30, end: 8 * 60))
    }

    /// What the person put in the list by hand stays when the rule is updated.
    func testUpdatingARuleKeepsWhatWasAddedByHand() {
        var answers = WelcomeAnswers()
        answers.sites = ["youtube.com"]
        var (list, profile) = WelcomeRuleStore.filled(WelcomeProposal.all(answers)[0], MemberProfile(), current: nil, names: ["Distractions"])
        XCTAssertEqual(list.name, "Mes distractions")
        let mine = BlockProgramRange(weekdays: [6], startMinute: 60, endMinute: 120)
        list.sites.append(.init(pattern: "exemple.fr")); list.program.ranges.append(mine)
        answers.sites = ["x.com"]; answers.day.start = 480
        (list, profile) = WelcomeRuleStore.filled(WelcomeProposal.all(answers)[0], profile, current: list, names: [])
        XCTAssertEqual(list.sites.map(\.pattern), ["exemple.fr", "x.com"])
        XCTAssertEqual(list.program.ranges.map(\.startMinute), [60, 480])
        XCTAssertEqual(profile.ranges["work"], [list.program.ranges[1].id])
    }

    func testARuleIsAddedByItsOwnClickAndTakenBack() async throws {
        let center = center(), model = await model(center)
        model.answers.sites = ["youtube.com"]
        let work = model.proposals[0]
        XCTAssertEqual(model.state(work), .offered)
        mac.refusal = "Non."
        model.add(work)
        XCTAssertEqual(model.error, "Non."); XCTAssertEqual(model.state(work), .offered)
        mac.refusal = nil
        model.add(work)
        XCTAssertNil(model.error); XCTAssertEqual(model.state(work), .added); XCTAssertEqual(mac.added.map(\.rule), [.work])
        model.answers.day.start = 480
        XCTAssertEqual(model.state(model.proposals[0]), .changed)
        model.remove(.work)
        XCTAssertEqual(mac.removed, [.work]); XCTAssertTrue(center.profile.ranges.isEmpty)
    }

    // MARK: Accesses

    func testRecordingStartsOnlyAfterTheClickAndTheAccess() async throws {
        let model = await model(center())
        model.open(.window)
        XCTAssertEqual(model.facts.access[.localComputerHistory], .accessibility)
        mac.status[.localComputerHistory] = .ready
        model.refresh()
        XCTAssertTrue(mac.enabled.isEmpty, "An access already given is not a choice")
        mac.status[.localComputerHistory] = .accessibility
        model.refresh(); model.allow(.localComputerHistory)
        XCTAssertEqual(mac.opened, [.accessibility]); XCTAssertTrue(mac.enabled.isEmpty)
        mac.status[.localComputerHistory] = .ready
        model.refresh()
        XCTAssertEqual(mac.enabled, [.localComputerHistory])
        XCTAssertTrue(model.facts.records(.localComputerHistory))
        model.refresh()
        XCTAssertEqual(mac.enabled.count, 1)
    }

    func testTheProofIsOfThisLaunchOnly() {
        let defaults = WelcomeProof()
        XCTAssertNil(defaults.window)
        var facts = WelcomeFacts()
        XCTAssertFalse(WelcomeText.recording(facts).isGood)
        facts.on = [.localComputerHistory]
        XCTAssertFalse(WelcomeText.recording(facts).isGood)
        facts.access[.localComputerHistory] = .ready
        XCTAssertTrue(WelcomeText.recording(facts).isGood)
        facts.isPaused = true
        XCTAssertFalse(WelcomeText.recording(facts).isGood)
    }

    // MARK: New Mac

    func testOnlyAMacWhereGoalongNeverRanOpensOnTheNewInterface() throws {
        let events = folder.appendingPathComponent("events")
        func suite(_ edit: (UserDefaults) -> Void) -> UserDefaults {
            let name = "goalong-welcome-\(UUID())", defaults = UserDefaults(suiteName: name)!
            addTeardownBlock { defaults.removePersistentDomain(forName: name) }
            edit(defaults)
            return defaults
        }
        let new = suite { _ in }
        WelcomeInstall.prepare(defaults: new, events: events)
        XCTAssertEqual(new.object(forKey: GoalongNewInterface.key) as? Bool, true)
        for defaults in [suite { $0.set(false, forKey: GoalongNewInterface.key) }, suite { $0.set(true, forKey: "didShowLocalHistoryConsentOnboardingV5") },
                         suite { $0.set(true, forKey: "didPrepareLocalHistoryConsentOnboardingV5") }, suite { $0.set(true, forKey: GoalongRecordingSetup.reviewedKey) }] {
            let before = defaults.object(forKey: GoalongNewInterface.key) as? Bool
            WelcomeInstall.prepare(defaults: defaults, events: events)
            XCTAssertEqual(defaults.object(forKey: GoalongNewInterface.key) as? Bool, before)
        }
        try FileManager.default.createDirectory(at: events, withIntermediateDirectories: true)
        let kept = suite { _ in }
        WelcomeInstall.prepare(defaults: kept, events: events)
        XCTAssertNil(kept.object(forKey: GoalongNewInterface.key))
    }
}
#endif
