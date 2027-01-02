#if os(macOS)
import AppleScreenTime
import LocalHistoryCore
import SwiftUI
import XCTest
@testable import LocalHistoryApp

/// Réglages of the new interface (T-portage, lot C1): nothing of the former page is lost, everything is found.
@MainActor final class SettingsNewPageTests: XCTestCase {
    override func tearDown() { GoalongNewInterface.currentOverride = nil; super.tearDown() }

    /// The table of the brief (reglages-spec § 7): each setting, action and command of the former Réglages, the words a
    /// member would type, the line that must be left, and the control that holds it (a source file and a piece of it).
    private static let functions: [(name: String, words: [String], row: SettingsRow, file: String, piece: String)] = [
        ("Enregistrer mon activité", ["enregistrer", "enregistrement"], .recording, "SettingsNewRows", "SourceActivationToggle(capability: .localComputerHistory)"),
        ("Tout suspendre, reprendre", ["suspendre", "pause", "reprendre"], .recording, "SettingsNewRows", "context.sheet(.pause)"),
        ("Réparer la pause", ["réparer pause"], .recording, "SettingsNewPage", "GoalongGlobalPauseText.repair"),
        ("Délai d’absence", ["absence", "inactivité"], .idle, "SettingsNewRows", "SettingsPage.idleOptions"),
        ("Frappe", ["frappe", "clavier"], .typing, "SettingsNewRows", "signal(.typing"),
        ("Titres des fenêtres", ["titre"], .windowTitles, "SettingsNewRows", "signal(.windowTitles"),
        ("Adresses des pages", ["adresse", "url"], .browserURLs, "SettingsNewRows", "signal(.browserURLs"),
        ("Autres détails", ["clics", "raccourcis", "défilement"], .details, "SettingsNewSheets", "RecordingChoicesView("),
        ("Texte affiché", ["texte affiché"], .details, "SettingsNewSheets", "VisibleContextControl()"),
        ("Fenêtres privées", ["navigation privée"], .privacy, "SettingsNewSheets", "capturePrivateBrowsing"),
        ("Valeurs des adresses", ["masquer valeurs"], .privacy, "SettingsNewSheets", "redactAllURLQueryValues"),
        ("Apps et sites exclus", ["exclure", "banque"], .exclusions, "SettingsNewSheets", "GoalongApplicationsSettings(model:"),
        ("Temps d’écran Apple", ["temps d’écran"], .sources, "Sources/SourcesModel", "case .screenTime: return .appleScreenTime"),
        ("Conversations", ["conversations"], .sources, "Sources/SourcesModel", "case .conversations: return .aiConversations"),
        ("Projets de développement", ["projets git"], .sources, "Sources/SourcesPage", "GoalongDeveloperProjectsSheet()"),
        ("Agenda et rappels", ["agenda", "calendrier"], .sources, "Sources/SourcesPage", "system.requestCalendarPermissions()"),
        ("Site Goalong", ["site goalong", "envoi quotidien"], .together, "SettingsNewSheets", "GoalongWebsiteSettings(model:"),
        ("Partager un bilan relu", ["bilan relu"], .together, "SettingsNewSheets", "open(.shareReport)"),
        ("Demande du site", ["demande du site"], .together, "SettingsNewSheets", "open(.siteRequest)"),
        ("Analyse ChatGPT", ["chatgpt", "analyse"], .chatGPT, "SettingsNewSheets", "GoalongChatGPTSettings(model:"),
        ("Masquer des noms", ["masquer des noms"], .chatGPT, "SettingsNewSheets", "SettingsAnalysisSheet("),
        ("Jev", ["jev", "surveillance"], .jev, "SettingsNewRows", "JevMonitor.shared.setEnabled"),
        ("Définition du travail", ["définition", "classement"], .definition, "SettingsNewSheets", "GoalongWorkPage(model: model, placement: .settings)"),
        ("Comprendre mon travail", ["comprendre mon travail"], .definition, "SettingsNewSheets", "profileStudio.show"),
        ("Modules", ["modules"], .modules, "SettingsNewSheets", "GoalongModulesSettings("),
        ("Entraînement", ["entraînement", "séance"], .training, "ExtraPages", "goalong.page.training"),
        ("Sons", ["sons", "musique"], .sounds, "SettingsNewRows", "modules.setEnabled(module, value)"),
        ("Bonnes pratiques", ["bonnes pratiques", "conseils"], .practices, "ExtraPages", "goalong.page.practices"),
        ("Repas", ["repas", "calories"], .food, "ExtraPages", "goalong.page.food"),
        ("Respirer", ["respirer", "respiration"], .breathe, "SettingsNewRows", "selectSection(.breathe)"),
        ("Consignes du bilan", ["consignes"], .guidance, "SettingsNewSheets", "SettingsGuidanceSheet("),
        ("Animations", ["animations"], .motion, "SettingsNewRows", "settings-animations"),
        ("Nouvelle interface", ["nouvelle interface", "ancienne interface"], .newInterface, "SettingsNewRows", "GoalongNewInterface.follow"),
        ("Écran et clavier", ["rétroéclairage", "lumière du clavier", "clavier", "luminosité", "rouge"], .screen, "SettingsNewRows", "selectSection(.braise)"),
        ("Filtre de l’écran rouge", ["luminosité du filtre"], .redSafety, "SettingsWorkFold", "ScreenFilterRow(controller:"),
        ("Fichier signé", ["fichier signé"], .signedFile, "SettingsNewRows", "selectSection(.share)"),
        ("Santé d’Apple", ["santé"], .health, "SettingsNewSheets", "GoalongHealthImportSheet()"),
        ("Fichier du jour", ["fichier du jour"], .dayFile, "SettingsNewRows", "revealTodayJSON"),
        ("Dossier des données", ["dossier"], .dataFolder, "SettingsNewRows", "openDataFolder"),
        ("Exporter", ["exporter", "csv"], .exportActivity, "SettingsNewSheets", "GoalongActivityExport.save"),
        ("Autorisations macOS", ["autorisations", "accessibilité"], .permissions, "SettingsNewSheets", "GoalongPermissionRow(capability: .aiConversations)"),
        ("Diagnostics d’accès", ["diagnostic"], .permissions, "SettingsNewSheets", "settings-access-diagnostics"),
        ("Mise à jour", ["mise à jour", "version"], .updates, "SettingsNewRows", "updates.checkForUpdates()"),
        ("Histoire des builds perso", ["build perso"], .updates, "SettingsNewRows", "PersoUpdateHistoryList("),
        ("Recherche automatique", ["mise à jour automatique"], .automaticUpdates, "SettingsNewRows", "setAutomaticallyChecksForUpdates"),
        ("Conservation", ["conservation", "conserver"], .retention, "SettingsNewSheets", "HistoryRetentionSettingsSheet("),
        ("Effacer", ["effacer", "supprimer historique"], .storage, "SettingsNewSheets", "model.deleteDetails(since:"),
        ("Sons téléchargés", ["sons téléchargés", "supprimer sons", "micro"], .soundFiles, "SettingsNewRows", "controller?.remove"),
        ("Revoir le démarrage", ["revoir le démarrage", "premier lancement"], .welcome, "SettingsNewRows", "showWelcome = true"),
        ("Ouvrir à la connexion", ["connexion", "démarrage"], .login, "SettingsNewRows", "login.setUserPreference"),
        ("Arrière-plan", ["arrière-plan"], .background, "SettingsNewRows", "settings-background"),
        ("Compte", ["mon compte"], .account, "SettingsNewSheets", "GoalongWebsiteConnectionCard()"),
        ("Signaler un problème", ["signaler un problème", "bug"], .account, "SettingsNewRows", "SupportRequestController.shared.present()"),
        ("Terminal et agents", ["terminal", "cli"], .account, "SettingsNewSheets", "selectSection(.cli)"),
        ("Journaux techniques", ["journaux", "diagnostics"], .account, "SettingsNewSheets", "SupportDiagnosticsPanel()"),
        ("Fichier de configuration", ["configuration json"], .account, "SettingsNewSheets", "openConfiguration()"),
        ("Mode développeur", ["mode développeur"], .account, "SettingsNewSheets", "GoalongDeveloperSettings()"),
        ("Téléphone", ["téléphone", "iphone"], .phone, "SettingsNewPage", "selectSection(.phone)"),
        ("Apparence", ["apparence", "sombre"], .appearance, "SettingsNewPage", "AppAppearance.apply()"),
        ("Mot de passe", ["mot de passe"], .passwords, "SettingsWorkFold", "case .passwords"),
        ("Bilan du soir", ["bilan du soir"], .plan, "SettingsWorkFold", "case .review"),
        ("Secours de l’écran rouge", ["secours"], .redSafety, "SettingsWorkFold", "case .redSafety"),
    ]

    private func source(_ name: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent("Sources/LocalHistoryApp/" + name + ".swift"), encoding: .utf8)
    }

    func testEveryFunctionOfTheFormerPageIsOnALineAndFound() throws {
        let rows = SettingsRow.offered(newInterface: true)
        for function in Self.functions {
            for words in function.words {
                XCTAssertTrue(SettingsRow.search(words, in: rows)?.contains(function.row) == true, "« \(words) » finds « \(function.name) »")
            }
            XCTAssertTrue(try source(function.file).contains(function.piece), "\(function.name): \(function.piece)")
        }
        // Every line is in a part, but the two that are always there; every part has lines.
        XCTAssertEqual(SettingsRow.allCases.filter { $0.fold == nil }, [.appearance, .phone])
        for fold in SettingsFold.allCases { XCTAssertFalse(fold.rows.isEmpty, fold.rawValue) }
        XCTAssertEqual(SettingsFold.allCases.count, 8)
        // Each line is on the page, and found by its own name.
        let page = try ["SettingsNewPage", "SettingsNewRows", "SettingsWorkFold", "ExtraPages"].map(source).joined()
        for row in SettingsRow.allCases {
            XCTAssertTrue(page.contains(".\(row.rawValue)"), row.rawValue)
            XCTAssertTrue(SettingsRow.search(row.title, in: rows)?.contains(row) == true, row.title)
        }
    }

    /// Lot R9D: the words people type, and each link to the part that has its line.
    func testTheMissingWordsAndTheTwoPartsOfWork() {
        XCTAssertEqual(SettingsRow.search("notification")?.contains(.plan), true)
        XCTAssertEqual(SettingsRow.search("sauvegarde")?.contains(.dataFolder), true)
        XCTAssertEqual(SettingsRow.search("agent et confort")?.isSuperset(of: [.guidance, .motion]), true, "the former title still leads there")
        XCTAssertEqual(SettingsRow.search("langue"), [])
        XCTAssertNotNil(SettingsRow.note("Langue")); XCTAssertNil(SettingsRow.note("zzz"))
        XCTAssertEqual(SettingsWorkPart.allCases.filter { $0.fold == .blocking }, [.jev, .words, .level, .passwords, .redSafety])
        XCTAssertEqual(SettingsAddress(.modules)?.fold, .blocking)
        XCTAssertFalse(SettingsRow.guidance.worksWithUnreadableConfig, "it writes the choices of ChatGPT")
        for width: CGFloat in [790, 836, 1_000] { XCTAssertEqual(ScreenPageContent.margin(width), HomeLayout(width: width).margin) }
    }

    // MARK: Pages en plus

    func testOneListMakesTheLinesAndTheMenu() throws {
        XCTAssertEqual(SettingsFold.extras.rows, ExtraPage.all.map(\.row), "a line of the list, a case of SettingsRow")
        XCTAssertEqual(Set(ExtraPage.all.map(\.section)).count, ExtraPage.all.count)
        for page in ExtraPage.all { XCTAssertFalse(page.title.isEmpty || page.text.isEmpty || page.words.isEmpty, page.id) }
        let all = ExtraPage.all.map(\.section)
        XCTAssertEqual(DashboardSection.homeMenuGroups(modules: [.ambiance], choices: ["goalong.page.breathe": true, "goalong.page.food": true])[1], all)
        XCTAssertEqual(DashboardSection.homeMenuGroups(modules: [.ambiance], choices: ["goalong.page.screen": false])[1], [.training, .ambiance, .practices])
        XCTAssertEqual(DashboardSection.homeMenuGroups(modules: [], choices: ["goalong.page.training": false, "goalong.page.screen": false, "goalong.page.practices": false]),
                       [[.home, .calendar, .goals, .habits, .blocking, .history], [.sources]], "no empty group")
        XCTAssertEqual(DashboardSection.homeMenuGroups(modules: [], choices: ["goalong.page.screen": false], showing: .braise)[1], [.training, .braise, .practices], "the open page stays")
    }

    func testTakingEcranOutOfTheMenuWritesItsChoiceAlone() throws {
        let suite = "extra-pages-" + UUID().uuidString, defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let page = try XCTUnwrap(ExtraPage.of(.screen)), store = ExtraPageStore(defaults: defaults)
        XCTAssertTrue(page.isInMenu(modules: [], choices: store.choices), "in the menu at first")
        store.set("goalong.page.screen", false)
        XCTAssertFalse(page.isInMenu(modules: [.braise], choices: store.choices))
        XCTAssertEqual(defaults.persistentDomain(forName: suite)?.keys.sorted(), ["goalong.page.screen"], "neither a module nor a rule")
        XCTAssertEqual(ExtraPageStore(defaults: defaults).choices, ["goalong.page.screen": false], "kept after a relaunch")
        XCTAssertTrue(SettingsRow.screen.worksWithUnreadableConfig); XCTAssertFalse(SettingsRow.sounds.worksWithUnreadableConfig)
    }

    func testAllTheFormerSearchEntriesStillFindSomething() {
        GoalongNewInterface.currentOverride = true
        for entry in SettingsSearchIndex.offered(newInterface: true) {
            XCTAssertFalse(SettingsRow.search(entry.title, in: SettingsRow.offered(newInterface: true))?.isEmpty ?? true, entry.title)
        }
    }

    func testTheSearchLeavesOnlyWhatItFinds() {
        XCTAssertNil(SettingsRow.search("  "))
        XCTAssertEqual(SettingsRow.search("zzz")?.isEmpty, true)
        let none = SettingsFilter(), some = SettingsFilter(found: [.idle, .privacy])
        XCTAssertTrue(SettingsFold.allCases.allSatisfy(none.shows))
        XCTAssertEqual(SettingsFold.allCases.filter(some.shows), [.records])
        XCTAssertTrue(some.first(.idle)); XCTAssertFalse(some.first(.privacy))
        XCTAssertTrue(none.first(.recording, true)); XCTAssertFalse(none.first(.typing))
        XCTAssertFalse(SettingsRow.offered(newInterface: false).contains(.newInterface))
    }

    func testEveryFormerAddressLeadsToItsPart() {
        XCTAssertNil(SettingsAddress(.home))
        let all: [SettingsPane] = [.recording, .applications, .connections, .website, .chatGPT, .work, .modules, .permissions, .storage, .advanced, .tools]
        for pane in all { XCTAssertNotNil(SettingsAddress(pane), pane.identifier) }
        XCTAssertEqual(SettingsAddress(.applications)?.sheet, .exclusions)
        XCTAssertEqual(SettingsAddress(.website)?.sheet, .together)
        XCTAssertEqual(SettingsAddress(.chatGPT)?.fold, .leaves)
        XCTAssertEqual(SettingsAddress(.permissions)?.sheet, .permissions)
        XCTAssertEqual(SettingsAddress(.recording)?.fold, .records)
    }

    // MARK: Keeping less

    func testTheShortDurationsNeverTouchTheProofsNorTheTotals() {
        var policy = HistoryRetentionPolicy.migratingLegacy(retentionDays: 0)
        for kind in HistoryDataClass.allCases { policy.setDuration(RetentionDuration(days: 30), for: kind) }
        XCTAssertNil(SettingsRetention.current(policy, cleans: true), "the proofs expire too: « Personnalisé »")
        let next = SettingsRetention.quarter.applied(to: policy)
        for kind in SettingsRetention.covered { XCTAssertEqual(next.duration(for: kind).days, 90) }
        XCTAssertNil(next.duration(for: .activitySummaries).days)
        XCTAssertEqual(next.duration(for: .minuteSeals), policy.duration(for: .minuteSeals))
        XCTAssertEqual(next.duration(for: .anchorReceipts), policy.duration(for: .anchorReceipts))
        XCTAssertTrue(next.includesProofExpiry, "the sheet still asks for the proofs apart")
        XCTAssertFalse(SettingsRetention.covered.contains { [.minuteSeals, .anchorReceipts, .activitySummaries].contains($0) })
    }

    func testTheDurationShownIsTheRealOne() {
        var policy = HistoryRetentionPolicy.migratingLegacy(retentionDays: 0)
        for kind in HistoryDataClass.allCases { policy.setDuration(RetentionDuration(days: nil), for: kind) }
        for value in SettingsRetention.allCases { XCTAssertEqual(SettingsRetention.current(value.applied(to: policy), cleans: true), value) }
        XCTAssertEqual(SettingsRetention.current(SettingsRetention.quarter.applied(to: policy), cleans: false), .forever, "nothing is cleaned")
        policy.setDuration(RetentionDuration(days: 7), for: .detailedEvents)
        XCTAssertNil(SettingsRetention.current(policy, cleans: true))
    }

    func testTheSheetNamesTheDaysItErases() throws {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = .current
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 15)))
        let recent = calendar.date(byAdding: .day, value: -90, to: now), old = calendar.date(byAdding: .day, value: -200, to: now)
        XCTAssertNil(SettingsKeepSheet.older(than: .quarter, earliest: nil, now: now, calendar: calendar))
        XCTAssertNil(SettingsKeepSheet.older(than: .quarter, earliest: recent, now: now, calendar: calendar))
        XCTAssertNotNil(SettingsKeepSheet.older(than: .quarter, earliest: old, now: now, calendar: calendar))
        XCTAssertNil(SettingsKeepSheet.older(than: .year, earliest: old, now: now, calendar: calendar))
    }

    // MARK: Small rules

    func testTheConfirmationsOfTheFormerPageStay() throws {
        let sheets = try source("SettingsNewSheets"), page = try source("SettingsNewPage"), rows = try source("SettingsNewRows")
        for text in ["Inclure la navigation privée ?", "Conserver les paramètres des adresses ?", "Confirmer la suppression ?", "retention-confirm-proofs"] {
            XCTAssertTrue(sheets.contains(text), text)
        }
        XCTAssertTrue(page.contains("Réinitialiser les réglages ?"))
        XCTAssertTrue(page.contains("JevStopGate.confirm(action: \"Tout suspendre\")"))
        XCTAssertTrue(rows.contains("JevMonitoringPage.consentTitle"))
        XCTAssertTrue(rows.contains("JevStopGate.confirm(action: \"Désactiver Jev\""))
        XCTAssertTrue(rows.contains("if pause.mayPause() { context.sheet(.pause) }"))
        // On: the sheet of the choice, never at once. Off: at once.
        XCTAssertTrue(rows.contains("if value { context.sheet(.together) } else { sender.stop()"))
        XCTAssertTrue(rows.contains("if value { context.sheet(.analysis(tab: 0)); return }"))
    }

    func testUnreadableConfigurationStopsTheLinesThatWriteIt() {
        for row in [SettingsRow.typing, .idle, .exclusions, .privacy, .together, .chatGPT, .retention, .storage, .modules, .sounds] {
            XCTAssertFalse(row.worksWithUnreadableConfig, row.rawValue)
        }
        for row in [SettingsRow.recording, .jev, .definition, .newInterface, .motion, .updates, .account, .phone] {
            XCTAssertTrue(row.worksWithUnreadableConfig, row.rawValue)
        }
    }

    func testAppearance() {
        XCTAssertEqual(AppAppearance.worn(stored: .dark, newInterface: true), .darkAqua)
        XCTAssertEqual(AppAppearance.worn(stored: .light, newInterface: true), .aqua)
        XCTAssertNil(AppAppearance.worn(stored: .system, newInterface: true))
        XCTAssertNil(AppAppearance.worn(stored: .dark, newInterface: false), "the old interface follows the Mac")
    }

    func testExclusionTags() {
        let names = SettingsExclusionTags.shown(["a", "b", "c", "d", "e", "f"])
        XCTAssertEqual(names.names, ["a", "b", "c", "d"]); XCTAssertEqual(names.more, 2)
        XCTAssertEqual(SettingsExclusionTags.shown(["a"]).more, 0)
    }

    func testSummaries() {
        XCTAssertEqual(SettingsIdle.summary(300), "Absence après 5 min")
        XCTAssertEqual(SettingsIdle.summary(0), "Absence non détectée")
        XCTAssertEqual(SettingsLeavesFold.summary(together: false, chatGPT: false, jev: false).text, "Rien")
        XCTAssertEqual(SettingsLeavesFold.summary(together: true, chatGPT: true, jev: false).text, "Together · ChatGPT")
        XCTAssertEqual(SettingsMacFold.summary(bytes: "2,1 Go", update: "À jour", accessLost: false).text, "2,1 Go d’historique · À jour")
        XCTAssertEqual(SettingsMacFold.summary(bytes: "2,1 Go", update: nil, accessLost: true).text, "Un accès manque · 2,1 Go d’historique")
        XCTAssertEqual(SettingsRow.welcome.title, "Revoir le démarrage", "the name the end of the first run gives")
    }

    // MARK: « tu » and « Strict »

    func testTheVoice() {
        XCTAssertEqual(tu("Choisissez vos apps."), "Choisissez vos apps.", "the old interface keeps its words")
        XCTAssertEqual(BlockLock.typing.title, "Difficile")
        GoalongNewInterface.currentOverride = true
        XCTAssertEqual(BlockLock.typing.title, "Strict")
        for (old, new) in [
            ("Choisissez vos apps.", "Choisis tes apps."), ("Votre définition du travail", "Ta définition du travail"), ("Vous n’êtes pas connecté.", "Tu n’es pas connecté."),
            ("Réessayez dans un instant.", "Réessaie dans un instant."), ("Rien ne part sans votre accord.", "Rien ne part sans ton accord."),
            ("Un rendez-vous chez Paul", "Un rendez-vous chez Paul"), ("Rendez-vous à 14:00", "Rendez-vous à 14:00"), ("Vous pouvez arrêter à tout moment.", "Tu peux arrêter à tout moment."),
            ("En général, vous commencez vers 9:00 et terminez vers 18:00.", "En général, tu commences vers 9:00 et termines vers 18:00."),
            ("Si vous excluez un moment", "Si tu exclus un moment"), ("sans activité de votre part", "sans activité de ta part"), ("attendez la prochaine version", "attends la prochaine version"),
            ("Connectez-vous, puis réessayez.", "Connecte-toi, puis réessaie."), ("Difficile à arrêter", "Strict à arrêter"),
        ] { XCTAssertEqual(tu(old), new) }
    }

    /// A name given by the member is never rewritten, in either interface.
    func testNamesKeepTheirWords() {
        let name = "Vos projets difficiles, choisissez : Difficile"
        XCTAssertEqual(tu(name) { "Entrez le mot de passe « \($0) »." }, "Entrez le mot de passe « \(name) ».")
        GoalongNewInterface.currentOverride = true
        XCTAssertEqual(tu(name) { "Entrez le mot de passe « \($0) »." }, "Entre le mot de passe « \(name) ».")
        XCTAssertEqual(BlockingFormat.quotaGaugeLine(name: "Votre liste", secondsLeft: 0, quotaMinutes: 60, earnedMinutes: 0), "Votre liste : tes \(BlockingFormat.duration(minutes: 60)) du jour sont passées")
    }

    /// Every sentence of the files the sheets show goes through `tu(…)`, and no « vous » is left after it.
    func testNoSentenceOfTheSheetsKeepsTheOldVoice() throws {
        let files = ["Blocages/BlockRuleEditor", "Blocages/BlocagesPage", "Blocages/SessionModeChoice", "Blocking/BlockingController", "Blocking/BlockingPage", "Blocking/BlockingPasswordViews", "Braise/BraisePage",
                     "ChatGPT/ChatGPTAccountConnectionCard", "Concentration/ConcentrationPage", "Concentration/ConcentrationDayView", "Concentration/ConcentrationCommitmentViews", "GoalongAnalysisSelectionSheet",
                     "GoalongApplicationsSettings", "GoalongChatGPTSettings", "GoalongHealthImportSheet", "GoalongModulesSettings", "GoalongRetentionSheet", "GoalongSiteAnalysisSheet", "GoalongWebsiteConnectionCard",
                     "GoalongWebsiteSettings", "GoalongWorkPage", "HistoryRetentionSettings", "JevMonitoringPage", "PermissionExperience", "RecordingChoicesView", "SourceActivation", "SupportDiagnosticsView", "SupportRequest",
                     "VisibleContextControl", "Screen/ScreenPage", "Screen/ScreenRules", "Screen/ScreenRuleSheet", "ExtraPages", "Breathe/BreathePage", "Breathe/BreathePattern", "Breathe/BreatheRules", "Breathe/BreatheRuleSheet", "Food/FoodJournal", "Food/FoodPage", "Food/FoodReading", "Food/FoodTargetsSheet", "SettingsKit", "SettingsNewModel", "SettingsNewPage", "SettingsNewRows", "SettingsNewSheets", "SettingsWorkFold",
                     "GoalongActivityAppleCard", "GoalongActivityContent", "GoalongActivityDepth", "GoalongActivityFocusChart", "GoalongActivityHeader", "GoalongActivityLanes", "GoalongActivitySummary",
                     "GoalongActivitySystemLanes", "GoalongActivityUsageDetail", "GoalongActivityUsageList", "GoalongAnalyticsModel", "GoalongAnalyticsPage"]
        let literal = try NSRegularExpression(pattern: #"(tu\((?:[^()]|\([^()]*\))*\) \{ |tu\()?"((?:[^"\\\n]|\\\((?:[^()]|\((?:[^()]|\([^()]*\))*\))*\)|\\.)*)""#)
        let old = try NSRegularExpression(pattern: #"\b(?:[Vv]ous|[Vv]otre|[Vv]os|(?!(?:[Cc]hez|[Aa]ssez|[Rr]endez)\b)\p{L}{2,}ez)\b|Difficile"#)
        func has(_ raw: String) -> Bool {
            let text = raw.replacingOccurrences(of: "rendez-vous", with: "")
            return old.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
        }
        for file in files {
            for (number, line) in try source(file).components(separatedBy: "\n").enumerated() where !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") {
                let line = line.replacingOccurrences(of: ".formatted(.number.locale(Locale(identifier: \"fr_FR\")))", with: "")
                for match in literal.matches(in: line, range: NSRange(line.startIndex..., in: line)) {
                    let text = (line as NSString).substring(with: match.range(at: 2))
                    guard has(text) else { continue }
                    XCTAssertNotEqual(match.range(at: 1).location, NSNotFound, "\(file):\(number + 1) \(text)")
                    let said = GoalongVoice.informal(text)
                    XCTAssertFalse(has(said), "\(file):\(number + 1) \(said)")
                }
            }
        }
    }
}
#endif
