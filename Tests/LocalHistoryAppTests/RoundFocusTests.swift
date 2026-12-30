#if os(macOS)
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// « Concentration » on a step (T-portage L3): the usual session, and one that runs is never replaced without a yes.
@MainActor final class RoundFocusTests: XCTestCase {
    private var now = Date(timeIntervalSince1970: 1_791_201_600)

    private func controller(_ blocking: BlockingController? = nil) throws -> ConcentrationController {
        let root = URL(fileURLWithPath: "/private/tmp/round-focus-" + UUID().uuidString), store = FocusStore(directory: root)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        var settings = FocusSettings(); settings.morningPrompt = false; settings.eveningPrompt = false
        try store.saveSettings(settings)
        return try ConcentrationController(store: store, clock: { self.now }, blocking: { blocking })
    }
    private func busy(_ answer: RoundFocus.Answer?) throws -> RoundFocus.Busy {
        guard case .busy(let value) = answer else { throw NSError(domain: "busy expected, got \(String(describing: answer))", code: 1) }
        return value
    }

    func testTheLengthIsInTheNameOrThirtyMinutes() {
        let known = [("Écrire le script", 30), ("Renforcement 40 min", 40), ("Lire 45 minutes", 45), ("Écrire 1 h 30", 90), ("Écrire 1h30", 90), ("Monter 2 h", 120),
                     ("Appeler à 14 h", 30), ("Finir avant 3 h", 30), ("Course 5 km", 30), ("Étirer 2 min", 30), ("Dormir 8 h", 30), ("Dessiner les 3 écrans", 30),
                     ("Appeler à 2 h pendant 20 min", 20), ("Fractionné 6 × 400 m", 30)]
        for (name, minutes) in known { XCTAssertEqual(RoundFocus.minutes(in: name), minutes, name) }
    }
    func testTheSessionHasTheNameAndTheLengthOfTheStepAndBlocksNothing() throws {
        let controller = try controller()
        XCTAssertNil(RoundFocus.start("Monter 45 min", in: controller))
        let session = try XCTUnwrap(controller.currentSession)
        XCTAssertEqual(session.intent, "Monter 45 min"); XCTAssertEqual(session.plannedEndAt, now.addingTimeInterval(45 * 60)); XCTAssertTrue(session.blockListIds.isEmpty)
    }
    func testWithoutConcentrationNothingStarts() { XCTAssertEqual(RoundFocus.start("Écrire", in: nil), .off) }

    func testARunningSessionStaysUntilAClearYes() throws {
        let controller = try controller()
        try controller.startSession(intent: "Lire", mode: FocusMode(minutes: 50))
        let id = try XCTUnwrap(controller.currentSession?.id), asked = try busy(RoundFocus.start("Écrire", in: controller))
        XCTAssertEqual(asked.name, "Lire"); XCTAssertFalse(asked.isLocked); XCTAssertEqual(controller.currentSession?.id, id)
        XCTAssertEqual(try busy(RoundFocus.replace(asked, with: "Écrire", in: controller, confirm: { false })), asked)
        XCTAssertEqual(controller.currentSession?.id, id, "its Surveillance was not confirmed")
        now = now.addingTimeInterval(120)
        XCTAssertNil(RoundFocus.replace(asked, with: "Écrire", in: controller, confirm: { true }))
        XCTAssertEqual(controller.currentSession?.intent, "Écrire"); XCTAssertNotEqual(controller.currentSession?.id, id)
    }
    /// The yes was for another session: it is asked again.
    func testAYesIsForOneSessionOnly() throws {
        let controller = try controller()
        try controller.startSession(intent: "Lire", mode: FocusMode(minutes: 50))
        let asked = try busy(RoundFocus.start("Écrire", in: controller))
        now = now.addingTimeInterval(120)
        try controller.stopSession(); try controller.startSession(intent: "Dessiner", mode: FocusMode(minutes: 50))
        let again = try busy(RoundFocus.replace(asked, with: "Écrire", in: controller, confirm: { XCTFail("nothing to confirm"); return true }))
        XCTAssertEqual(again.name, "Dessiner"); XCTAssertEqual(controller.currentSession?.intent, "Dessiner")
    }
    func testALockedSessionIsNeverStopped() throws {
        let list = BlockList(name: "Sites", sites: [.init(pattern: "example.org")])
        let blocking = BlockingController(document: BlockingDocument(lists: [list]), clock: { self.now }, continuous: { self.now.timeIntervalSince1970 })
        let controller = try controller(blocking)
        try controller.startSession(intent: "Lire", mode: FocusMode(minutes: 50), blockListIds: [list.id], lock: true)
        let asked = try busy(RoundFocus.start("Écrire", in: controller))
        XCTAssertTrue(asked.isLocked); XCTAssertTrue(asked.blocks); XCTAssertNil(RoundFocus.detail(.busy(asked)))
        _ = RoundFocus.replace(asked, with: "Écrire", in: controller, confirm: { XCTFail("nothing to confirm"); return true })
        XCTAssertEqual(controller.currentSession?.intent, "Lire"); XCTAssertEqual(blocking.activeBlocks.count, 1)
    }
}
#endif
