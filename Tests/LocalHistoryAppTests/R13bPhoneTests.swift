#if os(macOS)
import XCTest
@testable import LocalHistoryApp

/// R13b: « Téléphone » of the new interface, its words, and what a source reads in one line.
@MainActor
final class R13bPhoneTests: XCTestCase {
    override func setUp() async throws { await MainActor.run { GoalongNewInterface.currentOverride = true } }
    override func tearDown() async throws { await MainActor.run { GoalongNewInterface.currentOverride = nil } }

    func testOneStepAtATime() {
        func step(_ enabled: Bool, code: Bool = false, linked: Bool = false, adding: Bool = false, reachable: Bool = true) -> PhoneLinkStep {
            .of(enabled: enabled, code: code, linked: linked, adding: adding, reachable: reachable)
        }
        XCTAssertEqual(step(false, code: true, linked: true), .off)
        XCTAssertEqual(step(true), .choose)
        XCTAssertEqual(step(true, reachable: false), .noWay)
        XCTAssertEqual(step(true, code: true, reachable: false), .code, "a code already given stays in sight")
        XCTAssertEqual(step(true, linked: true), .linked)
        XCTAssertEqual(step(true, linked: true, reachable: false), .linked)
        XCTAssertEqual(step(true, linked: true, adding: true), .choose)
    }

    func testTheEightRightsAreAllThere() {
        XCTAssertEqual(PhoneLinkPage.plainRights.count, 8)
        XCTAssertEqual(Set(PhoneLinkPage.plainRights.map(\.symbol)), Set(PhoneLinkPage.rights.map(\.symbol)))
        XCTAssertTrue(PhoneLinkPage.plainRights.contains { $0.text.contains("Jamais sur une règle « Verrouillé »") })
    }

    func testEveryProblemSaysWhatToDoInPlainWords() {
        typealias Failure = PhoneLinkTailscaleServe.Failure
        let failures: [Failure] = [.missing, .notConnected, .portTaken(47_733), .funnel(47_733), .othersChanged, .command("")]
        let texts = failures.map(\.message) + [
            PhoneLinkTLSError.keychain("lecture -1").message, PhoneLinkTLSError.unavailable,
            PhoneLinkServer.describe(.posix(.EADDRINUSE)), PhoneLinkServer.describe(.posix(.EADDRNOTAVAIL)), PhoneLinkServer.describe(.posix(.ENETDOWN)),
            PhoneLinkRuntime.cannotListen("192.168.1.2"), PhoneLinkRuntime.cannotListen("192.168.1.2", wifi: true),
            PhoneLinkRuntime.browsersRemoved(1), PhoneLinkRuntime.browsersRemoved(2), PhoneLinkShare.notGiven, PhoneLinkPage.plainRemovalNotSaved,
            PhoneLinkPageNew.wayOut(.noTailscale, wifi: .off), PhoneLinkPageNew.wayOut(.noTailscale, wifi: .noNetwork), PhoneLinkPageNew.wifiStatus(.noNetwork),
        ]
        for text in texts {
            XCTAssertNil(text.range(of: #"\b([Vv]ous|[Vv]otre|[Vv]os|\p{L}+ez|HTTPS?|certificat|[ÉéE]coute)\b"#, options: .regularExpression), text)
            XCTAssertNotNil(text.range(of: #"([Ii]nstalle|[Oo]uvre|[Ll]ibère|[Rr]etire|[Vv]érifie|[Éé]teins|[Ff]erme|[Rr]elie|[Cc]onnecte)"#, options: .regularExpression), text)
        }
        XCTAssertTrue(PhoneLinkShare.never.contains("Ne sort jamais")); XCTAssertTrue(PhoneLinkShare.never.contains("preuves"))
    }

    func testTheOldInterfaceKeepsItsWords() {
        GoalongNewInterface.currentOverride = false
        XCTAssertEqual(PhoneLinkRuntime.cannotListen("100.1.1.1"), "Écoute impossible sur 100.1.1.1.")
        XCTAssertEqual(PhoneLinkTLSError.unavailable, "Certificat du Mac indisponible.")
        XCTAssertTrue(PhoneLinkShare.never.hasPrefix("Ne sort jamais : titres"))
        XCTAssertTrue(PhoneLinkTailscaleServe.Failure.missing.message.hasPrefix("Tailscale introuvable"))
    }

    func testASourceNamesWhatItReads() {
        for kind in SourceKind.allCases {
            XCTAssertTrue(kind.readsLine.hasPrefix("Lu : "), kind.readsLine)
            XCTAssertLessThan(kind.readsLine.count, 52, "one line in a sheet of 480")
            XCTAssertFalse(kind.reads.isEmpty)
        }
    }
}
#endif
