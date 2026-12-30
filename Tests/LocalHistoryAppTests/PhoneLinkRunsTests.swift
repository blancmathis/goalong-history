#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// The run of the contract, on the day of `PhoneLinkV2World` (now: 2026-11-25, 10:00 UTC).
enum PhoneRunSample {
    static let id = "9b1d2c3e-0000-4000-8000-00000000c0de"
    static func run(_ id: String = id, _ change: [String: Any] = [:]) -> [String: Any] {
        ["id": id, "start": "2026-11-25T08:02:11+01:00", "end": "2026-11-25T08:34:50+01:00", "seconds": 1_893, "moving": 1_885, "meters": 5_800, "partial": false,
         "climb": 24, "splits": [317, 339, 344, 339, 298], "last": ["meters": 800, "seconds": 250], "source": "goalong"].merging(change) { $1 }
    }
}

/// T-mobile L3b-1 (contract v2 §5 bis): `run.add`, `run.remove`, their file and their row in the Journal. The locked list
/// is in `PhoneLinkV2LockTests`, with every other action.
@MainActor final class PhoneLinkRunsTests: XCTestCase {
    private var worlds: [PhoneLinkV2World] = []
    override func tearDown() async throws { worlds.forEach { $0.end() }; worlds = [] }

    private func world(platform: String = "android", shared: Bool = true) async throws -> PhoneLinkV2World {
        let value = try PhoneLinkV2World()
        worlds.append(value)
        try await value.pair(platform: platform, sharing: shared ? PhoneLinkSharing(allowedAt: value.clock.now) : nil)
        return value
    }
    /// « 200 applied », « 400 badRequest ».
    private func said(_ response: PhoneLinkResponse) -> String {
        let object = (try? PhoneLinkV2World.object(response)) ?? [:]
        return "\(response.status) \(object["status"] as? String ?? object["error"] as? String ?? "?")"
    }
    private func add(_ world: PhoneLinkV2World, _ run: [String: Any], id: String = UUID().uuidString, at: String? = nil) async -> String {
        said(await world.act("run.add", ["run": run], id: id, at: at))
    }
    private func remove(_ world: PhoneLinkV2World, _ run: String) async -> String { said(await world.act("run.remove", ["runId": run])) }
    private func folder(_ world: PhoneLinkV2World) -> URL { world.root.appendingPathComponent("Runs") }
    private func file(_ world: PhoneLinkV2World) -> URL { folder(world).appendingPathComponent("runs.json") }
    private func names(_ world: PhoneLinkV2World) throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: folder(world).path).sorted() }
    /// Goalong was opened again.
    private func reopen(_ world: PhoneLinkV2World) { world.runs = PhoneRuns(store: .init(directory: folder(world), name: "runs")); world.restart() }

    // MARK: Received

    func testARunArrivesOnceAndIsReplaced() async throws {
        let world = try await world(), gesture = UUID().uuidString
        let first = await world.act("run.add", ["run": PhoneRunSample.run()], id: gesture); XCTAssertEqual(said(first), "200 applied")
        XCTAssertEqual((try PhoneLinkV2World.object(first)["result"] as? [String: String])?["runId"], PhoneRunSample.id)
        let run = try XCTUnwrap(world.runs.book.runs.first)
        XCTAssertEqual(run, PhoneRun(id: PhoneRunSample.id, start: try XCTUnwrap(PhoneLinkJSON.date("2026-11-25T07:02:11Z")), end: try XCTUnwrap(PhoneLinkJSON.date("2026-11-25T07:34:50Z")),
            startOffset: 3_600, endOffset: 3_600, seconds: 1_893, moving: 1_885, meters: 5_800, partial: false, climb: 24, splits: [317, 339, 344, 339, 298], last: .init(meters: 800, seconds: 250), source: "goalong"))
        // The same gesture, then the same run in another gesture.
        let twin = await world.act("run.add", ["run": PhoneRunSample.run()], id: gesture); XCTAssertEqual(twin, first)
        let same = await add(world, PhoneRunSample.run()); XCTAssertEqual(same, "200 already"); XCTAssertEqual(world.runs.book.runs, [run])
        let longer = await add(world, PhoneRunSample.run(PhoneRunSample.id, ["meters": 5_900, "last": ["meters": 900, "seconds": 250]])); XCTAssertEqual(longer, "200 applied")
        XCTAssertEqual(world.runs.book.runs.map(\.meters), [5_900])
        // Not measured is not zero.
        let unsure = await add(world, PhoneRunSample.run("b", ["meters": NSNull(), "climb": NSNull(), "last": NSNull(), "splits": [Int](), "partial": true, "source": "com.example.run_app"]))
        XCTAssertEqual(unsure, "200 applied")
        let other = try XCTUnwrap(world.runs.book.run("b")); XCTAssertNil(other.meters); XCTAssertNil(other.climb); XCTAssertNil(other.last); XCTAssertNil(other.pace); XCTAssertTrue(other.partial)
        // On the disk, for this account only, and the same after a restart.
        let rights = try FileManager.default.attributesOfItem(atPath: file(world).path)[.posixPermissions] as? Int; XCTAssertEqual(rights, 0o600)
        let book = world.runs.book; reopen(world); XCTAssertEqual(world.runs.book, book); XCTAssertNil(world.runs.notice)
        let again = await add(world, PhoneRunSample.run("b", ["meters": NSNull(), "climb": NSNull(), "last": NSNull(), "splits": [Int](), "partial": true, "source": "com.example.run_app"])); XCTAssertEqual(again, "200 already")
    }

    func testARunOfLongAgoIsNeverTooLate() async throws {
        let world = try await world()
        let old = await add(world, PhoneRunSample.run("old", ["start": "2026-07-14T07:00:00+02:00", "end": "2026-07-14T07:30:00+02:00"]), at: "2026-07-14T05:31:00Z"); XCTAssertEqual(old, "200 applied")
        let new = await add(world, PhoneRunSample.run()); XCTAssertEqual(new, "200 applied")
        XCTAssertEqual(world.runs.book.runs.map(\.id), ["old", PhoneRunSample.id], "oldest first")
        let ahead = await add(world, PhoneRunSample.run("c"), at: "2026-11-25T10:06:00Z"); XCTAssertEqual(ahead, "400 badRequest")
    }

    /// A position is refused, whole run included: nothing of it is written anywhere.
    func testAnUnknownFieldIsRefused() async throws {
        let world = try await world()
        let more: [[String: Any]] = [["latitude": 48.8566], ["track": [[48.8566, 2.3522]]], ["city": "48.8566"], ["last": ["meters": 800, "seconds": 250, "latitude": 48.8566]]]
        for change in more { let refused = await add(world, PhoneRunSample.run(PhoneRunSample.id, change)); XCTAssertEqual(refused, "400 badRequest", "\(change)") }
        XCTAssertTrue(world.runs.book.runs.isEmpty); XCTAssertFalse(FileManager.default.fileExists(atPath: file(world).path))
        let journal = (try? String(contentsOf: world.journal, encoding: .utf8)) ?? ""; XCTAssertFalse(journal.contains("48.85"))
    }

    func testARunIsReadStrictly() async throws {
        let world = try await world()
        let bad: [[String: Any]] = [
            ["id": ""], ["id": "deux mots"], ["id": "a\n"], ["id": 12], ["id": String(repeating: "a", count: 101)], ["source": "Rue de Rivoli"],
            ["start": "2026-11-25T08:02:11"], ["start": "hier"], ["end": "2026-11-25T08:02:10+01:00"], ["end": "2026-11-25T10:05:01Z"], ["start": "2026-11-24T08:34:49+01:00"],
            ["seconds": -1], ["seconds": 86_401], ["seconds": 1_884], ["moving": -1], ["moving": 1.5], ["moving": true], ["moving": 86_401], ["meters": "5800"], ["meters": -3], ["climb": 2.5], ["partial": 1],
            ["splits": [Int](repeating: 300, count: 201)], ["splits": [0]], ["splits": [NSNull()]], ["splits": "317"], ["last": ["meters": 800]], ["last": 800],
        ]
        for change in bad { let refused = await add(world, PhoneRunSample.run(PhoneRunSample.id, change)); XCTAssertEqual(refused, "400 badRequest", "\(change)") }
        for field in ["id", "start", "end", "seconds", "moving", "partial", "splits", "source"] {
            var run = PhoneRunSample.run(); run[field] = nil
            let refused = await add(world, run); XCTAssertEqual(refused, "400 badRequest", field)
        }
        let none = await world.act("run.add", [:]); XCTAssertEqual(said(none), "400 badRequest")
        let nobody = await world.act("run.remove", [:]); XCTAssertEqual(said(nobody), "400 badRequest")
        XCTAssertTrue(world.runs.book.runs.isEmpty)
        // At the edges: 24 h, 200 kilometres, a clock five minutes ahead.
        let edge = await add(world, PhoneRunSample.run("edge", ["start": "2026-11-24T10:05:00Z", "end": "2026-11-25T10:05:00Z", "splits": [Int](repeating: 300, count: 200)])); XCTAssertEqual(edge, "200 applied")
    }

    /// From 04:00 to 04:00, on the phone's clock, by the start; the Mac's own time zone has no part in it.
    func testTheDayOfARun() async throws {
        let world = try await world()
        for (id, start, end, day) in [("before", "2026-11-25T03:59:59+01:00", "2026-11-25T04:40:00+01:00", "2026-11-24"), ("after", "2026-11-25T04:00:00+01:00", "2026-11-25T04:40:00+01:00", "2026-11-25"),
                                      ("away", "2026-11-24T22:30:00-05:00", "2026-11-24T23:00:00-05:00", "2026-11-24"), ("east", "2026-11-25T06:00:00+09:00", "2026-11-25T06:30:00+09:00", "2026-11-25")] {
            let made = await add(world, PhoneRunSample.run(id, ["start": start, "end": end])); XCTAssertEqual(made, "200 applied", id)
            XCTAssertEqual(world.runs.book.run(id)?.day.key, day, id)
        }
        XCTAssertEqual(world.runs.book.runs(on: try XCTUnwrap(world.runs.book.run("after")).day).map(\.id).sorted(), ["after", "east"])
        XCTAssertEqual(world.runs.book.run("away").map(JournalRunText.hours), "22:30 – 23:00")
    }

    // MARK: Removed

    func testARemovedRunDoesNotComeBack() async throws {
        let world = try await world()
        let made = await add(world, PhoneRunSample.run()); XCTAssertEqual(made, "200 applied")
        let gone = await remove(world, PhoneRunSample.id); XCTAssertEqual(gone, "200 applied"); XCTAssertTrue(world.runs.book.runs.isEmpty)
        let twice = await remove(world, PhoneRunSample.id); XCTAssertEqual(twice, "200 already")
        reopen(world)
        let late = await add(world, PhoneRunSample.run(PhoneRunSample.id, ["meters": 6_000])); XCTAssertEqual(late, "200 already"); XCTAssertTrue(world.runs.book.runs.isEmpty)
        // Removed before it came.
        let unknown = await remove(world, "never"); XCTAssertEqual(unknown, "200 already")
        let after = await add(world, PhoneRunSample.run("never")); XCTAssertEqual(after, "200 already"); XCTAssertTrue(world.runs.book.runs.isEmpty)
        XCTAssertEqual(world.runs.book.removed, [PhoneRunSample.id, "never"])
    }

    func testTakenOffOnTheMacAndPutBack() async throws {
        let world = try await world()
        let made = await add(world, PhoneRunSample.run()); XCTAssertEqual(made, "200 applied")
        let run = try XCTUnwrap(world.runs.book.runs.first)
        world.runs.takeOff(run); XCTAssertTrue(world.runs.book.runs.isEmpty); XCTAssertEqual(world.runs.undo?.text, "Course de 08:02 retirée de ce Mac.")
        let sent = await add(world, PhoneRunSample.run()); XCTAssertEqual(sent, "200 already"); XCTAssertTrue(world.runs.book.runs.isEmpty)
        world.runs.undo?.restore(); XCTAssertEqual(world.runs.book.runs, [run]); XCTAssertTrue(world.runs.book.removed.isEmpty)
        // The phone removed it in between: « Annuler » is gone, and an old one does nothing.
        world.runs.takeOff(run); let old = world.runs.undo
        let phone = await remove(world, run.id); XCTAssertEqual(phone, "200 already"); XCTAssertNil(world.runs.undo)
        old?.restore(); XCTAssertTrue(world.runs.book.runs.isEmpty)
    }

    // MARK: The file

    func testADamagedFileIsKeptAside() async throws {
        let world = try await world()
        for id in ["a", "b"] { let made = await add(world, PhoneRunSample.run(id)); XCTAssertEqual(made, "200 applied") }
        let damaged = Data("{\"version\":1,\"runs\":[".utf8); try damaged.write(to: file(world))
        reopen(world)
        XCTAssertEqual(world.runs.book.runs.map(\.id), ["a"], "the copy of before"); XCTAssertNotNil(world.runs.notice)
        let aside = try XCTUnwrap(names(world).first { $0.hasPrefix("runs.damaged-") })
        XCTAssertEqual(try Data(contentsOf: folder(world).appendingPathComponent(aside)), damaged)
        let made = await add(world, PhoneRunSample.run("b")); XCTAssertEqual(made, "200 applied")
        XCTAssertEqual(try Data(contentsOf: folder(world).appendingPathComponent(aside)), damaged, "never written over")
    }

    /// The phone keeps the run and tries again: the Mac never says « applied » for what it did not write.
    func testAFileOfALaterVersionIsNotTouched() async throws {
        let world = try await world()
        try FileManager.default.createDirectory(at: folder(world), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let later = Data("{\"version\":2,\"runs\":\"autrement\"}".utf8); try later.write(to: file(world))
        reopen(world); XCTAssertTrue(world.runs.isReadOnly); XCTAssertNotNil(world.runs.notice)
        let refused = await world.act("run.add", ["run": PhoneRunSample.run()]); XCTAssertEqual(refused.status, 503)
        let kept = await world.act("run.remove", ["runId": "a"]); XCTAssertEqual(kept.status, 503)
        XCTAssertEqual(try Data(contentsOf: file(world)), later); XCTAssertEqual(try names(world), ["runs.json"])
    }

    // MARK: Rights

    func testABrowserAndAPhoneWithoutTheRightAreRefused() async throws {
        for (platform, shared) in [("web", true), ("android", false)] {
            let world = try await world(platform: platform, shared: shared)
            let made = await world.act("run.add", ["run": PhoneRunSample.run()]); XCTAssertEqual(made.status, 403, platform)
            let gone = await world.act("run.remove", ["runId": PhoneRunSample.id]); XCTAssertEqual(gone.status, 403, platform)
            XCTAssertEqual(world.runs.book, PhoneRunBook(), platform); XCTAssertFalse(FileManager.default.fileExists(atPath: folder(world).path), platform)
        }
    }

    // MARK: The Journal

    func testTheWordsOfARow() throws {
        var run = PhoneRun(id: "a", start: Date(timeIntervalSince1970: 1_795_590_131), end: Date(timeIntervalSince1970: 1_795_592_090), startOffset: 3_600, endOffset: 3_600, seconds: 1_893, moving: 1_885,
                           meters: 5_800, partial: false, climb: 24, splits: [317, 339], last: .init(meters: 800, seconds: 250), source: "goalong")
        XCTAssertEqual(JournalRunText.title(run), "Course"); XCTAssertEqual(JournalRunText.figures(run), "5,80 km · 31:33 · 5:25 /km")
        XCTAssertEqual(JournalRunText.splits(run).map { "\($0.name) \($0.time)" }, ["km 1 5:17", "km 2 5:39", "0,80 km 4:10"])
        XCTAssertEqual(JournalRunText.facts(run), "Montée : 24 m · Reçue du téléphone")
        run.partial = true; run.meters = nil; run.climb = nil; run.last = nil; run.splits = []; run.source = "com.example.run"
        XCTAssertEqual(JournalRunText.title(run), "Course partielle"); XCTAssertEqual(JournalRunText.figures(run), "Distance inconnue · 31:33")
        XCTAssertTrue(JournalRunText.splits(run).isEmpty); XCTAssertEqual(JournalRunText.facts(run), "Montée pas mesurée · Mesurée par une autre app · Reçue du téléphone")
        run.moving = 1_888; XCTAssertEqual(run.pace, 326, "325.5 s: the nearest second, not cut"); run.moving = 1_885
        run.meters = 90; XCTAssertEqual(JournalRunText.figures(run), "0,09 km · 31:33", "too short for a pace")
        run.meters = 1_000; XCTAssertEqual(JournalRunText.figures(run), "1,00 km · 31:33", "too slow for a pace")
        XCTAssertEqual(JournalRunText.distance(42_195), "42,19 km"); XCTAssertEqual(JournalRunText.length(3_729), "1:02:09"); XCTAssertEqual(JournalRunText.length(9), "0:09")
    }

    func testWithoutARunThePageDrawsNothingMore() async throws {
        let world = try await world()
        func height(_ day: String) -> CGFloat {
            let day = HabitDay(number: Int((PhoneLinkJSON.date(day + "T00:00:00Z") ?? .distantPast).timeIntervalSince1970 / 86_400))
            return NSHostingView(rootView: JournalRunsCard(day: day, runs: world.runs, columns: JournalColumns(isNarrow: false), isToday: true).frame(width: 900)).fittingSize.height
        }
        XCTAssertEqual(height("2026-11-25"), 0)
        let made = await add(world, PhoneRunSample.run()); XCTAssertEqual(made, "200 applied")
        XCTAssertGreaterThan(height("2026-11-25"), 50); XCTAssertEqual(height("2026-11-24"), 0)
    }
}
#endif
