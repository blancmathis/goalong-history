#if os(macOS)
import AppKit
import XCTest
@testable import LocalHistoryApp

/// The routines used with real clicks and real keys, in a window nobody sees (T-portage R8a-2).
@MainActor final class RoutinesWalkTests: XCTestCase {
    @MainActor private struct Walk {
        let screen: KeyAudit
        var window: NSWindow { screen.window.attachedSheet ?? screen.window }

        func find(_ id: String) -> KeyAudit.Node? {
            let end = Date().addingTimeInterval(3)
            repeat {
                if let node = screen.nodes(in: window).first(where: { $0.id == id && $0.frame.width > 0 }) { return node }
                GalleryRenderer.pump(0.05)
            } while Date() < end
            return nil
        }
        func click(_ id: String, line: UInt = #line) {
            guard let node = find(id) else { return XCTFail("\(id) is not on the screen", line: line) }
            let window = window, point = window.convertPoint(fromScreen: NSPoint(x: node.frame.midX, y: node.frame.midY))
            func event(_ type: NSEvent.EventType) -> NSEvent? {
                NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                   context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)
            }
            guard let down = event(.leftMouseDown), let up = event(.leftMouseUp) else { return XCTFail("no event", line: line) }
            KeyAudit.answersAsKey(window)
            // A text field waits for the release inside the press: it is already in the queue then.
            NSApp.postEvent(up, atStart: false)
            window.sendEvent(down)
            if let left = NSApp.nextEvent(matching: .leftMouseUp, until: .distantPast, inMode: .default, dequeue: true) { window.sendEvent(left) }
            GalleryRenderer.pump(0.25)
        }
        func type(_ text: String) { for letter in text { screen.key(String(letter), 0, in: window) }; GalleryRenderer.pump(0.1) }
        func enter() { screen.key("\r", 36, in: window); GalleryRenderer.pump(0.25) }
        func erase() { screen.key("\u{7f}", 51, in: window); GalleryRenderer.pump(0.1) }
    }
    private func walk(_ id: String, _ body: (Walk) throws -> Void) throws {
        try GallerySmokeTests.requireWindowServer()
        let entry = try XCTUnwrap(GalleryCatalog.all.first { $0.id == id })
        try GalleryRenderer.withPreparedApplication {
            try KeyAudit.withFullKeyboard {
                let ctx = GalleryContext()
                defer { ctx.finish() }
                try GalleryStateReset.all(home: ctx.home)
                let screen = try KeyAudit(entry, ctx: ctx)
                defer { screen.close() }
                screen.window.setContentSize(NSSize(width: 1_240, height: 1_500)); GalleryRenderer.pump(0.3)
                KeyAudit.answersAsKey(screen.window)
                try body(Walk(screen: screen))
            }
        }
    }

    func testAReadyRoutineFillsTheSheetAndOnlyItsButtonAddsIt() throws {
        try walk("routines/fiche-nouvelle") { walk in
            let center = RoutinesCenter.current
            center.routines.map(\.id).forEach { center.delete($0) }
            GalleryRenderer.pump(0.3)
            walk.click("routine-name"); walk.type("Lever")
            walk.click("routine-template-morning")
            XCTAssertTrue(center.routines.isEmpty, "« Matin » adds nothing by itself")
            XCTAssertNotNil(walk.find("routine-template-steps"))
            walk.click("routine-save")
            XCTAssertEqual(center.routines.map(\.name), ["Lever"], "the name written is kept")
            XCTAssertEqual(center.routines.first?.minute, 7 * 60); XCTAssertEqual(center.routines.first?.steps.isEmpty, false)
        }
    }
    func testStepsAreWrittenOneAfterTheOtherWithTheirLength() throws {
        try walk("routines/ouverte") { walk in
            let center = RoutinesCenter.current, id = try XCTUnwrap(center.unfolded)
            @MainActor func names() -> [String] { center.rules.routine(id)?.steps.map(\.name) ?? [] }
            let before = names().count
            walk.click("routine-add-step")
            walk.click("routine-own-step"); walk.type("Ranger"); walk.enter()
            walk.type("Arroser"); walk.enter()
            XCTAssertEqual(names().count, before + 2, "the sheet stays, and the field keeps the keyboard")
            XCTAssertTrue(Set(names()).isSuperset(of: ["Ranger", "Arroser"]))
            walk.click("routine-step-finish")
            let end = Date().addingTimeInterval(3)
            while walk.screen.window.attachedSheet != nil, Date() < end { GalleryRenderer.pump(0.05) }
            XCTAssertNil(walk.screen.window.attachedSheet)
            // « Se vider la tête », five minutes.
            walk.click("routine-step-1"); walk.click("routine-step-minutes"); walk.erase(); walk.type("45")
            walk.click("routine-step-save")
            XCTAssertEqual(center.rules.routine(id)?.steps.first?.seconds, 2_700)
        }
    }
    func testAStepPassedByMistakeIsTakenBack() throws {
        try walk("routines/joue-matin") { walk in
            let player = RoutinePlayer.current, first = try XCTUnwrap(player.step)
            XCTAssertNil(walk.screen.nodes(in: walk.window).first { $0.id == "routine-back" })
            walk.click("routine-Passer"); XCTAssertEqual(player.results.count, 1)
            walk.click("routine-back"); XCTAssertEqual(player.step?.id, first.id); XCTAssertTrue(player.results.isEmpty)
        }
    }
}
#endif
