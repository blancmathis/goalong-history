#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// The words of « Blocage » in the new interface (T-portage C1): a rule in one sentence, its state, its stop level.
enum BlocageWords {
    /// « Strict » is the shown word of `.typing` here; the engines keep their level.
    static func level(_ lock: BlockLock, passwordName: String? = nil) -> String {
        switch lock {
        case .free: return "Libre"
        case .typing: return "Strict"
        case .password: return passwordName ?? "Mot de passe"
        case .locked: return "Verrouillé"
        }
    }

    private static let days = ["lun.", "mar.", "mer.", "jeu.", "ven.", "sam.", "dim."]

    /// « lun.–ven. », « mar., jeu. », « tous les jours ».
    static func weekdays(_ days: Set<Int>) -> String {
        let sorted = days.filter { (1...7).contains($0) }.sorted()
        guard let first = sorted.first, let last = sorted.last else { return "aucun jour" }
        if sorted.count == 7 { return "tous les jours" }
        if sorted.count > 2, last - first == sorted.count - 1 { return "\(Self.days[first - 1])–\(Self.days[last - 1])" }
        return sorted.map { Self.days[$0 - 1] }.joined(separator: ", ")
    }

    /// The clock of the whole app: « 09:00 ».
    static func hour(_ minute: Int) -> String { BlockingFormat.rangeEnd(minute) }
    static func end(_ date: Date) -> String { BlockingFormat.endTime(date) }

    static func when(_ key: BlockRule.Key) -> String {
        key.isAlways ? "tout le temps" : "\(weekdays(key.weekdays)), \(hour(key.start))–\(hour(key.end))"
    }

    /// « Bloquer Réseaux sociaux, lun.–ven., 09:00–18:00 ». The action and the limit are the ones of each list.
    static func phrase(_ rule: BlockRule, lists: [BlockList]) -> String { "\(what(rule, lists: lists)), \(when(rule.key))" }

    static func what(_ rule: BlockRule, lists: [BlockList]) -> String {
        var parts: [String] = []
        func list(_ part: BlockRule.ListPart) -> BlockList? { lists.first { $0.id == part.id } }
        func quota(_ part: BlockRule.ListPart) -> Int? { list(part)?.quotaMinutesPerDay }
        func say(_ verb: String, _ values: [BlockRule.ListPart], after: String = "") {
            if !values.isEmpty { parts.append("\(verb) \(BlockRule.joined(values.map(\.name)))\(after)") }
        }
        say("bloquer", rule.lists.filter { ($0.kind == .block || $0.kind == .cover) && quota($0) == nil })
        for part in rule.lists where part.kind == .slowDown && quota(part) == nil {
            say("ralentir", [part], after: list(part).map { " de \($0.delaySeconds) s" } ?? "")
        }
        for part in rule.lists where part.kind != .allowOnly {
            if let minutes = quota(part) { say("limiter", [part], after: " à \(BlockingFormat.duration(minutes: minutes))/jour") }
        }
        say("autoriser seulement", rule.lists.filter { $0.kind == .allowOnly })
        if let red = rule.red {
            if red.intensity > 0 || red.brightness == nil { parts.append("écran rouge à \(GoalongUIFormat.percent(red.intensity * 100))") }
            if let level = red.brightness { parts.append("luminosité à \(GoalongUIFormat.percent(level * 100))") }
        }
        if rule.jev != nil { parts.append("surveillance") }
        guard let first = parts.first else { return "Rien à appliquer" }
        return ([first.prefix(1).uppercased() + first.dropFirst()] + parts.dropFirst()).joined(separator: " · ")
    }

    /// The reason belongs to a list: it is the rule's only when the rule has a single list.
    static func reason(_ rule: BlockRule, lists: [BlockList]) -> String? {
        guard rule.lists.count == 1, let id = rule.lists.first?.id else { return nil }
        return lists.first { $0.id == id }?.reason.flatMap(BlockingRules.normalizeReason)
    }

    /// The seconds left of a rule whose lists are all limited. Nil = no limit, or nothing counted yet.
    static func limitLeft(_ rule: BlockRule, active: [BlockingActiveBlock], lists: [BlockList], now: Date) -> TimeInterval? {
        guard !rule.lists.isEmpty, rule.lists.allSatisfy({ part in lists.first { $0.id == part.id }?.quotaMinutesPerDay != nil }) else { return nil }
        let left = rule.lists.compactMap { part in
            active.filter { $0.end > now && $0.listIDs.contains(part.id) }.compactMap { $0.quotaSecondsLeft[part.id] }.min()
        }
        return left.min()
    }

    /// The state in words, short: the sentence of the row already says the hours.
    static func state(_ rule: BlockRule, active: [BlockingActiveBlock] = [], lists: [BlockList] = [], now: Date) -> String {
        switch rule.state {
        case .running(let end):
            let ids = Set(rule.lists.map(\.id))
            let pauses = active.filter { $0.end > now }.flatMap { $0.breakEnds.filter { ids.contains($0.key) && $0.value > now }.values }
            if let pause = pauses.max() { return "En pause jusqu’à \(Self.end(pause))" }
            if let left = limitLeft(rule, active: active, lists: lists, now: now) {
                return left > 0 ? "Encore \(BlockingFormat.remaining(left)) aujourd’hui" : "Limite atteinte aujourd’hui"
            }
            return rule.key.isAlways || BlockingFormat.isOpenEnded(end) ? "En cours" : "jusqu’à \(Self.end(end))"
        case .stopped(let end): return "Arrêtée jusqu’à \(Self.end(end))"
        case .next(let start): return "Commence \(BlockingFormat.moment(start, now: now))"
        case .paused, .idle: return off
        }
    }
    static let off = "Éteinte"

    /// At rest, when it comes back: « samedi à 10:00 », « ce soir à 21:30 »; « Éteinte » with nothing planned. Nil when it runs
    /// or was stopped this time: its own words say it.
    static func comesBack(_ state: BlockRule.State, now: Date, calendar: Calendar = .current) -> String? {
        switch state {
        case .running, .stopped: return nil
        case .next(let start):
            guard calendar.isDate(start, inSameDayAs: now), calendar.component(.hour, from: start) >= 18 else { return BlockingFormat.moment(start, now: now, calendar: calendar) }
            return "ce soir à \(GoalongUIFormat.time(start))"
        case .paused, .idle: return off
        }
    }
}

extension BlockRule {
    var runsNow: Bool { if case .running = state { return true } else { return false } }
    /// The end of the running window. Nil when the rule does not run.
    var runningEnd: Date? { if case .running(let end) = state { return end } else { return nil } }
}

/// The level of a rule that cannot be stopped now: grey words, never the look of a button. « Verrouillé » has its lock.
struct BlocageBadge: View {
    let text: String
    var locked = false

    var body: some View {
        HStack(spacing: 5) {
            if locked { Image(systemName: "lock").font(.system(size: 10, weight: .semibold)).accessibilityHidden(true) }
            Text(text).lineLimit(1).truncationMode(.middle)
        }
        .homeText(12, HomeTheme.muted).frame(height: 23)
        .frame(maxWidth: 190, alignment: .trailing).fixedSize(horizontal: true, vertical: false)
    }
}

/// One row of the card « Règles »: a dot (lime while it runs), the sentence and its grey line, then the state and the level.
struct BlocageRow: View {
    let sentence: String
    var note: String?
    var state: String?
    var level: String?
    var locked = false
    var running = false
    /// What « Arrêter… » stops: the row keeps the place of the button, which is not inside the row's own button.
    var stop: BlocageStop?
    /// Stopped by the member: the row keeps the place of « Reprendre », as for « Arrêter… ».
    var resumes = false

    var body: some View {
        HStack(alignment: .center, spacing: 18) {
            HStack(alignment: .top, spacing: 11) {
                Circle().fill(running ? HomeTheme.lime : HomeTheme.rest).frame(width: 8, height: 8).padding(.top, 5).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(sentence).homeText(14, .medium, tracking: -0.15, HomeTheme.ink).fixedSize(horizontal: false, vertical: true)
                    if let note { Text(note).homeText(12, HomeTheme.muted).fixedSize(horizontal: false, vertical: true) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 10) {
                if let state { Text(state).homeText(12, HomeTheme.muted).monospacedDigit().lineLimit(1).fixedSize() }
                if let stop {
                    Button {} label: { BlocageStopLabel(stop: stop) }.buttonStyle(HomeSecondaryButtonStyle())
                        .hidden().allowsHitTesting(false).accessibilityHidden(true)
                } else if resumes {
                    Button(BlocageResumeButton.title) {}.buttonStyle(HomeSecondaryButtonStyle())
                        .hidden().allowsHitTesting(false).accessibilityHidden(true)
                } else if let level { BlocageBadge(text: level, locked: locked) }
            }
        }
        .padding(.vertical, 15).multilineTextAlignment(.leading)
    }
}

/// « Reprendre »: what the member stopped blocks again at once. It makes the rule stricter, so it asks nothing.
struct BlocageResumeButton: View {
    static let title = "Reprendre"
    let name: String
    let id: String
    let action: () -> Void

    var body: some View {
        Button(Self.title, action: action).buttonStyle(HomeSecondaryButtonStyle())
            .help("Le blocage recommence tout de suite").accessibilityLabel("Reprendre le blocage de \(name)")
            .accessibilityIdentifier(id)
    }
}

/// What runs now outside the rules, or is planned: the first rows of the card. A click opens « En cours ».
struct BlocageNow: Identifiable, Equatable {
    var id: String
    var sentence: String
    var state: String?
    var level: String?
    var locked = false
    var running = true
    var stop: BlocageStop?
    /// The routine that blocks, or will.
    var routine: UUID?

    /// What really changes the screen now, and until when. By hand, nothing ends it: « En cours ».
    @MainActor static func screen(_ braise: BraiseController) -> (sentence: String, state: String) {
        let red = ScreenPageContent.RedRow(braise, stored: nil), light = ScreenPageContent.BrightnessRow(braise, stored: 1)
        var names: [String] = [], ends: [Date?] = []
        if red.on { names.append("Écran rouge"); ends.append(red.window?.end) }
        if light.on {
            let level = GoalongUIFormat.percent(light.level * 100)
            names.append(names.isEmpty ? "Luminosité à \(level)" : "luminosité à \(level)"); ends.append(light.lock == nil ? light.window?.end : nil)
        }
        if names.isEmpty, braise.isPaused {
            return ("Écran rouge en pause", braise.preferences.pauseUntil.map { "jusqu’à \(BlocageWords.end($0))" } ?? "En pause")
        }
        let known = ends.compactMap { $0 }
        let end = known.count == ends.count ? known.max().flatMap { BlockingFormat.isOpenEnded($0) ? nil : $0 } : nil
        return ((names.isEmpty ? "Réglages de l’écran" : names.joined(separator: " et ")) + ", aujourd’hui", end.map { "jusqu’à \(BlocageWords.end($0))" } ?? "En cours")
    }

    /// The blocks started by hand, by an app or by a commitment, the whole Mac, the session, the surveillance, the screen
    /// and the planned blocks. A block made by a rule is not here: its rule says it.
    @MainActor static func rows(blocking: BlockingController?, braise: BraiseController?, focus: ConcentrationController?,
                                watch: JevSessionMark?, now: Date) -> [BlocageNow] {
        var rows: [BlocageNow] = []
        func level(_ lock: BlockLock, _ profile: UUID?) -> String {
            BlocageWords.level(lock, passwordName: profile.flatMap { blocking?.passwordProfileName($0) })
        }
        if let session = focus?.currentSession {
            let end = FocusPhases.plannedEnd(session)
            rows.append(.init(id: "session", sentence: session.intent.isEmpty || session.intent == BlockRuleEditor.defaultIntent
                                  ? "Séance de concentration, aujourd’hui" : "Séance de concentration, \(session.intent)",
                              state: end.map { "jusqu’à \(BlocageWords.end($0))" } ?? "En cours"))
        }
        if let freeze = blocking?.freeze, freeze.end > now {
            rows.append(.init(id: "freeze", sentence: "Bloquer tout le Mac, aujourd’hui", state: "jusqu’à \(BlocageWords.end(freeze.end))",
                              level: BlocageWords.level(.locked), locked: true))
        }
        for block in blocking?.activeBlocks ?? [] where block.end > now {
            if case .program = block.origin { continue }
            if block.origin == .focus { continue }
            if case .routine = block.origin { continue }
            if case .until = block.origin { continue }
            let names = block.listIDs.compactMap { blocking?.list($0)?.name }
            let paused = block.breakEnds.values.filter { $0 > now }.max()
            rows.append(.init(id: block.id.uuidString,
                              sentence: "Bloquer \(names.isEmpty ? "une liste" : BlockRule.joined(names)), aujourd’hui",
                              state: paused.map { "En pause jusqu’à \(BlocageWords.end($0))" }
                                  ?? (BlockingFormat.isOpenEnded(block.end) ? "En cours" : "jusqu’à \(BlocageWords.end(block.end))"),
                              level: level(block.lock, block.passwordProfileID), locked: block.lock == .locked,
                              stop: blocking.flatMap { BlocageStop.of(block, blocking: $0, now: now) }))
        }
        rows += routines(blocking, now: now)
        if let watch {
            rows.append(.init(id: "watch", sentence: "Surveillance, aujourd’hui", state: watch.end.map { "jusqu’à \(BlocageWords.end($0))" } ?? "En cours",
                              level: BlocageWords.level(watch.lock), locked: watch.lock == .locked))
        }
        if let braise, BraisePageContent.hasLive(braise) {
            let lock = braise.protectedWindow?.lock
            let live = screen(braise)
            rows.append(.init(id: "screen", sentence: live.sentence, state: live.state,
                              level: lock.map { BlocageWords.level($0) }, locked: lock == .locked))
        }
        for block in blocking?.scheduledBlocks ?? [] {
            let names = block.listIDs.compactMap { blocking?.list($0)?.name }
            rows.append(.init(id: "planned-\(block.id.uuidString)", sentence: "Bloquer \(names.isEmpty ? "une liste" : BlockRule.joined(names))",
                              state: "Commence \(BlockingFormat.moment(block.start, now: now))",
                              level: level(block.lock, block.passwordProfileID), locked: block.lock == .locked, running: false))
        }
        return rows
    }
}
#endif
