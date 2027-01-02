import Foundation
import XCTest
@testable import LocalHistoryCore

final class GoalongGlobalPauseTests: XCTestCase {
    private func root() throws -> URL {
        let value = FileManager.default.temporaryDirectory.appendingPathComponent("goalong-pause-test-\(UUID())")
        try FileManager.default.createDirectory(at: value, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: value) }
        return value
    }
    func testMissingPauseIsInactiveAndDoesNotCreateAFile() throws {
        let root = try root()
        XCTAssertFalse(GoalongGlobalPause.isPaused(in: root))
        XCTAssertEqual(try GoalongGlobalPause.admit(in: root), "initial")
        XCTAssertFalse(FileManager.default.fileExists(atPath: GoalongGlobalPause.file(in: root).path))
    }
    func testPausePersistsAndDoesNotChangeSourceOrSharingChoices() throws {
        let root = try root()
        let preferences = root.appendingPathComponent("capability-consent.json")
        let original = Data("synthetic preferences must remain unchanged".utf8)
        try original.write(to: preferences)
        let pause = try GoalongGlobalPause.setPaused(true, in: root, recordingWasPaused: true)
        XCTAssertTrue(pause.paused)
        XCTAssertTrue(GoalongGlobalPause.load(in: root).recordingWasPaused)
        XCTAssertThrowsError(try GoalongGlobalPause.admit(in: root))
        XCTAssertEqual(try Data(contentsOf: preferences), original)
        XCTAssertEqual((try FileManager.default.attributesOfItem(atPath: GoalongGlobalPause.file(in: root).path)[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        try GoalongGlobalPause.setPaused(false, in: root)
        XCTAssertFalse(GoalongGlobalPause.isPaused(in: root))
        XCTAssertEqual(try Data(contentsOf: preferences), original)
    }
    func testPauseResumeInvalidatesWorkAdmittedBeforePause() throws {
        let root = try root()
        let old = try GoalongGlobalPause.admit(in: root)
        try GoalongGlobalPause.setPaused(true, in: root)
        try GoalongGlobalPause.setPaused(false, in: root)
        XCTAssertThrowsError(try GoalongGlobalPause.revalidate(old, in: root))
        let current = try GoalongGlobalPause.admit(in: root)
        XCTAssertNoThrow(try GoalongGlobalPause.revalidate(current, in: root))
        XCTAssertEqual(try GoalongGlobalPause.setPaused(false, in: root).revision, current)
    }
    /// What another process writes: a new file put in place of the old one, no word to this one.
    private func writeFromOutside(paused: Bool, in root: URL) throws {
        var value = GoalongGlobalPause(); value.paused = paused; value.revision = UUID().uuidString
        try JSONEncoder().encode(value).write(to: GoalongGlobalPause.file(in: root), options: .atomic)
    }
    /// T-portage R16: the very next call on the main thread sees a pause made, changed or taken back elsewhere.
    func testLiveSeesAPauseOfAnotherProcessAtOnce() throws {
        let root = try root()
        XCTAssertFalse(GoalongGlobalPause.live(in: root, within: .seconds(5)).blocksActivity)
        for paused in [true, false, true, false] {
            try writeFromOutside(paused: paused, in: root)
            XCTAssertEqual(GoalongGlobalPause.live(in: root, within: .seconds(5)).blocksActivity, paused)
        }
        try Data("bad json".utf8).write(to: GoalongGlobalPause.file(in: root))
        XCTAssertTrue(GoalongGlobalPause.live(in: root, within: .seconds(5)).invalid)
        try FileManager.default.removeItem(at: GoalongGlobalPause.file(in: root))
        XCTAssertFalse(GoalongGlobalPause.live(in: root, within: .seconds(5)).blocksActivity)
        try GoalongGlobalPause.setPaused(true, in: root)
        XCTAssertTrue(GoalongGlobalPause.live(in: root, within: .seconds(5)).blocksActivity)
    }
    /// A disk that hangs (607 ms seen) no longer holds the main thread; its answer is there as soon as it comes.
    func testLiveDoesNotWaitForASlowDisk() throws {
        let root = try root()
        _ = GoalongGlobalPause.load(in: root)
        try writeFromOutside(paused: true, in: root)
        let gate = DispatchSemaphore(value: 0), looked = expectation(description: "the disk answered")
        GoalongGlobalPause.beforeLook = { if !Thread.isMainThread { gate.wait() } }
        defer { GoalongGlobalPause.beforeLook = nil }
        let start = ProcessInfo.processInfo.systemUptime
        for _ in 0..<50 { XCTAssertFalse(GoalongGlobalPause.live(in: root).blocksActivity) }
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        XCTAssertLessThan(elapsed, 0.1, "One wait for 50 questions, then the last answer")
        XCTAssertTrue(GoalongGlobalPause.load(in: root).blocksActivity, "What records still asks the disk")
        GoalongGlobalPause.beforeLook = nil
        gate.signal()
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) { looked.fulfill() }
        wait(for: [looked], timeout: 5)
        XCTAssertTrue(GoalongGlobalPause.live(in: root, within: .seconds(5)).blocksActivity)
        FileHandle.standardError.write(Data(String(format: "[repeated-work] pause asked 50 times on a hung disk: %.1f ms\n", elapsed * 1_000).utf8))
    }
    func testRepairSetsDamagedFileAsideAndResumes() throws {
        let root = try root(), file = GoalongGlobalPause.file(in: root)
        try Data("bad json".utf8).write(to: file)
        XCTAssertTrue(GoalongGlobalPause.isPaused(in: root), "Damaged file keeps tracking paused until repair")
        let repaired = try GoalongGlobalPause.repairAndResume(in: root)
        XCTAssertFalse(repaired.blocksActivity)
        XCTAssertFalse(GoalongGlobalPause.isPaused(in: root))
        let names = try FileManager.default.contentsOfDirectory(atPath: root.path)
        let aside = names.filter { $0.hasPrefix("global-pause.damaged-") }
        XCTAssertEqual(aside.count, 1)
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent(aside[0])), Data("bad json".utf8))
        XCTAssertFalse(names.contains { $0.hasPrefix(".pause-") })
    }
    func testRepairHandlesOversizedAndNonRegularFilesAndLeavesHealthyOnesAlone() throws {
        let root = try root(), file = GoalongGlobalPause.file(in: root)
        try Data(repeating: 65, count: 9000).write(to: file)
        XCTAssertFalse(try GoalongGlobalPause.repairAndResume(in: root).blocksActivity)
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        XCTAssertTrue(GoalongGlobalPause.isPaused(in: root))
        XCTAssertFalse(try GoalongGlobalPause.repairAndResume(in: root).blocksActivity)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasPrefix("global-pause.damaged-") }.count, 2)
        try GoalongGlobalPause.setPaused(true, in: root)
        let healthy = try Data(contentsOf: file)
        XCTAssertThrowsError(try GoalongGlobalPause.repairAndResume(in: root), "A readable pause is never overwritten by repair")
        XCTAssertEqual(try Data(contentsOf: file), healthy)
        XCTAssertTrue(GoalongGlobalPause.isPaused(in: root))
    }
    func testUnreadableAndOversizedPauseFailClosed() throws {
        let root = try root(), file = GoalongGlobalPause.file(in: root)
        try Data("bad json".utf8).write(to: file)
        XCTAssertTrue(GoalongGlobalPause.load(in: root).invalid)
        XCTAssertThrowsError(try GoalongGlobalPause.setPaused(false, in: root))
        try Data(repeating: 65, count: 9000).write(to: file)
        XCTAssertTrue(GoalongGlobalPause.isPaused(in: root))
    }
    func testLinkedMissingPauseCannotBeMistakenForNoPause() throws {
        let root = try root(), file = GoalongGlobalPause.file(in: root)
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: root.appendingPathComponent("missing"))
        XCTAssertTrue(GoalongGlobalPause.isPaused(in: root))
    }
}
