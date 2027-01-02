#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// The first launch with a real mouse and a real keyboard, in an invisible window: what accessibility alone does not prove (D75).
@MainActor final class WelcomeJourneyTests: XCTestCase {
    /// One screen and the events sent to it. Accessibility only says where the things are.
    @MainActor private struct Hands {
        let screen: KeyAudit
        var window: NSWindow { screen.window }
        func pump(_ seconds: TimeInterval = 0.12) { GalleryRenderer.pump(seconds) }
        private var ids: String { Set(screen.nodes().map(\.id)).filter { $0.hasPrefix("welcome") }.sorted().joined(separator: " ") }
        func shows(_ id: String) -> Bool { screen.nodes().contains { $0.id == id } }
        private func point(_ id: String, last: Bool) -> CGPoint? {
            let found = screen.nodes().filter { $0.id == id && $0.frame.width > 0 }
            guard let node = last ? found.last : found.first else { return nil }
            return window.convertPoint(fromScreen: CGPoint(x: node.frame.midX, y: node.frame.midY))
        }
        private func mouse(_ type: NSEvent.EventType, _ point: CGPoint) -> NSEvent? {
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                               context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
        }
        func click(_ id: String, last: Bool = false, line: UInt = #line) {
            guard let point = point(id, last: last) else { return XCTFail("\(id) is not on screen: \(ids)", line: line) }
            guard let content = window.contentView, content.bounds.contains(content.convert(point, from: nil)) else { return XCTFail("\(id) is out of sight", line: line) }
            if let down = mouse(.leftMouseDown, point) { window.sendEvent(down) }
            if let up = mouse(.leftMouseUp, point) { window.sendEvent(up) }
            pump()
        }
        /// A field follows the mouse until it is released: the release waits in the queue.
        func clickField(_ id: String, last: Bool = false, line: UInt = #line) {
            guard let point = point(id, last: last) else { return XCTFail("\(id) is not on screen: \(ids)", line: line) }
            if let up = mouse(.leftMouseUp, point) { NSApp.postEvent(up, atStart: false) }
            if let down = mouse(.leftMouseDown, point) { window.sendEvent(down) }
            // A field that did not wait for it: left in the queue, the next button pressed would take it, and its click would be lost.
            while let up = NSApp.nextEvent(matching: .leftMouseUp, until: .distantPast, inMode: .default, dequeue: true) { window.sendEvent(up) }
            pump()
        }
        func type(_ text: String, code: UInt16 = 0, line: UInt = #line) {
            XCTAssertTrue(window.firstResponder is NSTextView, "no field has the keyboard for « \(text) »", line: line)
            for character in text.map(String.init) {
                guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                   context: nil, characters: character, charactersIgnoringModifiers: character, isARepeat: false, keyCode: code) else { continue }
                window.sendEvent(event)
            }
            pump()
        }
        func enter(line: UInt = #line) { type("\r", code: 36, line: line) }
    }

    private func onScreen(_ size: GallerySize = .fixed(1240, 790), ready: @escaping @MainActor () -> Bool = { true }, _ view: @escaping @MainActor (GalleryContext) throws -> AnyView, _ body: (Hands) throws -> Void) throws {
        try GallerySmokeTests.requireWindowServer()
        try GalleryRenderer.withPreparedApplication {
            let app = NSApplication.shared, enhanced = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"), was = app.accessibilityAttributeValue(enhanced)
            app.accessibilitySetValue(true, forAttribute: enhanced)
            defer { app.accessibilitySetValue(was ?? false, forAttribute: enhanced) }
            let ctx = GalleryContext()
            defer { ctx.finish() }
            let screen = try KeyAudit(GalleryEntry("test/onboarding", sizes: [size], clock: .injected, ready: { _ in ready() }, view: view), ctx: ctx)
            defer { screen.close() }
            let hands = Hands(screen: screen)
            hands.pump(0.3)
            try body(hands)
        }
    }
    private func questions(_ center: ProfileCenter, _ goals: GoalsCenter, people: WelcomePeople, _ body: (Hands) throws -> Void) throws {
        let seat = people.seat
        try onScreen(ready: { (seat?.center ?? center).isLoaded }, { ctx in
            ctx.defaults.set(true, forKey: GoalongNewInterface.key)
            GoalongNewInterface.currentOverride = true
            ProfileCenter.gallery = center; GoalsCenter.gallery = goals; WelcomePeople.gallery = people
            ctx.cleanups.append { GoalongNewInterface.currentOverride = nil; ProfileCenter.gallery = nil; GoalsCenter.gallery = nil; WelcomePeople.gallery = nil }
            return AnyView(WelcomeView(model: try GalleryFixtures.dashboardModel(ctx, .init(showWelcome: true)), system: GalleryWelcome.system(.init()), seat: seat))
        }, body)
    }
    private func center(_ folder: URL) -> ProfileCenter { ProfileCenter(profiles: .init(directory: folder, name: "profile"), drafts: .init(directory: folder, name: "welcome")) }

    /// Ten goals in a row with the keyboard, a reason in one's own words, back, quit in the middle, again: nothing is lost.
    func testThePersonOfThisMac() throws {
        let folder = try GalleryWelcome.folder("journey-me"), people = WelcomePeople(root: try GalleryWelcome.folder("journey-me-others"))
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = center(folder), goals = GoalsCenter(store: .init(directory: folder, name: "goals"), clock: { GalleryClock.now })
        let titles = (1...10).map { "Objectif \($0)" }
        try questions(first, goals, people: people) { hands in
            hands.type("Alex"); hands.click("welcome-continue")
            XCTAssertEqual(first.profile.firstName, "Alex")
            for (index, title) in titles.enumerated() {
                hands.type(title)
                if index < 9 { hands.enter() }
            }
            hands.clickField("welcome-goal-why", last: true)
            hands.type("Parce que oui")
            hands.click("welcome-back")
            XCTAssertTrue(hands.shows("welcome-question-hello"))
            XCTAssertEqual(goals.book.goals.map(\.title), titles); XCTAssertEqual(goals.book.goals.last?.why, "Parce que oui")
            hands.click("welcome-continue")
            XCTAssertTrue(hands.shows("welcome-question-goals"))
            hands.click("welcome-skip"); hands.click("welcome-skip"); hands.click("welcome-continue")
            XCTAssertTrue(hands.shows("welcome-question-blocks"))
            hands.clickField("welcome-site-field"); hands.type("lequipe.fr")
        }
        first.flush() // what quitting does
        let again = center(folder)
        try questions(again, goals, people: people) { hands in
            XCTAssertTrue(hands.shows("welcome-question-blocks"), "the same question")
            hands.click("welcome-continue")
            XCTAssertEqual(again.profile.sites, ["lequipe.fr"], "typed before quitting, never added by hand")
            XCTAssertNil(again.profile.day); XCTAssertNotNil(again.profile.workNight)
            XCTAssertEqual(goals.book.goals.count, 10)
        }
    }

    func testSomeoneElse() throws {
        let root = try GalleryWelcome.folder("journey-someone"), mine = try GalleryWelcome.folder("journey-someone-me")
        defer { try? FileManager.default.removeItem(at: root); try? FileManager.default.removeItem(at: mine) }
        let people = WelcomePeople(root: root), own = center(mine), goals = GoalsCenter(store: .init(directory: mine, name: "goals"), clock: { GalleryClock.now })
        people.start()
        let id = try XCTUnwrap(people.seat?.id)
        try questions(own, goals, people: people) { hands in
            XCTAssertFalse(hands.shows("welcome-from-file"), "the file is for the person of this Mac")
            hands.type("Sam"); hands.click("welcome-continue")
            hands.type("apprendre le piano"); hands.click("welcome-close")
        }
        XCTAssertNil(people.seat)
        XCTAssertEqual(people.people.first { $0.id == id }?.reply.goals.map(\.title), ["Apprendre le piano"], "« Fermer » keeps what was typed")
        people.resume(id)
        try questions(own, goals, people: people) { hands in
            XCTAssertTrue(hands.shows("welcome-question-goals"))
            hands.click("welcome-continue"); hands.click("welcome-continue")
            XCTAssertNotNil(people.seat?.center.profile.day)
            hands.click("welcome-close")
        }
        XCTAssertNotNil(WelcomePeople(root: root).people.first?.reply.workHours)
        XCTAssertEqual(own.profile, MemberProfile()); XCTAssertTrue(goals.book.goals.isEmpty)
    }

    /// The link of the first screen, the file, one click, the accesses.
    func testAFileFromTheFirstScreen() throws {
        let folder = try GalleryWelcome.folder("journey-file"), others = try GalleryWelcome.folder("journey-file-others")
        defer { try? FileManager.default.removeItem(at: folder); try? FileManager.default.removeItem(at: others) }
        let center = center(folder), goals = GoalsCenter(store: .init(directory: folder, name: "goals"), clock: { GalleryClock.now }), people = WelcomePeople(root: others)
        var reply = WelcomeReply()
        reply.firstName = "Zoé"; reply.goals = [.init(title: "Courir", kind: .ongoing)]
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("goalong-zoe-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(WelcomeExport([reply]).text.utf8).write(to: url)
        let panel = WelcomeSetupPanel.pick
        WelcomeSetupPanel.pick = { $0(url) }
        defer { WelcomeSetupPanel.pick = panel }
        try questions(center, goals, people: people) { hands in
            hands.type("Alex"); hands.click("welcome-from-file")
            XCTAssertNotNil(people.sheet?.setup); XCTAssertEqual(center.profile.firstName, "Alex", "what was typed is the « avant »")
        }
        let setup = try XCTUnwrap(people.sheet?.setup), end = Date().addingTimeInterval(5)
        while setup.phase == .reading, Date() < end { GalleryRenderer.pump(0.02) }
        var accesses = 0
        ProfileCenter.gallery = center; GoalsCenter.gallery = goals
        defer { ProfileCenter.gallery = nil; GoalsCenter.gallery = nil }
        try onScreen(.fixed(560, 620), { _ in AnyView(WelcomeSetupSheet(model: setup, onPick: {}, onAccess: { accesses += 1 }, onClose: {})) }) { hands in
            XCTAssertTrue(goals.book.goals.isEmpty)
            hands.click("welcome-setup-confirm")
            XCTAssertEqual(setup.phase, .placed); XCTAssertEqual(goals.book.goals.map(\.title), ["Courir"]); XCTAssertEqual(center.profile.firstName, "Zoé")
            hands.click("welcome-setup-access")
        }
        XCTAssertEqual(accesses, 1)
        people.goToAccesses()
        XCTAssertNil(people.sheet); XCTAssertEqual(center.draft.step, "calendar"); XCTAssertEqual(center.draft.answers.firstName, "Zoé")
    }
}
#endif
