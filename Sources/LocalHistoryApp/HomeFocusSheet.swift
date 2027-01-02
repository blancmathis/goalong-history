#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// « Lancer en un clic »: a session ready to start as it is. Pure: which ones, and what they say.
struct HomeReadySession: Identifiable, Equatable {
    /// Its intent is always filled: the start goes through `startSession`, never locked.
    let session: PreparedSession
    let title: String
    /// « 50 min · Réseaux sociaux · Libre ».
    let detail: String
    var id: UUID { session.id }

    static let shown = 3
    /// How far back the last ones are looked for.
    static let days = 14

    /// Nothing prepared and nothing done yet: two free sessions, so that the first click already starts one.
    static let starters: [HomeReadySession] = [("5E55104E-0000-4000-8000-000000000025", 25), ("5E55104E-0000-4000-8000-000000000050", 50)].compactMap { id, minutes -> HomeReadySession? in
        guard let id = UUID(uuidString: id) else { return nil }
        var session = PreparedSession(id: id)
        session.intent = unnamed; session.span = .minutes(minutes)
        return named(session, lists: [:])
    }
    private static let unnamed = "Concentration"
    /// Without a name of its own, its length is its title (« 25 minutes »): two of them are never the same line.
    private static func named(_ value: PreparedSession, lists: [UUID: String]) -> HomeReadySession {
        let name = value.name.trimmingCharacters(in: .whitespacesAndNewlines), summary = value.summary(listNames: lists)
        let given = name.isEmpty ? value.trimmedIntent : name
        var session = value
        if session.trimmedIntent.isEmpty { session.intent = String((name.isEmpty ? unnamed : name).prefix(140)) }
        guard given.isEmpty || given == unnamed, !value.pomodoro, case .minutes(let minutes) = value.span else {
            return HomeReadySession(session: session, title: given.isEmpty ? unnamed : given, detail: summary)
        }
        // The length is said once.
        let rest = summary.components(separatedBy: " · ").dropFirst().joined(separator: " · ")
        return HomeReadySession(session: session, title: minutes < 60 ? FrenchCount.count(minutes, "minute", "minutes") : BlockingFormat.duration(minutes: minutes),
                                detail: rest.prefix(1).uppercased() + rest.dropFirst())
    }
    /// What the sheet shows: never an empty list.
    static func offered(_ ready: [HomeReadySession]) -> [HomeReadySession] { ready.isEmpty ? starters : ready }

    /// The sessions the person prepared first, then the last ones used. One that needs its window (a stop that is not free, the whole
    /// Mac, the screen) or a list that is gone is left out: nothing is promised here that one click cannot keep.
    static func make(prepared: [PreparedSession], recent: [FocusSession], lists: [UUID: String], now: Date) -> [HomeReadySession] {
        var result: [HomeReadySession] = [], seen = Set<String>()
        for value in prepared + recent.sorted(by: { $0.startedAt > $1.startedAt }).compactMap(again) {
            guard result.count < shown else { break }
            guard let ready = offer(value, lists: lists, now: now) else { continue }
            if seen.insert(ready.title.lowercased() + "|" + ready.detail).inserted { result.append(ready) }
        }
        return result
    }

    private static func offer(_ value: PreparedSession, lists: [UUID: String], now: Date) -> HomeReadySession? {
        guard value.lock == .free, !value.wholeMac, !value.holdsScreen, value.listIDs.allSatisfy({ lists[$0] != nil }),
              value.pomodoro || (5...240).contains(value.minutes(now: now)) else { return nil }
        return named(value, lists: lists)
    }

    /// A past session, to start again as it was. Without an end, or locked: not in one click.
    private static func again(_ value: FocusSession) -> PreparedSession? {
        guard !value.lock else { return nil }
        var session = PreparedSession(id: value.id)
        session.intent = value.intent
        session.listIDs = value.blockListIds
        session.blockDuringBreaks = value.blockDuringBreaks
        session.pause = value.pause
        switch value.mode.kind {
        case .free:
            guard let minutes = value.mode.minutes else { return nil }
            session.span = .minutes(minutes)
        case .pomodoro:
            session.pomodoro = true
            // « Autre »: its own lengths, whatever they are.
            session.rhythm = 2
            session.work = value.mode.workMinutes; session.shortBreak = value.mode.shortBreakMinutes
            session.longBreak = value.mode.longBreakMinutes; session.every = value.mode.longBreakEvery
            session.cycles = value.mode.cycles
        }
        return session
    }
}

/// « Se concentrer », and « Faire autre chose » on the slot of now: the slots still to come, then three sessions ready to start.
struct HomeFocusSheet: View {
    enum Reason: String, Identifiable {
        case start, instead
        var id: String { rawValue }
        var title: String { self == .start ? "Se concentrer" : "Faire autre chose" }
    }
    let reason: Reason
    let slots: [HomeToday.Slot]
    /// Nil while they are read.
    let ready: [HomeReadySession]?
    let onSlot: (UUID) -> Void
    let onReady: (HomeReadySession) -> Void
    let onNew: () -> Void
    let onClose: () -> Void

    /// What can be started instead: nothing while a slot runs, the plan refuses a second one.
    static func slots(_ today: HomeToday?) -> [HomeToday.Slot] {
        guard let today, !today.sessionRuns else { return [] }
        if case .finish? = today.now?.action { return [] }
        return Array(today.slots.filter { $0.time != nil && $0.state == .planned }.prefix(4))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            BlocageSheetHeader(title: reason.title, onClose: onClose)
            if !slots.isEmpty {
                heading("Dans ton plan").padding(.top, 18)
                ForEach(Array(slots.enumerated()), id: \.element.id) { index, slot in
                    if index > 0 { HomeLine() }
                    row(slot.title, slot.time ?? "", id: "home-focus-slot", hint: "Commence maintenant") { onSlot(slot.id) }
                }
            }
            HStack(spacing: 12) {
                heading("Lancer en un clic")
                Spacer(minLength: 0)
                Button("+ Nouvelle séance", action: onNew).buttonStyle(HomeLinkButtonStyle()).accessibilityLabel("Nouvelle séance")
                    .accessibilityIdentifier("home-focus-new")
            }
            .padding(.top, slots.isEmpty ? 18 : 22)
            if let ready {
                ForEach(Array(HomeReadySession.offered(ready).enumerated()), id: \.element.id) { index, value in
                    if index > 0 { HomeLine() }
                    row(value.title, value.detail, id: "home-focus-ready", hint: "Lance la séance") { onReady(value) }
                }
            } else { Color.clear.frame(height: 52).accessibilityLabel("Lecture des séances") }
        }
        .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 18)
        .frame(width: 520, alignment: .leading).background(HomeTheme.card)
        .goalongDismissOnOutsideClick(onCancel: onClose)
        .accessibilityElement(children: .contain).accessibilityIdentifier("home-focus-sheet")
    }

    private func heading(_ text: String) -> some View {
        Text(text).homeText(12, .semibold, HomeTheme.ink).accessibilityAddTraits(.isHeader)
    }

    private func row(_ title: String, _ detail: String, id: String, hint: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).homeText(14, .medium, HomeTheme.ink).lineLimit(1).truncationMode(.tail)
                    Text(detail).homeText(12, HomeTheme.muted).monospacedDigit().lineLimit(1).truncationMode(.tail)
                }
                Spacer(minLength: 0)
                HomeIcon(path: HomeIcons.play, size: 13, stroke: 2).foregroundStyle(HomeTheme.soft)
            }
            .frame(minHeight: 52).contentShape(Rectangle())
        }
        .buttonStyle(HomeRowButtonStyle(radius: 6, spread: 8))
        .accessibilityElement(children: .ignore).accessibilityLabel("\(title), \(detail)").accessibilityHint(hint)
        .accessibilityAddTraits(.isButton).accessibilityAction { action() }.accessibilityIdentifier(id)
    }
}

/// The two other sheets of a session: a new one to prepare, and the one that runs.
enum HomeSessionSheet: String, Identifiable {
    case new, live
    var id: String { rawValue }
}

/// Everything about a session opens on Accueil: no page changes under the person.
@MainActor struct HomeSessionSheets: ViewModifier {
    let model: DashboardViewModel
    @ObservedObject var home: HomeModel
    @Binding var focusing: HomeFocusSheet.Reason?
    @Binding var session: HomeSessionSheet?
    /// « + Nouvelle séance »: its sheet opens once the first one is gone, macOS shows one at a time.
    @State private var opensNew = false

    func body(content: Content) -> some View {
        content
            .sheet(item: $focusing, onDismiss: { if opensNew { opensNew = false; session = .new } }) { reason in
                HomeFocusSheet(reason: reason, slots: HomeFocusSheet.slots(home.today), ready: home.ready,
                               onSlot: { focusing = nil; home.perform(.focus($0)) }, onReady: { focusing = nil; home.launch($0) },
                               onNew: { opensNew = true; focusing = nil }, onClose: { focusing = nil })
                    .goalongControls().taskWhenShown { await home.readReady() }
            }
            .sheet(item: $session, onDismiss: { home.tick() }) { sheet($0) }
    }

    @ViewBuilder private func sheet(_ value: HomeSessionSheet) -> some View {
        switch value {
        case .new:
            SettingsWorkSheet(part: .start, maxHeight: 640, onRecording: { session = nil; model.openRecordingSettings() },
                              onWork: { session = nil; model.openSettingsPane(.work) }, onClose: { session = nil }).goalongControls()
        case .live:
            BlocageLiveSheet(blocking: home.blocking, braise: BraiseRuntime.shared.controller, focus: home.plan, onClose: { session = nil })
                .environment(\.openJevSettings) { session = nil; model.openWorkFold(.jev) }.goalongControls()
        }
    }
}
#endif
