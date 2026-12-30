#if os(macOS)
    import Foundation
    import XCTest
    @testable import LocalHistoryApp
    @testable import LocalHistoryCore

    /// The text seen on screen leaves the new summaries with the original text, after 30 days. The summaries written
    /// before this rule stay byte for byte, and the proofs stay valid. All texts are invented.
    final class ExpiredScreenTextTests: XCTestCase {
        private final class FixtureIdentity: MinuteSealSigningIdentity {
            let info = DeviceIdentityInfo(
                deviceID: "fixture-device", publicKeyBase64: Data("fixture-public-key".utf8).base64EncodedString(),
                trustTier: "test", algorithm: "test-signature"
            )
            func sign(_ message: Data) throws -> Data { Data(SHA256Digest.hashHex(message).utf8) }
        }

        private var container: URL!
        private var root: URL { container.appendingPathComponent("LocalHistory", isDirectory: true) }
        private var mirrorDirectory: URL { container.appendingPathComponent("codex-memory", isDirectory: true) }
        private let day = Calendar.current.date(from: DateComponents(year: 2026, month: 8, day: 23, hour: 12))!
        private var memoryJSON: URL { root.appendingPathComponent("memories/2026-08-23.memory.json") }
        private var memoryPage: URL { root.appendingPathComponent("memories/2026-08-23.memory.md") }
        private var historyJSON: URL { root.appendingPathComponent("computer-history/2026-08-23.computer-history.json") }
        private var mirror: URL { mirrorDirectory.appendingPathComponent("2026-08-23-goalong-computer-history.md") }
        private var semanticFile: URL { root.appendingPathComponent("semantic/2026-08-23.semantic.jsonl") }
        private var summaries: [URL] { [memoryJSON, memoryPage, historyJSON, mirror] }

        override func setUpWithError() throws {
            container = FileManager.default.temporaryDirectory
                .appendingPathComponent("goalong-expired-screen-text-\(UUID().uuidString)", isDirectory: true)
            for name in ["events", "semantic", "seals"] {
                try FileManager.default.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: true)
            }
        }

        override func tearDownWithError() throws { try? FileManager.default.removeItem(at: container) }

        // MARK: Fixtures

        private func after(days: Int) -> Date { Calendar.current.date(byAdding: .day, value: days, to: day)! }

        private func payload(_ id: String, _ text: String, _ offset: TimeInterval) -> SemanticContextPayload {
            SemanticContextPayload(
                id: id, capturedAt: day.addingTimeInterval(offset), application: app, window: nil, url: nil, focusedRole: nil,
                source: .visibleText, text: text, contentSHA256: SHA256Digest.hashHex(text), redacted: false, truncated: false
            )
        }

        private let app = AppSnapshot(name: "Fixture App", bundleIdentifier: "test.fixture", processIdentifier: 42)

        private func event(
            _ id: String, _ offset: TimeInterval, _ kind: EventKind, _ metadata: [String: String],
            semantic: SemanticContextPayload? = nil
        ) -> HistoryEvent {
            HistoryEvent(
                id: id, sessionID: "expiry", timestamp: day.addingTimeInterval(offset), kind: kind, app: app,
                window: WindowSnapshot(title: "Fixture Document", role: "AXWindow", subrole: nil),
                semanticContext: semantic?.reference,
                classification: LocalClassification(
                    category: "document_productivity", isWork: true, confidence: 0.9, classifierVersion: "fixture"
                ),
                metadata: metadata.merging([ComputerHistoryMetadata.interactionID: "typing"]) { $1 }
            )
        }

        private func encoder(pretty: Bool) -> JSONEncoder {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = pretty ? [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes] : [.sortedKeys, .withoutEscapingSlashes]
            return encoder
        }

        private func lines<T: Encodable>(_ rows: [T]) throws -> Data {
            var data = Data()
            for row in rows { data.append(try encoder(pretty: false).encode(row)); data.append(0x0A) }
            return data
        }

        private func historyStore() -> ComputerHistoryStore {
            ComputerHistoryStore(rootDirectory: root, codexMemoryDirectory: mirrorDirectory)
        }

        @discardableResult
        private func process(revision: String) throws -> Int {
            try ActivityAnalysisCycleCoordinator(
                rootDirectory: root, computerHistoryStore: historyStore(), engineRevision: revision
            ).process(day: day, tokenBudget: 1_600, forceVerification: true, includeActivityMemory: true).derivedViewsWritten
        }

        /// The real analysis writes the summaries of one invented day.
        private func writeDay() throws {
            let before = payload("before", "Invented budget draft", 0)
            let settled = payload("settled", "Invented budget draft\nPlease review the zebra budget", 2)
            try lines([before, settled]).write(to: semanticFile, options: .atomic)
            try lines([
                event("before-event", 0, .semanticSnapshot,
                      [ComputerHistoryMetadata.interactionPhase: ComputerHistoryMetadata.Phase.before], semantic: before),
                event("typing-event", 1, .typingBurst, [ComputerHistoryMetadata.interactionTrigger: "typing", "keystroke_count": "24"]),
                event("settled-event", 2, .semanticSnapshot,
                      [ComputerHistoryMetadata.interactionPhase: ComputerHistoryMetadata.Phase.settled], semantic: settled),
            ]).write(to: root.appendingPathComponent("events/2026-08-23.jsonl"), options: .atomic)
            try process(revision: "one")
        }

        /// The same summaries as the builds before this rule wrote them: without the expiry record.
        private func writeOlderDay() throws {
            try writeDay()
            let recent = try storedMemory()
            try encoder(pretty: true).encode(ActivityMemory(
                id: recent.id, start: recent.start, end: recent.end, generatedAt: recent.generatedAt, title: recent.title,
                summary: recent.summary, applications: recent.applications, sites: recent.sites,
                significantActions: recent.significantActions, observedRequestsOrIntentions: recent.observedRequestsOrIntentions,
                observableOutcome: recent.observableOutcome, unknowns: recent.unknowns, claims: recent.claims,
                coverage: recent.coverage, securityNotice: recent.securityNotice
            )).write(to: memoryJSON)
            let history = try XCTUnwrap(historyStore().loadStored(for: day))
            try FileManager.default.removeItem(at: historyJSON)
            _ = try historyStore().write(ComputerHistoryDayMemory(
                schemaVersion: history.schemaVersion, analysisRevision: history.analysisRevision, dayStart: history.dayStart,
                dayEnd: history.dayEnd, generatedAt: history.generatedAt, title: history.title,
                executiveSummary: history.executiveSummary, episodes: history.episodes, resources: history.resources,
                workflowPatterns: history.workflowPatterns, suggestions: history.suggestions, coverage: history.coverage,
                markdown: history.markdown, securityNotice: history.securityNotice
            ), for: day)
        }

        private func storedMemory() throws -> ActivityMemory {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            return try decoder.decode(ActivityMemory.self, from: Data(contentsOf: memoryJSON))
        }

        private func clean(now: Date, days: Int = 30, activated: Bool = true) throws -> [String] {
            var messages: [String] = []
            func directory(_ url: URL, _ kind: HistoryDataClass, _ suffixes: Set<String>) -> HistoryRetentionArtifactDirectory {
                HistoryRetentionArtifactDirectory(directory: url, dataClass: kind, allowedSuffixes: suffixes)
            }
            let history: Set<String> = [".computer-history.json", ".computer-history.md", "-goalong-computer-history.md"]
            let store = HistoryRetentionStore(
                legacyRetentionDays: days,
                storage: HistoryRetentionStorage(
                    policyFile: root.appendingPathComponent("retention-policy.json"),
                    activationFile: root.appendingPathComponent("retention-policy-activated"),
                    artifactDirectories: [
                        directory(root.appendingPathComponent("semantic"), .semanticSnapshots, [".semantic.jsonl"]),
                        directory(root.appendingPathComponent("memories"), .memories, [".memory.json", ".memory.md"]),
                        directory(root.appendingPathComponent("seals"), .minuteSeals, [".seals.jsonl"]),
                        directory(root.appendingPathComponent("computer-history"), .memories, history),
                        directory(mirrorDirectory, .memories, history),
                    ],
                    prepare: {}
                ),
                diagnostics: { messages.append($0) }
            )
            if activated { try store.updateDetailedRetention(fromLegacyDays: days) }
            messages.removeAll()
            store.applyCleanup(now: now)
            return messages
        }

        private func bytes() throws -> [Data] { try summaries.map { try Data(contentsOf: $0) } }
        private func quotesTheScreen(_ file: URL) throws -> Bool { try Data(contentsOf: file).range(of: Data("zebra".utf8)) != nil }

        // MARK: New summaries

        func testTheScreenTextLeavesWithTheOriginalAndTheRestStays() throws {
            try writeDay()
            for file in summaries { XCTAssertTrue(try quotesTheScreen(file), file.lastPathComponent) }
            let recent = try bytes(), memory = try storedMemory()
            let history = try XCTUnwrap(historyStore().loadStored(for: day))
            let generated = try XCTUnwrap(String(decoding: recent[1], as: UTF8.self).split(separator: "\n").first { $0.hasPrefix("- Generated:") })

            XCTAssertEqual(try clean(now: after(days: 29)), [])
            XCTAssertEqual(try bytes(), recent)
            XCTAssertTrue(FileManager.default.fileExists(atPath: semanticFile.path))

            XCTAssertEqual(try clean(now: after(days: 31)), [])
            XCTAssertFalse(FileManager.default.fileExists(atPath: semanticFile.path))
            for file in summaries { XCTAssertFalse(try quotesTheScreen(file), file.lastPathComponent) }
            XCTAssertEqual(try storedMemory(), memory.erasingScreenText())
            XCTAssertTrue(String(decoding: try Data(contentsOf: memoryPage), as: UTF8.self).contains(generated))
            let kept = try XCTUnwrap(historyStore().loadStored(for: day))
            XCTAssertEqual(kept, history.erasingScreenText())
            XCTAssertEqual(kept.generatedAt, history.generatedAt)
            XCTAssertEqual(kept.coverage, history.coverage)

            let done = try bytes()
            XCTAssertEqual(try clean(now: after(days: 40)), [])
            XCTAssertEqual(try bytes(), done, "a second pass writes nothing")
        }

        func testNothingLeavesWithoutAnActivatedDuration() throws {
            try writeDay()
            let recent = try bytes()
            _ = try clean(now: after(days: 400), activated: false)
            XCTAssertEqual(try bytes(), recent)
            _ = try clean(now: after(days: 400), days: 0)
            XCTAssertEqual(try bytes(), recent, "text kept without limit stays in the summaries too")
        }

        func testASummaryWithAnUnknownFieldIsKeptAndSaid() throws {
            try writeDay()
            var object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: memoryJSON)) as? [String: Any])
            object["fieldOfALaterVersion"] = "kept"
            let later = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            try later.write(to: memoryJSON)
            XCTAssertEqual(try clean(now: after(days: 31)).count, 1)
            XCTAssertEqual(try Data(contentsOf: memoryJSON), later)
        }

        // MARK: Older summaries

        func testOlderSummariesStayByteForByte() throws {
            try writeOlderDay()
            let older = try bytes()
            for file in summaries { XCTAssertTrue(try quotesTheScreen(file), file.lastPathComponent) }
            XCTAssertFalse(ExpiredScreenTextEraser.isNewSummary(memoryJSON))
            XCTAssertFalse(ExpiredScreenTextEraser.isNewSummary(historyJSON))

            // Reading the day again after an update, with the same events, adds no record to them.
            try process(revision: "two")
            XCTAssertEqual(try bytes(), older)

            XCTAssertEqual(try clean(now: after(days: 31)), [])
            XCTAssertEqual(try clean(now: after(days: 400)), [])
            XCTAssertEqual(try bytes(), older)
        }

        // MARK: Proofs

        func testTheProofsStayValid() throws {
            try writeDay()
            let sources = try storedMemory().claims.map(\.provenance)
            let seals = root.appendingPathComponent("seals", isDirectory: true)
            let stateFile = root.appendingPathComponent("integrity-state.json")
            let sealer = MinuteSealer(
                stateStore: IntegrityStateStore(fileURL: stateFile, prepareStorage: {}), identity: FixtureIdentity(),
                initialDate: Date(timeIntervalSince1970: 120), sealDirectory: seals, prepareStorage: {},
                sealAppender: { seal, url in try MinuteSealer.appendJSONLine(seal, to: url) }
            )
            func seal(_ seconds: TimeInterval, _ hash: String) {
                sealer.receiveForTesting(HistoryEvent(
                    schemaVersion: 4, sessionID: "expiry", timestamp: Date(timeIntervalSince1970: seconds), kind: .typingBurst,
                    integrity: EventIntegrity(
                        sequence: 1, previousEventHash: String(repeating: "0", count: 64), eventRoot: hash, eventHash: hash,
                        fieldCommitments: []
                    )
                ), now: Date(timeIntervalSince1970: seconds))
                _ = sealer.sealElapsedMinutesForTesting(now: Date(timeIntervalSince1970: seconds + 65))
            }
            func files() throws -> [String: Data] {
                var found = ["state": try Data(contentsOf: stateFile)]
                for name in try FileManager.default.contentsOfDirectory(atPath: seals.path) {
                    found[name] = try Data(contentsOf: seals.appendingPathComponent(name))
                }
                return found
            }
            func chain() throws -> [LocalMinuteSeal] {
                let decoder = JSONDecoder()
                decoder.dateDecodingStrategy = .iso8601
                return try files().filter { $0.key != "state" }.sorted { $0.key < $1.key }.flatMap { file in
                    try file.value.split(separator: 0x0A).map { try decoder.decode(LocalMinuteSeal.self, from: Data($0)) }
                }
            }

            seal(150, "first")
            let before = try files(), count = try chain().count
            XCTAssertGreaterThan(count, 0)
            XCTAssertEqual(try clean(now: after(days: 31)), [])
            XCTAssertFalse(try quotesTheScreen(memoryJSON))
            XCTAssertEqual(try files(), before, "seals and chain head stay byte for byte")
            XCTAssertEqual(try storedMemory().claims.map(\.provenance), sources, "the summary still names its sources")

            seal(270, "second")
            let sealed = try chain()
            XCTAssertGreaterThan(sealed.count, count)
            XCTAssertEqual(sealed.map(\.anchorSequence), Array(1...UInt64(sealed.count)))
            for (previous, next) in zip(sealed, sealed.dropFirst()) {
                XCTAssertEqual(next.previousAnchorHash, previous.anchorHash)
            }
        }
    }
#endif
