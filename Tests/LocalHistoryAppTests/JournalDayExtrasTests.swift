#if os(macOS)
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// T-portage L1: « Micro ou caméra » and « Mac allumé, sans clavier ni souris » under the day.
@MainActor final class JournalDayExtrasTests: XCTestCase {
    private let midnight = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 1_790_000_000))

    private func use(_ from: Double, _ to: Double, _ app: String? = "Zoom", camera: Bool = false) -> GoalongCallInterval {
        .init(start: midnight.addingTimeInterval(from * 60), end: midnight.addingTimeInterval(to * 60),
              bundleIdentifier: app.map { "fixture." + $0 }, application: app, microphone: !camera, camera: camera)
    }
    private func calls(_ uses: [GoalongCallInterval], _ status: GoalongSystemSourceStatus = .ready, stopped: Bool = false, measured: Bool = true) -> JournalCalls {
        JournalCalls(.init(status: status, intervals: uses), isStoppedNow: stopped, isMeasuredDay: measured)
    }
    private func root() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("goalong-l1-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testUsesOfOneAppCloseTogetherAreOneMomentWithTheirRealDuration() {
        let value = calls([use(600, 610), use(610.5, 620), use(700, 705)])
        XCTAssertEqual(value.moments.count, 2)
        XCTAssertEqual(value.moments[0].end, midnight.addingTimeInterval(620 * 60))
        XCTAssertEqual(value.moments[0].seconds, 19.5 * 60, accuracy: 0.01, "The half minute between them is not a use")
        XCTAssertNil(value.absence); XCTAssertFalse(value.isPartial)
    }

    func testTheCameraJoinsOnlyTheOneAppThatHadTheMicrophone() {
        let one = calls([use(600, 640), use(602, 630, nil, camera: true)]).moments
        XCTAssertEqual(one.map(JournalExtrasText.name), ["Zoom"]); XCTAssertEqual(one.map(JournalExtrasText.device), ["Micro et caméra"])
        let two = calls([use(600, 640), use(600, 640, "Slack"), use(602, 630, nil, camera: true)]).moments
        XCTAssertEqual(Set(two.map(JournalExtrasText.name)), ["Zoom", "Slack", "App inconnue"], "Nobody knows which of the two")
        let before = calls([use(601, 601.5, nil, camera: true), use(601.8, 602.2)]).moments
        XCTAssertEqual(before.map(JournalExtrasText.name), ["App inconnue", "Zoom"], "No moment in common: nobody knows"); XCTAssertEqual(before[1].seconds, 24, accuracy: 0.01)
        let alone = calls([use(600, 602, nil, camera: true)]).moments
        XCTAssertEqual(alone.map(JournalExtrasText.device), ["Caméra"]); XCTAssertEqual(alone.map(JournalExtrasText.name), ["App inconnue"])
    }

    func testTwoAppsAtTheSameTimeCountOnceInTheTotal() {
        XCTAssertEqual(calls([use(600, 640), use(610, 650, "Slack")]).seconds, 50 * 60, accuracy: 0.01)
    }

    func testNothingToListIsExplainedAndNeverAZero() {
        XCTAssertEqual(calls([], .noData).absence, .nothing)
        XCTAssertEqual(calls([], .noData, measured: false).absence, .notMeasured)
        XCTAssertEqual(calls([], .noData, stopped: true).absence, .paused)
        XCTAssertEqual(calls([], .disabled).absence, .off)
        XCTAssertEqual(calls([], .failed("x")).absence, .unreadable)
        for absence in [JournalCalls.Absence.off, .paused, .notMeasured, .nothing, .unreadable] {
            XCTAssertFalse(JournalExtrasText.sentence(absence).contains("0")); XCTAssertFalse(JournalExtrasText.sentence(absence).lowercased().contains("réunion"))
        }
        for value in [calls([], .noData), calls([], .disabled), calls([], .partial)] { XCTAssertFalse(JournalExtrasText.value(value).contains("0")) }
        XCTAssertEqual(JournalExtrasText.value(nil), "", "Not read yet: nothing is said")
        XCTAssertTrue(calls([use(600, 610)], .partial).isPartial); XCTAssertNil(calls([use(600, 610)], .failed("x")).absence)
    }

    func testAPastDayIsReadFromTheMacAndADayBeforeTheFirstUseIsNotMeasured() throws {
        let root = try root()
        XCTAssertNil(JournalCalls.firstDay(root: root))
        try GoalongCallStore.save(use(600, 610), root: root)
        func read(_ offset: Int, on: Bool = true) -> JournalCalls? {
            JournalCalls.read(root: root, day: Calendar.current.date(byAdding: .day, value: offset, to: midnight)!, isToday: false, isStoppedNow: true, localEnabled: on)
        }
        XCTAssertEqual(read(0)?.moments.count, 1)
        XCTAssertEqual(read(-1)?.absence, .notMeasured); XCTAssertEqual(read(1)?.absence, .nothing, "A pause now says nothing of a past day")
        XCTAssertEqual(read(0, on: false)?.absence, .off)
    }

    func testTheQuietTimeSaysWhyItIsNotKnown() {
        func quiet(_ seconds: Double, _ measured: Double, _ old: Double) -> JournalQuiet {
            JournalQuiet(GoalongQuietTime(seconds: seconds, measuredSeconds: measured, unmeasuredSeconds: old, applications: []))
        }
        XCTAssertEqual(JournalQuiet(nil), .unreadable)
        XCTAssertEqual(quiet(0, 0, 600), .notMeasured); XCTAssertEqual(quiet(0, 0, 0), .nothing)
        XCTAssertEqual(JournalExtrasText.value(nil, isReading: false), "", "Everything is suspended: nothing is said"); XCTAssertEqual(JournalExtrasText.value(nil, isReading: true), "Lecture…")
        XCTAssertEqual(JournalExtrasText.value(quiet(0, 600, 0), isReading: false), "Aucun", "Measured, and there was none")
        XCTAssertEqual(JournalExtrasText.value(quiet(600, 900, 0), isReading: false), DashboardFormatters.duration(seconds: 600))
        XCTAssertFalse(JournalExtrasText.sentence(quiet(600, 900, 0)).lowercased().contains("absen"), "Reading is not an absence")
    }

    func testOnlyTheMainApplicationsAreNamed() {
        func app(_ name: String, _ seconds: Double) -> GoalongLocalAnalytics.Usage { .init(id: name, name: name, bundleIdentifier: nil, seconds: seconds) }
        let time = GoalongQuietTime(seconds: 1_000, measuredSeconds: 2_000, unmeasuredSeconds: 0,
                                    applications: [app("Xcode", 500), app("Figma", 300), app("Notes", 120), app("Mail", 70), app("Safari", 10)])
        let text = JournalExtrasText.places(time) ?? ""
        XCTAssertTrue(text.contains("Xcode")); XCTAssertTrue(text.contains("Notes")); XCTAssertFalse(text.contains("Mail"))
        XCTAssertNil(JournalExtrasText.places(.init(seconds: 10, measuredSeconds: 20, unmeasuredSeconds: 0, applications: [app("Safari", 10)])))
    }
}
#endif
