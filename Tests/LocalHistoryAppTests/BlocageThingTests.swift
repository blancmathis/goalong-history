#if os(macOS)
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// T-portage F2, step 2: one line for each blocked thing, with all its limits and one stop.
@MainActor final class BlocageThingTests: XCTestCase {
    private var paris: Calendar {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "Europe/Paris")!; return calendar
    }
    /// Wednesday 2026-11-04, 10:00 in Paris.
    private let now = ISO8601DateFormatter().date(from: "2026-11-04T09:00:00Z")!

    private func blocking(_ lists: [BlockList], used: [UUID: Double] = [:]) -> BlockingController {
        let now = now
        var document = BlockingDocument(lists: lists)
        document.passwordLock = BlockPasswordLock.make("essai-fixe", at: now)
        var usage = BlockDayUsage(day: BlockingController.dayKey(now)); usage.quotaSecondsUsed = used
        document.usage = usage
        let value = BlockingController(document: document, clock: { now }, calendar: paris, continuous: { now.timeIntervalSince1970 }, runningApps: { [] })
        addTeardownBlock { @MainActor in value.shutdown() }
        return value
    }
    private func range(_ start: Int, _ end: Int, _ lock: BlockLock? = nil, days: Set<Int> = Set(1...7)) -> BlockProgramRange {
        BlockProgramRange(weekdays: days, startMinute: start, endMinute: end, lock: lock)
    }
    private func list(_ name: String, _ sites: [String], _ ranges: [BlockProgramRange], quota: Int? = nil) -> BlockList {
        BlockList(name: name, sites: sites.map { BlockSiteRule(pattern: $0) }, program: BlockProgram(ranges: ranges), quotaMinutesPerDay: quota)
    }
    private func split(_ blocking: BlockingController, red: RedScreenProgram? = nil) -> (things: [BlocageThing], rest: [BlockRule]) {
        BlocageThings.split(BlockRules.current(blocking: blocking, braise: nil, now: now, calendar: paris), lists: blocking.lists)
    }
    private func plain(_ text: String) -> String { text.replacingOccurrences(of: "\u{00a0}", with: " ") }

    func testOneThingInTwoListsIsOneLineWithAllItsLimits() throws {
        let limit = list("YouTube", ["youtube.com"], [range(0, 1_440, .password)], quota: 60)
        let hours = list("YouTube fermé", ["youtube.com", "m.youtube.com"], [range(360, 1_080, .password), range(1_150, 1_210, .password)])
        let value = blocking([limit, hours], used: [limit.id: 18 * 60])
        let things = split(value).things
        XCTAssertEqual(things.map(\.title), ["YouTube"])
        let one = try XCTUnwrap(things.first)
        XCTAssertEqual(plain(one.limits), "1 h par jour · fermé 06:00–18:00 et 19:10–20:10")
        XCTAssertEqual(one.rules.count, 3); XCTAssertTrue(one.runsNow)
        XCTAssertEqual(one.state(blocking: value, now: now), "jusqu’à 18:00")
        // « Arrêter… » opens what closes it: the limit with time left stays.
        let stop = try XCTUnwrap(BlocageStop.of(one, blocking: value, now: now, calendar: paris))
        XCTAssertEqual(stop.holds.map(\.words), ["Fermé 06:00–18:00"])
        XCTAssertEqual(plain(stop.opens), "YouTube s’ouvre jusqu’à 19:10, avec 42 min aujourd’hui.")
        XCTAssertNil(stop.submit(passwords: [nil: "essai-fixe"], blocking: value))
        let after = try XCTUnwrap(split(value).things.first)
        XCTAssertEqual(plain(after.state(blocking: value, now: now)), "Encore 42 min")
        XCTAssertEqual(value.activeBlocks.count, 1, "the limit still counts")
        XCTAssertEqual(try XCTUnwrap(BlocageStop.of(after, blocking: value, now: now, calendar: paris)).holds.count, 1)
    }

    /// T-portage N1: two things share a line only with the same banner and the same counter of passes.
    func testPassesAndBannerTellTwoThingsApart() {
        let counter = BlockPasses(id: UUID())
        func lines(_ change: (inout BlockProgramRange) -> Void) -> Int {
            var one = range(540, 720, .password), two = range(540, 720, .password)
            one.passes = counter; one.warnMinutes = 30; two.passes = counter; two.warnMinutes = 30
            change(&two)
            return split(blocking([list("Réseaux", ["social.example"], [one]), list("Jeux", ["jeux.example"], [two])])).things.count
        }
        XCTAssertEqual(lines { _ in }, 1)
        XCTAssertEqual(lines { $0.passes = nil }, 2)
        XCTAssertEqual(lines { $0.warnMinutes = nil }, 2)
    }

    func testSeveralRangesStopInOneWindowAndALockedOneHasNone() throws {
        let used = list("Jeux", ["jeux.example"], [range(0, 1_440, .password)], quota: 30)
        let hours = list("Jeux", ["jeux.example"], [range(540, 720, .password), range(480, 1_080, .typing)])
        let value = blocking([used, hours], used: [used.id: 1_800])
        let thing = try XCTUnwrap(split(value).things.first), stop = try XCTUnwrap(BlocageStop.of(thing, blocking: value, now: now, calendar: paris))
        XCTAssertEqual(Set(stop.holds.map { plain($0.words) }), ["30 min par jour, limite atteinte", "Fermé 09:00–12:00", "Fermé 08:00–18:00"])
        XCTAssertTrue(stop.asksText); XCTAssertTrue(stop.asksPassword)
        XCTAssertNotNil(stop.submit(typed: "faux", passwords: [nil: "essai-fixe"], blocking: value))
        XCTAssertNotNil(stop.submit(typed: stop.challenge(value), passwords: [nil: "faux"], blocking: value))
        XCTAssertEqual(value.activeBlocks.count, 3, "nothing stops before every proof is good")
        XCTAssertNil(stop.submit(typed: stop.challenge(value), passwords: [nil: "essai-fixe"], blocking: value))
        XCTAssertTrue(value.activeBlocks.isEmpty)

        let locked = blocking([list("Jeux", ["jeux.example"], [range(540, 720, .password), range(480, 1_080, .locked)])])
        let kept = try XCTUnwrap(split(locked).things.first)
        XCTAssertNil(BlocageStop.of(kept, blocking: locked, now: now, calendar: paris)); XCTAssertEqual(kept.lock?.lock, .locked)
    }

    func testTwoDifferentPasswordsAreBothCheckedBeforeAnythingStops() throws {
        let now = now, evening = BlockPasswordProfile(name: "Soirée", lock: BlockPasswordLock.make("autre", at: now))
        var second = range(480, 1_080, .password); second.passwordProfileID = evening.id
        var document = BlockingDocument(lists: [list("Jeux", ["jeux.example"], [range(540, 720, .password), second])])
        document.passwordLock = BlockPasswordLock.make("essai-fixe", at: now); document.passwordProfiles = [evening]
        let value = BlockingController(document: document, clock: { now }, calendar: paris, continuous: { now.timeIntervalSince1970 }, runningApps: { [] })
        defer { value.shutdown() }
        let stop = try XCTUnwrap(BlocageStop.of(try XCTUnwrap(split(value).things.first), blocking: value, now: now, calendar: paris))
        XCTAssertEqual(Set(stop.profiles), [nil, evening.id]); XCTAssertFalse(stop.minutes)
        XCTAssertNotNil(stop.submit(passwords: [nil: "essai-fixe", evening.id: "faux"], blocking: value))
        XCTAssertNotNil(stop.submit(passwords: [nil: "faux", evening.id: "autre"], blocking: value))
        XCTAssertEqual(value.activeBlocks.count, 2)
        XCTAssertNil(stop.submit(passwords: [nil: "essai-fixe", evening.id: "autre"], blocking: value))
        XCTAssertTrue(value.activeBlocks.isEmpty)
    }

    func testOnlyListsWithTheSameLimitsShareALine() {
        let work = Set(1...5)
        let same = [list("Réseaux", ["a.example"], [range(540, 1_080, days: work)]), list("Jeux", ["b.example"], [range(540, 1_080, days: work)])]
        let one = split(blocking(same)).things
        XCTAssertEqual(one.map(\.title), ["Réseaux, Jeux"]); XCTAssertEqual(one.first?.limits, "Fermé lun.–ven. 09:00–18:00")
        // Another stop, another action, a time limit: each its own line.
        var slow = same[1]; slow.action = .slowDown
        var limited = same[1]; limited.quotaMinutesPerDay = 20
        let strict = list("Jeux", ["b.example"], [range(540, 1_080, .typing, days: work)])
        for other in [slow, limited, strict] { XCTAssertEqual(split(blocking([same[0], other])).things.count, 2) }
    }

    func testTheRedScreenAndTheSurveillanceKeepTheirLine() {
        var rule = BlockRules.current(blocking: blocking([list("Jeux", ["b.example"], [range(540, 1_080)])]), braise: nil, now: now, calendar: paris)[0]
        let lists = [BlockList(id: rule.lists[0].id, name: "Jeux", sites: [BlockSiteRule(pattern: "b.example")], program: BlockProgram(ranges: [range(540, 1_080)]))]
        rule.red = .init(rangeID: UUID(), intensity: 0.6, brightness: nil, enabled: true, state: .running(until: now.addingTimeInterval(60)))
        let found = BlocageThings.split([rule], lists: lists)
        XCTAssertEqual(found.things.count, 1); XCTAssertNil(found.things[0].rules[0].red)
        XCTAssertEqual(found.rest.count, 1); XCTAssertTrue(found.rest[0].lists.isEmpty)
        XCTAssertEqual(plain(BlocageWords.phrase(found.rest[0], lists: lists)), "Écran rouge à 60 %, tous les jours, 09:00–18:00")
    }

    // MARK: Sections (D73)

    func testTheMomentIsWhereTheClosedHoursAre() {
        XCTAssertEqual(BlocageMoment([range(0, 1_440)]), .nonStop)
        XCTAssertEqual(BlocageMoment([range(0, 1_440), range(360, 600)]), .nonStop, "a limit for the day and closed hours")
        XCTAssertEqual(BlocageMoment([]), .nonStop)
        XCTAssertEqual(BlocageMoment([range(360, 600)]), .day)
        XCTAssertEqual(BlocageMoment([range(595, 750), range(805, 1_080), range(1_150, 1_210)]), .day, "one evening hour does not move it")
        XCTAssertEqual(BlocageMoment([range(1_200, 1_320)]), .night)
        XCTAssertEqual(BlocageMoment([range(1_320, 480)]), .night)
        XCTAssertEqual(BlocageMoment([range(0, 360)]), .night)
    }

    func testSectionsHoldEveryRuleOnceInTheOrderOfTheHours() {
        let things = split(blocking([list("Coupure", ["a.example"], [range(1_380, 360)]), list("Pause", ["b.example"], [range(720, 780)]),
                                     list("Vidéo", ["c.example"], [range(0, 1_440)], quota: 60), list("Travail", ["d.example"], [range(595, 1_080)]),
                                     list("Sas", ["e.example"], [range(1_290, 360)])])).things
        let sections = BlocageMoment.sections(things)
        XCTAssertEqual(sections.map(\.moment), [.nonStop, .day, .night])
        XCTAssertEqual(sections.map { $0.things.map(\.name) }, [["Vidéo"], ["Travail", "Pause"], ["Sas", "Coupure"]])
        // Few rules, or one moment only: no title, the order of the page.
        XCTAssertEqual(BlocageMoment.sections(Array(things.prefix(3))), [.init(moment: nil, things: Array(things.prefix(3)))])
        XCTAssertEqual(BlocageMoment.sections([]), [.init(moment: nil, things: [])])
        let nights = split(blocking((0..<4).map { list("Nuit \($0)", ["n\($0).example"], [range(1_260 + $0, 360)]) })).things
        XCTAssertEqual(BlocageMoment.sections(nights).map(\.moment), [nil])
    }

    func testTheShortWordsSayWhatStaysOpen() throws {
        var lunch = list("Déjeuner", [], [range(720, 780)]); lunch.mode = .allowOnly
        lunch.apps = [BlockAppRule(bundleIdentifier: "a.example", name: "Musique"), BlockAppRule(bundleIdentifier: "b.example", name: "Podcasts")]
        let two = try XCTUnwrap(split(blocking([lunch])).things.first)
        XCTAssertEqual(two.limits(short: true), "Tout fermé sauf Musique et Podcasts, 12:00–13:00"); XCTAssertEqual(two.limits, "Le reste fermé 12:00–13:00")
        lunch.sites = [BlockSiteRule(pattern: "c.example")]
        XCTAssertEqual(try XCTUnwrap(split(blocking([lunch])).things.first).limits(short: true), "Tout fermé sauf 3 apps et sites, 12:00–13:00")
    }

    func testAPageWithManyRulesHasTitlesAndHidesItsLists() {
        GoalongNewInterface.currentOverride = true
        defer { GoalongNewInterface.currentOverride = nil }
        let many = blocking((0..<10).map { list("Liste \($0)", ["l\($0).example"], [range($0 < 4 ? 540 + $0 : 1_260 + $0, $0 < 4 ? 900 : 360, .password)]) })
        let page = BlocageAX.read(BlocagePageNew(blocking: many, braise: nil, focus: nil, now: now), width: 1_000)
        for id in ["blocages-moment-day", "blocages-moment-night", "blocages-rule-0", "blocages-rule-9", "blocages-stop-0", "blocages-lists-toggle"] { XCTAssertTrue(page.contains(id), id) }
        XCTAssertFalse(page.contains("blocages-moment-nonStop"), "an empty moment has no title"); XCTAssertFalse(page.contains("blocking-list-Liste 0"))
        let few = blocking([list("Jeux", ["b.example"], [range(540, 1_080)])])
        let small = BlocageAX.read(BlocagePageNew(blocking: few, braise: nil, focus: nil, now: now), width: 1_000)
        XCTAssertFalse(small.contains { $0.hasPrefix("blocages-moment") }); XCTAssertTrue(small.contains("blocking-list-Jeux"))
    }

    func testTheNameIsWhatTheListsShare() {
        XCTAssertEqual(BlocageThings.name(["YouTube", "YouTube – soir"]), "YouTube")
        XCTAssertEqual(BlocageThings.name(["Échecs", "Échecs"]), "Échecs")
        XCTAssertEqual(BlocageThings.name(["Vidéo", "YouTube"]), "Vidéo et YouTube")
    }
}
#endif
