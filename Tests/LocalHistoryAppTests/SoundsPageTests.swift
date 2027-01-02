#if os(macOS)
@testable import Ambiance
import AppleScreenTime
import Combine
import SwiftUI
import XCTest
@testable import LocalHistoryApp

/// « Sons » of the new interface (T-portage C2a). No sound is played, nothing is downloaded.
@MainActor final class SoundsPageTests: XCTestCase {
    private var bin: [String] = []

    override func tearDown() async throws {
        GoalongNewInterface.currentOverride = nil
        GoalongDefaults.standard.removeObject(forKey: SoundsWithSessions.key)
        SoundsDeck.shared.setForTesting(nil)
        for suite in bin { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        bin = []
    }

    private func module() throws -> AmbianceModule {
        let suite = "sounds-page-" + UUID().uuidString
        bin.append(suite)
        let settings = AmbianceSettings(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        return AmbianceModule(settings: settings, supportDirectory: { root })
    }

    /// Records what the page asks for.
    private final class Calls { var log: [String] = [] }
    private func page(_ sources: [AmbianceSource], _ packs: [AmbiancePackState], state: AmbianceController.State = .idle, last: String? = nil,
                      _ calls: Calls = Calls()) -> SoundsPageContent {
        SoundsPageContent(sources: sources, packs: packs, state: state, lastSource: last, volume: Binding(get: { 0.5 }, set: { calls.log.append("volume \($0)") }),
                          actions: SoundsActions(play: { calls.log.append("play " + $0.id) }, stop: { calls.log.append("stop") }, get: { calls.log.append("get " + $0.id) },
                                                 cancel: { calls.log.append("cancel " + $0) }, wake: { calls.log.append("wake " + $0.id) },
                                                 addFiles: { _ in calls.log.append("add") }, removeFile: { calls.log.append("remove " + $0.id) },
                                                 withSessions: { calls.log.append("sessions") }))
    }
    private typealias Catalog = GalleryCatalog
    private func piece(_ id: String) throws -> SoundsCatalog.Piece { try XCTUnwrap(SoundsCatalog.all.first { $0.id == id }) }

    func testTheTwentySoundsAreThoseOfTheEngineWithTheNamesOfTheMockUp() throws {
        XCTAssertEqual(SoundsCatalog.focus.map(\.name), ["Orbite", "Gravité", "Sonar", "Ambre", "Canopée", "Méridien", "Sillage", "Filigrane", "Confluent", "Sanctuaire"])
        XCTAssertEqual(SoundsCatalog.relax.map(\.name), ["Lagon", "Eau calme", "Âtre", "Rêverie", "Bois flotté"])
        XCTAssertEqual(SoundsCatalog.textures.map(\.name), ["Pluie douce", "Marée", "Velours brun", "Air rose", "Aube"])
        let module = try module()
        module.setEnabled(true)
        let sources = try XCTUnwrap(module.controller).sources
        for kind in [AmbianceSource.Kind.focus, .relax] {
            XCTAssertEqual(Set(sources.filter { $0.kind == kind }.map(\.id)), Set(SoundsCatalog.all.filter { $0.kind == kind }.map(\.id)))
        }
        XCTAssertEqual(AmbianceSource.textures.map { $0.0 }, SoundsCatalog.textures.map(\.id))
        for piece in SoundsCatalog.all {
            XCTAssertGreaterThan(SoundWave.values[piece.id]?.count ?? 0, 900, piece.id)
            XCTAssertTrue(SoundWave.values[piece.id]?.allSatisfy { (0...1).contains($0) } == true, piece.id)
            XCTAssertEqual(SoundWaveStill.heights(piece.id, kind: piece.kind).count, 40)
        }
        let file = AmbianceSource(id: "file:/a", title: "Vos nuits.m4a", kind: .ownFile, isAvailable: true, path: "/a")
        XCTAssertEqual(SoundsCatalog.name(of: file), "Vos nuits", "a file keeps its own words")
    }

    func testOpeningThePageAsksForNothing() throws {
        let calls = Calls()
        for (sources, packs) in [([], []), (Catalog.soundSources(orchestra: false, textures: false), Catalog.soundPacks(.notInstalled, .notInstalled)),
                                 (Catalog.soundSources(files: true), Catalog.soundPacks())] as [([AmbianceSource], [AmbiancePackState])] {
            let host = NSHostingView(rootView: page(sources, packs, calls))
            host.frame = CGRect(x: 0, y: 0, width: 1_000, height: 900)
            host.layoutSubtreeIfNeeded()
        }
        XCTAssertEqual(calls.log, [])
        // The deck only listens: the controller stays as it was.
        let module = try module()
        module.setEnabled(true)
        let controller = try XCTUnwrap(module.controller)
        SoundsDeck.shared.follow(controller)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(controller.state, .idle)
        XCTAssertTrue(controller.packs.allSatisfy { $0.status == .notInstalled })
        XCTAssertNil(SoundsDeck.shared.now); XCTAssertNil(SoundsDeck.shared.wanted)
    }

    func testTexturesAreThereWithoutTheirPackAndAPackMovesAsOne() throws {
        let calls = Calls()
        let absent = page(Catalog.soundSources(textures: false), Catalog.soundPacks(.installed, .notInstalled), calls)
        for texture in SoundsCatalog.textures { XCTAssertEqual(absent.tileState(texture), .absent(83_363_840)) }
        XCTAssertEqual(absent.tileState(try piece("orbit")), .ready)
        XCTAssertEqual(absent.taken("Les 5 textures", SoundsCatalog.textures), "Les 5 textures, 83 Mo en une fois.")
        XCTAssertNil(absent.taken("Les 15 musiques", SoundsCatalog.focus), "already on this Mac: no size")
        absent.press(try piece("aube")); absent.press(try piece("orbit"))
        XCTAssertEqual(calls.log, ["get aube", "play orbit"])
        XCTAssertEqual(SoundsPageContent.spoken(try piece("aube"), .absent(83_363_840)), "Télécharger Aube, 83 Mo")

        calls.log = []
        let coming = page(Catalog.soundSources(textures: false), Catalog.soundPacks(.installed, .downloading(0.25)), calls)
        for texture in SoundsCatalog.textures { XCTAssertEqual(coming.tileState(texture), .downloading(0.25, 83_363_840)) }
        XCTAssertEqual(coming.taken("Les 5 textures", SoundsCatalog.textures), "Téléchargement : 41 sur 83 Mo.")
        coming.press(try piece("rain"))
        XCTAssertEqual(calls.log, ["cancel textures"])

        calls.log = []
        let failed = page(Catalog.soundSources(orchestra: false, textures: false), Catalog.soundPacks(.failed("x"), .notInstalled), calls)
        for piece in SoundsCatalog.focus + SoundsCatalog.relax { XCTAssertEqual(failed.tileState(piece), .failed(77_158_400)) }
        failed.press(try piece("lagoon"))
        XCTAssertEqual(calls.log, ["get lagoon"])

        // The first half of the progress is the download: the size on the tile is what really came down.
        XCTAssertEqual(SoundsPageContent.progressText(0.04, 77_158_400), "6 sur 77 Mo")
        XCTAssertEqual(SoundsPageContent.progressText(0.6, 77_158_400), "Installation…")
    }

    func testThePlayerShowsWhatPlaysThenTheLastSoundThenOrbite() throws {
        let files = Catalog.soundSources(files: true), file = try XCTUnwrap(files.first { $0.kind == .ownFile }), lost = try XCTUnwrap(files.last)
        XCTAssertEqual(page([], []).shown.name, "Orbite")
        XCTAssertEqual(page(files, Catalog.soundPacks(), last: "hearth").shown.name, "Âtre")
        XCTAssertEqual(page(files, Catalog.soundPacks(), last: file.id).shown.name, "Marche du soir")
        XCTAssertFalse(lost.isAvailable)
        XCTAssertEqual(page(files, Catalog.soundPacks(), last: lost.id).shown.name, "Orbite", "a lost file cannot play")
        XCTAssertEqual(page(files, Catalog.soundPacks(), state: .playing(file), last: "orbit").shown.name, "Marche du soir")
        XCTAssertEqual(page(Catalog.soundSources(orchestra: false), Catalog.soundPacks(.notInstalled)).shown.name, "Pluie douce")
        // While a sound gets ready its tile stays chosen, and a click stops it.
        let calls = Calls(), loading = page(files, Catalog.soundPacks(), state: .loading, last: "sonar", calls)
        XCTAssertEqual(loading.tileState(try piece("sonar")), .playing)
        loading.press(try piece("sonar"))
        XCTAssertEqual(calls.log, ["stop"])
    }

    func testTheFirstActionWithTheModuleOffKnowsNothingYet() throws {
        let calls = Calls(), off = page([], [], calls)
        for piece in SoundsCatalog.all { XCTAssertEqual(off.tileState(piece), .unknown) }
        off.press(try piece("orbit"))
        XCTAssertEqual(calls.log, ["wake orbit"], "never a download whose size was not shown")
    }

    func testTheSmallPlayerStartsWithTheFirstSoundAndKeepsIt() {
        let deck = SoundsDeck(), orbit = Catalog.soundSources()[0]
        deck.heard(.idle); deck.heard(.loading); XCTAssertNil(deck.now)
        deck.heard(.playing(orbit)); XCTAssertEqual(deck.now, .init(source: orbit, playing: true))
        deck.heard(.idle); XCTAssertEqual(deck.now, .init(source: orbit, playing: false))
        deck.heard(.error("x")); XCTAssertEqual(deck.now, .init(source: orbit, playing: false, failed: true))
        deck.heard(.playing(orbit)); XCTAssertEqual(deck.now?.failed, false)
    }

    func testTheModuleNamesEachControllerItCreatesAndNoneWhileOff() throws {
        let module = try module()
        var made = 0
        module.onController = { _ in made += 1 }
        XCTAssertNil(module.controller); XCTAssertEqual(made, 0)
        module.setEnabled(true)
        XCTAssertNotNil(module.controller); XCTAssertNotNil(module.controller); XCTAssertEqual(made, 1)
        module.setEnabled(false)
        XCTAssertNil(module.controller); XCTAssertEqual(made, 1)
    }

    // MARK: With the sessions

    func testSessionsStayQuietUntilTheMemberSaysSo() {
        GoalongNewInterface.currentOverride = true
        XCTAssertFalse(SoundsWithSessions.isOn)
        GoalongDefaults.standard.set(true, forKey: SoundsWithSessions.key)
        XCTAssertTrue(SoundsWithSessions.isOn)
        GoalongNewInterface.currentOverride = false
        XCTAssertFalse(SoundsWithSessions.isOn, "the former interface has no such choice")
    }

    /// Every start of a session in the interface asks the same question; the Terminal keeps its own option.
    func testEveryStartOfASessionFollowsTheChoice() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/LocalHistoryApp")
        for file in ["Blocages/BlockRuleEditor", "Blocages/PreparedSession", "MenuBar/MenuBarPanelModel", "Concentration/ConcentrationPage", "Concentration/ConcentrationController"] {
            let text = try String(contentsOf: root.appendingPathComponent(file + ".swift"), encoding: .utf8)
            let starts = text.components(separatedBy: "startSession(intent: ").dropFirst().filter { !$0.hasPrefix("String") }
            XCTAssertFalse(starts.isEmpty, file)
            for start in starts { XCTAssertTrue(start.prefix(700).contains("ambiance: SoundsWithSessions.isOn"), file) }
        }
        XCTAssertTrue(try String(contentsOf: root.appendingPathComponent("Concentration/ConcentrationRuntime.swift"), encoding: .utf8).contains("ambiance: request.flags.contains(\"--ambiance\")"))
    }

    func testTheWordsSayTu() {
        GoalongNewInterface.currentOverride = true
        XCTAssertEqual(tu("Sortie audio modifiée : relancez la lecture."), "Sortie audio modifiée : relance la lecture.")
        XCTAssertFalse(SettingsSoundFiles.promises.contains("vous"))
    }
}
#endif
