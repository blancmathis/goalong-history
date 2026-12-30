#if os(macOS)
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryCore
@testable import LocalHistoryQueryCLI

/// T-portage F2, step 3: several limits in one rule are ordinary lists with the same `group`; the engine does not change.
@MainActor final class BlocageLimitsTests: XCTestCase {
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
    private func list(_ name: String, _ sites: [String], _ ranges: [BlockProgramRange] = [], quota: Int? = nil) -> BlockList {
        BlockList(name: name, sites: sites.map { BlockSiteRule(pattern: $0) }, program: BlockProgram(ranges: ranges), quotaMinutesPerDay: quota)
    }
    private func things(_ blocking: BlockingController) -> [BlocageThing] {
        BlocageThings.split(BlockRules.current(blocking: blocking, braise: nil, now: now, calendar: paris), lists: blocking.lists).things
    }
    private func json(_ value: BlockList) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: FocusJSON.encode(value)) as? [String: Any])
    }

    // MARK: On disk

    func testTheFieldIsAbsentWhenNotUsedAndAnOlderBuildReadsTheList() throws {
        /// What a build before this field decodes: it asks for its own keys and ignores the others.
        struct Older: Decodable { var id: UUID; var name: String; var sites: [BlockSiteRule]; var program: BlockProgram; var quotaMinutesPerDay: Int? }
        var value = list("YouTube", ["youtube.com"], [range(360, 1_080, .password)], quota: 60)
        let before = try json(value)
        XCTAssertNil(before["group"])
        value.group = UUID()
        var after = try json(value)
        XCTAssertEqual(after.removeValue(forKey: "group") as? String, value.group?.uuidString)
        XCTAssertEqual(before as NSDictionary, after as NSDictionary, "nothing else moves on disk")
        let data = try FocusJSON.encode(value)
        XCTAssertEqual(try FocusJSON.decode(BlockList.self, from: data), value)
        let old = try FocusJSON.decode(Older.self, from: data)
        XCTAssertEqual(old.program, value.program); XCTAssertEqual(old.sites, value.sites); XCTAssertEqual(old.quotaMinutesPerDay, 60)
        // An unreadable value is dropped, never the file.
        var broken = try json(value); broken["group"] = 3
        XCTAssertNil(try FocusJSON.decode(BlockList.self, from: JSONSerialization.data(withJSONObject: broken)).group)
    }

    // MARK: Réunir

    /// Eleven lists and fourteen ranges: two for a video site, two for a game, crossing midnight, nested hours.
    private func week() -> [BlockList] {
        [
            list("Vidéo", ["video.example"], [range(0, 1_440, .password)], quota: 60),
            list("Vidéo – travail", ["m.video.example", "video.example"], [range(360, 1_080, .password), range(1_150, 1_210, .password)]),
            list("Échecs", ["echecs.example"], [range(0, 1_440, .typing)], quota: 20),
            list("Échecs le soir", ["echecs.example"], [range(1_260, 420, .locked, days: [1, 2, 3, 4, 5])]),
            list("Réseaux", ["photo.example", "reseau.example"], [range(540, 720), range(840, 1_080, .typing, days: Set(1...5))]),
            list("Actualités", ["presse.example"], [range(0, 1_440)], quota: 15),
            list("Achats", ["boutique.example"], [range(1_320, 480, .password)]),
            list("Forums", ["forum.example"], [range(540, 1_080, .password, days: [6, 7])]),
            list("Séries", ["series.example"], [range(0, 1_140, .password), range(1_380, 360, .locked)]),
            list("Sport", ["sport.example"], [range(600, 660, days: [1]), range(1_020, 1_080, days: [4])]),
            list("Vide", ["libre.example"]),
        ]
    }

    func testJoiningChangesNoVerdictOnAnyMinuteOfAWeek() throws {
        let lists = week(), value = blocking(lists)
        XCTAssertEqual(lists.count, 11); XCTAssertEqual(lists.flatMap(\.program.ranges).count, 14)
        let sites = ["m.video.example/a", "echecs.example", "series.example"]
        func verdicts() -> [String] {
            let names = Dictionary(uniqueKeysWithValues: value.lists.map { ($0.id, $0.name) })
            return (0..<7 * 1_440).map { minute in
                let date = now.addingTimeInterval(Double(minute * 60))
                var usage = BlockDayUsage(day: BlockingController.dayKey(date, calendar: paris))
                // The time by day runs out every afternoon.
                for list in lists where list.quotaMinutesPerDay != nil {
                    usage.quotaSecondsUsed[list.id] = paris.component(.hour, from: date) >= 15 ? 7_200 : 60
                }
                let blocks = value.blocks(at: date, usage: usage)
                var line = blocks.map { "\($0.id)|\($0.lock)|\($0.end.timeIntervalSince1970)|\($0.listIDs)" }.sorted()
                for site in sites {
                    let target = BlockingObservation(bundleIdentifier: "com.apple.Safari", pid: 1, windowFrame: nil, isBrowser: true, url: site, privateWindow: false, at: date)
                    if case .act(let list, let block, _) = value.decide(target, blocks: blocks, usage: usage, freeze: nil, unreadableSince: nil, titleUnreadableSince: nil).outcome {
                        line.append("\(site) \(names[list.id] ?? "") \(block.id)")
                    } else { line.append("\(site) ouvert") }
                }
                return line.joined(separator: "\n")
            }
        }
        let before = verdicts(), document = value.snapshot
        XCTAssertGreaterThan(Set(before).count, 20, "the week really changes")
        let double = things(value).filter(\.canJoin)
        XCTAssertEqual(Set(double.map(\.title)), ["Vidéo", "Échecs"])
        value.askStop = { _ in XCTFail("nothing is asked"); return false }
        for thing in double { XCTAssertNil(thing.join(value)) }
        XCTAssertEqual(verdicts(), before)
        XCTAssertTrue(things(value).allSatisfy { !$0.canJoin })
        // Only the new field moved: ranges, stops, sessions, skips and pauses are the same.
        var after = value.snapshot
        for index in after.lists.indices { after.lists[index].group = nil }
        XCTAssertEqual(after.lists, document.lists); XCTAssertEqual(after.sessions, document.sessions); XCTAssertEqual(after.programSkips, document.programSkips)
        XCTAssertEqual(BlocageThings.cards(value.lists).count, 9, "one card for each thing")
        let rules = BlockRules.current(blocking: value, braise: nil, now: now, calendar: paris)
        XCTAssertEqual(BlocageThings.uses([lists[0].id, lists[1].id], rules: rules, lists: value.lists), 1, "one rule, three hours")
    }

    // MARK: One write

    func testATimeAndHoursAreTwoListsWrittenTogether() throws {
        let base = list("Vidéo", ["video.example"]), value = blocking([base])
        var limits = try XCTUnwrap(BlocageLimits([base]))
        XCTAssertTrue(limits.isEmpty)
        limits.quota = 60; limits.stop = .init(.password)
        limits.hours = [.init(start: 360, end: 1_080), .init(start: 1_150, end: 1_210)]
        limits.pause = BlockRuleEditor.quickPause(2, from: nil)
        XCTAssertNil(limits.problem(hasPassword: true))
        XCTAssertNil(BlockRulePlan.apply(.init(lists: BlocageLimits.writes(limits, lists: [base], from: .init())), blocking: value, braise: nil, now: now))
        XCTAssertEqual(value.lists.count, 2)
        let quota = try XCTUnwrap(value.lists.first { $0.quotaMinutesPerDay == 60 }), hours = try XCTUnwrap(value.lists.first { $0.quotaMinutesPerDay == nil })
        XCTAssertEqual(quota.id, base.id); XCTAssertNotNil(quota.group); XCTAssertEqual(quota.group, hours.group)
        XCTAssertEqual(hours.sites, quota.sites); XCTAssertEqual(hours.program.ranges.count, 2)
        let ranges = quota.program.ranges + hours.program.ranges
        XCTAssertEqual(Set(ranges.map(\.effectiveLock)), [.password]); XCTAssertEqual(Set(ranges.map { $0.pause?.id }).count, 1, "one budget of pauses")
        let thing = try XCTUnwrap(things(value).first)
        XCTAssertEqual(thing.title, "Vidéo"); XCTAssertFalse(thing.canJoin)
        XCTAssertEqual(thing.editable, BlocageLimits(value.lists))
        XCTAssertEqual(thing.editable?.hours.map(\.start), [360, 1_150])
    }

    func testTheTimerChoiceKeepsEveryPoolAndTheirBudgets() throws {
        var first = list("YouTube", ["youtube.com"], [range(0, 1_440)], quota: 60), second = list("YouTube – heures", ["youtube.com"], [range(360, 1_080)])
        // One former pause (the list's own identifier) and one pool of its own, with the same settings.
        first.program.ranges[0].pause = BlockRuleEditor.quickPause(2, from: PausePolicy(id: first.id))
        second.program.ranges[0].pause = BlockRuleEditor.quickPause(2, from: PausePolicy(id: UUID()))
        let old = try XCTUnwrap(BlocageLimits([first, second]))
        XCTAssertFalse(old.mixedPauses)
        var next = old; next.pause?.timerStops = true
        let written = BlocageLimits.writes(next, lists: [first, second], from: old)
        XCTAssertEqual(written.count, 2)
        XCTAssertEqual(written.map { $0.program.ranges[0].pause?.id }, [first, second].map { $0.program.ranges[0].pause?.id })
        XCTAssertTrue(written.allSatisfy { $0.program.ranges[0].pause?.timerStops == true })
        XCTAssertTrue(written.allSatisfy { BlocageLimits.sameBudget($0.program.ranges[0].pause, old.pause) })
        // Another number of pauses keeps the timer's choice.
        XCTAssertEqual(BlockRuleEditor.quickPause(4, from: next.pause).timerStops, true)
        // A new limit takes it too.
        next.hours.append(.init(start: 1_150, end: 1_210))
        let ranges = BlocageLimits.writes(next, lists: [first, second], from: old).flatMap(\.program.ranges)
        XCTAssertEqual(ranges.count, 3); XCTAssertTrue(ranges.allSatisfy { $0.pause?.timerStops == true })
    }

    func testARefusalWritesNeitherList() throws {
        let base = list("Vidéo", ["video.example"]), value = blocking([base]), before = value.snapshot
        var limits = BlocageLimits()
        limits.quota = 60; limits.hours = [.init()]; limits.stop = .init(.password, profile: UUID())
        XCTAssertNotNil(BlockRulePlan.apply(.init(lists: BlocageLimits.writes(limits, lists: [base], from: .init())), blocking: value, braise: nil, now: now))
        XCTAssertEqual(value.snapshot.lists, before.lists)
    }

    func testAnUnchangedPartIsNotWrittenAndARemovedLimitDeletesNoList() throws {
        let quota = list("Vidéo", ["video.example"], [range(0, 1_440)], quota: 60), hours = list("Vidéo – heures", ["video.example"], [range(360, 480), range(1_200, 1_260)])
        let lists = [quota, hours], old = try XCTUnwrap(BlocageLimits(lists))
        XCTAssertTrue(BlocageLimits.writes(old, lists: BlocageLimits.joined(lists), from: old).isEmpty)
        var next = old; next.hours[0].end = 540
        var writes = BlocageLimits.writes(next, lists: BlocageLimits.joined(lists), from: old)
        XCTAssertEqual(writes.map(\.id), [hours.id])
        XCTAssertEqual(writes[0].program.ranges.map(\.id), hours.program.ranges.map(\.id)); XCTAssertNil(writes[0].program.ranges[0].lock, "a level not touched is not written")
        next.quota = nil
        writes = BlocageLimits.writes(next, lists: BlocageLimits.joined(lists), from: old)
        XCTAssertEqual(writes.first { $0.id == quota.id }?.program.ranges, []); XCTAssertEqual(writes.count, 2)
        XCTAssertNil(writes.first { $0.id == quota.id }?.quotaMinutesPerDay, "a removed limit leaves no free time in the list")
        // Back again: the same list serves, no third one.
        let kept = writes.sorted { $0.name < $1.name }
        next.quota = 30
        XCTAssertEqual(Set(BlocageLimits.writes(next, lists: kept, from: try XCTUnwrap(BlocageLimits(kept))).map(\.id)).subtracting(kept.map(\.id)), [])
    }

    func testMixedStopsStayUntilOneIsChosen() throws {
        let quota = list("Vidéo", ["video.example"], [range(0, 1_440, .password)], quota: 60), hours = list("Vidéo", ["video.example"], [range(360, 480, .typing)])
        let old = try XCTUnwrap(BlocageLimits([quota, hours]))
        XCTAssertNil(old.stop)
        var next = old; next.quota = 45
        let writes = BlocageLimits.writes(next, lists: BlocageLimits.joined([quota, hours]), from: old)
        XCTAssertEqual(writes.flatMap(\.program.ranges).map(\.effectiveLock), [.password])
        next.stop = .init(.locked)
        XCTAssertEqual(next.problem(hasPassword: true), BlocageLimits.lockedText)
    }

    // MARK: The same content

    func testAChangeOfSitesGoesToBothListsOrToNone() throws {
        let group = UUID()
        var quota = list("Vidéo", ["video.example"], [range(0, 1_440)], quota: 60), hours = list("Vidéo – heures", ["video.example", "m.video.example"], [range(540, 1_080, .locked)])
        quota.group = group; hours.group = group
        let value = blocking([quota, hours])
        var next = quota; next.sites.append(BlockSiteRule(pattern: "clips.example"))
        XCTAssertNil(value.save(next), "adding is stricter: allowed in the locked list too")
        for list in value.lists { XCTAssertTrue(list.sites.contains { $0.pattern == "clips.example" }, list.name) }
        // The locked hours run: taking a site out is refused in both.
        next = try XCTUnwrap(value.list(quota.id)); next.sites.removeAll { $0.pattern == "video.example" }
        let before = value.lists
        XCTAssertNotNil(value.save(next)); XCTAssertEqual(value.lists, before)
        // Another name follows; hours, limits and stops of the other list do not move.
        next = try XCTUnwrap(value.list(quota.id)); next.name = "Clips"
        XCTAssertNil(value.save(next))
        XCTAssertEqual(value.list(hours.id)?.name, "Clips – heures"); XCTAssertEqual(value.list(hours.id)?.program, hours.program)
    }

    func testAProtectedListOfTheRuleAsksItsStopEvenIfTheOtherIsFree() throws {
        let group = UUID()
        var quota = list("Vidéo", ["video.example", "clips.example"], [range(0, 1_440)], quota: 60)
        var hours = list("Vidéo – heures", ["video.example", "clips.example"], [range(1_200, 1_260, .password)])
        quota.group = group; hours.group = group
        let value = blocking([quota, hours])
        var next = quota; next.sites.removeLast()
        XCTAssertEqual(value.weakeningStop(next), .password)
        value.askStop = { _ in false }
        XCTAssertNotNil(value.save(next)); XCTAssertEqual(value.list(quota.id)?.sites.count, 2)
        // A list of its own does not know the other.
        next.group = nil
        XCTAssertNil(value.weakeningStop(next)); XCTAssertNil(value.save(next)); XCTAssertEqual(value.list(hours.id)?.sites.count, 2)
    }

    /// « Soir et nuit »: a few apps until 23:00, then almost none.
    func testTwoStepsOfARuleAreOneLineAndAreNeverMixed() throws {
        let group = UUID()
        var evening = list("Soir", ["livre.example", "musique.example"], [range(1_290, 1_380, .password)]), night = list("Nuit", ["livre.example"], [range(1_380, 480, .password)])
        evening.mode = .allowOnly; night.mode = .allowOnly; evening.group = group
        let value = blocking([night, evening])
        XCTAssertEqual(things(value).count, 2)
        // Joined by the command line: no refusal, and what each step allows does not move.
        night.group = group
        XCTAssertNil(value.save(night))
        XCTAssertEqual(value.lists.map(\.sites.count).sorted(), [1, 2])
        let all = things(value), one = try XCTUnwrap(all.first)
        XCTAssertEqual(all.count, 1); XCTAssertEqual(one.title, "Soir et Nuit"); XCTAssertEqual(one.steps.map { $0[0].name }, ["Soir", "Nuit"])
        XCTAssertEqual(one.limits, "21:30–23:00 : 2 autorisés, le reste fermé · 23:00–08:00 : 1 autorisé, le reste fermé")
        XCTAssertFalse(one.canJoin); XCTAssertNil(one.editable, "each step has its own editor"); XCTAssertEqual(one.rules.count, 2)
        XCTAssertEqual(BlocageThings.cards(value.lists).count, 2)
        // A change of one step stays in it.
        var next = try XCTUnwrap(value.list(evening.id)); next.sites.append(BlockSiteRule(pattern: "podcast.example")); next.name = "Soirée"
        XCTAssertTrue(BlockListGroup.carried(next, lists: value.lists).isEmpty)
    }

    // MARK: CLI

    func testTheCommandLineShowsAndTakesTheFieldWithTheSameRefusals() throws {
        let group = UUID()
        var quota = list("Vidéo", ["video.example"], [range(0, 1_440)], quota: 60), hours = list("Vidéo – heures", ["video.example"], [range(540, 1_080, .locked)])
        quota.group = group; hours.group = group
        let value = blocking([quota, hours])
        func show(_ id: UUID) throws -> [String: Any] {
            let data = try GoalongBlockingConfiguration.handle(GoalongFocusRequest(command: "block-list show", options: ["id": id.uuidString]), controller: value)
            return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        }
        func put(_ list: [String: Any], match: Any?) throws {
            _ = try GoalongBlockingConfiguration.handle(GoalongFocusRequest(command: "block-list put", options: ["--if-match": match as? String ?? "new"],
                                                                             body: JSONSerialization.data(withJSONObject: ["list": list])), controller: value)
        }
        let shown = try show(quota.id)
        var body = try XCTUnwrap(shown["list"] as? [String: Any])
        XCTAssertEqual(body["group"] as? String, group.uuidString)
        // The other list of the rule is locked and runs: its site cannot be taken out through this one.
        body["sites"] = [["pattern": "autre.example"]]
        XCTAssertThrowsError(try put(body, match: shown["fingerprint"])) { XCTAssertEqual($0 as? GoalongFocusError, .locked) }
        XCTAssertEqual(value.list(hours.id)?.sites.map(\.pattern), ["video.example"])
        body["sites"] = [["pattern": "video.example"], ["pattern": "clips.example"]]
        XCTAssertNoThrow(try put(body, match: shown["fingerprint"]))
        XCTAssertEqual(value.list(hours.id)?.sites.map(\.pattern).sorted(), ["clips.example", "video.example"])
        body["group"] = "pas un identifiant"
        XCTAssertThrowsError(try put(body, match: try show(quota.id)["fingerprint"])) { XCTAssertEqual($0 as? GoalongFocusError, .invalidArgument) }
        body["group"] = NSNull()
        XCTAssertNoThrow(try put(body, match: try show(quota.id)["fingerprint"])); XCTAssertNil(value.list(quota.id)?.group)
    }

    // MARK: Windows

    func testThePageOffersToJoinAndTheEditorShowsEveryLimit() throws {
        GoalongNewInterface.currentOverride = true
        defer { GoalongNewInterface.currentOverride = nil }
        let quota = list("Vidéo", ["video.example"], [range(0, 1_440, .password)], quota: 60), hours = list("Vidéo – travail", ["video.example"], [range(360, 1_080, .password)])
        let value = blocking([quota, hours])
        let page = BlocageAX.read(BlocagePageNew(blocking: value, braise: nil, focus: nil, now: now), width: 1_000)
        XCTAssertTrue(page.contains("blocage-join-0"))
        let thing = try XCTUnwrap(things(value).first)
        let sheet = BlocageAX.read(BlocageLimitsSheet(blocking: value, thing: thing, now: now, openFold: .stop) {}, width: 520)
        for id in ["blocage-limits-quota", "blocage-limits-hours-0", "blocage-limits-add-hours", "blocage-limits-stop-password", "blocage-limits-save", "blocage-limits-delete"] {
            XCTAssertTrue(sheet.contains(id), id)
        }
        XCTAssertNil(thing.join(value))
        XCTAssertFalse(BlocageAX.read(BlocagePageNew(blocking: value, braise: nil, focus: nil, now: now), width: 1_000).contains("blocage-join-0"))
        let new = BlocageAX.read(BlocageLimitsSheet(blocking: value, thing: nil, now: now) {}, width: 520)
        XCTAssertTrue(new.contains("blocage-limits-what")); XCTAssertTrue(new.contains("blocage-limits-other"))
        // The two lists are one thing: the only choice is made, and its limits show (parcours du 2026-12-30, D36).
        XCTAssertFalse(new.contains("Choisis une liste.")); XCTAssertTrue(new.contains("blocage-limits-known"))
        let several = blocking([list("Jeux", ["jeux.example"]), list("Vidéo", ["video.example"])])
        XCTAssertTrue(BlocageAX.read(BlocageLimitsSheet(blocking: several, thing: nil, now: now) {}, width: 520).contains("Choisis une liste."))
    }
}
#endif
