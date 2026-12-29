import Foundation
import XCTest
@testable import LocalHistoryCore

/// T-portage L1: « Temps sans geste » describes a part of the counted time and never changes it.
final class GoalongQuietTimeTests: XCTestCase {
    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian); value.timeZone = TimeZone(secondsFromGMT: 0)!; return value
    }
    private var day: Date { calendar.date(from: .init(year: 2026, month: 9, day: 24))! }
    private var now: Date { day.addingTimeInterval(86_400) }

    private func row(_ time: Double, idle: Double, limit: Int = 300, visible: Bool = true, evidence: ForegroundActivityEvidence? = nil,
                     kind: EventKind = .heartbeat, suppression: SuppressionReason? = nil, app: String = "Reader") -> HistoryEvent {
        let at = day.addingTimeInterval(time)
        return HistoryEvent(sessionID: "test", timestamp: at, kind: kind, app: .init(name: app, bundleIdentifier: "test." + app, processIdentifier: 42),
            suppressionReason: suppression,
            metadata: ForegroundUsageObservation(observedAt: at, idleSeconds: idle, idleLimitSeconds: limit, isForegroundVisible: visible,
                                                 evidence: evidence).metadata(at: at))
    }
    private func old(_ time: Double) -> HistoryEvent {
        HistoryEvent(sessionID: "test", timestamp: day.addingTimeInterval(time), kind: .heartbeat,
                     app: .init(name: "Reader", bundleIdentifier: "test.Reader", processIdentifier: 42))
    }
    private func quiet(_ rows: [HistoryEvent]) -> GoalongQuietTime { .build(events: rows, day: day, now: now, calendar: calendar) }
    private func active(_ rows: [HistoryEvent]) -> TimeInterval {
        GoalongLocalAnalytics.build(events: rows, day: day, now: now, calendar: calendar).activeSeconds
    }

    func testTheTimeFromOneToFiveMinutesIsSaidApartAndTheTotalStays() {
        let rows = stride(from: 0.0, through: 1_200, by: 30).map { row($0, idle: $0) }
        XCTAssertEqual(active(rows), 300, accuracy: 0.01)
        XCTAssertEqual(quiet(rows).measuredSeconds, 300, accuracy: 0.01)
        XCTAssertEqual(quiet(rows).seconds, 240, accuracy: 0.01, "The first minute after a gesture is not quiet; the time after the limit is not counted")
    }

    func testAGestureEndsTheQuietTimeWhereItHappened() {
        XCTAssertEqual(quiet([row(0, idle: 50), row(30, idle: 10)]).seconds, 10, accuracy: 0.01, "From 10 s to the gesture at 20 s")
        XCTAssertEqual(quiet([row(0, idle: 0), row(30, idle: 30), row(60, idle: 0, kind: .mouseClick), row(90, idle: 30)]).seconds, 0)
    }

    func testARecognisedVideoOrCallIsNotQuietTime() {
        for evidence in [ForegroundActivityEvidence.mediaPlayback, .call, .displayAssertion] {
            let rows = stride(from: 0.0, through: 600, by: 30).map { row($0, idle: $0, evidence: evidence) }
            XCTAssertEqual(quiet(rows).seconds, 0); XCTAssertEqual(quiet(rows).measuredSeconds, active(rows), accuracy: 0.01)
        }
    }

    func testTheRecordedLimitIsKept() {
        let long = stride(from: 0.0, through: 1_200, by: 30).map { row($0, idle: $0, limit: 1_800) }
        XCTAssertEqual(quiet(long).seconds, 1_140, accuracy: 0.01)
        let screenOn = stride(from: 0.0, through: 60, by: 30).map { row($0, idle: 9_999, limit: 0) }
        XCTAssertEqual(quiet(screenOn).seconds, active(screenOn), accuracy: 0.01)
    }

    func testHolesHiddenWindowsAndPrivateTimeAreNotQuietTime() {
        XCTAssertEqual(quiet([row(0, idle: 100), row(200, idle: 299)]).seconds, 0, "A gap is not an observation")
        XCTAssertEqual(quiet([row(0, idle: 100, visible: false), row(30, idle: 130)]).seconds, 0)
        XCTAssertEqual(quiet([row(0, idle: 100, suppression: .privateBrowserWindow), row(30, idle: 130)]).seconds, 0)
        XCTAssertEqual(quiet([row(0, idle: 100)]).seconds, 0, "The last row has no end")
    }

    func testADayFromBeforeTheMeasureIsNotAZero() {
        let value = quiet([old(0), old(30), old(60)])
        XCTAssertEqual(value.measuredSeconds, 0); XCTAssertEqual(value.unmeasuredSeconds, 60, accuracy: 0.01)
        XCTAssertNil(ForegroundUsageObservation.quietInterval(after: old(0), until: day.addingTimeInterval(30)))
    }

    func testApplicationsAreSummedLongestFirst() {
        let value = quiet([row(0, idle: 100, app: "A"), row(30, idle: 130, app: "B"), row(90, idle: 190, app: "A"), row(100, idle: 200, app: "A")])
        XCTAssertEqual(value.applications.map(\.name), ["B", "A"])
        XCTAssertEqual(value.applications.map(\.seconds).reduce(0, +), value.seconds, accuracy: 0.01)
        XCTAssertEqual(value.seconds, 100, accuracy: 0.01)
    }
}
