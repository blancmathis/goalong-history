import XCTest
@testable import LocalHistoryCore

/// A daily memory keeps the count, the first, the last and a digest of its sources, not their list.
final class ActivityMemorySourceSummaryTests: XCTestCase {
    /// An invented day: clicks, windows and scrolls, with a gap every 500 events.
    private func day(_ count: Int) -> [HistoryEvent] {
        (0..<count).map { index in
            let gap = index % 500 == 499
            let kind: EventKind = gap ? .captureSuppressed : [.mouseClick, .windowChanged, .scrollBurst, .typingBurst][index % 4]
            return fixtureEvent(
                id: String(format: "00000000-0000-4000-8000-%012d", index), sequence: UInt64(index + 1), offset: Double(index) * 2,
                kind: kind, windowTitle: "Document \(index % 30)", suppression: gap ? .excludedApplication : nil
            )
        }
    }

    private func encoded(_ memory: ActivityMemory) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(memory)
    }

    private func decoded(_ data: Data) throws -> ActivityMemory {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(ActivityMemory.self, from: data)
    }

    func testADayOf25000EventsStaysSmallAndItsSourcesAreFoundAgain() throws {
        let events = day(25_000)
        let input = ActivitySummaryInput(events: events)
        let before = try encoded(DeterministicActivitySummarizer(maximumListedSources: .max).summarize(input))
        let data = try encoded(DeterministicActivitySummarizer().summarize(input))
        print("[S2] résumé de 25 000 événements : \(before.count) octets avant, \(data.count) après")
        XCTAssertGreaterThan(before.count, 5_000_000)
        XCTAssertLessThan(data.count, 100_000)

        let memory = try decoded(data)
        let whole = try XCTUnwrap(memory.claims.compactMap(\.provenance.summary).max { $0.eventCount < $1.eventCount })
        XCTAssertEqual(whole.firstEventID, events.first?.id)
        XCTAssertGreaterThan(whole.eventCount, 24_000)

        let result = HistoryQueryService(events: events, memories: [memory]).sources(forMemoryID: memory.id)
        XCTAssertEqual(result.coverage.matchingEventCount, events.count)
        XCTAssertFalse(result.limitations.contains(HistoryQueryService.missingSourcesLimitation))
        let hit = try XCTUnwrap(HistoryQueryService(events: events, memories: [memory]).availableMemories().hits.first)
        XCTAssertEqual(hit.provenance.summary, whole)
    }

    func testBookkeepingEventsLeftOutOfTheMemoryDoNotHideItsSources() throws {
        var events = day(60)
        let bookkeeping = fixtureEvent(id: "book", sequence: 900, offset: 31, kind: .agentArtifactCaptured)
        let memory = try DeterministicActivitySummarizer().summarize(ActivitySummaryInput(events: events))
        events.append(bookkeeping)
        let result = HistoryQueryService(events: events, memories: [memory]).sources(forMemoryID: memory.id)
        XCTAssertEqual(result.coverage.matchingEventCount, 60)
        XCTAssertFalse(result.hits.contains { $0.id == "book" })
    }

    func testAMissingOrChangedSourceIsSaid() throws {
        let events = day(60)
        let memory = try DeterministicActivitySummarizer().summarize(ActivitySummaryInput(events: events))
        let missing = events.filter { $0.id != events[20].id }
        XCTAssertTrue(HistoryQueryService(events: missing, memories: [memory]).sources(forMemoryID: memory.id)
            .limitations.contains(HistoryQueryService.missingSourcesLimitation))
        var changed = events
        changed[20] = changed[20].replacingIntegrity(fixtureIntegrity(7_777))
        XCTAssertTrue(HistoryQueryService(events: changed, memories: [memory]).sources(forMemoryID: memory.id)
            .limitations.contains(HistoryQueryService.missingSourcesLimitation))
    }

    func testAnOlderFileIsStillReadAndSaysTheSame() throws {
        let events = day(1_200)
        let input = ActivitySummaryInput(events: events)
        let old = try encoded(DeterministicActivitySummarizer(maximumListedSources: .max).summarize(input))
        XCTAssertFalse(String(decoding: old, as: UTF8.self).contains("\"digest\""))
        let former = try decoded(old)
        let result = HistoryQueryService(events: events, memories: [former]).sources(forMemoryID: former.id)
        XCTAssertEqual(result.coverage.matchingEventCount, events.count)
        XCTAssertFalse(result.limitations.contains(HistoryQueryService.missingSourcesLimitation))

        let recent = try DeterministicActivitySummarizer().summarize(input)
        XCTAssertEqual(former.summarizingSources().claims.map(\.provenance), recent.claims.map(\.provenance))
        XCTAssertEqual(former.summarizingSources().coverage.gaps.map(\.provenance), recent.coverage.gaps.map(\.provenance))
        XCTAssertEqual(recent.summarizingSources(), recent)
    }

    func testAClaimAboutAFewEventsStillNamesThem() throws {
        let memory = try DeterministicActivitySummarizer().summarize(ActivitySummaryInput(events: day(3)))
        XCTAssertTrue(memory.claims.allSatisfy { $0.provenance.summary == nil })
        XCTAssertFalse(memory.claims.flatMap(\.provenance.sourceEventIDs).isEmpty)
    }
}
