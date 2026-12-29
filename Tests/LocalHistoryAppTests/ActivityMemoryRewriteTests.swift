#if os(macOS)
    import Foundation
    import XCTest
    @testable import LocalHistoryApp
    @testable import LocalHistoryCore

    /// Opening a page never writes a daily memory again when its events have not changed, and never an older file.
    final class ActivityMemoryRewriteTests: XCTestCase {
        private var container: URL!
        private var root: URL { container.appendingPathComponent("LocalHistory", isDirectory: true) }
        private let day = Calendar.current.date(from: DateComponents(year: 2026, month: 8, day: 23, hour: 12))!
        private var memoryURL: URL { root.appendingPathComponent("memories/2026-08-23.memory.json") }

        override func setUpWithError() throws {
            container = FileManager.default.temporaryDirectory
                .appendingPathComponent("goalong-memory-rewrite-\(UUID().uuidString)", isDirectory: true)
            for name in ["events", "semantic"] {
                try FileManager.default.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: true)
            }
        }

        override func tearDownWithError() throws { try? FileManager.default.removeItem(at: container) }

        private func events(_ count: Int) -> [HistoryEvent] {
            (0..<count).map { index in
                HistoryEvent(
                    id: "event-\(index)", sessionID: "rewrite", timestamp: day.addingTimeInterval(Double(index) * 5), kind: .mouseClick,
                    app: AppSnapshot(name: "Fixture App", bundleIdentifier: "test.fixture", processIdentifier: 42),
                    window: WindowSnapshot(title: "Fixture Document", role: "AXWindow", subrole: nil),
                    pointer: PointerSnapshot(button: "left", x: 40, y: 80, clickCount: 1),
                    classification: LocalClassification(
                        category: "document_productivity", isWork: true, confidence: 0.9, classifierVersion: "fixture"
                    )
                )
            }
        }

        private func encoder(pretty: Bool) -> JSONEncoder {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = pretty ? [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes] : [.sortedKeys, .withoutEscapingSlashes]
            return encoder
        }

        private func write(_ events: [HistoryEvent]) throws {
            var data = Data()
            for event in events { data.append(try encoder(pretty: false).encode(event)); data.append(0x0A) }
            try data.write(to: root.appendingPathComponent("events/2026-08-23.jsonl"), options: .atomic)
        }

        /// A new coordinator with another revision reads the whole day again, as after an update of the app.
        @discardableResult
        private func process(revision: String) throws -> Int {
            try ActivityAnalysisCycleCoordinator(
                rootDirectory: root,
                computerHistoryStore: ComputerHistoryStore(
                    rootDirectory: root, codexMemoryDirectory: container.appendingPathComponent("codex-memory", isDirectory: true)
                ),
                engineRevision: revision
            ).process(day: day, tokenBudget: 1_600, forceVerification: true, includeActivityMemory: true).derivedViewsWritten
        }

        private func storedMemory() throws -> ActivityMemory {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            return try decoder.decode(ActivityMemory.self, from: Data(contentsOf: memoryURL))
        }

        func testOpeningAgainWritesNothing() throws {
            try write(events(40))
            let first = try process(revision: "one"), bytes = try Data(contentsOf: memoryURL)
            XCTAssertGreaterThan(first, 0)
            XCTAssertNotNil(try storedMemory().claims.compactMap(\.provenance.summary).first)
            let again = try process(revision: "one"), afterUpdate = try process(revision: "two")
            print("[S2] écritures : première fois \(first), page rouverte \(again), après une mise à jour \(afterUpdate)")
            XCTAssertEqual(again, 0)
            XCTAssertEqual(try Data(contentsOf: memoryURL), bytes)
        }

        func testAnOlderFileStaysByteForByteUntilItsEventsChange() throws {
            let source = events(40)
            try write(source)
            try process(revision: "one")
            let recent = try storedMemory()
            let old = try encoder(pretty: true).encode(
                DeterministicActivitySummarizer(maximumListedSources: .max).summarize(
                    ActivitySummaryInput(events: source, intervalStart: recent.start, intervalEnd: recent.end)
                )
            )
            XCTAssertNotEqual(old, try Data(contentsOf: memoryURL))
            try old.write(to: memoryURL)
            try process(revision: "one")
            try process(revision: "two")
            XCTAssertEqual(try Data(contentsOf: memoryURL), old)

            try write(events(41))
            try process(revision: "two")
            XCTAssertNotEqual(try Data(contentsOf: memoryURL), old)
            XCTAssertEqual(try storedMemory().coverage.sourceEventCount, 41)
        }
    }
#endif
