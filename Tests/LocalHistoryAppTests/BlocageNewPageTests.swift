#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// T-portage C1: « Blocage » of the new interface, its sheets, and what moved to Réglages › Travail et concentration.
@MainActor final class BlocageNewPageTests: XCTestCase {
    private var paris: Calendar {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "Europe/Paris")!; return calendar
    }
    /// Wednesday 2026-11-04, 10:00 in Paris.
    private let now = ISO8601DateFormatter().date(from: "2026-11-04T09:00:00Z")!

    override func setUp() async throws {
        await MainActor.run { GoalongNewInterface.currentOverride = true }
        addTeardownBlock { @MainActor in GoalongNewInterface.currentOverride = nil }
    }

    private func blocking(_ lists: [BlockList], usage: BlockDayUsage? = nil, password: Bool = false) -> BlockingController {
        let now = now
        var document = BlockingDocument(lists: lists)
        if let usage { document.usage = usage }
        if password { document.passwordLock = BlockPasswordLock.make("essai-fixe", at: now) }
        let value = BlockingController(document: document, clock: { now }, calendar: paris, continuous: { now.timeIntervalSince1970 }, runningApps: { [] })
        addTeardownBlock { @MainActor in value.shutdown() }
        return value
    }
    private func range(_ start: Int, _ end: Int, _ lock: BlockLock? = nil, days: Set<Int> = Set(1...5)) -> BlockProgramRange {
        BlockProgramRange(weekdays: days, startMinute: start * 60, endMinute: end * 60, lock: lock)
    }
    private func list(_ name: String, _ ranges: [BlockProgramRange] = []) -> BlockList {
        BlockList(name: name, sites: [BlockSiteRule(pattern: "\(name.lowercased()).example")], program: BlockProgram(ranges: ranges))
    }
    private func rules(_ blocking: BlockingController) -> [BlockRule] {
        BlockRules.current(blocking: blocking, braise: nil, now: now, calendar: paris)
    }
    private func apply(_ edits: BlocageListEdits, to rule: BlockRule, _ blocking: BlockingController, stop: Bool = false) -> String? {
        let draft = BlockRuleDraft(rule)
        let writes = edits.merged(into: BlockRulePlan.writes(draft, replacing: rule, lists: blocking.lists, red: nil), lists: blocking.lists, selected: draft.listIDs)
        return BlockRulePlan.apply(writes, blocking: blocking, braise: nil, now: now, confirmStop: { _ in stop }, confirmProfileStop: { _, _ in stop }, askPassword: { _ in nil })
    }

    // MARK: The sentence

    func testEachKindOfRuleIsOneSentence() throws {
        var limited = list("Actus", [range(0, 24, .typing, days: Set(1...7))]); limited.quotaMinutesPerDay = 30
        var slow = list("Achats", [range(10, 22, days: [6, 7])]); slow.action = .slowDown; slow.slowDownSeconds = 15
        var only = list("Travail", [range(9, 12)]); only.mode = .allowOnly
        let lists = blocking([list("Jeux", [range(9, 18)]), list("Vidéo", [range(9, 18)]), limited, slow, only])
        let said = Set(rules(lists).map { BlocageWords.phrase($0, lists: lists.lists).replacingOccurrences(of: "\u{00a0}", with: " ") })
        XCTAssertEqual(said, ["Bloquer Jeux et Vidéo, lun.–ven., 09:00–18:00", "Limiter Actus à 30 min/jour, tout le temps",
                              "Ralentir Achats de 15 s, sam., dim., 10:00–22:00", "Autoriser seulement Travail, lun.–ven., 09:00–12:00"])
        XCTAssertEqual(BlocageWords.weekdays([2, 4]), "mar., jeu.")
    }

    func testTheStateSaysTheEndTheLimitOrTheNextStart() throws {
        var limited = list("Actus", [range(9, 18)]); limited.quotaMinutesPerDay = 30
        var usage = BlockDayUsage(day: BlockingController.dayKey(now)); usage.quotaSecondsUsed[limited.id] = 12 * 60
        let lists = blocking([list("Jeux", [range(9, 12)]), limited, list("Vidéo", [range(21, 23)])], usage: usage)
        func state(_ name: String) throws -> String {
            let rule = try XCTUnwrap(rules(lists).first { $0.lists.contains { $0.name == name } })
            return BlocageWords.state(rule, active: lists.activeBlocks, lists: lists.lists, now: now)
        }
        XCTAssertEqual(try state("Jeux"), "jusqu’à 12:00")
        XCTAssertEqual(try state("Actus"), "Encore 18 min aujourd’hui")
        XCTAssertEqual(try state("Vidéo"), "Commence aujourd’hui à 21:00")
    }

    func testARuleAtRestSaysWhenItComesBack() throws {
        func at(_ days: Int, _ hour: Int) throws -> Date {
            try XCTUnwrap(Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: XCTUnwrap(Calendar.current.date(byAdding: .day, value: days, to: now))))
        }
        let soon = try at(0, 21), later = try at(1, 10)
        XCTAssertEqual(BlocageWords.comesBack(.next(soon), now: now), "ce soir à \(GoalongUIFormat.time(soon))")
        XCTAssertEqual(BlocageWords.comesBack(.next(later), now: now), "demain à \(GoalongUIFormat.time(later))")
        XCTAssertEqual(BlocageWords.comesBack(.idle, now: now), "Éteinte"); XCTAssertEqual(BlocageWords.comesBack(.paused, now: now), "Éteinte")
        XCTAssertNil(BlocageWords.comesBack(.running(until: soon), now: now)); XCTAssertNil(BlocageWords.comesBack(.stopped(until: soon), now: now))
    }

    // MARK: The stop of each level

    func testEachLevelKeepsItsProof() throws {
        let cases: [(BlockLock, String, BlockRuleSwitch)] = [(.free, "Libre", .on(stop: .free)), (.typing, "Strict", .on(stop: .typing)),
                                                            (.password, "Mot de passe", .on(stop: .password)), (.locked, "Verrouillé", .hidden)]
        for (lock, word, stop) in cases {
            let lists = blocking([list("Jeux", [range(9, 12, lock)])], password: true)
            let rule = try XCTUnwrap(rules(lists).first)
            XCTAssertEqual(BlocageWords.level(rule.lock), word)
            XCTAssertEqual(BlockRuleSwitch.of(rule, canVerifyPassword: true), stop, word)
        }
        XCTAssertEqual(BlocageWords.level(.password, passwordName: "Soirée"), "Soirée")
        // Its password is gone: nothing can stop it before its end, and the page says so.
        let orphan = try XCTUnwrap(rules(blocking([list("Jeux", [range(9, 12, .password)])])).first)
        XCTAssertEqual(BlocageWords.level(orphan.lock), "Verrouillé"); XCTAssertEqual(BlockRuleSwitch.of(orphan, canVerifyPassword: true), .hidden)
    }

    func testARunningLockedRuleIsOnlyRead() throws {
        let lists = blocking([list("Jeux", [range(9, 12, .locked)]), list("Vidéo", [range(21, 23, .locked)])])
        let found = rules(lists)
        let running = try XCTUnwrap(found.first(where: \.runsNow)), armed = try XCTUnwrap(found.first { !$0.runsNow })
        func ids(_ rule: BlockRule) -> Set<String> {
            visible(BlockRuleEditor(subject: .rule(rule), blocking: lists, braise: nil, focus: nil, now: now, sessionDraft: FocusComposerDraft(), onClose: {}), width: BlockRuleEditor.sheetWidth)
        }
        let locked = ids(running)
        XCTAssertTrue(locked.contains("block-rule-close"))
        for id in ["block-rule-save", "block-rule-delete", "block-rule-turn-off"] { XCTAssertFalse(locked.contains(id), id) }
        XCTAssertTrue(ids(armed).contains("block-rule-save"))
    }

    // MARK: The action belongs to the list

    func testTheActionIsWrittenOnTheListAndItsOtherRulesAreCounted() throws {
        let lists = blocking([list("Jeux", [range(14, 18), range(21, 23)])])
        let rule = try XCTUnwrap(rules(lists).first)
        XCTAssertNil(apply(BlocageListEdits(action: .limit, quota: 45), to: rule, lists))
        XCTAssertEqual(lists.lists[0].quotaMinutesPerDay, 45)
        XCTAssertEqual(lists.lists[0].program.ranges.count, 2, "the rules stay")
        XCTAssertNil(apply(BlocageListEdits(action: .slowDown, wait: 5), to: try XCTUnwrap(rules(lists).first), lists))
        XCTAssertEqual(lists.lists[0].effectiveAction, .slowDown); XCTAssertNil(lists.lists[0].quotaMinutesPerDay)
        XCTAssertEqual(BlocageListEdits().changed(lists.lists, selected: [lists.lists[0].id]), [], "no edit, no write")
    }

    func testAProtectedListRefusesAWeakerActionWithoutItsProof() throws {
        for lock in [BlockLock.locked, .typing] {
            let lists = blocking([list("Jeux", [range(9, 12, lock)])]), before = lists.lists
            let rule = try XCTUnwrap(rules(lists).first)
            for edits in [BlocageListEdits(action: .slowDown, wait: 5), BlocageListEdits(action: .limit, quota: 60)] {
                XCTAssertNotNil(apply(edits, to: rule, lists), "\(lock)")
                XCTAssertEqual(lists.lists, before, "\(lock): nothing is written")
            }
        }
        // Even with every proof given, a running « Verrouillé » refuses.
        let lists = blocking([list("Jeux", [range(9, 12, .locked)])]), before = lists.lists
        XCTAssertNotNil(apply(BlocageListEdits(action: .slowDown, wait: 5), to: try XCTUnwrap(rules(lists).first), lists, stop: true))
        XCTAssertEqual(lists.lists, before)
    }

    // MARK: The page

    func testThePageShowsRulesAndListsOnly() {
        let lists = blocking([list("Jeux", [range(9, 12, .locked)]), list("Vidéo")])
        let page = visible(BlocagePageNew(blocking: lists, braise: nil, focus: nil, now: now), width: 1_000)
        for id in ["blocages-new-rule", "blocking-new-list", "blocages-rule-0", "blocking-list-Jeux", "blocking-list-Vidéo"] { XCTAssertTrue(page.contains(id), id) }
        XCTAssertFalse(page.contains { $0.contains("Garde-fous") || $0.contains("Protection") })
    }

    func testModuleOffKeepsThePageAndItsButtons() {
        let page = visible(BlocagePageNew(blocking: nil, braise: nil, focus: nil, now: now), width: 1_000)
        for id in ["blocages-new-rule", "blocking-new-list", "module-enable-blocking"] { XCTAssertTrue(page.contains(id), id) }
    }

    func testANewRuleOpensOnTheFirstListAndSavesNothingByItself() {
        let lists = blocking([list("Jeux"), list("Vidéo")]), before = lists.lists
        let sheet = visible(BlockRuleEditor(subject: .new, blocking: lists, braise: nil, focus: nil, now: now, sessionDraft: FocusComposerDraft(), onClose: {}),
                            width: BlockRuleEditor.sheetWidth)
        XCTAssertFalse(sheet.contains("block-rule-hint"), "nothing is missing: 9:00–18:00 on the first list")
        XCTAssertEqual(lists.lists, before)
        XCTAssertTrue(visible(BlockRuleEditor(subject: .new, blocking: blocking([]), braise: nil, focus: nil, now: now, sessionDraft: FocusComposerDraft(), onClose: {}),
                              width: BlockRuleEditor.sheetWidth).contains("block-rule-hint"))
    }

    // MARK: Nothing without an entry

    func testEveryPartThatLeftThePageIsFoundInTheSearch() {
        let ids = Set(SettingsSearchIndex.entries.map(\.id))
        for part in SettingsWorkPart.allCases where part != .jev && part != .review { XCTAssertTrue(ids.contains("work-\(part.rawValue)"), part.rawValue) }
        XCTAssertTrue(ids.contains("jev") || ids.contains("work-jev"))
        XCTAssertTrue(ids.contains("work-review") || SettingsSearchIndex.entries.contains { $0.id == "work-past" && $0.words.contains("bilan") })
        GoalongNewInterface.currentOverride = false
        XCTAssertFalse(SettingsSearchIndex.entries.contains { $0.id.hasPrefix("work-") }, "the old interface keeps its index")
    }

    func testTheOldAddressesOpenTheFoldInTheNewInterfaceOnly() throws {
        func model(on: Bool) throws -> DashboardViewModel {
            let ctx = GalleryContext()
            addTeardownBlock { @MainActor in ctx.finish(); ctx.defaults.removePersistentDomain(forName: ctx.suiteName) }
            ctx.defaults.set(on, forKey: GoalongNewInterface.key)
            return try GalleryFixtures.dashboardModel(ctx)
        }
        for (section, part) in [(DashboardSection.monitoring, SettingsWorkPart.jev), (.distractions, .words)] {
            let new = try model(on: true)
            new.selectSection(section)
            XCTAssertEqual(new.navigationStore.selectedSection, .settings, section.rawValue)
            XCTAssertEqual(new.navigationStore.workRequest, SettingsWorkRequest(part: part), section.rawValue)
            let old = try model(on: false)
            old.selectSection(section)
            XCTAssertEqual(old.navigationStore.selectedSection, section)
            XCTAssertNil(old.navigationStore.workRequest)
        }
    }

    // MARK: The list

    func testAListTakesASiteOrAnAppAndNoNonsense() {
        let apps = [BlockAppRule(bundleIdentifier: "com.apple.TV", name: "TV")]
        XCTAssertEqual(BlocageListForm.item("tv", apps: apps), .app(apps[0]))
        if case .site(let host)? = BlocageListForm.item("https://www.youtube.com/", apps: apps) { XCTAssertTrue(host.contains("youtube.com")) } else { XCTFail("a site") }
        XCTAssertNil(BlocageListForm.item("   ", apps: apps))
    }

    // MARK: Rendering

    /// Off screen, no window: every label, title, value and identifier of the accessibility tree.
    private func visible(_ root: some View, width: CGFloat) -> Set<String> {
        let view = NSHostingView(rootView: root.frame(width: width).environment(\.goalongReduceMotion, true).goalongControls())
        view.frame = NSRect(x: 0, y: 0, width: width, height: 1_200)
        view.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        view.layoutSubtreeIfNeeded()
        let enhanced = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let previous = NSApplication.shared.accessibilityAttributeValue(enhanced)
        NSApplication.shared.accessibilitySetValue(true, forAttribute: enhanced)
        defer { NSApplication.shared.accessibilitySetValue(previous ?? false, forAttribute: enhanced) }
        var found = Set<String>(), pending: [Any] = [view], seen = Set<ObjectIdentifier>()
        while let value = pending.popLast(), seen.count < 20_000 {
            guard let object = value as? NSObject, seen.insert(ObjectIdentifier(object)).inserted else { continue }
            for name in ["accessibilityIdentifier", "accessibilityLabel", "accessibilityTitle", "accessibilityValue"] {
                if let text = read(object, name) as? String, !text.isEmpty { found.insert(text) }
            }
            pending.append(contentsOf: read(object, "accessibilityChildren") as? [Any] ?? [])
            if let child = object as? NSView { pending.append(contentsOf: child.subviews) }
        }
        return found
    }
    private func read(_ object: NSObject, _ name: String) -> AnyObject? {
        let selector = NSSelectorFromString(name)
        return object.responds(to: selector) ? object.perform(selector)?.takeUnretainedValue() : nil
    }
}
#endif
