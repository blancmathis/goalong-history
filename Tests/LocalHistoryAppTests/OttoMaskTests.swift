#if os(macOS)
import XCTest
@testable import LocalHistoryApp

/// T-portage D3: Otto on a blocked screen has the shapes of the mock-up. The numbers come from mask.js and moves.js.
@MainActor final class OttoMaskTests: XCTestCase {
    private func check(_ points: [OttoFrame.Point], at places: [Int], _ wanted: [[Double]], accuracy: Double, _ name: String, line: UInt = #line) {
        XCTAssertEqual(points.count, 2 * OttoFrame.half + 1, line: line)
        for (place, value) in zip(places, wanted) {
            XCTAssertEqual(points[place].x, value[0], accuracy: accuracy, "\(name), x \(place)", line: line)
            XCTAssertEqual(points[place].y, value[1], accuracy: accuracy, "\(name), y \(place)", line: line)
        }
    }

    func testTheMoodsAreThoseOfTheMockUp() {
        let places = [0, 40, 85, 130, 170, 210, 255, 300]
        func mood(_ mood: OttoMask.Mood, _ t: Double, _ wanted: [[Double]], line: UInt = #line) {
            check(OttoMask.points(OttoMask.pose(mood, at: t)), at: places, wanted, accuracy: 0.001, "\(mood) \(t)", line: line)
        }
        mood(.stop, 0.6, [[-3.2749, 2.993], [12.0371, -5.6476], [22.9585, 0.8068], [10.0068, 13.0263], [-3.9641, 2.9776], [-17.8347, -4.5057], [-28.4134, 1.0632], [-16.0783, 11.5442]])
        mood(.stop, 2.2, [[0.3136, 2.9404], [14.999, -5.0885], [25.8124, 0.7606], [13.1308, 12.1741], [-0.3775, 2.9414], [-15.0636, -5.0416], [-25.8603, 0.8197], [-13.1609, 12.1848]])
        mood(.tired, 1.15, [[0.1796, 2.8375], [14.1664, 1.7341], [25.0017, 11.1804], [10.106, 13.358], [-0.2137, 2.8191], [-14.036, 0.4138], [-25.707, 8.8051], [-11.0802, 12.3651]])
        mood(.tired, 6, [[-0.0452, 5.5894], [13.739, 4.0536], [24.7902, 12.3839], [10.2016, 14.8844], [-0.3209, 5.5179], [-13.5118, 1.0029], [-26.0958, 6.9913], [-12.368, 12.6546]])
        mood(.idle, 4.4, [[-2.936, 0.3203], [10.5739, -10.6977], [23.62, -0.0249], [10.6808, 11.1337], [-2.9358, 0.3174], [-15.2584, -9.2708], [-27.7602, -0.004], [-15.3482, 9.7218]])
        mood(.focus(done: 0.34), 2.9, [[1.5376, 2.3194], [15.8974, -3.1551], [27.0543, 2.6055], [13.5372, 10.6218], [0.868, 2.3243], [-14.0881, -3.3296], [-25.3704, 2.9699], [-11.4566, 11.2442]])
        mood(.focus(done: 0.34), 5.2, [[-3.4791, 1.9496], [11.1773, -3.4093], [23.455, 2.4364], [9.3605, 9.8179], [-3.9251, 1.9455], [-17.0271, -2.6986], [-28.6422, 1.8681], [-15.616, 8.4034]])
        XCTAssertEqual(OttoMask.frame(.stop, gesture: false, at: 2.2).line, 6.9, accuracy: 0.001)
    }

    func testTheLockIsTheOneOfTheMockUp() {
        let places = [0, 40, 86, 128, 170, 210, 256, 300]
        let wanted: [(Double, Int, [[Double]])] = [
            (0.3, 0, [[0, -0.18], [13.08, -10.51], [25.9, 0.25], [13.93, 10.3], [0, -0.18], [-13.08, -10.51], [-25.9, 0.25], [-13.08, 10.15]]),
            (1.2, 0, [[-0.05, -8.61], [15.95, -1.53], [15.07, 13.48], [-1.78, 9.09], [-0.26, -8.91], [-2.77, -24.88], [-15.9, -30.62], [-15.08, -13.18]]),
            (1.78, 8, [[0, -2.82], [20.99, 5.58], [-0.67, 16.5], [-21.01, 6.62], [0, -2.82], [10.03, -6.43], [-0.4, -14.62], [-10.05, -6.4]]),
            (2.6, 0, [[0, -6.52], [17.42, 3.8], [-0.63, 17.32], [-17.43, 5.08], [0, -6.52], [8.87, -11.61], [-0.34, -22.74], [-8.87, -11.61]]),
            (3.4, 0, [[0, -11.74], [16.27, -0.29], [-0.59, 14.72], [-16.27, 1.14], [0, -11.74], [7.4, -20.01], [-0.28, -38.04], [-7.4, -20.01]]),
            (4.6, 0, [[0.42, 0.58], [15.39, -7.03], [25.77, -1.27], [14.27, 9.4], [-0.33, 0.63], [-16.77, -5.32], [-26.26, 2.66], [-12.31, 11.96]]),
            (5.3, 0, [[0.04, 0.24], [13.32, -9.72], [26.03, 0.66], [14, 10.55], [0.04, 0.24], [-13.26, -9.74], [-25.99, 0.66], [-13.1, 10.42]]),
            (5.9, 0, [[0, 0.33], [13.19, -9.78], [26.13, 0.76], [14.03, 10.59], [0, 0.33], [-13.19, -9.78], [-26.13, 0.76], [-13.19, 10.45]]),
        ]
        for (t, bursts, points) in wanted {
            let frame = OttoMask.frame(.stop, gesture: true, at: t)
            check(frame.points, at: places, points, accuracy: 0.011, "lock \(t)")
            XCTAssertEqual(frame.bursts.count, bursts, "\(t)"); XCTAssertEqual(frame.line, 6, accuracy: 0.001)
        }
    }

    func testNothingJumpsFromOnePictureToTheNext() {
        for (mood, gesture) in [(OttoMask.Mood.stop, true), (.tired, true), (.stop, false), (.tired, false), (.focus(done: 0.5), false)] {
            var before = OttoMask.frame(mood, gesture: gesture, at: 0).points
            for tick in 1...Int(OttoMask.lasts(mood, gesture: gesture) * 60) {
                let now = OttoMask.frame(mood, gesture: gesture, at: Double(tick) / 60).points
                let far = zip(before, now).map { OttoMask.distance($0, $1) }.max() ?? 0
                XCTAssertLessThan(far, 8, "\(mood) \(gesture) at \(Double(tick) / 60)")
                before = now
            }
        }
    }

    func testHeRestsAndHisLineShowsTheRealProgress() throws {
        XCTAssertEqual(OttoMask.frame(.stop, gesture: true, at: .infinity).points, OttoMask.frame(.stop, gesture: true, at: 11.15).points, "he holds the pose")
        XCTAssertEqual(OttoMask.frame(.focus(done: 0.4), gesture: false, at: .infinity).done, 0.4)
        XCTAssertNil(OttoMask.frame(.stop, gesture: false, at: .infinity).light(width: 3), "no light when nothing can be done")
        XCTAssertNil(OttoMask.still(.focus(done: 0)).light(width: 3)); XCTAssertNotNil(OttoMask.still(.focus(done: 1)).light(width: 3))
        // A half is the right loop.
        let half = try XCTUnwrap(OttoMask.still(.focus(done: 0.5)).light(width: 3)).boundingRect
        XCTAssertGreaterThan(half.minX, -2); XCTAssertGreaterThan(half.maxX, 24)
        let start = Date(timeIntervalSinceReferenceDate: 0), end = start.addingTimeInterval(3_600)
        XCTAssertEqual(BlockingCoverMark.done(start: start, end: end, now: start.addingTimeInterval(900)), 0.25)
        XCTAssertEqual(BlockingCoverMark.done(start: start, end: end, now: end.addingTimeInterval(9)), 1)
        XCTAssertEqual(BlockingCoverMark.done(start: end, end: end, now: end), 0)
    }

    func testTheLockIsForTheFirstScreenOfABlock() {
        let gestures = OttoGestures(), end = Date(timeIntervalSinceReferenceDate: 100)
        let block = BlockingCoverMark.block("Distractions", end: end)
        XCTAssertEqual(gestures.start(block, now: 10), 10); XCTAssertEqual(gestures.start(block, now: 10.4), 10, "two displays move together")
        XCTAssertNil(gestures.start(block, now: 60)); XCTAssertEqual(gestures.start(BlockingCoverMark.block("Distractions", end: end.addingTimeInterval(1)), now: 60), 60)
    }
}
#endif
