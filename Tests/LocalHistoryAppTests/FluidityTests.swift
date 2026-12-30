#if os(macOS)
@testable import AgentActivity
import AppKit
import SwiftUI
import XCTest
@testable import LocalHistoryApp

/// The user walk of 2026-12-30: what froze the app or left half a sheet empty.
@MainActor final class FluidityTests: XCTestCase {
    private func folder(_ name: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("FluidityTests-\(name)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    /// The window loses the keyboard each time a sheet opens: it must not wait for a scan that holds the store.
    func testLosingTheKeyboardNeverWaitsForAScan() throws {
        let root = try folder("lock")
        let runtime = try AgentActivityRuntime(rootDirectory: root.appendingPathComponent("agent-activity-v2", isDirectory: true),
                                               executableURL: URL(fileURLWithPath: "/usr/bin/true"), sourceDiscovery: { [] }, onCaptured: { _ in })
        defer { runtime.stop() }
        let held = expectation(description: "held"), release = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            AgentActivityStore.holdingSharedLockForTesting { held.fulfill(); _ = release.wait(timeout: .now() + 5) }
        }
        wait(for: [held], timeout: 5)
        let start = ProcessInfo.processInfo.systemUptime
        runtime.dashboardDidBecomeHidden()
        let spent = ProcessInfo.processInfo.systemUptime - start
        release.signal()
        XCTAssertLessThan(spent, 0.05)
        runtime.waitForPendingScansForTesting()
    }

    /// An access check reads the chosen folders, never the index.
    func testStoredConfigurationDoesNotReadTheIndex() throws {
        let root = try folder("configuration").appendingPathComponent("agent-activity-v2", isDirectory: true)
        let store = try AgentActivityStore(rootDirectory: root)
        _ = try store.saveConfiguration(AgentActivityConfiguration(watchedFolders: [AgentWatchedFolder(id: "a", displayName: "Codex", path: "/tmp/a", provider: .codex)]))
        let index = Data("{ not an index".utf8)
        try index.write(to: store.indexFile)
        XCTAssertEqual(try AgentActivityStore.storedConfiguration(rootDirectory: root).watchedFolders.map(\.displayName), ["Codex"])
        XCTAssertEqual(try Data(contentsOf: store.indexFile), index, "The check wrote the index")
    }

    func testSheetBodyHeight() {
        typealias Body = GoalongSheetScrollLayout
        XCTAssertEqual(Body.height(content: 180, cap: 560, offered: nil), 180)
        XCTAssertEqual(Body.height(content: 900, cap: 560, offered: nil), 560)
        XCTAssertEqual(Body.height(content: 180, cap: 560, offered: 700), 180, "Never an empty half")
        XCTAssertEqual(Body.height(content: 900, cap: 560, offered: 300), 300, "A short window scrolls")
        XCTAssertEqual(Body.height(content: 900, cap: 560, offered: 20), 120)
        XCTAssertEqual(Body.height(content: 60, cap: 560, offered: 20), 60)
        XCTAssertEqual(Body.height(content: 180, cap: 560, offered: 0), 180, "The least of a sheet is its content: it grows with it")
        XCTAssertEqual(Body.height(content: 900, cap: 560, offered: 0), 560)
    }

    /// The sheet's first layout already has the content's height: AppKit sizes the sheet from it.
    func testSheetFitsItsContentFromTheFirstLayout() {
        func fitted(_ rows: Int) -> CGFloat {
            NSHostingView(rootView: VStack(spacing: 0) {
                GoalongSheetScroll(cap: 400) { VStack(spacing: 0) { ForEach(0..<rows, id: \.self) { _ in Color.clear.frame(height: 50) } } }
                Color.clear.frame(height: 40)
            }.frame(width: 300)).fittingSize.height
        }
        XCTAssertEqual(fitted(3), 190, accuracy: 1)
        XCTAssertEqual(fitted(20), 440, accuracy: 1)
    }

    /// AppKit grows a sheet when its least height grows, and a screen too short still shows the title and the foot.
    func testSheetGrowsWithItsContentAndKeepsItsFootInAShortWindow() {
        func height(_ rows: Int, in room: CGFloat) -> CGFloat {
            NSHostingController(rootView: VStack(spacing: 0) {
                Color.clear.frame(height: 60)
                GoalongSheetScroll(cap: 400) { VStack(spacing: 0) { ForEach(0..<rows, id: \.self) { _ in Color.clear.frame(height: 50) } } }
                Color.clear.frame(height: 1)
                Color.clear.frame(height: 40)
            }.frame(width: 300)).sizeThatFits(in: CGSize(width: 300, height: room)).height
        }
        XCTAssertEqual(height(3, in: 0), 251, accuracy: 1)
        XCTAssertEqual(height(4, in: 0), 301, accuracy: 1)
        XCTAssertEqual(height(20, in: 300), 300, accuracy: 1, "the body scrolls, nothing else is cut")
        XCTAssertEqual(height(20, in: 900), 501, accuracy: 1)
    }
}
#endif
