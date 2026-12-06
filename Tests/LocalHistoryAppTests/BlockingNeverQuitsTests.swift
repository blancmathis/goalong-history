#if os(macOS)
import Foundation
import XCTest
@testable import LocalHistoryApp

/// T-061 (2026-12-06: « Nuit — Mac fermé » quit T3 Code and its running agents): Goalong never quits a blocked
/// app by itself. It covers the app in front, or hides it; only a click on « Quitter » asks it to quit.
@MainActor final class BlockingNeverQuitsTests: XCTestCase {
    private final class App: BlockingQuittableApp {
        var isTerminated = false
        var isHidden = false
        var terminates = 0
        var hides = 0
        func terminate() -> Bool { terminates += 1; return true }
        func hide() -> Bool { hides += 1; isHidden = true; return true }
    }

    private func source(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    func testNoAutomaticDecisionEverTerminates() {
        for foreground in [true, false] {
            for canCover in [true, false] {
                for hidden in [true, false] {
                    let app = App(); app.isHidden = hidden
                    for _ in 0..<5 { _ = BlockingAppQuit.enforce(app, foreground: foreground, canCover: canCover) }
                    XCTAssertEqual(app.terminates, 0, "foreground \(foreground) canCover \(canCover) hidden \(hidden)")
                }
            }
        }
    }

    func testFrontAppIsCoveredOtherwiseHiddenOnce() {
        let front = App()
        XCTAssertEqual(BlockingAppQuit.enforce(front, foreground: true, canCover: true), .cover)
        XCTAssertEqual(front.hides, 0)
        let uncoverable = App()
        XCTAssertEqual(BlockingAppQuit.enforce(uncoverable, foreground: true, canCover: false), .hide)
        let background = App()
        XCTAssertEqual(BlockingAppQuit.enforce(background, foreground: false, canCover: true), .hide)
        XCTAssertEqual(BlockingAppQuit.enforce(background, foreground: false, canCover: true), .none)
        XCTAssertEqual(background.hides, 1)
        XCTAssertEqual(background.terminates, 0)
    }

    func testOnlyTheClickQuitsAndAQuitAppIsLeftAlone() {
        let app = App()
        BlockingAppQuit.quitOnClick(app)
        XCTAssertEqual(app.terminates, 1)
        app.isTerminated = true
        BlockingAppQuit.quitOnClick(app)
        XCTAssertEqual(app.terminates, 1)
    }

    func testCoverOffersHideByDefaultAndQuitOnlyAsAButton() {
        let value = CoveredAppPresentation(appName: "T3 Code", bundleIdentifier: "com.t3.code", listName: "Nuit — Mac fermé",
                                           end: Date(timeIntervalSince1970: 1_800_000_000), lock: .locked, returnName: nil)
        XCTAssertEqual(CoveredAppShield.hideLabel(value), "Masquer T3 Code")
        XCTAssertEqual(CoveredAppShield.quitLabel(value), "Quitter T3 Code")
    }

    /// Source guard: the only terminate request of blocking enforcement is `quitOnClick`, wired to the cover's
    /// « Quitter » button; no « continue » escape was added to the cover.
    func testSourceHasOneTerminateWiredToTheQuitButton() throws {
        let enforcement = try source("Sources/LocalHistoryApp/Blocking/BlockingEnforcement.swift")
        let calls = enforcement.components(separatedBy: ".terminate()").count - 1
        XCTAssertEqual(calls, 1, "one polite quit, in quitOnClick")
        XCTAssertFalse(enforcement.contains("forceTerminate"))
        XCTAssertFalse(enforcement.contains("kill("))
        XCTAssertEqual(enforcement.components(separatedBy: "BlockingAppQuit.quitOnClick(").count - 1, 1)
        XCTAssertTrue(enforcement.contains("onQuit: { [weak self] in self?.quitFromCover() }"))
        let views = try source("Sources/LocalHistoryApp/Blocking/BlockingCoverViews.swift")
        XCTAssertTrue(views.contains("Button { onQuit() }"))
        XCTAssertFalse(views.contains("Continuer"))
        let controller = try source("Sources/LocalHistoryApp/Blocking/BlockingController.swift")
        XCTAssertFalse(controller.contains(".terminate()"))
    }
}
#endif
