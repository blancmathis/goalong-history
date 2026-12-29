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
        let name = value.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = name.isEmpty ? (value.trimmedIntent.isEmpty ? "Concentration" : value.trimmedIntent) : name
        var session = value
        if session.trimmedIntent.isEmpty { session.intent = String(title.prefix(140)) }
        return HomeReadySession(session: session, title: title, detail: value.summary(listNames: lists))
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
                if ready.isEmpty {
                    Text("Prépare une séance, et elle se lance d’ici en un clic.").homeText(13, HomeTheme.soft)
                        .fixedSize(horizontal: false, vertical: true).padding(.vertical, 12)
                }
                ForEach(Array(ready.enumerated()), id: \.element.id) { index, value in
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
        .accessibilityAddTraits(.isButton).accessibilityIdentifier(id)
    }
}
#endif
