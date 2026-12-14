import XCTest
@testable import LocalHistoryQueryCLI

/// r59: `goalong device-usage import`. An invalid file writes nothing; a new import replaces the whole day of that device.
final class GoalongDeviceUsageImportTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("goalong-r59-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    private func run(_ json: String) -> (out: String, error: Error?) {
        let path = root.appendingPathComponent("in-\(UUID().uuidString).json")
        try? Data(json.utf8).write(to: path)
        var failure: Error?
        let result = CLIStdoutCapture.capture {
            do { try GoalongQueryCLI.run(arguments: ["--root", root.path, "device-usage", "import", "--file", path.path]) } catch { failure = error }
        }
        return (String(decoding: result.out, as: UTF8.self), failure)
    }
    private func file(_ days: String) -> String {
        #"{"schema":1,"device":{"id":"pixel-11","name":"Pixel 11","platform":"android"},"generatedAt":"2026-11-25T21:00:00+01:00","timeZone":"Europe/Paris","future":true,"days":["# + days + "]}"
    }
    private var store: URL { root.appendingPathComponent("device-usage", isDirectory: true) }

    func testImportWritesEachDayAndPrintsTheResult() throws {
        let list = UUID()
        let result = run(file(#"{"day":"2026-11-24","screenOnSeconds":3600,"pickups":40,"hours":[{"hour":9,"seconds":1200}],"#
            + #""apps":[{"package":"org.example.chat","label":"Chat","seconds":900,"opens":12}],"sites":[{"host":"video.example","seconds":300}],"#
            + #""notifications":[{"package":"org.example.chat","count":7}],"listUsage":[{"listId":""# + list.uuidString + #"","seconds":600}]},"#
            + #"{"day":"2026-11-25"}"#))
        XCTAssertNil(result.error)
        let printed = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(result.out.utf8)) as? [String: Any])
        XCTAssertEqual(printed["ok"] as? Bool, true); XCTAssertEqual(printed["device"] as? String, "pixel-11"); XCTAssertEqual(printed["days"] as? Int, 2)
        let days = GoalongDeviceUsageStore.days(on: "2026-11-24", root: root)
        XCTAssertEqual(days.count, 1)
        XCTAssertEqual(days[0].pickups, 40); XCTAssertEqual(days[0].apps.first?.opens, 12); XCTAssertEqual(days[0].notificationCount, 7)
        XCTAssertEqual(GoalongDeviceUsageStore.listSeconds(on: "2026-11-24", root: root)["pixel-11"]?[list], 600)
        let empty = try XCTUnwrap(GoalongDeviceUsageStore.days(on: "2026-11-25", root: root).first)
        XCTAssertEqual(empty.screenOnSeconds, 0); XCTAssertTrue(empty.apps.isEmpty, "absent field = 0 or empty")
        XCTAssertEqual(GoalongDeviceUsageStore.knownDevices(root: root).map(\.name), ["Pixel 11"])
    }

    func testInvalidFileWritesNothing() throws {
        let bad = [
            "not json",
            #"{"schema":2,"device":{"id":"pixel-11"},"days":[{"day":"2026-11-24"}]}"#,
            file(#"{"day":"2026-11-24"},{"day":"2026-11-24"}"#),
            file(#"{"day":"2026-11-24"},{"day":"2026-11-25","screenOnSeconds":-1}"#),
            file(#"{"day":"2026-11-24","hours":[{"hour":24,"seconds":10}]}"#),
            file(#"{"day":"2026-11-24","hours":[{"hour":3,"seconds":3601}]}"#),
            file(#"{"day":"2026-02-30"}"#),
            file(#"{"day":"２０２６-１１-２４"}"#),
            file(#"{"day":"2026-11-٢٤"}"#),
            file(#"{"day":"2026-11-24","listUsage":[{"listId":"nope","seconds":10}]}"#),
            file(#"{"day":"2026-11-24","sites":[{"host":"a.example/path","seconds":10}]}"#),
            file(""),
            #"{"schema":1,"device":{"id":"mac"},"days":[{"day":"2026-11-24"}]}"#,
            #"{"schema":1,"device":{"id":"../x"},"days":[{"day":"2026-11-24"}]}"#,
        ]
        for json in bad {
            let result = run(json)
            XCTAssertNotNil(result.error, json)
            XCTAssertFalse(FileManager.default.fileExists(atPath: store.path), "nothing written for: \(json)")
        }
        XCTAssertNil(run(file(#"{"day":"2026-11-24","pickups":3}"#)).error)
        XCTAssertNotNil(run(file(#"{"day":"2026-11-24","pickups":99},{"day":"2026-11-25","pickups":-1}"#)).error)
        XCTAssertEqual(GoalongDeviceUsageStore.days(on: "2026-11-24", root: root).first?.pickups, 3, "a bad file leaves the old day")
        XCTAssertTrue(GoalongDeviceUsageStore.days(on: "2026-11-25", root: root).isEmpty)
    }

    func testDamagedDayIsNotUsedForDisplayOrQuotas() throws {
        let day = "2026-11-24"
        XCTAssertNil(run(file(#"{"day":"2026-11-24","screenOnSeconds":90000},{"day":"2026-11-23"}"#)).error)
        let path = store.appendingPathComponent("pixel-11/\(day).json")
        let original = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: path)) as? [String: Any])
        XCTAssertEqual(GoalongDeviceUsageStore.days(on: day, root: root).first?.screenOnSeconds, 90_000)
        let changes: [(String, Any)] = [
            ("schema", 2), ("day", "2026-11-23"), ("screenOnSeconds", 1e40),
            ("notifications", [["package": "one", "count": Int.max], ["package": "two", "count": 1]]),
            ("listUsage", [["listId": UUID().uuidString, "seconds": -1]])
        ]
        for (key, value) in changes {
            var damaged = original
            damaged[key] = value
            try JSONSerialization.data(withJSONObject: damaged).write(to: path)
            XCTAssertTrue(GoalongDeviceUsageStore.days(on: day, root: root).isEmpty, key)
            XCTAssertEqual(GoalongDeviceUsageStore.knownDevices(root: root).map(\.name), ["Pixel 11"], key)
            XCTAssertEqual(GoalongDeviceUsageStore.days(on: "2026-11-23", root: root).count, 1)
        }
    }

    func testBlockedSecondDestinationLeavesFirstDayAndNoTemporaryFiles() throws {
        let original = file(#"{"day":"2026-11-24","pickups":3}"#)
        XCTAssertNil(run(original).error)
        let folder = store.appendingPathComponent("pixel-11")
        let second = folder.appendingPathComponent("2026-11-25.json")
        try FileManager.default.createDirectory(at: second, withIntermediateDirectories: false)
        let replacement = file(#"{"day":"2026-11-24","pickups":99},{"day":"2026-11-25","pickups":1}"#)
        XCTAssertNotNil(run(replacement).error)
        XCTAssertEqual(GoalongDeviceUsageStore.days(on: "2026-11-24", root: root).first?.pickups, 3)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted(), ["2026-11-24.json", "2026-11-25.json"])
        try FileManager.default.removeItem(at: second)
        try FileManager.default.createSymbolicLink(at: second, withDestinationURL: folder.appendingPathComponent("2026-11-24.json"))
        XCTAssertNotNil(run(replacement).error)
        XCTAssertTrue(GoalongDeviceUsageStore.days(on: "2026-11-25", root: root).isEmpty)
        XCTAssertEqual(GoalongDeviceUsageStore.days(on: "2026-11-24", root: root).first?.pickups, 3)
    }

    func testReimportReplacesTheWholeDayOnly() throws {
        XCTAssertNil(run(file(#"{"day":"2026-11-24","apps":[{"package":"a.one","label":"Un","seconds":60}]},{"day":"2026-11-23","pickups":5}"#)).error)
        XCTAssertNil(run(file(#"{"day":"2026-11-24","apps":[{"package":"b.two","label":"Deux","seconds":30}]}"#)).error)
        XCTAssertEqual(GoalongDeviceUsageStore.days(on: "2026-11-24", root: root).first?.apps.map(\.package), ["b.two"], "no merge with the old day")
        XCTAssertEqual(GoalongDeviceUsageStore.days(on: "2026-11-23", root: root).first?.pickups, 5, "other days kept")
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: store.appendingPathComponent("pixel-11").path).filter { !$0.hasSuffix(".json") || $0.hasPrefix(".") }
        XCTAssertEqual(leftovers, [], "no temporary file left")
    }

    func testShowAndUsage() throws {
        XCTAssertNil(run(file(#"{"day":"2026-11-24","pickups":2}"#)).error)
        let shown = CLIStdoutCapture.capture { try? GoalongQueryCLI.run(arguments: ["--root", root.path, "device-usage", "show", "2026-11-24"]) }
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: shown.out) as? [String: Any])
        XCTAssertEqual(object["day"] as? String, "2026-11-24")
        XCTAssertEqual((object["devices"] as? [[String: Any]])?.first?["pickups"] as? Int, 2)
        XCTAssertThrowsError(try GoalongQueryCLI.run(arguments: ["--root", root.path, "device-usage", "import"]))
        XCTAssertThrowsError(try GoalongQueryCLI.run(arguments: ["--root", root.path, "device-usage", "delete"]))
    }
}
