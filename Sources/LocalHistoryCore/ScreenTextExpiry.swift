import Foundation

/// Text seen on screen that a new summary quotes leaves it when the original text expires. The summary keeps its
/// sentences, its numbers and its durations. What replaces a quote is written with the summary, so nothing has to be
/// guessed later. A summary without this record is an older one: no code may change it.
public struct ActivityMemoryTextExpiry: Codable, Equatable {
    static let requestLead = "Potential request or intention visible in Accessibility context"

    /// Set when the last observable state quotes the screen.
    public let outcomeWithoutText: String?

    public init(outcomeWithoutText: String?) { self.outcomeWithoutText = outcomeWithoutText }
}

public struct ComputerHistoryTextExpiry: Codable, Equatable {
    /// By identifier, and only where the text quotes the screen.
    public let episodeTitles: [String: String]
    public let episodeSummaries: [String: String]
    public let workflowTitles: [String: String]
    public let suggestionTitles: [String: String]

    public init(
        episodeTitles: [String: String] = [:], episodeSummaries: [String: String] = [:],
        workflowTitles: [String: String] = [:], suggestionTitles: [String: String] = [:]
    ) {
        self.episodeTitles = episodeTitles
        self.episodeSummaries = episodeSummaries
        self.workflowTitles = workflowTitles
        self.suggestionTitles = suggestionTitles
    }
}

public enum ScreenTextExpiry {
    /// The key sorts before every other key of both files: the first bytes tell a new summary from an older one.
    public static let recordKey = "accessibleTextExpiry"
    public static let recognitionByteCount = 256

    public static func isRecorded(inFirstBytes data: Data) -> Bool {
        data.prefix(recognitionByteCount).range(of: Data("\"\(recordKey)\"".utf8)) != nil
    }
}

extension ActivityMemory {
    /// This memory without the text seen on screen. A memory without the record is returned as it is.
    public func erasingScreenText() -> ActivityMemory {
        guard let expiry = accessibleTextExpiry else { return self }
        var sentences: [String: String] = [:]
        for request in observedRequestsOrIntentions { sentences[request.id] = ActivityMemoryTextExpiry.requestLead + "." }
        if let outcome = observableOutcome, let text = expiry.outcomeWithoutText { sentences[outcome.id] = text }
        func erased(_ claim: ActivityClaim) -> ActivityClaim {
            guard let text = sentences[claim.id] else { return claim }
            return ActivityClaim(id: claim.id, text: text, kind: claim.kind, confidence: claim.confidence, provenance: claim.provenance)
        }
        return ActivityMemory(
            schemaVersion: schemaVersion, id: id, start: start, end: end, generatedAt: generatedAt, title: title, summary: summary,
            applications: applications, sites: sites, significantActions: significantActions,
            observedRequestsOrIntentions: observedRequestsOrIntentions.map(erased), observableOutcome: observableOutcome.map(erased),
            unknowns: unknowns, claims: claims.map(erased), coverage: coverage, securityNotice: securityNotice
        )
    }
}

extension ActivityMemoryMarkdownRenderer {
    /// The same page without the text seen on screen. The page keeps its exact times, which the JSON rounds to the
    /// second; when the page does not match the memory, it is written again from the memory.
    public static func erasingScreenText(in markdown: String, of memory: ActivityMemory) -> String {
        let erased = memory.erasingScreenText()
        let before = memory.observedRequestsOrIntentions + (memory.observableOutcome.map { [$0] } ?? [])
        let after = erased.observedRequestsOrIntentions + (erased.observableOutcome.map { [$0] } ?? [])
        var page = markdown
        let changes = zip(before, after).filter { $0.text != $1.text }.sorted { $0.0.text.count > $1.0.text.count }
        for (old, new) in changes {
            page = page.replacingOccurrences(of: "%] \(old.text) [sources: ", with: "%] \(new.text) [sources: ")
        }
        let expected = render(erased)
        return withoutFractions(page) == withoutFractions(expected) ? page : expected
    }

    private static func withoutFractions(_ page: String) -> String {
        page.replacingOccurrences(of: #"(T\d{2}:\d{2}:\d{2})\.\d{3}Z"#, with: "$1Z", options: .regularExpression)
    }
}

extension ComputerHistoryDayMemory {
    /// This day without the text seen on screen. A day without the record is returned as it is.
    public func erasingScreenText() -> ComputerHistoryDayMemory {
        guard let expiry = accessibleTextExpiry else { return self }
        let episodes = self.episodes.map { $0.erasingScreenText(expiry) }
        let workflowPatterns = self.workflowPatterns.map { pattern -> ComputerHistoryWorkflowPattern in
            guard let title = expiry.workflowTitles[pattern.id] else { return pattern }
            return ComputerHistoryWorkflowPattern(
                id: pattern.id, fingerprint: pattern.fingerprint, title: title, occurrenceCount: pattern.occurrenceCount,
                episodeIDs: pattern.episodeIDs, actionSequence: pattern.actionSequence,
                applications: pattern.applications, confidence: pattern.confidence
            )
        }
        let suggestions = self.suggestions.map { suggestion -> ComputerHistorySuggestion in
            guard let title = expiry.suggestionTitles[suggestion.id] else { return suggestion }
            return ComputerHistorySuggestion(
                id: suggestion.id, kind: suggestion.kind, title: title, rationale: suggestion.rationale,
                suggestedPrompt: suggestion.suggestedPrompt, workflowID: suggestion.workflowID,
                episodeIDs: suggestion.episodeIDs, confidence: suggestion.confidence
            )
        }
        func day(markdown: String) -> ComputerHistoryDayMemory {
            ComputerHistoryDayMemory(
                schemaVersion: schemaVersion, analysisRevision: analysisRevision, dayStart: dayStart, dayEnd: dayEnd,
                generatedAt: generatedAt, title: title, executiveSummary: executiveSummary, episodes: episodes,
                resources: resources, workflowPatterns: workflowPatterns, suggestions: suggestions,
                coverage: coverage, markdown: markdown, securityNotice: securityNotice
            )
        }
        return day(markdown: ComputerHistoryMarkdownRenderer.render(day(markdown: "")))
    }
}

extension ComputerHistoryEpisode {
    var quotesScreenText: Bool {
        !requestsOrIntentions.isEmpty || !observableOutcomes.isEmpty
            || interactions.contains { $0.beforeContext != nil || $0.afterContext != nil || !$0.semanticDelta.isEmpty }
    }

    fileprivate func erasingScreenText(_ expiry: ComputerHistoryTextExpiry) -> ComputerHistoryEpisode {
        ComputerHistoryEpisode(
            id: id, start: start, end: end, title: expiry.episodeTitles[id] ?? title,
            summary: expiry.episodeSummaries[id] ?? summary, status: status, statusConfidence: statusConfidence,
            applications: applications, sites: sites, resourceIDs: resourceIDs, requestsOrIntentions: [], observableOutcomes: [],
            interactions: interactions.map {
                ComputerHistoryInteraction(
                    id: $0.id, start: $0.start, end: $0.end, action: $0.action, label: $0.label, application: $0.application,
                    bundleIdentifier: $0.bundleIdentifier, host: $0.host, resourceIDs: $0.resourceIDs, beforeContext: nil,
                    afterContext: nil, semanticDelta: [], confidence: $0.confidence, provenance: $0.provenance
                )
            },
            sourceInteractionCount: sourceInteractionCount, eventCount: eventCount, semanticSnapshotCount: semanticSnapshotCount,
            workflowFingerprint: workflowFingerprint, provenance: provenance
        )
    }
}

extension ComputerHistoryTextExpiry {
    /// Written with the day, from the complete episodes, before their text is shortened. Nil when nothing quotes the screen.
    static func make(
        episodes: [ComputerHistoryEpisode], resources: [ComputerHistoryResourceReference],
        workflowPatterns: [ComputerHistoryWorkflowPattern], suggestions: [ComputerHistorySuggestion],
        retainedEpisodes: [ComputerHistoryEpisode], isCompact: Bool
    ) -> ComputerHistoryTextExpiry? {
        let resourceByID = Dictionary(resources.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let retained = Set(retainedEpisodes.map(\.id))
        func fitted(_ text: String, _ maximum: Int) -> String {
            isCompact ? ComputerHistorySupport.bounded(text, maximum: maximum) : text
        }
        var titles: [String: String] = [:]
        var episodeTitles: [String: String] = [:]
        var episodeSummaries: [String: String] = [:]
        for episode in episodes where episode.quotesScreenText {
            let bare = ComputerHistoryEpisodeBuilder.textWithoutScreen(of: episode, resources: resourceByID)
            if bare.title != episode.title { titles[episode.id] = bare.title }
            guard retained.contains(episode.id) else { continue }
            if bare.title != episode.title { episodeTitles[episode.id] = fitted(bare.title, 120) }
            if bare.summary != episode.summary { episodeSummaries[episode.id] = fitted(bare.summary, 520) }
        }

        // A workflow is named after one episode of the day, and a suggestion after its workflow.
        var workflowTitles: [String: String] = [:]
        for pattern in workflowPatterns {
            guard let source = episodes.first(where: {
                titles[$0.id] != nil && $0.workflowFingerprint == pattern.fingerprint
                    && ComputerHistorySupport.sentenceTitle($0.title, maximum: 100) == pattern.title
            }), let title = titles[source.id] else { continue }
            workflowTitles[pattern.id] = ComputerHistorySupport.sentenceTitle(title, maximum: 100)
        }
        var suggestionTitles: [String: String] = [:]
        for suggestion in suggestions {
            guard let title = suggestion.workflowID.flatMap({ workflowTitles[$0] }) else { continue }
            suggestionTitles[suggestion.id] = ComputerHistoryWorkflowDetector.suggestionTitle(kind: suggestion.kind, workflowTitle: title)
        }

        guard retainedEpisodes.contains(where: \.quotesScreenText)
            || !(episodeTitles.isEmpty && episodeSummaries.isEmpty && workflowTitles.isEmpty && suggestionTitles.isEmpty)
        else { return nil }
        return ComputerHistoryTextExpiry(
            episodeTitles: episodeTitles, episodeSummaries: episodeSummaries,
            workflowTitles: workflowTitles, suggestionTitles: suggestionTitles
        )
    }
}
