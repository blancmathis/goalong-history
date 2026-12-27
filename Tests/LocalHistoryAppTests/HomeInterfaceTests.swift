#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// T-portage: the setting « Nouvelle interface », its menu and the way to and from Accueil.
@MainActor final class HomeInterfaceTests: XCTestCase {
    private func defaults() -> UserDefaults {
        let name = "goalong-home-interface-" + UUID().uuidString
        let value = UserDefaults(suiteName: name)!
        addTeardownBlock { value.removePersistentDomain(forName: name) }
        return value
    }

    private func model(on: Bool?) throws -> DashboardViewModel {
        let ctx = GalleryContext()
        addTeardownBlock { @MainActor in ctx.finish(); ctx.defaults.removePersistentDomain(forName: ctx.suiteName) }
        if let on { ctx.defaults.set(on, forKey: GoalongNewInterface.key) }
        return try GalleryFixtures.dashboardModel(ctx)
    }

    /// Code outside a view reads the interface here (names, clock, logos).
    private func use(newInterface on: Bool) {
        GoalongNewInterface.currentOverride = on
        addTeardownBlock { GoalongNewInterface.currentOverride = nil }
    }

    // MARK: Names

    func testThePagesTakeTheirNewNamesInTheNewInterfaceOnly() {
        let pages: [DashboardSection] = [.history, .blocking, .ambiance, .braise]
        func said() -> [[String]] {
            [pages.map(\.title), pages.map(\.simpleTitle), [.blocking, .ambiance, .braise].map { (module: GoalongModule) in module.title }]
        }
        use(newInterface: false)
        XCTAssertEqual(said(), [["Historique", "Garde-fous", "Ambiance", "Écran rouge"], ["Historique", "Garde-fous", "Ambiance", "Écran rouge"],
                                ["Garde-fous", "Ambiance", "Écran rouge"]])
        XCTAssertEqual(GoalongPageName.choose("Retour à l’historique", "Retour au Journal"), "Retour à l’historique")
        XCTAssertEqual(GoalongPageName.renamed("Garde-fous › Surveillance"), "Garde-fous › Surveillance")
        XCTAssertTrue(SettingsSearchIndex.entries.contains { $0.path == ["Garde-fous", "Règles"] })
        use(newInterface: true)
        XCTAssertEqual(said(), [["Journal", "Blocage", "Sons", "Écran"], ["Journal", "Blocage", "Sons", "Écran"], ["Blocage", "Sons", "Écran"]])
        XCTAssertEqual(GoalongPageName.renamed("Garde-fous › Surveillance"), "Blocage › Surveillance")
        XCTAssertTrue(SettingsSearchIndex.entries.contains { $0.path == ["Réglages", "Travail et concentration", "Protection"] })
        XCTAssertFalse(SettingsSearchIndex.entries.contains { $0.path.contains("Garde-fous") })
        XCTAssertTrue(DashboardSection.homeMenuGroups(modules: [.ambiance]).flatMap { $0 }.map(\.homeMenuTooltip)
            .allSatisfy { text in !["Historique", "Garde-fous", "Ambiance", "rouge"].contains(where: text.contains) })
    }

    /// No page name is written by hand in a text of the app: it would keep the old name in the new interface.
    func testNoTextWritesTheOldNameOfBlocage() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/LocalHistoryApp")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" && $0.lastPathComponent != "GoalongPageName.swift" }
        XCTAssertGreaterThan(files.count, 100)
        for file in files {
            for (index, line) in try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n").enumerated() {
                let code = line.range(of: "//").map { String(line[..<$0.lowerBound]) } ?? line
                XCTAssertFalse(code.contains("Garde-fous"), "\(file.lastPathComponent):\(index + 1)")
            }
        }
    }

    // MARK: Clock

    func testTheNewInterfaceIsAlwaysTwentyFourHours() {
        GoalongUIFormat.twelveHourOverride = true
        addTeardownBlock { GoalongUIFormat.twelveHourOverride = nil }
        use(newInterface: false)
        XCTAssertEqual(GoalongUIFormat.time(minuteOfDay: 13 * 60), "1:00 PM", "the old interface follows macOS")
        use(newInterface: true)
        XCTAssertEqual(HomeToday.range(13 * 60, 17 * 60 + 15), "13:00 – 17:15")
    }

    // MARK: Pause

    func testResumeNeverPauses() throws {
        let ctx = GalleryContext()
        addTeardownBlock { @MainActor in ctx.finish(); ctx.defaults.removePersistentDomain(forName: ctx.suiteName) }
        var clicks = 0
        func model(paused: Bool) throws -> DashboardViewModel {
            var options = GalleryFixtures.DashboardOptions()
            options.manuallyPaused = paused; options.onTogglePause = { clicks += 1 }
            return try GalleryFixtures.dashboardModel(ctx, options)
        }
        try model(paused: false).resumeRecording()
        XCTAssertEqual(clicks, 0, "already resumed from the menu bar")
        try model(paused: true).resumeRecording()
        XCTAssertEqual(clicks, 1)
    }

    // MARK: Setting

    func testAnAbsentChoiceIsOnInThePersoBuildOnly() {
        let store = defaults()
        XCTAssertTrue(GoalongNewInterface.isOn(in: store, perso: true))
        XCTAssertFalse(GoalongNewInterface.isOn(in: store, perso: false), "a release shows nothing new")
        store.set(false, forKey: GoalongNewInterface.key)
        XCTAssertFalse(GoalongNewInterface.isOn(in: store, perso: true), "the member's choice wins")
        store.set(true, forKey: GoalongNewInterface.key)
        XCTAssertTrue(GoalongNewInterface.isOn(in: store, perso: false))
    }

    func testTheSettingIsFoundBySearch() {
        for query in ["nouvelle interface", "ancienne", "accueil", "Interface"] {
            XCTAssertTrue(SettingsSearchIndex.search(query, in: SettingsSearchIndex.offered(newInterface: true)).contains { $0.id == "home-interface" }, query)
            XCTAssertFalse(SettingsSearchIndex.search(query, in: SettingsSearchIndex.offered(newInterface: false)).contains { $0.id == "home-interface" }, query)
        }
        XCTAssertEqual(SettingsSearchIndex.offered(newInterface: false).count, SettingsSearchIndex.entries.count - 1)
        XCTAssertTrue(GoalongNewInterfaceSettings.matches("interface", offered: true))
        XCTAssertFalse(GoalongNewInterfaceSettings.matches("interface", offered: false))
        XCTAssertFalse(GoalongNewInterfaceSettings.matches("clavier", offered: true))
    }

    func testAReleaseDoesNotOfferTheSetting() {
        let store = defaults()
        XCTAssertTrue(GoalongNewInterface.isOffered(in: store, perso: true))
        XCTAssertFalse(GoalongNewInterface.isOffered(in: store, perso: false))
        store.set(true, forKey: GoalongNewInterface.key)
        XCTAssertTrue(GoalongNewInterface.isOffered(in: store, perso: false), "already chosen: the way back stays")
    }

    // MARK: Refusals

    func testTheEngineSpeaksOnAccueil() throws {
        let reader = try model(on: true).analyticsReader
        let gallery = try GalleryHomeFixtures.make(.plain)
        HomeModel.gallery = gallery
        addTeardownBlock { @MainActor in HomeModel.gallery = nil; gallery.blocking?.shutdown() }
        let focus = try XCTUnwrap(gallery.concentration), home = HomeModel(reader: reader)
        XCTAssertNil(home.refusal)
        focus.error = FocusFailure.storageFailed.rawValue; home.tick()
        XCTAssertEqual(home.refusal, FocusUIError.message(FocusFailure.storageFailed), "a plan not saved is said here too")
        focus.error = nil; home.tick()
        XCTAssertNil(home.refusal)
        // 09:41: the slot of 09:15 – 10:45 would end after the fixed one of 11:00.
        let slots = try XCTUnwrap(focus.plan.agenda?.slots).filter { $0.itemID != nil }
        home.perform(.focus(slots[0].id)); focus.error = nil; home.tick()
        XCTAssertEqual(home.refusal?.hasPrefix("Ce créneau ne tient plus"), true, "the answer to a click stays")
        try focus.startAgendaSlot(slots[1].id); focus.error = nil; home.tick()
        XCTAssertNil(home.refusal, "it goes with a new session")
    }

    // MARK: Pages

    func testTheWindowOpensOnAccueilInTheNewInterface() throws {
        let new = try model(on: true)
        XCTAssertEqual(new.lastMainSection(ambianceAvailable: true), .home, "no last page")
        new.selectSection(.overview)
        XCTAssertEqual(new.lastMainSection(ambianceAvailable: true), .home, "Activité was the old first page")
        new.selectSection(.history)
        XCTAssertEqual(new.lastMainSection(ambianceAvailable: true), .history, "another page is kept")
        new.selectSection(.home)
        XCTAssertEqual(new.lastMainSection(ambianceAvailable: true), .home)
    }

    func testWithoutTheSettingNothingLeadsToAccueil() throws {
        let old = try model(on: false)
        XCTAssertEqual(old.lastMainSection(ambianceAvailable: true), .overview)
        old.selectSection(.home)
        XCTAssertEqual(old.navigationStore.selectedSection, .overview)
        XCTAssertEqual(GoalongNewInterface.resumed(.home, on: false), .overview, "a last page « Accueil » is Activité")
        XCTAssertFalse(DashboardSection.primarySections.contains(.home))
        XCTAssertFalse(DashboardSection.preheated.contains(.home))
    }

    // MARK: Menu

    func testTheMenuListsOnlyPagesThatExist() {
        XCTAssertEqual(DashboardSection.homeMenuGroups(modules: [.ambiance]),
                       [[.home, .calendar, .goals, .habits, .blocking, .history], [.training, .ambiance, .braise, .practices], [.sources]])
        XCTAssertEqual(DashboardSection.homeMenuGroups(modules: []), [[.home, .calendar, .goals, .habits, .blocking, .history], [.training, .braise, .practices], [.sources]])
        XCTAssertEqual(DashboardSection.homeMenuGroups(modules: [], showing: .ambiance)[1], [.training, .ambiance, .braise, .practices],
                       "the open page of a module turned off keeps its entry")
        XCTAssertEqual(DashboardSection.homeMenuGroups(modules: [], choices: ["goalong.page.breathe": true, "goalong.page.food": true])[1], [.training, .food, .breathe, .braise, .practices], "pages turned on take their place")
        use(newInterface: true)
        XCTAssertEqual(DashboardSection.homeMenuGroups(modules: [.ambiance]).flatMap { $0 }.map(\.simpleTitle),
                       ["Accueil", "Calendrier", "Objectifs", "Habitudes", "Blocage", "Journal", "Entraînement", "Sons", "Écran", "Bonnes pratiques", "Sources"])
    }

    func testEcranRougeLightsItsOwnEntry() {
        XCTAssertEqual(DashboardSection.homeMenuSelection(selected: .braise, highlighted: .blocking), .braise)
        XCTAssertEqual(DashboardSection.homeMenuSelection(selected: .concentration, highlighted: .blocking), .blocking)
        XCTAssertEqual(DashboardSection.homeMenuSelection(selected: .home, highlighted: .home), .home)
        XCTAssertEqual(DashboardSection.homeMenuSelection(selected: .overview, highlighted: .overview), .history, "Tendances is a tab of Journal")
    }

    /// The entry « Écran » opens the page « Écran », not « Blocage », and the window reopens on it.
    func testEcranHasItsOwnPageInTheNewInterfaceOnly() throws {
        let blocage: [DashboardSection] = [.blocking, .concentration, .distractions, .monitoring]
        use(newInterface: false)
        XCTAssertEqual(DashboardSection.braise.keptPage, "blocages"); XCTAssertEqual(DashboardSection.braise.sidebarParent, .blocking)
        use(newInterface: true)
        XCTAssertEqual(DashboardSection.braise.keptPage, "braise"); XCTAssertEqual(DashboardSection.braise.sidebarParent, .braise)
        XCTAssertTrue(DashboardSection.braise.keepsPage)
        XCTAssertTrue(blocage.allSatisfy { $0.keptPage == "blocages" && $0.sidebarParent == .blocking })
        let model = try model(on: true)
        model.selectSection(.braise)
        XCTAssertEqual(model.navigationStore.highlightedSidebarSection, .braise)
        XCTAssertEqual(model.lastMainSection(ambianceAvailable: false), .braise)
    }

    func testTheMenuIsNarrowOnlyInTheSmallestWindow() {
        XCTAssertEqual(HomeShellLayout.menuWidth(window: 900), 64)
        XCTAssertEqual(HomeShellLayout.menuWidth(window: 901), 240)
        XCTAssertEqual(HomeShellLayout.menuWidth(window: 1_600), 240)
    }

    func testCommandOneFollowsTheInterface() {
        var opened: [DashboardSection] = [], on = true
        let controller = ApplicationMenuController(
            onOpenSettings: {}, onNavigate: { opened.append($0) }, onCheckForUpdates: {}, canCheckForUpdates: { true }, onQuit: {},
            isSectionAvailable: { _ in true }, isNewInterface: { on })
        func press(_ digits: String...) {
            for digit in digits {
                let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                             timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0, context: nil,
                                             characters: digit, charactersIgnoringModifiers: digit, isARepeat: false, keyCode: 0)!
                _ = controller.mainMenu.performKeyEquivalent(with: event)
            }
        }
        press("1", "2", "3", "4", "5")
        XCTAssertEqual(opened, [.home, .history, .blocking, .ambiance, .overview])
        func titles() -> [String] {
            controller.mainMenu.items.first { $0.submenu?.title == "Présentation" }?.submenu?.items.prefix { !$0.isSeparatorItem }.map(\.title) ?? []
        }
        XCTAssertEqual(titles(), ["Accueil", "Journal", "Blocage", "Sons", "Tendances"])
        on = false; opened = []
        controller.followInterface()
        press("1", "2", "3", "4", "5")
        XCTAssertEqual(opened, [.overview, .history, .blocking, .ambiance], "the old interface keeps its keys")
        XCTAssertEqual(titles(), ["Activité", "Historique", "Garde-fous", "Ambiance"], "and its names")
    }

    // MARK: Drawings

    func testTheIconDataIsReadToItsEnd() {
        for (name, path) in [("home", HomeIcons.home), ("settings", HomeIcons.settings), ("replan", HomeIcons.replan),
                             ("pencil", HomeIcons.pencil), ("blocking", HomeIcons.blocking), ("history", HomeIcons.history), ("eyeOff", HomeIcons.eyeOff)] {
            let box = path.boundingRect
            XCTAssertTrue(CGRect(x: 0, y: 0, width: 24, height: 24).contains(box), "\(name) \(box)")
            XCTAssertGreaterThan(box.height, 14, name)
        }
        XCTAssertEqual(HomeIcons.otto.boundingRect.width, 52, accuracy: 0.5)
        XCTAssertEqual(HomeIcons.settings.boundingRect.width, 22, accuracy: 1.5, "the gear with its arcs")
    }
}
#endif
