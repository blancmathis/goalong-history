#if os(macOS)
import Foundation
import LocalHistoryQueryCLI

/// Where the pages of the v2 read the choices of the Mac.
struct PhoneLinkSettingsSources {
    /// The sources as the page « Sources » says them, without a check of their access: that belongs to its window.
    var sources: @MainActor () -> SourceFacts = { SourcesModel().facts }
    /// The last day of an imported Apple Santé file. Called off the main thread.
    var lastHealthDay: @Sendable () -> String? = { (try? GoalongHealthArchive.dates(root: AppPaths.applicationSupportDirectory))?.max() }
    /// « Ce qui sort de ce Mac »: the lines that are on.
    var leaves: @MainActor () -> [SettingsRow] = {
        let consents = GoalongCapabilityConsentStore.shared
        let analysis = GoalongAnalysisSelection.load().allowsAnalysis(consented: consents.isEnabled(.chatGPTAnalysis), policy: GoalongExclusionStore.shared.policy)
        return [GoalongWebsiteAutoSender.shared.enabled ? .together : nil, analysis ? .chatGPT : nil, consents.isEnabled(.jevMonitoring) ? .jev : nil].compactMap { $0 }
    }
    /// The form of a session, as it was left.
    var composer: @MainActor () -> FocusComposerDraft = { .remembered() }
    /// Off: a routine holds no list (`RoutinesCenter.blockRules`).
    var newInterface: @MainActor () -> Bool = { GoalongNewInterface.current }
}

/// T-mobile D2: `GET /v2/settings`, read only: what the Mac records, from where, what leaves it, and what this phone may read.
@MainActor final class PhoneLinkSettingsPage: PhoneLinkV2Page {
    let name = "settings"
    let right = PhoneLinkRight.app
    private let environment: PhoneLinkService.Environment
    private var healthDay: String?
    private var healthReadAt: Date?
    init(_ environment: PhoneLinkService.Environment) { self.environment = environment }

    func photo(_ ask: PhoneLinkAsk) async throws -> PhoneLinkPhoto {
        let sources = environment.settings, sharing = ask.sharing
        // Its folder is listed at most once a minute: `/v2/now` asks for this page's tag every 15 s.
        let now = environment.wallClock()
        if healthReadAt.map({ now.throttleElapsed(since: $0) >= PhoneLinkMeasureSources.freshness }) ?? true {
            healthReadAt = now
            let read = sources.lastHealthDay
            healthDay = await Task.detached(priority: .userInitiated) { read() }.value
        }
        var facts = sources.sources()
        facts.lastHealthDay = healthDay
        let paused = environment.now.paused()
        let data: [String: Any] = [
            // Null: on or paused, not known.
            "recording": PhoneLinkJSON.orNull(facts.recordsMac ? paused.map { $0 ? "paused" : "on" } : "off"),
            "sources": SourceKind.allCases.map { ["kind": $0.rawValue, "state": Self.state($0, facts)] },
            "leaves": sources.leaves().map(\.rawValue),
            "share": ["journal": sharing.journal, "checkins": sharing.checkins, "health": sharing.health],
        ]
        return PhoneLinkPhoto(.ready, day: environment.day, asOf: environment.wallClock(), data: PhoneLinkJSON.data(data))
    }

    /// `linked`: switched on, its access was not checked here. The causes in words stay on the Mac.
    static func state(_ kind: SourceKind, _ facts: SourceFacts) -> String {
        switch facts.state(kind) {
        case .off: return "off"
        case .connected: return kind == .calendar && !facts.isPaused || kind == .health || facts.access[kind] == .ready ? "ready" : "linked"
        case .stopped(let stop):
            switch stop.repair {
            case .calendarSettings: return "denied"
            case .askCalendar: return "notAsked"
            default: return "stopped"
            }
        }
    }
}
#endif
