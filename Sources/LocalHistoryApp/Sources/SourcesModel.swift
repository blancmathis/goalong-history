#if os(macOS)
import AgentActivity
import Foundation
import LocalHistoryCore
import LocalHistoryQueryCLI
import SwiftUI

/// T-portage C4: the sources Goalong really reads, in the order of the page. The Mac and the phones are devices.
enum SourceKind: String, CaseIterable, Identifiable {
    case calendar, health, conversations, screenTime, projects
    var id: String { rawValue }

    /// The choice that turns it on. Health has none: it is a file a person imports.
    var capability: GoalongCapability? {
        switch self {
        case .calendar: return .calendar
        case .health: return nil
        case .conversations: return .aiConversations
        case .screenTime: return .appleScreenTime
        case .projects: return .developerActivity
        }
    }
    var name: String {
        switch self {
        case .calendar: return "Calendrier du Mac"
        case .health: return "Santé d’Apple"
        case .conversations: return "Conversations IA"
        case .screenTime: return "Temps d’écran Apple"
        case .projects: return "Projets Git"
        }
    }
    var detail: String {
        switch self {
        case .calendar: return "Tes réunions, lues sur ce Mac"
        case .health: return "Sommeil, cœur et séances, du fichier exporté"
        case .conversations: return "Tes échanges avec Claude Code, Codex et autres"
        case .screenTime: return "Tes apps sur ce Mac et tes appareils Apple"
        case .projects: return "Commits et fichiers modifiés, sans lire le code"
        }
    }
    /// « Ce que lit Goalong », as the code reads it.
    var reads: [String] {
        switch self {
        case .calendar:
            return ["Titre, heures et calendrier de tes événements, et combien de personnes y sont", "Tes rappels faits et ceux du jour",
                    "Rien n’est modifié ni copié : les titres restent en mémoire"]
        case .health:
            return ["Durée du sommeil et ses phases", "Pouls et récupération", "Pas, énergie et séances", "Seulement les jours et les groupes que tu choisis à l’import"]
        case .conversations:
            return ["L’outil, l’heure et le nombre de messages de chaque conversation", "Le texte, lu dans les fichiers de l’outil quand tu ouvres une journée",
                    "Les fichiers restent à leur place"]
        case .screenTime:
            return ["Le temps par app et par site, déjà compté par Apple", "Les autres appareils de ton compte Apple, s’ils partagent leur temps d’écran"]
        case .projects:
            return ["L’heure et le type des actions Git", "Le nombre de fichiers modifiés", "Jamais le code, les messages ni les noms de fichiers"]
        }
    }
}

/// Why a linked source gives nothing, and what repairs it.
struct SourceStop: Equatable {
    enum Repair: Equatable { case access(SourceAccessStatus), calendarSettings, remindersSettings, askCalendar, folders }
    let cause: String
    let action: String
    let repair: Repair
}
enum SourceState: Equatable {
    case off, connected, stopped(SourceStop)
    var isLinked: Bool { self != .off }
}

/// What the page knows, as plain values.
struct SourceFacts: Equatable {
    var enabled: Set<SourceKind> = []
    /// The last access check of an enabled source. Missing: not checked yet, so nothing is said.
    var access: [SourceKind: SourceAccessStatus] = [:]
    var calendar = GoalongSystemSourceStatus.ready
    var reminders = GoalongSystemSourceStatus.ready
    var lastHealthDay: String?
    var recordsMac = true
    var devices = 0
    /// Everything is suspended: an access cannot be checked, and nothing is said to be broken.
    var isPaused = false

    func state(_ kind: SourceKind) -> SourceState {
        guard let capability = kind.capability else { return lastHealthDay == nil ? .off : .connected }
        guard enabled.contains(kind) else { return .off }
        if isPaused { return .connected }
        if kind == .calendar {
            switch calendar {
            case .permissionDenied: return .stopped(.init(cause: "macOS refuse l’accès à l’agenda", action: "Ouvrir Réglages Système…", repair: .calendarSettings))
            case .noData: return .stopped(.init(cause: "macOS n’a pas encore donné l’accès à l’agenda", action: "Autoriser l’accès…", repair: .askCalendar))
            default: return .connected
            }
        }
        switch access[kind] {
        case nil, .ready?: return .connected
        case .unavailable(let message)?:
            return .stopped(capability == .aiConversations
                ? .init(cause: "Un dossier choisi ne se lit pas", action: "Voir les dossiers", repair: .folders)
                : .init(cause: message, action: "Réessayer", repair: .access(.unavailable(message))))
        case .screenTimeSetup?: return .stopped(.init(cause: "Temps d’écran est éteint dans macOS", action: "Ouvrir Temps d’écran", repair: .access(.screenTimeSetup)))
        case .some(let status): return .stopped(.init(cause: "macOS ne donne pas l’accès", action: status.actionTitle, repair: .access(status)))
        }
    }
    /// The agenda is read, the reminders are not: the source works, and the page says what is missing.
    var remindersNotice: SourceStop? {
        guard !isPaused, state(.calendar) == .connected else { return nil }
        switch reminders {
        case .permissionDenied: return .init(cause: "macOS refuse les rappels", action: "Ouvrir Réglages Système…", repair: .remindersSettings)
        case .noData: return .init(cause: "macOS n’a pas encore donné l’accès aux rappels", action: "Autoriser l’accès…", repair: .askCalendar)
        default: return nil
        }
    }
    var linked: [SourceKind] { SourceKind.allCases.filter { state($0).isLinked } }
    var ready: [SourceKind] { SourceKind.allCases.filter { !state($0).isLinked } }
    var stopped: Int { linked.filter { if case .stopped = state($0) { return true }; return false }.count }
    /// « 5 connectées, dont 1 à l’arrêt »: the Mac, the devices and the sources. Those at a stop are among them.
    /// `macIsStopped`: this Mac records nothing (no access, or switched off); only « En pause » is not a stop.
    func count(macIsStopped: Bool = false) -> String {
        let stopped = self.stopped + (macIsStopped && recordsMac ? 1 : 0)
        let all = (recordsMac ? 1 : 0) + devices + linked.count
        let first = all == 0 ? "Aucune connectée" : FrenchCount.count(all, "connectée", "connectées")
        if stopped == 0 { return first }
        return stopped == all ? (all == 1 ? "\(first), à l’arrêt" : "\(first), toutes à l’arrêt") : "\(first), dont \(stopped) à l’arrêt"
    }
}

/// The last seven days of a source, in its own words. Nil: nothing sure to say.
struct SourceWeek: Equatable {
    var meetings: Int?
    var slots: Int?
    /// Seconds of sleep for each imported day.
    var sleep: [TimeInterval] = []
    var conversations: [AgentProvider: Int]?
    var projects: Int?
    /// The hours behind `meetings` and `slots`.
    var meetingSeconds: TimeInterval = 0
    var slotTimes: [SourceSlot] = []

    private static func isMeeting(_ event: GoalongCalendarEvent) -> Bool { !event.allDay && event.attendeeCount > 0 }
    static func meetings(_ events: [GoalongCalendarEvent]) -> Int { events.filter(isMeeting).count }
    static func meetingSeconds(_ events: [GoalongCalendarEvent]) -> TimeInterval {
        events.filter(isMeeting).reduce(0) { $0 + max(0, $1.end.timeIntervalSince($1.start)) }
    }

    func text(_ kind: SourceKind, lastHealthDay: Date? = nil, calendar: Calendar = .current) -> String? {
        switch kind {
        case .calendar:
            let parts = [meetings.flatMap { $0 > 0 ? FrenchCount.count($0, "réunion", "réunions") : nil },
                         slots.flatMap { $0 > 0 ? FrenchCount.count($0, "créneau", "créneaux") : nil }].compactMap { $0 }
            return parts.isEmpty ? (meetings == nil ? nil : "Rien cette semaine") : parts.joined(separator: " · ")
        case .health:
            if !sleep.isEmpty { return "\(BlockingFormat.duration(minutes: Int(sleep.reduce(0, +) / Double(sleep.count) / 60))) de sommeil par nuit" }
            return lastHealthDay.map { "Dernier jour : \(HomeDate.text($0, "d MMM", calendar))" }
        case .conversations:
            return conversations.map { all in
                let count = all.values.reduce(0, +)
                return count == 0 ? "Aucune conversation" : FrenchCount.count(count, "conversation", "conversations")
            }
        case .screenTime: return nil
        case .projects: return projects.map { $0 == 0 ? "Aucun projet choisi" : FrenchCount.count($0, "projet", "projets") }
        }
    }
    /// The tools read this week, the busiest first.
    var tools: [(provider: AgentProvider, count: Int)] {
        (conversations ?? [:]).filter { $0.value > 0 }.map { ($0.key, $0.value) }.sorted { ($1.count, $0.provider.rawValue) < ($0.count, $1.provider.rawValue) }
    }
}

/// The page « Sources ». It reads; the choices are written by the functions that already write them.
@MainActor final class SourcesModel: ObservableObject {
    @Published private(set) var facts = SourceFacts()
    @Published private(set) var week = SourceWeek()
    /// The time of the week that counts for a goal, for the sources where it is known.
    @Published private(set) var uses: [SourceKind: SourceUse] = [:]
    /// Git projects were seen by the agents and the source is off.
    @Published private(set) var suggestsProjects = false
    /// Reads under way (the gallery waits for them).
    private(set) static var inFlight = 0
    #if DEBUG
    /// Test gallery only: what the readers would have said.
    struct Gallery { var facts: SourceFacts; var week: SourceWeek; var suggestsProjects = false; var uses: [SourceKind: SourceUse] = [:] }
    static var gallery: Gallery?
    #endif

    private let consents: GoalongCapabilityConsentStore
    private let root: URL
    private let clock: () -> Date
    private let calendar: Calendar
    private var pass = 0
    private var checks = 0
    private var usesPass = 0

    init(consents: GoalongCapabilityConsentStore = .shared, root: URL = AppPaths.applicationSupportDirectory,
         clock: @escaping () -> Date = { GoalongToday.now }, calendar: Calendar = .current) {
        self.consents = consents; self.root = root; self.clock = clock; self.calendar = calendar
        refreshChoices(devices: 0)
    }

    /// What is in memory: the choices and the state of the permissions. Nothing is asked to macOS.
    func refreshChoices(devices: Int) {
        var next = facts
        next.enabled = Set(SourceKind.allCases.filter { $0.capability.map(consents.isEnabled) ?? false })
        next.access = next.access.filter { next.enabled.contains($0.key) }
        next.calendar = GoalongCalendarSource.authorization(for: .event)
        next.reminders = GoalongCalendarSource.authorization(for: .reminder)
        next.recordsMac = consents.isEnabled(.localComputerHistory)
        next.devices = devices
        next.isPaused = GoalongGlobalPause.isPaused(in: root)
        #if DEBUG
        if let gallery = Self.gallery { next = gallery.facts; next.devices = devices }
        #endif
        if facts != next { facts = next }
    }

    /// The same check as Réglages, for the sources that depend on files of macOS or of other apps.
    func checkAccess(_ check: @escaping SourceAccessService.Check) {
        #if DEBUG
        if Self.gallery != nil { return }
        #endif
        guard !facts.isPaused else { return }
        checks += 1
        let request = checks
        for kind in [SourceKind.conversations, .screenTime] where facts.enabled.contains(kind) {
            guard let capability = kind.capability else { continue }
            check(capability) { [weak self] status in
                guard let self, self.checks == request, self.consents.isEnabled(capability) else { return }
                if self.facts.access[kind] != status { self.facts.access[kind] = status }
            }
        }
    }

    func load() async {
        pass += 1
        let id = pass
        #if DEBUG
        if let gallery = Self.gallery { week = gallery.week; suggestsProjects = gallery.suggestsProjects; uses = gallery.uses; return }
        #endif
        Self.inFlight += 1; defer { Self.inFlight -= 1 }
        let now = clock(), today = calendar.startOfDay(for: now)
        let days = (0..<7).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }
        let enabled = facts.isPaused ? [] : facts.enabled
        var next = SourceWeek()
        if enabled.contains(.calendar), let first = days.first {
            let span = await GoalongCalendarSource.shared.read(from: first, to: CalendarLayout.add(1, to: today, calendar), enabled: true, calendar: calendar)
            if span.status == .ready || span.status == .partial || span.status == .noData {
                next.meetings = SourceWeek.meetings(span.events); next.meetingSeconds = SourceWeek.meetingSeconds(span.events)
            }
        }
        let root = root, calendar = calendar, plans = FocusStore.standard.directory
        let read = await Task.detached(priority: .userInitiated) { () -> (SourceWeek, String?) in
            var value = SourceWeek()
            if enabled.contains(.calendar) {
                let store = FocusStore(directory: plans)
                for day in days {
                    let plan = (try? store.plan(FocusCalendar.dayKey(day, calendar: calendar))) ?? nil
                    for slot in plan?.agenda?.slots ?? [] where slot.state != .skipped && slot.state != .unscheduled {
                        value.slotTimes.append(SourceSlot(title: slot.title, start: day.addingTimeInterval(TimeInterval(slot.startMinute) * 60),
                                                          end: day.addingTimeInterval(TimeInterval(slot.endMinute) * 60)))
                    }
                }
                value.slots = value.slotTimes.count
            }
            let dates = (try? GoalongHealthArchive.dates(root: root)) ?? []
            for day in days where dates.contains(GoalongSystemSourceFiles.dayKey(day)) {
                if let sleep = GoalongHealthSource.load(root: root, day: day).sleepSeconds, sleep > 0 { value.sleep.append(sleep) }
            }
            if enabled.contains(.conversations), let first = days.first, let store = try? AgentActivityStore(rootDirectory: AppPaths.agentActivityDirectory) {
                let recent = store.entries().filter { ($0.conversationEndedAt ?? $0.sourceModifiedAt ?? $0.lastObservedAt) >= first && $0.availability == .available }
                value.conversations = Dictionary(grouping: recent, by: \.provider).mapValues { Set($0.map(\.stableConversationID)).count }
            }
            if enabled.contains(.projects) { value.projects = (try? GoalongDeveloperStore(root: root).configuration().projects.count) ?? nil }
            return (value, dates.max())
        }.value
        guard id == pass, !Task.isCancelled else { return }
        next.slots = read.0.slots; next.slotTimes = read.0.slotTimes; next.sleep = read.0.sleep; next.conversations = read.0.conversations; next.projects = read.0.projects
        if week != next { week = next }
        if facts.lastHealthDay != read.1 { facts.lastHealthDay = read.1 }
    }

    /// After `load`: which goals this time serves. The journal of the Mac is read only when a goal has an answer.
    func loadUses(_ reader: GoalTimeReader, goals: GoalRules, time: GoalTimeRules, verdicts: GoalongWorkVerdicts) async {
        usesPass += 1
        let id = usesPass
        #if DEBUG
        if let gallery = Self.gallery { uses = gallery.uses; return }
        #endif
        Self.inFlight += 1; defer { Self.inFlight -= 1 }
        var next: [SourceKind: SourceUse] = [:]
        if !facts.isPaused {
            if facts.state(.calendar) == .connected {
                next[.calendar] = SourceUse.calendar(week.slotTimes, meetings: week.meetingSeconds, time: time, goals: goals)
            }
            let identifiers = SourceUse.identifiers(week.tools.map(\.provider))
            if facts.state(.conversations) == .connected, !identifiers.isEmpty, !time.goals.isEmpty {
                do {
                    let days = try await reader.read(goals.lastSevenDays, verdicts: verdicts) { day, _ in SourceUse.applications(identifiers, day, time: time) }
                    next[.conversations] = days.reduce(into: SourceUse()) { $0.add($1) }
                } catch is CancellationError { return } catch { /* Not read: no bar, never a wrong one. */ }
            }
        }
        guard id == usesPass, !Task.isCancelled else { return }
        if uses != next { uses = next }
    }

    /// « Si tu connectes tes projets Git… »: only when the agents really worked in one.
    func lookForProjects(_ developer: GoalongDeveloperModel) async {
        #if DEBUG
        if Self.gallery != nil { return }
        #endif
        guard facts.enabled.contains(.conversations), !facts.enabled.contains(.projects), !facts.isPaused else { suggestsProjects = false; return }
        await developer.refresh(day: clock())
        suggestsProjects = !developer.suggestions.isEmpty && !consents.isEnabled(.developerActivity)
    }

    // MARK: Connect and disconnect

    @Published private(set) var connecting: SourceKind?
    @Published var problem: String?
    private var request = UUID()

    /// After the sheet that says what is read, and only then: the access is checked, then the choice is written.
    func connect(_ kind: SourceKind, check: @escaping SourceAccessService.Check, needsAccess: @escaping (SourceAccessStatus) -> Void, done: @escaping () -> Void) {
        guard let capability = kind.capability, connecting == nil else { return }
        let id = UUID()
        request = id; connecting = kind; problem = nil
        check(capability) { [weak self] status in
            guard let self, self.request == id else { return }
            self.connecting = nil; self.removed = nil
            guard status == .ready else { needsAccess(status); return }
            guard self.consents.set(capability, enabled: true, surface: .settings) else {
                self.problem = "Ce réglage n’a pas pu être enregistré. Réessaie."
                return
            }
            self.refreshChoices(devices: self.facts.devices)
            done()
        }
    }
    /// The sheet is closed: an answer that comes later changes nothing.
    func cancelConnect() { request = UUID(); connecting = nil; problem = nil }

    /// The source just taken out, that one click puts back. Nil once it is back or the page is left.
    @Published private(set) var removed: SourceKind?
    func forgetRemoved() { if removed != nil { removed = nil } }

    /// « Retirer »: the choice goes off. Nothing is erased.
    func disconnect(_ kind: SourceKind) -> Bool {
        guard let capability = kind.capability, consents.set(capability, enabled: false, surface: .settings) else { return false }
        if kind == .calendar { Task { await GoalongCalendarSource.shared.disable() } }
        refreshChoices(devices: facts.devices)
        removed = kind
        return true
    }
    var lastHealthDate: Date? {
        guard let key = facts.lastHealthDay else { return nil }
        let parts = key.split(separator: "-").compactMap { Int($0) }
        return parts.count == 3 ? calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) : nil
    }
}
#endif
