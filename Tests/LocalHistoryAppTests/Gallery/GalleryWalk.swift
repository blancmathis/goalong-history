#if os(macOS)
import AppKit
import XCTest
@testable import LocalHistoryApp

/// A page of the gallery used with real clicks and real keys, in a window nobody sees.
@MainActor struct GalleryWalk {
    let screen: KeyAudit
    var window: NSWindow { screen.window.attachedSheet ?? screen.window }
    /// Nil after three seconds.
    func find(_ id: String) -> KeyAudit.Node? {
        let end = Date().addingTimeInterval(3)
        repeat {
            if let node = screen.nodes(in: window).first(where: { ($0.id == id || $0.label == id) && $0.frame.width > 0 }) { return node }
            GalleryRenderer.pump(0.05)
        } while Date() < end
        return nil
    }
    /// The accessibility tree only says where it is; the click is a real one.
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
    func escape() { screen.key("\u{1b}", 53, in: window); GalleryRenderer.pump(0.25) }
    /// What ⌘V does, without the clipboard of the person.
    func paste(_ text: String, line: UInt = #line) {
        guard let field = window.firstResponder as? NSTextView else { return XCTFail("no cursor", line: line) }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.clearContents(); board.setString(text, forType: .string)
        XCTAssertTrue(field.readSelection(from: board), line: line); GalleryRenderer.pump(0.25)
    }
}

extension GalleryWalk {
    static func on(_ id: String, _ body: (GalleryWalk) throws -> Void) throws {
        try GallerySmokeTests.requireWindowServer()
        let entry = try XCTUnwrap(GalleryCatalog.all.first { $0.id == id })
        try GalleryRenderer.withPreparedApplication {
            try KeyAudit.withFullKeyboard {
                let ctx = GalleryContext()
                defer { ctx.finish() }
                try GalleryStateReset.all(home: ctx.home)
                let screen = try KeyAudit(entry, ctx: ctx)
                defer { screen.close() }
                // Nothing below the edge: a click must land.
                screen.window.setContentSize(NSSize(width: 1_240, height: 1_500)); GalleryRenderer.pump(0.3)
                KeyAudit.answersAsKey(screen.window)
                try body(GalleryWalk(screen: screen))
            }
        }
    }
}
#endif
