#if os(macOS)
import AppKit
import Combine
import SwiftUI
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// 2027-01-02 (40): « Bilan de la semaine », at the bottom of the Journal, did nothing under a real click, or opened Tendances without
/// the review. Real mouse events in the real window, hidden, with the page of the review kept alive behind the Journal.
@MainActor final class WeekReviewClickTests: XCTestCase {
    private func click(_ point: CGPoint, in window: NSWindow) {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { continue }
            window.sendEvent(event)
            GalleryRenderer.pump(0.03)
        }
    }
    private func wait(_ seconds: TimeInterval = 4, until done: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while !done(), Date() < end { GalleryRenderer.pump(0.03) }
        return done()
    }
    private func scrollToTheBottom(_ view: NSView) {
        if let scroll = view as? NSScrollView, let page = scroll.documentView {
            scroll.contentView.scroll(to: NSPoint(x: 0, y: max(0, page.frame.height - scroll.contentView.bounds.height)))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
        view.subviews.forEach(scrollToTheBottom)
    }
    /// What is under this point, for the message of a failure.
    private func under(_ point: CGPoint, in window: NSWindow) -> String {
        guard let content = window.contentView else { return "no content" }
        var names: [String] = [], view = content.hitTest(content.superview?.convert(point, from: nil) ?? point)
        while let one = view, names.count < 6 { names.append(String(describing: type(of: one)).prefix(50) + " \(one.frame.integral)"); view = one.superview }
        return names.joined(separator: " < ")
    }

    func testTheRowOfTheJournalOpensTheReviewAtEveryRealClick() throws {
        try GalleryRenderer.withPreparedApplication {
            let ctx = GalleryContext()
            defer { ctx.finish() }
            try GalleryStateReset.all(home: ctx.home)
            var built: DashboardViewModel?
            let entry = GalleryCatalog.dashboard("test/bilan-clics", section: .history, sizes: [.window], fixture: .classified,
                                                 reached: { JournalDayModel.inFlight == 0 }, prepare: { ctx in
                ctx.defaults.set(true, forKey: GoalongNewInterface.key)
                GoalongNewInterface.currentOverride = true
                _ = try GalleryWeek.use(.full, ctx)
                ctx.cleanups.append { GoalongNewInterface.currentOverride = nil; WeekReviewRoute.shared.close() }
            }, configure: { model, _ in built = model })
            WeekReviewRoute.shared.close()
            let screen = try KeyAudit(entry, ctx: ctx)
            defer { screen.close() }
            let model = try XCTUnwrap(built), week = WeekReviewRoute.Place.week(HabitDay(model.navigationStore.selectedDay).monday)
            // The second and the third time, the page of the review is there already, hidden.
            for round in 1...3 {
                XCTAssertTrue(wait { screen.nodes().contains { $0.id == "journal-week-review" } }, "click \(round): no row")
                // The day goes on being laid out: the row must have stopped.
                scrollToTheBottom(screen.host); GalleryRenderer.pump(0.3); scrollToTheBottom(screen.host); GalleryRenderer.pump(0.2)
                let row = try XCTUnwrap(screen.nodes().first { $0.id == "journal-week-review" })
                let point = screen.window.convertPoint(fromScreen: CGPoint(x: row.frame.midX, y: row.frame.midY))
                XCTAssertTrue(screen.window.contentLayoutRect.contains(point), "click \(round): the row is not in the window, \(point)")
                let what = under(point, in: screen.window)
                click(point, in: screen.window)
                XCTAssertTrue(wait { model.navigationStore.selectedSection == .overview }, "click \(round): nothing answered at \(point), under it \(what)")
                XCTAssertTrue(wait { screen.nodes().contains { $0.id == "week-review-back" } }, "click \(round): Tendances without the review")
                XCTAssertEqual(WeekReviewRoute.shared.place, week, "click \(round)")
                model.selectSection(.history)
                XCTAssertTrue(wait { WeekReviewRoute.shared.place == nil }, "the review closes when another page is asked")
            }
        }
    }

    // MARK: The cause

    private final class Heard: ObservableObject { let requests = PassthroughSubject<Int, Never>(); var all: [String] = [] }
    private struct Page: View {
        let name: String
        let heard: Heard
        var body: some View {
            if name == "review" {
                Color.clear.onReceive(heard.requests) { _ in heard.all.append("bare") }.onReceiveWhileShown(heard.requests) { _ in heard.all.append("while shown") }
            } else {
                Button { heard.all = []; heard.requests.send(1); heard.all.append("opened") } label: { Color.gray.frame(maxWidth: .infinity, maxHeight: .infinity) }.buttonStyle(.plain)
            }
        }
    }
    private struct Root: View {
        let name: String
        let heard: Heard
        var body: some View { DashboardKeptPages(key: name) { Page(name: name, heard: heard) } }
    }

    /// A hidden page is frozen, not gone: a bare `onReceive` still hears what the click of another page sends.
    func testAHiddenPageDoesNotHearTheClickOfAnother() throws {
        try GalleryRenderer.withPreparedApplication {
            let heard = Heard()
            let window = KeyAuditWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let host = DashboardWindowContent(rootView: Root(name: "review", heard: heard))
            window.contentView = host
            window.orderFrontRegardless()
            defer { window.orderOut(nil); window.contentView = nil; window.close() }
            GalleryRenderer.pump(0.3)
            heard.requests.send(0); GalleryRenderer.pump(0.1)
            XCTAssertTrue(heard.all.contains("while shown"), "shown, it listens")
            host.setRootView(Root(name: "journal", heard: heard)); GalleryRenderer.pump(0.3)
            click(CGPoint(x: 200, y: 150), in: window); GalleryRenderer.pump(0.2)
            print("[40] order heard: \(heard.all)")
            XCTAssertTrue(heard.all.contains("opened"), "the click was lost")
            XCTAssertFalse(heard.all.contains("while shown"))
        }
    }
}
#endif
