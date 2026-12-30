import Foundation
import XCTest
@testable import LocalHistoryCore

/// Journal shows a day as rows. Whatever the day, the rows add up to its active time.
final class GoalongDayBlocksTests: XCTestCase {
    private typealias Segment = GoalongLocalAnalytics.Segment
    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian); value.timeZone = TimeZone(identifier: "Europe/Paris")!; return value
    }
    private var midnight: Date { calendar.date(from: DateComponents(year: 2026, month: 7, day: 17))! }
    private func at(_ minutes: Double) -> Date { midnight.addingTimeInterval(minutes * 60) }

    /// A day written as lengths in minutes, one after the other.
    private final class Line {
        var segments: [Segment] = []
        var minute: Double
        let start: Date
        init(_ start: Date, from minute: Double) { self.start = start; self.minute = minute }
        @discardableResult func app(_ name: String, _ minutes: Double, _ kind: GoalongLocalAnalytics.Kind = .unclassified,
                                    task: String? = nil, host: String? = nil, title: String? = nil) -> Line {
            add(Segment(start: date(minute), end: date(minute + minutes), kind: kind, application: name,
                        bundleIdentifier: "fixture." + name, host: host, contextKey: title, task: task), minutes)
        }
        @discardableResult func hole(_ minutes: Double, _ reason: GoalongCoverageReason? = nil,
                                     _ kind: GoalongLocalAnalytics.Kind = .unobserved) -> Line {
            add(Segment(start: date(minute), end: date(minute + minutes), kind: kind, application: nil,
                        bundleIdentifier: nil, host: nil, coverageReason: reason), minutes)
        }
        private func date(_ value: Double) -> Date { start.addingTimeInterval(value * 60) }
        private func add(_ segment: Segment, _ minutes: Double) -> Line { segments.append(segment); minute += minutes; return self }
    }
    private func line(from minute: Double = 540) -> Line { Line(midnight, from: minute) }

    private func rows(_ line: Line) -> GoalongDayBlocks {
        let built = GoalongDayBlocks(segments: line.segments)
        let active = line.segments.filter(\.kind.isActive).reduce(0) { $0 + $1.seconds }
        XCTAssertEqual(built.activeSeconds, active, accuracy: 0.001, "Rows add up to the active time")
        XCTAssertEqual(built.rows.map(\.start), built.rows.map(\.start).sorted())
        for (a, b) in zip(built.rows, built.rows.dropFirst()) { XCTAssertLessThanOrEqual(a.end, b.start, "Rows never overlap") }
        return built
    }

    func testADetourOfFiveMinutesStaysAndALongerOneEndsTheBlock() {
        let kept = rows(line().app("Figma", 20).app("Discord", 5).app("Figma", 10))
        XCTAssertEqual(kept.blocks.count, 1)
        XCTAssertEqual(kept.blocks[0].places.map(\.application), ["Figma"])
        XCTAssertEqual(kept.blocks[0].interruptions.map(\.application), ["Discord"])
        XCTAssertEqual(kept.blocks[0].seconds, 35 * 60)

        let ended = rows(line().app("Figma", 20).app("Discord", 5.1).app("Figma", 10))
        XCTAssertEqual(ended.blocks.map { $0.places[0].application }, ["Figma", "Discord", "Figma"])
    }

    func testDetoursAreCountedPerApplication() throws {
        let built = rows(line().app("Figma", 20).app("Discord", 1, .other).app("Figma", 5).app("Discord", 1, .other)
            .app("Figma", 5).app("Mail", 4).app("Discord", 1, .other).app("Figma", 5))
        let block = try XCTUnwrap(built.blocks.first)
        XCTAssertEqual(built.rows.count, 1)
        XCTAssertEqual(block.interruptions.map(\.count), [1, 3])
        XCTAssertEqual(block.interruptions.map(\.application), ["Mail", "Discord"])
        XCTAssertEqual(block.interruptions.map(\.kind), [.unclassified, .other])
        XCTAssertEqual(block.visits.count, 8)
    }

    func testOneTaskIsOneBlockAcrossApplications() throws {
        let built = rows(line().app("Figma", 20, .work, task: "Atlas", title: "a").app("Safari", 30, .work, task: "Atlas", host: "github.com", title: "b")
            .app("Figma", 25, .work, task: "Atlas", title: "c").app("Notes", 20, .work, task: "Lancement"))
        XCTAssertEqual(built.blocks.map(\.task), ["Atlas", "Lancement"])
        let atlas = try XCTUnwrap(built.blocks.first)
        XCTAssertEqual(atlas.places.map(\.application), ["Figma", "Safari"], "Longest first")
        XCTAssertEqual(atlas.places.map(\.seconds), [2_700, 1_800])
        XCTAssertEqual(atlas.mainContextKey, "b")
        XCTAssertEqual(atlas.kind, .work)
    }

    func testAHoleOverTwoMinutesEndsTheBlockAndFifteenMinutesGetARow() {
        XCTAssertEqual(rows(line().app("Figma", 20).hole(2, nil, .idle).app("Figma", 10)).blocks.count, 1)
        let closed = rows(line().app("Figma", 20).hole(2.1, nil, .idle).app("Figma", 10))
        XCTAssertEqual(closed.blocks.count, 2)
        XCTAssertEqual(closed.rows.count, 2, "Under fifteen minutes the hole is only seen on the band")
        let shown = rows(line().app("Figma", 20).hole(9, nil, .idle).hole(6, .sleep).app("Figma", 10))
        XCTAssertEqual(shown.rows.count, 3)
        guard case let .gap(gap) = shown.rows[1] else { return XCTFail("no gap row") }
        XCTAssertEqual(gap.kind, .away); XCTAssertEqual(gap.seconds, 15 * 60)
    }

    func testAHoleSaysWhyItIsOne() {
        func kinds(_ line: Line) -> [GoalongDayBlocks.GapKind] {
            rows(line).rows.compactMap { if case let .gap(gap) = $0 { gap.kind } else { nil } }
        }
        XCTAssertEqual(kinds(line().app("A", 9).hole(20, .paused, .concealed).app("A", 9)), [.paused])
        XCTAssertEqual(kinds(line().app("A", 9).hole(20, .recorderStopped).app("A", 9)), [.off])
        XCTAssertEqual(kinds(line().app("A", 9).hole(20, .locked).app("A", 9)), [.away])
        XCTAssertEqual(kinds(line().app("A", 9).hole(20, .recorderStopped).hole(180, .sleep).app("A", 9)), [.off, .away],
                       "A stop long enough is never hidden by the night after it")
        XCTAssertEqual(kinds(line().app("A", 9).hole(10, .recorderStopped).hole(12, .sleep).app("A", 9)), [.away])
        XCTAssertEqual(kinds(line().app("A", 9).hole(3, .privateBrowsing, .concealed).app("A", 9)), [.hidden], "Private time shows from two minutes")
        XCTAssertEqual(kinds(line().app("A", 9).hole(2, .privateBrowsing, .concealed).app("A", 9)), [])
    }

    func testNoRowBeforeTheFirstNorAfterTheLastActivityExceptAStop() {
        let day = rows(line(from: 0).hole(500, .beforeFirstObservation).app("A", 30).hole(300, .afterLastObservation))
        XCTAssertEqual(day.rows.count, 1); XCTAssertNil(day.trailing)
        let stopped = rows(line().app("A", 30).hole(5, nil, .idle).hole(40, .recorderStopped))
        XCTAssertEqual(stopped.rows.count, 1)
        XCTAssertEqual(stopped.trailing?.kind, .off)
        XCTAssertEqual(stopped.trailing?.start, at(575))
    }

    func testShortThingsInARowAreOneRow() throws {
        let built = rows(line().app("A", 1).app("B", 1.5, .other).app("C", 1).app("Figma", 20).app("D", 1).hole(20, .sleep).app("E", 1))
        XCTAssertEqual(built.rows.count, 5)
        XCTAssertTrue(try XCTUnwrap(built.blocks.first).isMixed)
        XCTAssertEqual(built.blocks[0].places.map(\.application), ["B", "A", "C"])
        XCTAssertFalse(built.blocks[2].isMixed, "One short thing alone keeps its name")
        XCTAssertFalse(built.blocks[3].isMixed, "Never across a shown hole")
    }

    func testAnEmptyDayHasNoRow() {
        XCTAssertTrue(rows(line()).rows.isEmpty)
        XCTAssertTrue(rows(line(from: 0).hole(1440, .notRecorded)).rows.isEmpty)
    }

    func testRowsAddUpForAnyDay() {
        var seed: UInt64 = 42
        func random(_ bound: Int) -> Int { seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407; return Int((seed >> 33) % UInt64(bound)) }
        let reasons: [GoalongCoverageReason?] = [nil] + GoalongCoverageReason.allCases
        for _ in 0..<200 {
            let day = line(from: 0)
            for _ in 0..<150 {
                let minutes = Double(random(480)) / 40
                switch random(8) {
                case 0: day.hole(minutes * 3, reasons[random(reasons.count)], [.idle, .concealed, .unobserved][random(3)])
                case 1...3: day.app("App\(random(3))", minutes, .work, task: ["Atlas", "Lancement"][random(2)], title: "t\(random(5))")
                default: day.app("App\(random(6))", minutes, random(2) == 0 ? .other : .unclassified, title: "t\(random(9))")
                }
            }
            _ = rows(day)
        }
    }

    func testABlockKeepsOnlySomeOfItsWindows() throws {
        let block = try XCTUnwrap(rows(line().app("Figma", 20, title: "a").app("Discord", 2, .other, title: "b").app("Figma", 10, title: "c")).blocks.first)
        let one = try XCTUnwrap(block.keeping { $0.contextKey == "c" })
        XCTAssertEqual(one.seconds, 600); XCTAssertEqual(one.start, at(562)); XCTAssertEqual(one.end, at(572))
        XCTAssertEqual(one.places.map(\.application), ["Figma"]); XCTAssertEqual(one.visits.count, 1); XCTAssertTrue(one.interruptions.isEmpty); XCTAssertFalse(one.isMixed)
        let detour = try XCTUnwrap(block.keeping { $0.application == "Discord" })
        XCTAssertEqual(detour.kind, .other); XCTAssertEqual(detour.seconds, 120)
        XCTAssertEqual(block.keeping { _ in true }, block); XCTAssertNil(block.keeping { _ in false })
    }

    func testTheScaleStartsAtTheFirstActivityAndAtSevenAtTheLatest() {
        func start(_ minutes: Double?) -> Int {
            calendar.component(.hour, from: GoalongDayBlocks.scaleStart(day: midnight, firstActivity: minutes.map(at), calendar: calendar))
        }
        XCTAssertEqual(start(nil), 7); XCTAssertEqual(start(600), 7); XCTAssertEqual(start(5 * 60 + 40), 5); XCTAssertEqual(start(0), 0)
        // The nights the clock changes, seven o'clock is still seven o'clock.
        for (month, day) in [(3, 29), (10, 25)] {
            let date = calendar.date(from: DateComponents(year: 2026, month: month, day: day))!
            XCTAssertEqual(calendar.component(.hour, from: GoalongDayBlocks.scaleStart(day: date, firstActivity: nil, calendar: calendar)), 7)
        }
    }
}
