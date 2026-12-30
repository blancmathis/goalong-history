#if os(macOS)
    import Foundation
    import XCTest
    @testable import LocalHistoryApp
    @testable import LocalHistoryCore

    /// The same text of the same window is written once a day; each capture keeps its own event and its own time.
    final class SemanticContextDeduplicationTests: XCTestCase {
        private var root: URL!
        private var directory: URL { root.appendingPathComponent("semantic", isDirectory: true) }
        private let start = Calendar.current.date(from: DateComponents(year: 2026, month: 8, day: 23, hour: 10))!

        override func setUpWithError() throws {
            root = FileManager.default.temporaryDirectory
                .appendingPathComponent("goalong-semantic-dedup-\(UUID().uuidString)", isDirectory: true)
            for name in ["events", "semantic"] {
                try FileManager.default.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: true)
            }
        }

        override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

        private func store() -> SemanticContextStore {
            SemanticContextStore(semanticDirectory: directory, secureInputEnabled: { false })
        }

        private func capture(_ text: String = "Visible editor state") -> AXRichContextCapture {
            AXRichContextCapture(text: text, source: "focused+visible", redacted: false, truncated: false, fingerprint: SHA256Digest.hashHex(text))
        }

        private func context(window: String = "Document", process: Int32 = 42, control: String = "editor") -> ContextSnapshot {
            ContextSnapshot(
                app: AppSnapshot(name: "Fixture", bundleIdentifier: "test.fixture", processIdentifier: process),
                window: WindowSnapshot(title: window, role: "AXWindow", subrole: nil),
                focusedElement: ElementSnapshot(
                    role: "AXTextArea", subrole: nil, title: nil, label: "Editor", identifier: control, isSecure: false
                ),
                url: URLSnapshot(value: "https://example.com/document", host: "example.com", redactionApplied: true),
                suppressionReason: nil
            )
        }

        private func rows(_ date: Date) throws -> [Data] {
            try Data(contentsOf: directory.appendingPathComponent(AppPaths.localDayString(for: date) + ".semantic.jsonl"))
                .split(separator: 0x0A).map { Data($0) }
        }

        private func event(_ index: Int, at date: Date, _ reference: SemanticContextReference) -> HistoryEvent {
            HistoryEvent(
                id: "event-\(index)", sessionID: "dedup", timestamp: date, kind: .semanticSnapshot, app: context().app,
                window: context().window, url: context().url, semanticContext: reference
            )
        }

        func testTheSameTextIsWrittenOnceWhateverTheGesture() throws {
            let store = store()
            let first = try store.append(capture: capture(), context: context(), timestamp: start)
            // Another gesture, another control, the application started again: still the same text of the same window.
            let second = try store.append(capture: capture(), context: context(process: 77, control: "toolbar"), timestamp: start.addingTimeInterval(3_600))
            XCTAssertEqual(first.snapshotID, second.snapshotID)
            XCTAssertEqual(second.capturedAt, start.addingTimeInterval(3_600))
            XCTAssertEqual(try rows(start).count, 1)

            let otherWindow = try store.append(capture: capture(), context: context(window: "Other"), timestamp: start.addingTimeInterval(1))
            let otherText = try store.append(capture: capture("Changed"), context: context(), timestamp: start.addingTimeInterval(2))
            XCTAssertEqual(Set([first, otherWindow, otherText].map(\.snapshotID)).count, 3)
            XCTAssertEqual(try rows(start).count, 3)

            let tomorrow = start.addingTimeInterval(86_400)
            let nextDay = try store.append(capture: capture(), context: context(), timestamp: tomorrow)
            XCTAssertNotEqual(nextDay.snapshotID, first.snapshotID, "A day file must not depend on another one: each has its own retention.")
            XCTAssertEqual(try rows(tomorrow).count, 1)
        }

        func testARestartDoesNotWriteTheTextAgain() throws {
            let first = try store().append(capture: capture(), context: context(), timestamp: start)
            let again = try store().append(capture: capture(), context: context(), timestamp: start.addingTimeInterval(60))
            XCTAssertEqual(first.snapshotID, again.snapshotID)
            XCTAssertEqual(try rows(start).count, 1)
        }

        func testADeletedTextIsWrittenAgainWhenItIsSeenAgain() throws {
            let store = store()
            let first = try store.append(capture: capture(), context: context(), timestamp: start)
            let deleted = expectation(description: "deleted")
            store.deleteSnapshots(withIDs: [first.snapshotID]) { _ in deleted.fulfill() }
            wait(for: [deleted], timeout: 5)
            let again = try store.append(capture: capture(), context: context(), timestamp: start.addingTimeInterval(60))
            XCTAssertNotEqual(first.snapshotID, again.snapshotID)
            XCTAssertEqual(try rows(start).count, 1)
        }

        func testEveryEventStillFindsItsTextEvenWhenItWasWrittenBeforeTheInterval() throws {
            let store = store(), late = start.addingTimeInterval(4 * 3_600)
            let events = [
                event(1, at: start, try store.append(capture: capture("zebra budget"), context: context(), timestamp: start)),
                event(2, at: late, try store.append(capture: capture("zebra budget"), context: context(), timestamp: late)),
            ]
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            var data = Data()
            for event in events { data.append(try encoder.encode(event)); data.append(0x0A) }
            try data.write(to: root.appendingPathComponent("events/\(AppPaths.localDayString(for: start)).jsonl"))

            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let payload = try decoder.decode(SemanticContextPayload.self, from: try XCTUnwrap(rows(start).first))
            for event in events { XCTAssertEqual(SemanticContextValidator.issues(event: event, payload: payload), []) }

            let reader = HistoryLocalStoreReader(rootDirectory: root)
            let from = late.addingTimeInterval(-60), to = late.addingTimeInterval(60)
            let loaded = reader.load(start: from, end: to)
            XCTAssertEqual(loaded.events.map(\.id), ["event-2"])
            XCTAssertEqual(loaded.semanticSnapshots[payload.id]?.text, "zebra budget")
            let evidence = reader.loadComputerHistoryEvidence(start: from, endExclusive: to)
            XCTAssertEqual(evidence.semanticSnapshots[payload.id]?.text, "zebra budget")
            // A text of the morning that nothing of the interval refers to stays out.
            _ = try store.append(capture: capture("unrelated"), context: context(), timestamp: start.addingTimeInterval(5))
            XCTAssertEqual(reader.load(start: from, end: to).semanticSnapshots.count, 1)

            var search = ComputerHistorySourceSearchAccumulator(query: "zebra", start: from, endExclusive: to)
            search.consume(payload)
            search.consume(events[1])
            XCTAssertEqual(search.result().hits.map(\.timestamp), [late])
        }

        /// The audit counts 40 % of exact copies among the screen texts.
        func testSizeOfADayWithFortyPercentOfCopies() throws {
            let store = store()
            let filler = String(repeating: "Texte inventé pour la mesure. ", count: 60)
            for index in 0..<1_000 {
                // 600 texts, then 400 of them seen again with another gesture.
                let text = "\(index < 600 ? index : index - 600) \(filler)"
                _ = try store.append(capture: capture(text), context: context(), timestamp: start.addingTimeInterval(Double(index)))
            }
            let rows = try rows(start), after = rows.reduce(0) { $0 + $1.count + 1 }
            print("[S2] texte d’écran, 1 000 captures dont 400 copies : \(after / rows.count * 1_000) octets avant, \(after) après")
            XCTAssertEqual(rows.count, 600)
        }
    }
#endif
