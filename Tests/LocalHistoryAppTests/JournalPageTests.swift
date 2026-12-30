#if os(macOS)
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// T-portage J1a: « Journal » and its two tabs in the new interface; the old interface keeps its names and pages.
@MainActor final class JournalPageTests: XCTestCase {
    private typealias Segment = GoalongLocalAnalytics.Segment
    override func tearDown() { GoalongNewInterface.currentOverride = nil; super.tearDown() }

    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian); value.timeZone = .current; value.firstWeekday = 2; return value
    }
    private var midnight: Date { calendar.date(from: DateComponents(year: 2026, month: 7, day: 17))! }
    private func segment(_ from: Double, _ to: Double, _ kind: GoalongLocalAnalytics.Kind, app: String = "Figma", host: String? = nil,
                         key: String? = nil, task: String? = nil) -> Segment {
        Segment(start: midnight.addingTimeInterval(from * 60), end: midnight.addingTimeInterval(to * 60), kind: kind, application: app,
                bundleIdentifier: "fixture." + app, host: host, contextKey: key, task: task)
    }
    private func day(_ segments: [Segment], origin: GoalongDayOrigin = .journal) -> JournalDay {
        JournalDay(.init(date: midnight, end: midnight.addingTimeInterval(86_400), state: .ready, segments: segments, eventCount: 3,
                         classifierVersions: [], origin: origin))
    }

    func testNoPageIsCalledActiviteOrHistoriqueInTheNewInterface() {
        GoalongNewInterface.currentOverride = true
        let names = DashboardSection.allCases.flatMap { [$0.title, $0.simpleTitle] }
        XCTAssertFalse(names.contains("Activité")); XCTAssertFalse(names.contains("Historique"))
        XCTAssertEqual(DashboardSection.history.simpleTitle, "Journal")
        XCTAssertEqual(DashboardSection.overview.simpleTitle, "Tendances")
        XCTAssertEqual(GoalongPageName.returnToActivity, "Retour aux tendances")
        XCTAssertFalse(GoalongDeveloperSettings.activeText.contains("Activité"))
        GoalongNewInterface.currentOverride = false
        XCTAssertEqual(DashboardSection.history.simpleTitle, "Historique"); XCTAssertEqual(DashboardSection.overview.title, "Activité")
        XCTAssertEqual(DashboardSection.chatGPTRecap.simpleTitle, "Activité"); XCTAssertEqual(GoalongPageName.returnToActivity, "Retour à l’activité")
        XCTAssertEqual(GoalongDeveloperSettings.activeText, "Mode développeur actif : l’aperçu est dans Activité.")
    }

    func testBothTabsBelongToJournal() {
        XCTAssertEqual(JournalTab.allCases.map(\.title), ["Jour", "Tendances"])
        XCTAssertEqual(JournalTab.allCases.map(\.section), [.history, .overview])
        for tab in JournalTab.allCases {
            XCTAssertEqual(DashboardSection.homeMenuSelection(selected: tab.section, highlighted: tab.section), .history)
        }
        XCTAssertEqual(DashboardSection.history.shortcutKey(newInterface: true), "2")
        XCTAssertEqual(DashboardSection.overview.shortcutKey(newInterface: true), "5")
    }

    /// The journal says a stopped recording itself: the window does not say it a second time.
    func testTheStorageAlertIsSaidOnce() {
        for on in [false, true] {
            GoalongNewInterface.currentOverride = on
            XCTAssertEqual(GoalongAttentionBanner.pagesWithRecordingNotice.contains(.history), on)
        }
    }

    func testTotalsAreTheDaysOwnAndSkipWhatIsAbsent() {
        let value = day([segment(540, 600, .work, task: "Atlas"), segment(600, 610, .other, app: "Discord"), segment(610, 640, .work, task: "Atlas")])
        XCTAssertEqual(value.totals.map(\.kind), [.work, .other])
        XCTAssertEqual(value.totals.reduce(0) { $0 + $1.seconds }, value.blocks.activeSeconds, accuracy: 0.001)
        XCTAssertTrue(value.hasDetail); XCTAssertFalse(day([], origin: .summary).hasDetail)
    }

    func testARowIsNamedByItsTaskThenItsSiteThenItsApplication() throws {
        let blocks = day([segment(540, 560, .work, task: "Atlas"), segment(560, 580, .unclassified, app: "Safari", host: "exemple.fr"),
                          segment(580, 600, .other, app: "Discord"), segment(600, 601, .other, app: "A"), segment(601, 602, .other, app: "B")]).blocks.blocks
        XCTAssertEqual(blocks.map(JournalText.title), ["Atlas", "exemple.fr", "Discord", "Divers"])
        XCTAssertEqual(blocks.map(JournalText.isOnePlace), [false, true, true, false])
        XCTAssertEqual(blocks.map { JournalText.kind($0.kind) }, ["Travail", "À classer", "Hors travail", "Hors travail"])
    }

    func testDetoursAreCountedAndNamedForWhatTheyAre() {
        func detours(_ kind: GoalongLocalAnalytics.Kind) -> [GoalongDayBlocks.Place] {
            day([segment(540, 560, .work, task: "Atlas"), segment(560, 561, kind, app: "Discord"), segment(561, 580, .work, task: "Atlas"),
                 segment(580, 582, kind, app: "Discord"), segment(582, 600, .work, task: "Atlas")]).blocks.blocks[0].interruptions
        }
        XCTAssertEqual(detours(.other).map(JournalText.detour), ["Discord ×2 · \(DashboardFormatters.duration(seconds: 180))"])
        XCTAssertEqual(JournalText.detours(detours(.other)), "Interruptions")
        XCTAssertEqual(JournalText.detours(detours(.unclassified)), "Autre temps", "Nobody said this time was a distraction")
    }

    func testAWindowTitleThatRepeatsTheNameIsNotShown() {
        XCTAssertNil(JournalText.windowTitle("figma ", besides: "Figma")); XCTAssertNil(JournalText.windowTitle("", besides: "Figma"))
        XCTAssertEqual(JournalText.windowTitle("Accueil v3", besides: "Figma"), "Accueil v3")
    }

    func testTheSearchReadsTheDayOnly() {
        let rows = day([segment(540, 560, .work, key: "k", task: "Atlas"), segment(560, 580, .unclassified, app: "Safari", host: "exemple.fr")]).blocks.rows
        func found(_ query: String) -> Int { rows.filter { JournalText.matches($0, query, titles: ["k": "Écran d’accueil"]) }.count }
        XCTAssertEqual(found("atlas"), 1); XCTAssertEqual(found("figma"), 1); XCTAssertEqual(found("exemple"), 1)
        XCTAssertEqual(found("ecran"), 1, "Window titles, without accents"); XCTAssertEqual(found("spotify"), 0); XCTAssertEqual(found(" "), 2)
    }

    func testTheSearchShowsAndCountsOnlyWhatMatches() throws {
        let day = day([segment(540, 560, .work, key: "k", task: "Atlas"), segment(560, 562, .other, app: "Discord", key: "d"), segment(562, 580, .work, key: "l", task: "Atlas")])
        let row = try XCTUnwrap(day.blocks.rows.first), titles = ["k": "Accueil", "l": "Bouton"]
        XCTAssertEqual(JournalText.found(row, "bouton", titles: titles)?.block?.seconds, 18 * 60)
        XCTAssertEqual(JournalText.found(row, "discord", titles: titles)?.block?.places.map(\.application), ["Discord"], "The detour, not the hour around it")
        XCTAssertEqual(JournalText.found(row, "", titles: titles), row); XCTAssertNil(JournalText.found(row, "spotify", titles: titles))
    }

    func testAWindowTitleLosesWhatTheBrowserAddsToIt() {
        func clean(_ title: String, _ application: String? = "Google Chrome", _ host: String? = "exemple.fr") -> String { JournalWindowTitle.clean(title, application: application, host: host) }
        XCTAssertEqual(clean("Atlas – Tableau - High memory usage - 1.2 GB - Google Chrome – Perso"), "Atlas – Tableau")
        XCTAssertEqual(clean("Atlas - Google Chrome"), "Atlas"); XCTAssertEqual(clean("Atlas — Mozilla Firefox", "Firefox"), "Atlas")
        XCTAssertEqual(clean("Google Chrome"), "", "A title that only names the browser says nothing")
        XCTAssertNil(JournalText.windowTitle("Google Chrome", besides: "exemple.fr", application: "Google Chrome", host: "exemple.fr"))
        XCTAssertEqual(clean("Régler Google Chrome pour lire"), "Régler Google Chrome pour lire")
        XCTAssertEqual(clean("Notes - Safari", "Notes", nil), "Notes - Safari", "Only a browser adds its name")
    }

    func testTheInnerPageOfABrowserIsNotASite() {
        XCTAssertEqual(JournalText.name(application: "Google Chrome", host: "newtab"), "Nouvel onglet")
        XCTAssertEqual(JournalText.name(application: "Google Chrome", host: "newtab.fr"), "newtab.fr")
    }

    /// Without Accessibility the applications are still recorded: only what is really missing is said.
    func testAMissingAccessSaysWhatIsMissing() {
        XCTAssertNil(JournalText.ongoing(.permissions, journalStopped: false)); XCTAssertEqual(JournalText.ongoing(.permissions, journalStopped: true), .off)
        XCTAssertEqual(JournalText.ongoing(.paused, journalStopped: false), .paused); XCTAssertEqual(JournalText.ongoing(.off, journalStopped: false), .off)
        XCTAssertNil(JournalText.ongoing(.input, journalStopped: false)); XCTAssertNil(JournalText.ongoing(nil, journalStopped: false))
        func runtime(_ granted: Bool) -> RuntimePresentation {
            RuntimePresentation(state: .permissionsMissing, accessibilityGranted: granted, inputMonitoringGranted: false, eventTapRunning: false,
                                verificationEnabled: false, verificationServer: nil, captureHealth: nil)
        }
        XCTAssertTrue(JournalText.missesTitles(runtime(false))); XCTAssertFalse(JournalText.missesTitles(runtime(true)))
        XCTAssertEqual(JournalText.missingAccess(titles: true).title, "Les titres et les sites ne sont plus notés")
        XCTAssertTrue(JournalText.missingAccess(titles: true).text.contains("Tes apps et leur temps sont encore notés"))
    }

    func testHoursOfTheBandNeverTouch() {
        for (hours, width) in [(10.2, 848.0), (10.2, 700), (17, 700), (24, 640), (1, 640), (3.02, 1_000)] {
            let start = midnight.addingTimeInterval(7 * 3_600), end = start.addingTimeInterval(hours * 3_600)
            let marks = JournalBand.marks(start: start, end: end, width: width, calendar: calendar)
            XCTAssertEqual(marks.first?.x, 0)
            for (a, b) in zip(marks, marks.dropFirst()) { XCTAssertGreaterThanOrEqual(b.x - a.x, 52) }
            XCTAssertLessThanOrEqual(marks.last?.x ?? 0, max(0, width - 62), "The last hour keeps its place")
        }
    }

    func testTheCalendarIsTheRealMonth() {
        let july = calendar.date(from: DateComponents(year: 2026, month: 7, day: 1))!
        let cells = JournalCalendar.cells(month: july, calendar: calendar)
        XCTAssertEqual(cells.prefix { $0 == nil }.count, 2, "1 July 2026 is a Wednesday")
        XCTAssertEqual(cells.compactMap { $0 }.count, 31)
    }
}
#endif
