#if os(macOS)
import Foundation
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// The words of the covers. When they show and what stops a rule are tested with their engines.
final class BlockingNewCoverTests: XCTestCase {
    @MainActor func testWhenLineNeverPromisesAWayOut() {
        let now = GalleryFixtures.blockingNow
        let end = now.addingTimeInterval(46 * 60), until = BlockingFormat.until(end, now: now), words = BlockingCoverWords.self
        XCTAssertEqual(words.when(end: end, lock: .free, app: false, exits: false, now: now), "Bloqué \(until) : encore 46 min.")
        XCTAssertEqual(words.when(end: end, lock: .locked, app: true, exits: false, now: now), "Verrouillée \(until). Impossible de l’arrêter avant.")
        XCTAssertEqual(words.when(end: end, lock: .locked, app: false, exits: true, now: now), "Verrouillé \(until) : encore 46 min.")
        XCTAssertEqual(words.when(end: .distantFuture, lock: .free, app: true, exits: false, now: now), "Pendant ton travail.")
        XCTAssertEqual(words.used(minutes: 30, list: "Actus"), "Actus : tes 30 minutes sont finies")
        XCTAssertEqual(words.used(minutes: 1, list: "Actus"), "Actus : ta minute est finie")
        XCTAssertEqual(words.used(minutes: 90, list: "Actus"), "Actus : ton temps du jour est fini")
        XCTAssertEqual(words.reopens(Calendar.current.startOfDay(for: now).addingTimeInterval(86_400), now: now), "Ça rouvre demain.")
        XCTAssertEqual(words.frozen(BlockFreeze(start: now, end: end, mode: .shield), now: now), "Tout le Mac est bloqué \(until)")
    }
}
#endif
