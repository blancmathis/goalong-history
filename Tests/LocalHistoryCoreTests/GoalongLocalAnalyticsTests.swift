import Foundation
import XCTest
@testable import LocalHistoryCore

final class GoalongLocalAnalyticsTests: XCTestCase {
    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian); value.timeZone = TimeZone(secondsFromGMT: 0)!; return value
    }
    private var day: Date { calendar.date(from: DateComponents(year: 2026, month: 9, day: 10))! }
    private func event(_ seconds: Double, app: String? = "Editor", host: String? = nil,
                       work: Bool? = true, confidence: Double = 0.9,
                       kind: EventKind = .heartbeat, suppression: SuppressionReason? = nil,
                       metadata: [String: String]? = nil) -> HistoryEvent {
        HistoryEvent(id: UUID().uuidString, sessionID: "fixture", timestamp: day.addingTimeInterval(seconds),
            kind: kind, app: app.map { .init(name: $0, bundleIdentifier: "fixture." + $0, processIdentifier: 1) },
            window: .init(title: "DO NOT RETAIN confidential title", role: nil, subrole: nil),
            url: host.map { .init(value: "https://" + $0 + "/private?token=secret", host: $0, redactionApplied: false) },
            classification: .init(category: "fixture", isWork: work, confidence: confidence, classifierVersion: "fixture-v1"),
            suppressionReason: suppression, metadata: metadata)
    }
    private func build(_ events: [HistoryEvent], now: Double = 86400) -> GoalongLocalAnalytics.Day {
        GoalongLocalAnalytics.build(events: events, day: day, now: day.addingTimeInterval(now), calendar: calendar)
            .applying(agentVerdicts(events))
    }
    func testConservationAndNoLeadingOrTrailingExtrapolation() {
        let result = build([event(3600), event(3660), event(3720, app: "Video", work: false), event(3780, app: "Notes", work: nil),
                            event(3840)])
        XCTAssertEqual(result.activeSeconds, 240)
        XCTAssertEqual(result.seconds(.work), 120)
        XCTAssertEqual(result.seconds(.other), 60)
        XCTAssertEqual(result.seconds(.unclassified), 60)
        XCTAssertEqual(result.seconds(.unobserved), 86400 - 240)
        XCTAssertEqual(result.segments.reduce(0) { $0 + $1.seconds }, 86400)
        XCTAssertTrue(zip(result.segments, result.segments.dropFirst()).allSatisfy { $0.end == $1.start })
    }
    func testFocusThresholdAndClassificationChangesDoNotChangeTheContext() {
        let events = (0...30).map { event(3600 + Double($0 * 60), work: $0 < 15) }
        let result = build(events)
        XCTAssertEqual(result.focus(minimumMinutes: 25).count, 1)
        XCTAssertEqual(result.focusSeconds(minimumMinutes: 25), 1800)
        XCTAssertEqual(result.focusSeconds(minimumMinutes: 50), 0)
        XCTAssertEqual(result.contextChanges, 0)
    }
    func testAppAndDomainChangesBreakFocusUnlessTheTaskIsTheSame() {
        let events = [event(0, host: "a.test", work: nil), event(60, host: "a.test", work: nil), event(120, host: "b.test", work: nil),
                      event(180, app: "Other", work: nil), event(240, app: "Other", work: nil)]
        let result = build(events)
        XCTAssertEqual(result.contextChanges, 2)
        XCTAssertEqual(result.sequences.count, 3)
        XCTAssertEqual(result.sequences.map(\.seconds), [120, 60, 60])
        let oneTask = build(events.map { event($0.timestamp.timeIntervalSince(day), app: $0.app?.name, host: $0.url?.host, work: true) })
        XCTAssertEqual(oneTask.contextChanges, 2, "Switches stay factual")
        XCTAssertEqual(oneTask.sequences.map(\.seconds), [240], "…but one task keeps one focus across apps and sites")
    }
    func testGapsNeverBecomeRestOrContinuousFocus() {
        let result = build([event(0), event(60), event(3600), event(3660)])
        XCTAssertEqual(result.activeSeconds, 120)
        XCTAssertEqual(result.seconds(.idle), 0)
        XCTAssertEqual(result.sequences.count, 2)
        XCTAssertEqual(result.contextChanges, 0)
    }
    func testExplicitGapCutsEvenShortIntervals() {
        let result = build([event(0), event(60, metadata: ["observation_gap": "true"]), event(120)])
        XCTAssertEqual(result.activeSeconds, 60)
        XCTAssertEqual(result.segments.first?.kind, .unobserved)
    }
    func testIdleSignalIsSeparateAndNeverAddedToActiveTime() {
        let result = build([event(0), event(60, metadata: ["idle_seconds": "95"]), event(120), event(180)])
        XCTAssertEqual(result.seconds(.idle), 120)
        XCTAssertEqual(result.activeSeconds, 60)
        XCTAssertEqual(result.focusSeconds(minimumMinutes: 1), 60)
    }
    func testFortyFiveMinuteCallWithoutAnyInputIsFullyCounted() {
        let rows: [HistoryEvent] = (0...180).map { (index: Int) -> HistoryEvent in
            let metadata: [String: String] = ["idle_seconds": String(3600 + index * 15), ForegroundActivityEvidence.metadataKey: "call"]
            return event(Double(index * 15), app: "Zoom", metadata: metadata)
        }
        let result = build(rows)
        XCTAssertEqual(result.activeSeconds, 2700)
        XCTAssertEqual(result.seconds(.idle), 0)
        XCTAssertEqual(result.focusSeconds(minimumMinutes: 25), 2700)
        XCTAssertEqual(GoalongLocalAnalytics.Period(days: [result]).usage().first?.seconds, 2700)
    }
    func testSilentVideoRetainsWebsiteTimeWithFocusedPlaybackEvidence() {
        let rows = (0...60).map { index in
            event(Double(index * 30), app: "Browser", host: "youtube.com", work: false,
                metadata: ["idle_seconds": "3600", ForegroundActivityEvidence.metadataKey: "media_playback"])
        }
        let result = build(rows)
        XCTAssertEqual(result.activeSeconds, 1800)
        XCTAssertEqual(result.seconds(.other), 1800)
        XCTAssertEqual(GoalongLocalAnalytics.Period(days: [result]).usage(websites: true).first?.seconds, 1800)
    }
    func testRecentInputStillProvesTheWebsiteWhenBrowserAlsoHoldsAnAssertion() {
        let metadata = ["idle_seconds": "5", ForegroundActivityEvidence.metadataKey: "display_assertion"]
        let result = build([event(0, host: "example.org", metadata: metadata), event(60, host: "example.org", metadata: metadata)])
        XCTAssertEqual(result.activeSeconds, 60)
        XCTAssertEqual(GoalongLocalAnalytics.Period(days: [result]).usage(websites: true).first?.seconds, 60)
    }

    func testProcessWideEvidenceCountsBrowserButNeverInventsWebsiteTime() {
        let metadata = ["idle_seconds": "3600", ForegroundActivityEvidence.metadataKey: "display_assertion"]
        let result = build([event(0, host: "example.org", metadata: metadata), event(60, metadata: metadata)])
        XCTAssertEqual(result.activeSeconds, 60)
        XCTAssertTrue(GoalongLocalAnalytics.Period(days: [result]).usage(websites: true).isEmpty)
    }
    func testCallStopAndAppSwitchDoNotEraseEarlierCallOrExtendLaterIdle() {
        let passive = ["idle_seconds": "3600", ForegroundActivityEvidence.metadataKey: "call"]
        let idle = ["idle_seconds": "3600"]
        let result = build([event(0, app: "Zoom", metadata: passive), event(30, app: "Zoom", metadata: passive),
            event(60, app: "Finder", metadata: idle), event(90, app: "Finder", metadata: idle)])
        XCTAssertEqual(result.activeSeconds, 60)
        XCTAssertEqual(result.seconds(.idle), 30)
        XCTAssertEqual(GoalongLocalAnalytics.Period(days: [result]).usage().map(\.name), ["Zoom"])
        let startsLater = build([event(0, metadata: idle), event(30, metadata: passive), event(60, metadata: passive)])
        XCTAssertEqual(startsLater.activeSeconds, 30)
        XCTAssertEqual(startsLater.seconds(.idle), 30)
    }
    func testPassiveEvidenceNeverBridgesSleepPrivatePauseOrMissingObservations() {
        let passive = ["idle_seconds": "3600", ForegroundActivityEvidence.metadataKey: "call"]
        let gap = build([event(0, metadata: passive), event(30, metadata: passive), event(3600, metadata: passive)])
        XCTAssertEqual(gap.activeSeconds, 30)
        for kind in [EventKind.systemSleep, .sessionLocked, .recordingPaused, .recorderStopped] {
            let result = build([event(0, metadata: passive), event(30, kind: kind), event(90), event(120)])
            XCTAssertEqual(result.activeSeconds, 60, "\(kind)")
        }
        let suppressed = event(0, suppression: .privateBrowserWindow, metadata: passive)
        XCTAssertNil(ForegroundActivityEvidence.evidence(in: suppressed))
        XCTAssertFalse(ForegroundActivityEvidence.isActiveUsageEvidence(suppressed))
        XCTAssertEqual(build([suppressed, event(60)]).activeSeconds, 0)
    }
    func testOldOrUnknownMetadataCannotInventHistoricalMeetings() {
        for value in ["", "true", "unknown", "CALL"] {
            let row = event(0, app: "Zoom", metadata: ["idle_seconds": "3600", ForegroundActivityEvidence.metadataKey: value])
            XCTAssertNil(ForegroundActivityEvidence.evidence(in: row))
            XCTAssertFalse(ForegroundActivityEvidence.isActiveUsageEvidence(row))
        }
        for value in ["nan", "inf", "-1", "junk"] {
            XCTAssertFalse(ForegroundActivityEvidence.isActiveUsageEvidence(event(0, metadata: ["idle_seconds": value])))
        }
        XCTAssertEqual(build([event(0, app: "Zoom", metadata: ["idle_seconds": "3600"]), event(60)]).activeSeconds, 0)
    }
    func testSuppressedIntervalDoesNotExposeContext() {
        let result = build([event(0, suppression: .privateBrowserWindow), event(60, kind: .captureResumed), event(120), event(180)])
        let hidden = result.segments.filter { $0.kind == .concealed }
        XCTAssertEqual(hidden.count, 1)
        XCTAssertNil(hidden.first?.application)
        XCTAssertNil(hidden.first?.host)
        XCTAssertEqual(result.activeSeconds, 60)
    }
    func testUnavailablePermissionsAreMissingEvidenceNotPrivateTime() {
        let result = build([event(0, suppression: .accessibilityUnavailable), event(60), event(120)])
        XCTAssertEqual(result.seconds(.concealed), 0)
        XCTAssertEqual(result.activeSeconds, 60)
    }
    func testEveryContinuityBoundaryCutsTheSequence() {
        for kind in [EventKind.recorderStopped, .recordingPaused, .recordingResumed, .systemSleep, .systemWake, .sessionLocked, .sessionUnlocked] {
            let result = build([event(0), event(60, kind: kind), event(120), event(180)])
            XCTAssertEqual(result.activeSeconds, 120, "\(kind)")
            XCTAssertEqual(result.sequences.count, 2, "\(kind)")
        }
    }
    func testLegacyApplicationVerdictsAreNeverWork() {
        let result = GoalongLocalAnalytics.build(events: [event(0, confidence: 1), event(60)], day: day,
                                                 now: day.addingTimeInterval(86400), calendar: calendar)
        XCTAssertEqual(result.seconds(.work), 0, "Only the user's definition, applied by context, can make time work")
        XCTAssertEqual(result.seconds(.unclassified), 60)
    }
    func testMissingFutureAndSingleEventDoNotInventDurations() {
        XCTAssertEqual(build([]).state, .noSource)
        XCTAssertEqual(build([event(0)]).activeSeconds, 0)
        XCTAssertEqual(build([event(60), event(0)]).activeSeconds, 60)
        XCTAssertEqual(build([event(0), event(60)], now: 30).activeSeconds, 0)
        let future = GoalongLocalAnalytics.build(events: [], day: day, now: day.addingTimeInterval(-60), calendar: calendar)
        XCTAssertTrue(future.segments.isEmpty)
        XCTAssertEqual(future.end, future.date)
    }
    func testHourlyBucketsReconcileFocusAndActive() {
        let events = (0...60).map { event(3300 + Double($0 * 60)) }
        let result = build(events)
        let hours = result.hours(minimumMinutes: 25, calendar: calendar)
        XCTAssertEqual(hours.count, 24)
        XCTAssertEqual(hours.reduce(0) { $0 + $1.seconds }, result.activeSeconds)
        XCTAssertEqual(hours.reduce(0) { $0 + $1.focusSeconds }, result.focusSeconds(minimumMinutes: 25))
    }
    func testDaylightSavingCalendarBuckets() {
        var paris = calendar; paris.timeZone = TimeZone(identifier: "Europe/Paris")!
        for (month, date, expected) in [(3, 29, 23), (10, 25, 25)] {
            let start = paris.date(from: .init(year: 2026, month: month, day: date))!
            let end = paris.date(byAdding: .day, value: 1, to: start)!
            let result = GoalongLocalAnalytics.build(events: [], day: start, now: end, calendar: paris)
            XCTAssertEqual(result.hours(minimumMinutes: 25, calendar: paris).count, expected)
            XCTAssertEqual(result.seconds(.unobserved), Double(expected * 3600))
        }
    }
    func testWebsitesAreASubsetAndApplicationsReconcile() {
        let day = build([event(0, host: "a.test"), event(60, host: "a.test"), event(120, app: "Other"), event(180)])
        let period = GoalongLocalAnalytics.Period(days: [day])
        XCTAssertEqual(period.usage().reduce(0) { $0 + $1.seconds }, period.activeSeconds)
        XCTAssertEqual(period.usage(websites: true).reduce(0) { $0 + $1.seconds }, 120)
        XCTAssertLessThanOrEqual(period.focusSeconds(minimumMinutes: 1), period.activeSeconds)
    }
    func testBoundedReaderPreservesMeasurementButDropsSensitivePayloads() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("goalong-analytics-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("events")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        let rows = [event(3600, host: "example.org", metadata: ["idle_seconds": "0", ForegroundActivityEvidence.metadataKey: "media_playback", "analysis.semantic_text": "DO NOT RETAIN"]), event(3660)]
        let bytes = try rows.reduce(into: Data()) { result, row in result.append(try encoder.encode(row)); result.append(10) }
        try bytes.write(to: folder.appendingPathComponent("2026-09-10.jsonl"))
        let load = HistoryLocalStoreReader(rootDirectory: root).loadLocalAnalyticsEvidence(start: day, endExclusive: day.addingTimeInterval(86400))
        XCTAssertTrue(load.issues.isEmpty, "\(load.issues)")
        XCTAssertEqual(load.events.count, 2)
        XCTAssertEqual(load.events.first?.classification?.isWork, true)
        XCTAssertEqual(load.events.first?.metadata?["idle_seconds"], "0")
        XCTAssertEqual(load.events.first?.metadata?[ForegroundActivityEvidence.metadataKey], "media_playback")
        XCTAssertNil(load.events.first?.window)
        XCTAssertEqual(load.events.first?.metadata?[GoalongWorkContext.metadataKey]?.count, 16, "Only a hash of the context")
        XCTAssertNil(load.events.first?.metadata?["analysis.semantic_text"])
        XCTAssertEqual(load.events.first?.url?.value, "https://example.org")
        XCTAssertTrue(load.semanticSnapshots.isEmpty)
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("2026-09-10.jsonl")), bytes)
    }
    func testBufferedEventsAreSortedWithoutRejectingTheDay() {
        let ordered = [event(3600), event(3660, kind: .typingBurst), event(3663), event(3720)]
        let buffered = [ordered[0], ordered[2], ordered[1], ordered[3]]
        let result = build(buffered)
        XCTAssertEqual(result.state, .ready)
        XCTAssertEqual(result, build(ordered))
        XCTAssertEqual(result.activeSeconds, 120)
    }
    func testTimestampTiesKeepJournalOrderAndPrivacyBoundaries() {
        let rows = [event(60, suppression: .privateBrowserWindow), event(0), event(60), event(120)]
        XCTAssertEqual(build(rows), build([rows[1], rows[0], rows[2], rows[3]]))
        let suppressedLast = build([event(0), event(60), event(60, suppression: .privateBrowserWindow), event(120)])
        XCTAssertEqual(suppressedLast.activeSeconds, 60)
        XCTAssertEqual(suppressedLast.seconds(.concealed), 60)
    }
    func testSparseSecondsAreVisibleWithoutAMinimumDurationGate() {
        let result = build([event(3600), event(3607)])
        XCTAssertEqual(result.activeSeconds, 7)
        let period = GoalongLocalAnalytics.Period(days: [result, build([])])
        XCTAssertEqual(period.activeSeconds, 7)
        XCTAssertEqual(period.eventCount, 2)
        XCTAssertEqual(period.daysWithObservations, 1)
        XCTAssertEqual(period.observedSeconds, 7)
    }
    func testFailedSourceStillCannotPublishTotals() {
        let result = GoalongLocalAnalytics.build(events: [event(0), event(60)],
            day: day, now: day.addingTimeInterval(86400), calendar: calendar, incomplete: true)
        XCTAssertEqual(result.state, .incomplete)
        XCTAssertEqual(result.activeSeconds, 0)
        XCTAssertEqual(result.observedSeconds, 0)
    }
    func testUnorderedOnDiskJournalIsMeasuredAndNeverRewritten() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("analytics-order-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("events")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        let rows = [event(3600), event(3663), event(3660, kind: .typingBurst), event(3720)]
        let bytes = try rows.reduce(into: Data()) { data, row in data.append(try encoder.encode(row)); data.append(10) }
        let file = folder.appendingPathComponent("2026-09-10.jsonl")
        try bytes.write(to: file)
        let result = GoalongLocalAnalytics.load(root: root, day: day,
            now: day.addingTimeInterval(86400), calendar: calendar)
        XCTAssertEqual(result.state, .ready)
        XCTAssertEqual(result.activeSeconds, 120)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        try (bytes + Data("{broken JSON}\n".utf8)).write(to: file)
        let broken = GoalongLocalAnalytics.load(root: root, day: day,
            now: day.addingTimeInterval(86400), calendar: calendar)
        XCTAssertEqual(broken.state, .incomplete)
        XCTAssertEqual(broken.activeSeconds, 0)
    }
    private func temporaryRoot(_ name: String) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(name + "-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("events"), withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }
    private func journal(_ times: [Date], root: URL, key: String) throws {
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        var bytes = Data()
        for time in times {
            bytes.append(try encoder.encode(HistoryEvent(sessionID: "fixture", timestamp: time, kind: .heartbeat,
                app: .init(name: "Editor", bundleIdentifier: "fixture.editor", processIdentifier: 1))))
            bytes.append(10)
        }
        try bytes.write(to: root.appendingPathComponent("events/\(key).jsonl"))
    }

    func testOldDayWithoutJournalIsErasedOnlyWhenRetentionLeftATrace() throws {
        // R5-historique-01: a day older than the retention but never recorded is not « erased ».
        let root = try temporaryRoot("analytics-purge"), store = GoalongActivityDayStore(root: root)
        let later = day.addingTimeInterval(60 * 86400)
        let never = store.load(day: day, now: later, calendar: calendar)
        XCTAssertEqual(never.state, .noSource)
        XCTAssertNotEqual(never.dayReason, .purgedWithoutSummary)
        XCTAssertFalse(never.segments.contains { $0.coverageReason == .purgedWithoutSummary })

        // A journal that retention expires without a summary leaves its marker.
        let file = root.appendingPathComponent("events/2026-09-10.jsonl")
        try Data("invalid JSON\n".utf8).write(to: file)
        XCTAssertEqual(try store.preserveBeforePurge(day: day, now: later, calendar: calendar), .unreadable)
        try FileManager.default.removeItem(at: file)
        XCTAssertEqual(store.load(day: day, now: later, calendar: calendar).dayReason, .purgedWithoutSummary)
        // The marker alone never stands for a summary, and a newer day keeps its own reason.
        XCTAssertThrowsError(try store.read(day: day, calendar: calendar))
        let other = calendar.date(byAdding: .day, value: 1, to: day)!
        XCTAssertNotEqual(store.load(day: other, now: later, calendar: calendar).dayReason, .purgedWithoutSummary)
    }

    func testCorruptNeighbourJournalIsNotThisDaysContentDefect() throws {
        // L-01: a next-day journal created before this day ends (time-zone change) is read for its
        // early rows. Its corrupt line must not make this sound day expire without a summary.
        let root = try temporaryRoot("analytics-neighbour")
        let start = calendar.startOfDay(for: Date().addingTimeInterval(2 * 3600))
        let next = calendar.date(byAdding: .day, value: 1, to: start)!
        let key = GoalongActivityDayStore.dayKey(start, calendar: calendar)
        let nextKey = GoalongActivityDayStore.dayKey(next, calendar: calendar)
        try journal([0, 60, 120].map { start.addingTimeInterval($0) }, root: root, key: key)
        try Data("{broken JSON}\n".utf8).write(to: root.appendingPathComponent("events/\(nextKey).jsonl"))
        let later = next.addingTimeInterval(86400)
        let neighbour = GoalongLocalAnalytics.loadReportingDefect(root: root, day: start, now: later, calendar: calendar)
        XCTAssertNotEqual(neighbour.defect, .content, "the neighbour's defect is not this day's")
        XCTAssertEqual(neighbour.day.state, .incomplete, "the neighbour must be read for this test to matter")
        XCTAssertEqual(neighbour.defect, .access)
        // The journal stays until it can be summarized, instead of expiring as unreadable.
        XCTAssertThrowsError(try GoalongActivityDayStore(root: root).preserveBeforePurge(day: start, now: later, calendar: calendar))

        // The day's own corrupt line is still a content defect.
        try FileManager.default.removeItem(at: root.appendingPathComponent("events/\(nextKey).jsonl"))
        try Data("{broken JSON}\n".utf8).write(to: root.appendingPathComponent("events/\(key).jsonl"))
        XCTAssertEqual(GoalongLocalAnalytics.loadReportingDefect(root: root, day: start, now: later, calendar: calendar).defect, .content)
    }

    func testForeignSummaryKeepsWallClockTimesAcrossTheOriginClockChange() throws {
        // L-02: Paris changes its clock on 2026-10-25 and 2026-03-29, New York does not.
        var paris = Calendar(identifier: .gregorian); paris.timeZone = TimeZone(identifier: "Europe/Paris")!
        var newYork = paris; newYork.timeZone = TimeZone(identifier: "America/New_York")!
        for (month, date) in [(10, 25), (3, 29)] {
            let root = try temporaryRoot("analytics-wall"), store = GoalongActivityDayStore(root: root)
            let parisDay = paris.date(from: DateComponents(year: 2026, month: month, day: date))!
            let fifteen = paris.date(from: DateComponents(year: 2026, month: month, day: date, hour: 15))!
            let later = parisDay.addingTimeInterval(10 * 86400)
            let events = [0.0, 60, 120].map {
                HistoryEvent(sessionID: "fixture", timestamp: fifteen.addingTimeInterval($0), kind: .heartbeat,
                    app: .init(name: "Editor", bundleIdentifier: "fixture.editor", processIdentifier: 1))
            }
            let source = GoalongLocalAnalytics.build(events: events, day: parisDay, now: later, calendar: paris)
            XCTAssertEqual(source.activeSeconds, 120)
            try store.write(source, sourceRevision: "fixture", now: later, calendar: paris)

            let localDay = newYork.date(from: DateComponents(year: 2026, month: month, day: date))!
            let localEnd = newYork.date(byAdding: .day, value: 1, to: localDay)!
            let localFifteen = newYork.date(from: DateComponents(year: 2026, month: month, day: date, hour: 15))!
            let moved = try store.read(day: localDay, calendar: newYork)
            let label = "\(month)-\(date)"
            XCTAssertEqual(moved.activeSeconds, 120, label)
            XCTAssertEqual(moved.segments.first { $0.kind.isActive }?.start, localFifteen, label)
            XCTAssertEqual(moved.firstObservation, localFifteen, label)
            XCTAssertEqual(moved.segments.first?.start, localDay, label)
            XCTAssertEqual(moved.segments.last?.end, localEnd, label)
            XCTAssertTrue(zip(moved.segments, moved.segments.dropFirst()).allSatisfy { $0.end == $1.start }, label)
            XCTAssertEqual(moved.breakdown.totalSeconds, 120, label)
            XCTAssertEqual(moved.breakdown.hours.first { $0.totalSeconds > 0 }?.start, localFifteen, label)
            // The origin day is 25 h or 23 h long; the New York day stays 24 h, with one hour cut or not recorded.
            XCTAssertEqual(moved.segments.reduce(0) { $0 + $1.seconds }, localEnd.timeIntervalSince(localDay), label)
        }
    }

    func testForeignSummaryBilanNeverExceedsItsMovedSegments() throws {
        // B05-R1-03: two passes of one wall-clock hour overlap here; segments kept one pass, the
        // bilan added both (up to 2 h in one hour).
        var paris = Calendar(identifier: .gregorian); paris.timeZone = TimeZone(identifier: "Europe/Paris")!
        var newYork = paris; newYork.timeZone = TimeZone(identifier: "America/New_York")!
        // 2026-10-25: Paris repeats 02:00. 2027-03-14: New York skips 02:00.
        for (year, month, date) in [(2026, 10, 25), (2027, 3, 14)] {
            let root = try temporaryRoot("analytics-overlap"), store = GoalongActivityDayStore(root: root)
            let parisDay = paris.date(from: DateComponents(year: year, month: month, day: date))!
            let from = paris.date(from: DateComponents(year: year, month: month, day: date, hour: 1, minute: 30))!
            let later = parisDay.addingTimeInterval(10 * 86400)
            let events = stride(from: 0.0, through: 3 * 3600, by: 60).map {
                HistoryEvent(sessionID: "fixture", timestamp: from.addingTimeInterval($0), kind: .heartbeat,
                    app: .init(name: "Editor", bundleIdentifier: "fixture.editor", processIdentifier: 1))
            }
            let source = GoalongLocalAnalytics.build(events: events, day: parisDay, now: later, calendar: paris)
            try store.write(source, sourceRevision: "fixture", now: later, calendar: paris)
            let localDay = newYork.date(from: DateComponents(year: year, month: month, day: date))!
            let moved = try store.read(day: localDay, calendar: newYork)
            let label = "\(year)-\(month)-\(date)"
            XCTAssertLessThan(moved.activeSeconds, source.activeSeconds, label)
            XCTAssertEqual(moved.breakdown.totalSeconds, moved.activeSeconds, accuracy: 0.001, label)
            for hour in moved.breakdown.hours {
                let active = moved.segments.filter { $0.kind.isActive }.reduce(0.0) {
                    $0 + max(0, min($1.end, hour.end).timeIntervalSince(max($1.start, hour.start)))
                }
                XCTAssertEqual(hour.totalSeconds, active, accuracy: 0.001, "\(label) \(hour.start)")
                XCTAssertLessThanOrEqual(hour.totalSeconds, hour.end.timeIntervalSince(hour.start) + 0.001, label)
            }
        }
    }

    func testOptInReadOnlyLocalAnalyticsProbe() throws {
        guard let path = ProcessInfo.processInfo.environment["GOALONG_ANALYTICS_PROBE_ROOT"] else {
            throw XCTSkip("Opt-in read-only local analytics probe; logs aggregate counts only")
        }
        let calendar = Calendar.current, now = Date()
        let today = calendar.startOfDay(for: now)
        var days: [GoalongLocalAnalytics.Day] = []
        for offset in (0..<7).reversed() {
            let date = calendar.date(byAdding: .day, value: -offset, to: today)!
            let value = GoalongLocalAnalytics.load(root: URL(fileURLWithPath: path), day: date, now: now, calendar: calendar)
            days.append(value)
            print("ANALYTICS_LOCAL_PROBE offset=\(offset) state=\(value.state.rawValue) events=\(value.eventCount) activeSeconds=\(Int(value.activeSeconds))")
            XCTAssertNotEqual(value.state, .incomplete)
        }
        XCTAssertGreaterThan(GoalongLocalAnalytics.Period(days: days).activeSeconds, 0)
    }

}
