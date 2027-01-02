#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import LocalHistoryApp

/// Mathis, 2026-12-08: « Test123 » typed for « test123 ». Every blocking password field says « Verr. Maj activé »
/// while Caps Lock is on; a refusal says « Attention aux majuscules » and the tries left.
@MainActor final class BlockingPasswordHelpTests: XCTestCase {
    func testARefusalSaysToMindCapitalsAndTheTriesLeft() {
        XCTAssertEqual(BlockingPasswordHelp.wrongMessage(remaining: 4),
                       "Mot de passe incorrect. Attention aux majuscules. Encore 4 essais avant une attente.")
        XCTAssertEqual(BlockingPasswordHelp.wrongMessage(remaining: 1),
                       "Mot de passe incorrect. Attention aux majuscules. Encore 1 essai avant une attente.")
        XCTAssertEqual(BlockingPasswordHelp.wrongMessage(remaining: 0), "Mot de passe incorrect. Attention aux majuscules.")
    }

    /// The block screen's « Saisir le code… », « Arrêter avec le mot de passe… », the rule and red screen stops,
    /// the Jev stop: one sentence everywhere.
    func testEverySurfaceUsesTheSameWords() {
        let words = BlockingPasswordHelp.wrongMessage(remaining: 3)
        XCTAssertEqual(BlockingCodeReleaseView.message(.wrong(remaining: 3)), words)
        XCTAssertEqual(BlockingPasswordSheet.wrongMessage(remaining: 3, purpose: .unlock(UUID(), what: "")), words)
        XCTAssertEqual(RedScreenPasswordSheet.text(.wrong(remaining: 3)), words)
        XCTAssertEqual(JevStopGate.refusal(.password, typed: "no", verify: { _ in .wrong(remaining: 3) }), words)
    }

    func testTestsAndRendersNeverReadTheRealKeyboard() {
        XCTAssertFalse(BlockingPasswordHelp.capsLockIsOn())
    }

    func testTheAlertLabelShowsOnlyWhileCapsLockIsOn() {
        XCTAssertTrue(CapsLockLabel.make().isHidden)
        XCTAssertFalse(CapsLockLabel.make(fixed: true).isHidden)
        let keyboard = BlockingPasswordHelp.capsLockIsOn
        defer { BlockingPasswordHelp.capsLockIsOn = keyboard }
        BlockingPasswordHelp.capsLockIsOn = { true }
        let label = CapsLockLabel.make()
        XCTAssertFalse(label.isHidden)
        XCTAssertEqual(label.stringValue, "⇪ Verr. Maj activé")
        label.show(false)
        XCTAssertTrue(label.isHidden)
    }

    func testTheAlertAccessoryKeepsTheFieldThenCapsLockThenTheNote() throws {
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 360, height: 24))
        let plain = try XCTUnwrap(BlockingPasswordHelp.accessory(field) as? NSStackView)
        XCTAssertEqual(plain.frame.width, 360)
        XCTAssertTrue(plain.views.first === field)
        XCTAssertTrue(plain.views.last is CapsLockLabel)

        let other = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 380, height: 24))
        let note = BlockListAskWindow.makeNote()
        XCTAssertTrue(note.isHidden, "no refusal yet")
        let asked = try XCTUnwrap(BlockingPasswordHelp.accessory(other, note: note, capsLock: true) as? NSStackView)
        XCTAssertEqual(asked.views.count, 3)
        XCTAssertTrue(asked.views[1] is CapsLockLabel)
        XCTAssertFalse(asked.views[1].isHidden)
        XCTAssertTrue(asked.views[2] === note)
        XCTAssertGreaterThan(asked.frame.height, plain.frame.height)
    }

    /// Source guard: a file with a secure field shows the Caps Lock help. The Jev key sheet is not a blocking password.
    func testEveryBlockingPasswordFieldHasTheCapsLockHelp() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/LocalHistoryApp")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        var withField = 0
        for case let file as URL in files where file.pathExtension == "swift" && file.lastPathComponent != "JevConnectionSheet.swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            let fields = text.components(separatedBy: "SecureField(").count - 1 + text.components(separatedBy: "NSSecureTextField(").count - 1
            guard fields > 0 else { continue }
            withField += 1
            let helps = text.components(separatedBy: "CapsLockNotice(fixed:").count - 1
                + text.components(separatedBy: "BlockingPasswordHelp.accessory(").count - 1
            XCTAssertGreaterThan(helps, 0, "\(file.lastPathComponent): a password field without « Verr. Maj activé »")
        }
        // Six files since 2027-01-02: the quit window uses the field of `ProofWindow`, no longer its own in `AppDelegate`.
        XCTAssertGreaterThanOrEqual(withField, 6, "the guard reads the app sources")
    }
}
#endif
