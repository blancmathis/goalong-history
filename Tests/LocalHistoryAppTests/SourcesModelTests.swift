#if os(macOS)
import AgentActivity
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// T-portage C4: what « Sources » says of each source, and that a tile never turns one on by itself.
@MainActor final class SourcesModelTests: XCTestCase {
    private var root: URL!
    private var consents: GoalongCapabilityConsentStore!
    private let backend = GoalongFakeCalendarBackend()

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("sources-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        consents = GoalongCapabilityConsentStore(fileURL: root.appendingPathComponent("consents.json"))
        backend.setPermissions(events: .noData, reminders: .noData)
        GoalongCalendarBackends.install(backend)
    }
    override func tearDown() async throws { GoalongCalendarBackends.install(nil); consents = nil; try? FileManager.default.removeItem(at: root) }

    private func page() -> SourcesModel { SourcesModel(consents: consents, root: root, clock: { Date(timeIntervalSince1970: 1_792_741_260) }) }

    // MARK: States

    func testTheCountIsInGoodFrench() {
        var facts = SourceFacts(recordsMac: false)
        XCTAssertEqual(facts.count(), "Aucune connectée")
        XCTAssertEqual(facts.count(macIsStopped: true), "Aucune connectée", "Switched off is a choice, not a stop")
        facts.recordsMac = true
        XCTAssertEqual(facts.count(), "1 connectée")
        XCTAssertEqual(facts.count(macIsStopped: true), "1 connectée, à l’arrêt")
        facts.devices = 1; facts.enabled = [.calendar, .conversations]; facts.lastHealthDay = "2026-10-20"
        XCTAssertEqual(facts.count(), "5 connectées")
        facts.calendar = .permissionDenied
        XCTAssertEqual(facts.count(), "5 connectées, dont 1 à l’arrêt")
        XCTAssertEqual(facts.count(macIsStopped: true), "5 connectées, dont 2 à l’arrêt", "The Mac without its access counts too")
    }

    func testEachSourceIsReadyConnectedOrStopped() {
        var facts = SourceFacts()
        XCTAssertEqual(facts.ready, SourceKind.allCases); XCTAssertTrue(facts.linked.isEmpty)
        facts.lastHealthDay = "2026-10-20"
        XCTAssertEqual(facts.linked, [.health], "Santé is linked by its file, without a choice")
        facts.enabled = [.screenTime, .conversations, .projects]
        XCTAssertEqual(facts.state(.screenTime), .connected, "not checked yet: nothing is said to be broken")
        facts.access = [.screenTime: .fullDiskAccess, .conversations: .unavailable("Un dossier est introuvable"), .projects: .ready]
        guard case .stopped(let screen) = facts.state(.screenTime), case .stopped(let talk) = facts.state(.conversations) else { return XCTFail("stopped") }
        XCTAssertEqual(screen.repair, .access(.fullDiskAccess)); XCTAssertEqual(screen.action, "Ouvrir Réglages Système…")
        XCTAssertEqual(talk.repair, .folders)
        XCTAssertEqual(facts.state(.projects), .connected); XCTAssertEqual(facts.stopped, 2)
        facts.isPaused = true
        XCTAssertEqual(facts.stopped, 0, "suspended is not broken")
    }

    /// « Voir le temps d’écran » never leads to a page that only says how to give the access.
    func testTheLineOfScreenTimeSaysWhereItLeads() {
        func way(_ status: SourceAccessStatus) -> String? {
            let facts = SourceFacts(enabled: [.screenTime], access: [.screenTime: status])
            guard case .stopped(let stop) = facts.state(.screenTime) else { return SourceSheet.way(.screenTime, stop: nil) }
            return SourceSheet.way(.screenTime, stop: stop)
        }
        XCTAssertEqual(way(.ready), "Voir le temps d’écran")
        XCTAssertEqual(way(.fullDiskAccess), "Comment donner l’accès")
        XCTAssertEqual(way(.screenTimeSetup), "Comment l’allumer")
        XCTAssertNil(way(.unavailable("Illisible")), "« Réessayer » is the one thing to do")
    }

    func testTheAgendaSaysWhatMacOSAnswered() {
        var facts = SourceFacts(enabled: [.calendar])
        XCTAssertEqual(facts.state(.calendar), .connected)
        facts.calendar = .noData
        guard case .stopped(let asked) = facts.state(.calendar) else { return XCTFail("stopped") }
        XCTAssertEqual(asked.repair, .askCalendar)
        facts.calendar = .permissionDenied
        guard case .stopped(let refused) = facts.state(.calendar) else { return XCTFail("stopped") }
        XCTAssertEqual(refused.repair, .calendarSettings, "macOS asks once: only System Settings can change a refusal")
        facts.enabled = []
        XCTAssertEqual(facts.state(.calendar), .off)
    }

    func testRefusedRemindersAreSaidAndTheAgendaStaysConnected() {
        var facts = SourceFacts(enabled: [.calendar])
        XCTAssertNil(facts.remindersNotice)
        facts.reminders = .permissionDenied
        XCTAssertEqual(facts.remindersNotice?.repair, .remindersSettings); XCTAssertEqual(facts.remindersNotice?.cause, "macOS refuse les rappels")
        XCTAssertEqual(facts.state(.calendar), .connected, "the agenda is read"); XCTAssertEqual(facts.stopped, 0)
        facts.calendar = .permissionDenied
        XCTAssertNil(facts.remindersNotice, "one notice is enough: the agenda is stopped")
        facts.calendar = .ready; facts.enabled = []
        XCTAssertNil(facts.remindersNotice)
    }

    // MARK: The week

    func testTheWeekCountsMeetingsWithPeopleOnly() {
        func event(_ people: Int, allDay: Bool = false) -> GoalongCalendarEvent {
            GoalongCalendarEvent(id: UUID().uuidString, start: Date(timeIntervalSince1970: 0), end: Date(timeIntervalSince1970: 3_600), allDay: allDay,
                                 availability: 0, title: "x", calendarName: "y", attendeeCount: people)
        }
        XCTAssertEqual(SourceWeek.meetings([event(0), event(3), event(1, allDay: true), event(1)]), 2)
        XCTAssertEqual(SourceWeek(meetings: 2, slots: 1).text(.calendar), "2 réunions · 1 créneau")
        XCTAssertEqual(SourceWeek(meetings: 0, slots: 0).text(.calendar), "Rien cette semaine")
        XCTAssertNil(SourceWeek().text(.calendar), "not read: nothing is said")
    }

    func testTheWeekNeverInventsANumber() {
        XCTAssertEqual(SourceWeek(sleep: [7 * 3_600, 7.4 * 3_600]).text(.health), "\(BlockingFormat.duration(minutes: 432)) de sommeil par nuit")
        XCTAssertNil(SourceWeek().text(.health)); XCTAssertNil(SourceWeek().text(.screenTime)); XCTAssertNil(SourceWeek().text(.conversations))
        let week = SourceWeek(conversations: [.codex: 1, .claudeCode: 10, .cursor: 0])
        XCTAssertEqual(week.text(.conversations), "11 conversations"); XCTAssertEqual(week.tools.map(\.provider), [.claudeCode, .codex])
        XCTAssertEqual(SourceWeek(conversations: [.codex: 1]).text(.conversations), "1 conversation")
    }

    // MARK: Connect and disconnect

    func testAConnectionWaitsForTheAccessAndCancellingChangesNothing() {
        let page = page()
        var answer: ((SourceAccessStatus) -> Void)?, connected = 0, needed: [SourceAccessStatus] = []
        let check: SourceAccessService.Check = { _, done in answer = done }
        page.connect(.screenTime, check: check, needsAccess: { needed.append($0) }, done: { connected += 1 })
        XCTAssertEqual(page.connecting, .screenTime); XCTAssertFalse(consents.isEnabled(.appleScreenTime))
        page.cancelConnect()
        answer?(.ready)
        XCTAssertFalse(consents.isEnabled(.appleScreenTime), "the sheet was closed: a late answer turns nothing on"); XCTAssertEqual(connected, 0)

        page.connect(.screenTime, check: check, needsAccess: { needed.append($0) }, done: { connected += 1 })
        answer?(.fullDiskAccess)
        XCTAssertEqual(needed, [.fullDiskAccess]); XCTAssertFalse(consents.isEnabled(.appleScreenTime)); XCTAssertNil(page.connecting)

        page.connect(.screenTime, check: check, needsAccess: { needed.append($0) }, done: { connected += 1 })
        answer?(.ready)
        XCTAssertTrue(consents.isEnabled(.appleScreenTime)); XCTAssertEqual(connected, 1); XCTAssertEqual(page.facts.state(.screenTime), .connected)
    }

    func testRemovingASourceErasesNothing() throws {
        let kept = root.appendingPathComponent("health", isDirectory: true)
        try FileManager.default.createDirectory(at: kept, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: kept.appendingPathComponent("2026-10-20.json"))
        consents.set(.aiConversations, enabled: true, surface: .settings)
        let page = page()
        XCTAssertEqual(page.facts.state(.conversations), .connected)
        XCTAssertTrue(page.disconnect(.conversations))
        XCTAssertFalse(consents.isEnabled(.aiConversations)); XCTAssertEqual(page.facts.state(.conversations), .off)
        XCTAssertEqual(page.removed, .conversations, "« Annuler » is offered")
        page.connect(.conversations, check: { _, answer in answer(.ready) }, needsAccess: { _ in XCTFail("the access is there") }, done: {})
        XCTAssertTrue(consents.isEnabled(.aiConversations), "One click puts it back"); XCTAssertNil(page.removed)
        XCTAssertTrue(page.disconnect(.conversations)); page.forgetRemoved(); XCTAssertNil(page.removed)
        XCTAssertFalse(page.disconnect(.health), "Santé has no choice to turn off; its days leave only by the import's own bin")
        XCTAssertTrue(FileManager.default.fileExists(atPath: kept.appendingPathComponent("2026-10-20.json").path))
    }

    func testOpeningThePageAsksMacOSNothing() {
        consents.set(.calendar, enabled: true, surface: .settings)
        let page = page()
        page.refreshChoices(devices: 2)
        XCTAssertEqual(page.facts.devices, 2)
        XCTAssertTrue(backend.requests.isEmpty, "a permission is asked only after « Connecter »")
    }

    func testTheIconsAreReadToTheirEnd() {
        for path in [SourceIcons.laptop, SourceIcons.phone, SourceIcons.web, SourceIcons.branch, HomeIcons.sources] {
            let box = path.boundingRect
            XCTAssertTrue(CGRect(x: 0, y: 0, width: 24, height: 24).contains(box), "\(box)"); XCTAssertGreaterThan(box.height, 13)
        }
    }
}
#endif
