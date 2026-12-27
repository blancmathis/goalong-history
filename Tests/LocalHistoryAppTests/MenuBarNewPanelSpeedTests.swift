#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import LocalHistoryApp

/// The panel of the new interface opens as fast as the one before it: same model, first layout and first drawing of both,
/// in turns, so a busy Mac slows both alike.
final class MenuBarNewPanelSpeedTests: XCTestCase {
    @MainActor func testTheNewPanelOpensAsFastAsTheFormerOne() throws {
        try GalleryRenderer.withPreparedApplication {
            let ctx = GalleryContext()
            defer { ctx.finish(); GoalongNewInterface.currentOverride = nil }
            let model = GalleryCatalog.menuBarModel(ctx, redScreen: RedScreenState())
            model.light = ctx.keep(GalleryLamps())
            model.prepared = ctx.keep(PreparedSessionStore(defaults: ctx.defaults))
            @MainActor func open(new: Bool) -> Double {
                GoalongNewInterface.currentOverride = new
                let start = ProcessInfo.processInfo.systemUptime
                autoreleasepool {
                    let presenter = MenuBarPanelPresenter()
                    presenter.install(model: model)
                    presenter.prepareToShow()
                    guard let view = presenter.popover.contentViewController?.view else { return XCTFail("no view") }
                    view.setFrameSize(NSSize(width: MenuBarPanelView.width, height: presenter.shownHeight))
                    guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return XCTFail("no drawing") }
                    view.layoutSubtreeIfNeeded(); view.cacheDisplay(in: view.bounds, to: bitmap)
                    let height = presenter.shownHeight
                    XCTAssertGreaterThan(height, 200)
                }
                return (ProcessInfo.processInfo.systemUptime - start) * 1_000
            }
            // The first openings build the shared drawings and fonts of each.
            _ = open(new: false); _ = open(new: true)
            var former: [Double] = [], new: [Double] = []
            for _ in 0..<9 { former.append(open(new: false)); new.append(open(new: true)) }
            let (was, now) = (former.sorted()[4], new.sorted()[4])
            print("PANEL_OPEN former \(Int(was)) ms, new \(Int(now)) ms")
            XCTAssertLessThan(now, was * 1.25 + 5, "former \(was) ms, new \(now) ms")
        }
    }
}
#endif
