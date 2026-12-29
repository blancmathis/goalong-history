import XCTest
@testable import LocalHistoryCore

/// What a new summary keeps, and what leaves it, when the text seen on screen expires. All texts are invented.
final class ScreenTextExpiryTests: XCTestCase {
    private func makeMemory(text: String, windowTitle: String? = "Fixture Document") throws -> ActivityMemory {
        let payload = fixtureSemanticPayload(text: text)
        return try DeterministicActivitySummarizer().summarize(ActivitySummaryInput(
            events: [
                fixtureEvent(id: "click", sequence: 1, offset: 0, kind: .mouseClick),
                fixtureEvent(
                    id: "semantic", sequence: 2, offset: 5, kind: .semanticSnapshot, windowTitle: windowTitle,
                    semanticContext: payload.reference
                ),
            ],
            generatedAt: fixtureStart.addingTimeInterval(60.25), semanticSnapshots: [payload.id: payload]
        ))
    }

    private func encoded(_ memory: ActivityMemory) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(memory)
    }

    func testOnlyTheScreenTextLeavesTheMemory() throws {
        let memory = try makeMemory(text: "Please review the zebra budget\nPlease review the zebra budget today")
        let erased = memory.erasingScreenText()
        XCTAssertEqual(memory.observedRequestsOrIntentions.count, 2)
        XCTAssertTrue(String(decoding: try encoded(memory), as: UTF8.self).contains("zebra"))
        XCTAssertFalse(String(decoding: try encoded(erased), as: UTF8.self).contains("zebra"))
        XCTAssertNil(erased.accessibleTextExpiry)

        XCTAssertEqual(erased.id, memory.id)
        XCTAssertEqual(erased.summary, memory.summary)
        XCTAssertEqual(erased.generatedAt, memory.generatedAt)
        XCTAssertEqual(erased.coverage, memory.coverage)
        XCTAssertEqual(erased.significantActions, memory.significantActions)
        XCTAssertEqual(erased.unknowns, memory.unknowns)
        XCTAssertEqual(erased.claims.map(\.id), memory.claims.map(\.id))
        XCTAssertEqual(erased.claims.map(\.provenance), memory.claims.map(\.provenance))
        XCTAssertEqual(erased.claims.map(\.confidence), memory.claims.map(\.confidence))
        let outcome = try XCTUnwrap(erased.observableOutcome?.text)
        XCTAssertTrue(outcome.contains("Fixture Document"), outcome)
        XCTAssertEqual(erased.erasingScreenText(), erased)
    }

    func testAMemoryWithoutTheRecordIsReturnedAsItIs() throws {
        let recent = try makeMemory(text: "Please review the zebra budget")
        let old = ActivityMemory(
            id: recent.id, start: recent.start, end: recent.end, generatedAt: recent.generatedAt, title: recent.title,
            summary: recent.summary, applications: recent.applications, sites: recent.sites,
            significantActions: recent.significantActions, observedRequestsOrIntentions: recent.observedRequestsOrIntentions,
            observableOutcome: recent.observableOutcome, unknowns: recent.unknowns, claims: recent.claims, coverage: recent.coverage
        )
        XCTAssertEqual(old.erasingScreenText(), old)
        XCTAssertFalse(ScreenTextExpiry.isRecorded(inFirstBytes: try encoded(old)))
        XCTAssertTrue(ScreenTextExpiry.isRecorded(inFirstBytes: try encoded(recent)))
    }

    func testAMemoryThatQuotesNothingCarriesNoRecord() throws {
        let memory = try DeterministicActivitySummarizer().summarize(
            ActivitySummaryInput(events: [fixtureEvent(id: "click", sequence: 1, offset: 0, kind: .mouseClick)])
        )
        XCTAssertNil(memory.accessibleTextExpiry)
    }

    func testThePageKeepsItsTimesAndAPageFromAnotherMemoryIsWrittenAgain() throws {
        // The second request begins with the first: a plain replacement would leave its end behind.
        let memory = try makeMemory(text: "Please review the zebra budget\nPlease review the zebra budget today")
        let page = ActivityMemoryMarkdownRenderer.render(memory)
        XCTAssertTrue(page.contains("zebra"))
        let erased = ActivityMemoryMarkdownRenderer.erasingScreenText(in: page, of: memory)
        XCTAssertEqual(erased, ActivityMemoryMarkdownRenderer.render(memory.erasingScreenText()))

        let other = ActivityMemoryMarkdownRenderer.erasingScreenText(in: page + "\n- zebra left over\n", of: memory)
        XCTAssertFalse(other.contains("zebra"))
    }

    func testAComputerHistoryDayKeepsItsShapeWithoutTheScreenText() throws {
        let before = fixtureSemanticPayload(id: "before", text: "Invented budget draft")
        let after = fixtureSemanticPayload(id: "after", text: "Invented budget draft\nPlease review the zebra budget")
        let link = [ComputerHistoryMetadata.interactionID: "typing"]
        let events = [
            fixtureEvent(
                id: "before-event", sequence: 1, offset: 0, kind: .semanticSnapshot,
                metadata: link.merging([ComputerHistoryMetadata.interactionPhase: ComputerHistoryMetadata.Phase.before]) { $1 },
                semanticContext: before.reference
            ),
            fixtureEvent(
                id: "typing-event", sequence: 2, offset: 1, kind: .typingBurst,
                metadata: link.merging([ComputerHistoryMetadata.interactionTrigger: "typing", "keystroke_count": "24"]) { $1 },
                keyboard: KeyboardSnapshot(category: "text_activity", key: nil, modifiers: [], isRepeat: false)
            ),
            fixtureEvent(
                id: "after-event", sequence: 3, offset: 2, kind: .semanticSnapshot,
                metadata: link.merging([ComputerHistoryMetadata.interactionPhase: ComputerHistoryMetadata.Phase.settled]) { $1 },
                semanticContext: after.reference
            ),
        ]
        let day = ComputerHistoryEngine.analyze(
            events: events, semanticSnapshots: [before.id: before, after.id: after], day: fixtureStart
        )
        XCTAssertNotNil(day.accessibleTextExpiry)
        XCTAssertTrue(day.markdown.contains("zebra"))
        let erased = day.erasingScreenText()
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(erased), as: UTF8.self).contains("zebra"))
        XCTAssertNil(erased.accessibleTextExpiry)
        XCTAssertEqual(erased.coverage, day.coverage)
        XCTAssertEqual(erased.executiveSummary, day.executiveSummary)
        XCTAssertEqual(erased.resources, day.resources)
        XCTAssertEqual(erased.episodes.map(\.id), day.episodes.map(\.id))
        XCTAssertEqual(erased.episodes.map(\.start), day.episodes.map(\.start))
        XCTAssertEqual(erased.episodes.map(\.end), day.episodes.map(\.end))
        XCTAssertEqual(erased.episodes.map(\.status), day.episodes.map(\.status))
        XCTAssertEqual(erased.episodes.flatMap(\.interactions).map(\.label), day.episodes.flatMap(\.interactions).map(\.label))
        XCTAssertEqual(erased.episodes.map(\.provenance), day.episodes.map(\.provenance))
    }

    func testAWorkflowAndItsSuggestionLoseATitleTakenFromTheScreen() throws {
        let episode = ComputerHistoryEpisode(
            id: "episode", start: fixtureStart, end: fixtureStart.addingTimeInterval(60), title: "Please review the zebra budget",
            summary: "Observed intention: Please review the zebra budget. Status: inProgress.", status: .inProgress,
            statusConfidence: 0.7, applications: ["Fixture App"], sites: [], resourceIDs: [],
            requestsOrIntentions: ["Please review the zebra budget"], observableOutcomes: [], interactions: [],
            eventCount: 2, semanticSnapshotCount: 1, workflowFingerprint: "flow", provenance: .none
        )
        let pattern = ComputerHistoryWorkflowPattern(
            id: "pattern", fingerprint: "flow", title: "Please review the zebra budget", occurrenceCount: 2,
            episodeIDs: ["episode"], actionSequence: [], applications: ["Fixture App"], confidence: 0.8
        )
        let suggestion = ComputerHistorySuggestion(
            id: "suggestion", kind: .skill, title: "Create a skill for please review the zebra budget", rationale: "",
            suggestedPrompt: "", workflowID: "pattern", episodeIDs: ["episode"], confidence: 0.8
        )
        let expiry = try XCTUnwrap(ComputerHistoryTextExpiry.make(
            episodes: [episode], resources: [], workflowPatterns: [pattern], suggestions: [suggestion],
            retainedEpisodes: [episode], isCompact: false
        ))
        XCTAssertEqual(expiry.episodeTitles, ["episode": "Worked in Fixture App"])
        XCTAssertEqual(expiry.episodeSummaries, ["episode": "Status: inProgress."])
        XCTAssertEqual(expiry.workflowTitles, ["pattern": "Worked in Fixture App"])
        XCTAssertEqual(expiry.suggestionTitles, ["suggestion": "Create a skill for worked in fixture app"])
    }
}
