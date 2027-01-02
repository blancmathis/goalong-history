#if os(macOS)
import Foundation
import SwiftUI
import LocalHistoryCore

// MARK: - Appels et agenda

/// « Appels et agenda » for one day: what was planned, and when the microphone or camera ran.
struct GoalongAgendaDay: Equatable {
    struct Event: Identifiable, Equatable {
        let id: String
        let start: Date
        let end: Date
        let title: String
        var attendees = 0
        /// Observed calls during this event.
        var callSeconds: TimeInterval = 0
        var interval: DateInterval { DateInterval(start: start, end: max(start, end)) }
    }
    struct Share: Identifiable, Equatable {
        let id: String
        let seconds: TimeInterval
    }
    struct Reminder: Identifiable, Equatable {
        let id: String
        let completedAt: Date
        let title: String
    }

    /// Planned busy events (not all-day, not « disponible »).
    var events: [Event] = []
    var calls: [DateInterval] = []
    var callApplications: [Share] = []
    var reminders: [Reminder] = []
    var openDueReminders = 0
    var callsOn = false
    var calendarOn = false
    /// macOS access to the agenda and reminders, once « Agenda et rappels » is on.
    enum CalendarAccess { case granted, notAsked, denied }
    var calendarAccess = CalendarAccess.granted
    var partial = false

    var plannedSeconds: TimeInterval { GoalongIntervals.merged(events.map(\.interval)).reduce(0) { $0 + $1.duration } }
    var callSeconds: TimeInterval { GoalongIntervals.merged(calls).reduce(0) { $0 + $1.duration } }
    /// Calls outside every planned event.
    var unplannedCallSeconds: TimeInterval { GoalongIntervals.seconds(calls, outside: events.map(\.interval)) }
    var isEmpty: Bool { events.isEmpty && calls.isEmpty && reminders.isEmpty && openDueReminders == 0 }

    var caption: String {
        var parts: [String] = []
        if callSeconds >= 60 { parts.append("\(GoalongAnalyticsFormatting.duration(callSeconds)) d’appels") }
        if plannedSeconds >= 60 { parts.append("\(GoalongAnalyticsFormatting.duration(plannedSeconds)) prévues") }
        if !reminders.isEmpty { parts.append(GoalongCodeDay.count(reminders.count, "rappel terminé", "rappels terminés")) }
        if parts.isEmpty, calendarOn {
            // A refusal is not a question still to ask: the caption says which one (UI-12C, screen 53).
            if calendarAccess == .denied { return "Accès à l’agenda refusé" }
            if calendarAccess == .notAsked { return "Accès à l’agenda à autoriser" }
        }
        if parts.isEmpty { return nothingRead }
        return parts.joined(separator: ", ")
    }

    /// The first line of « Appels et agenda ». The notes under the section say which source is off or not allowed.
    var lead: String { lead(isToday: false) }

    func lead(isToday: Bool) -> String {
        var sentences: [String] = []
        let planned = plannedSeconds, callTime = callSeconds
        if readsEvents && callsOn && (planned >= 60 || callTime >= 60) {
            var text = "\(GoalongAnalyticsFormatting.duration(planned)) prévues dans l’agenda, \(GoalongAnalyticsFormatting.duration(callTime)) d’appels observés"
            let unplanned = unplannedCallSeconds
            if planned >= 60 && unplanned >= 60 { text += ", dont \(GoalongAnalyticsFormatting.duration(unplanned)) hors agenda" }
            sentences.append(text + ".")
        } else if callTime >= 60 {
            sentences.append("\(GoalongAnalyticsFormatting.duration(callTime)) d’appels observés.")
        } else if planned >= 60 {
            sentences.append("\(GoalongAnalyticsFormatting.duration(planned)) prévues dans l’agenda.")
        }
        if !reminders.isEmpty {
            sentences.append(GoalongCodeDay.count(reminders.count, "rappel terminé.", "rappels terminés."))
        }
        guard sentences.isEmpty else { return sentences.joined(separator: " ") }
        let when = isToday ? " aujourd’hui." : " ce jour-là."
        // A refusal leads: « Aucun appel » first would read as an empty agenda (UI-16B, écran 53).
        // Not yet asked, the note under the section says it; the lead claims only the calls.
        if calendarOn && calendarAccess == .denied { return "Agenda non autorisé dans macOS." }
        if calendarOn && calendarAccess == .notAsked {
            return callsOn ? "Aucun appel observé" + when : "Agenda pas encore autorisé."
        }
        return nothingRead + when
    }

    /// The agenda is read only when it is on and macOS gives the access.
    private var readsEvents: Bool { calendarOn && calendarAccess == .granted }

    /// An empty day names only the sources Goalong read: a source that is off or not allowed proves nothing.
    private var nothingRead: String {
        switch (callsOn, readsEvents) {
        case (true, true): return "Aucun appel ni événement prévu"
        case (true, false): return "Aucun appel observé"
        case (false, true): return "Aucun événement prévu"
        case (false, false): return "Ni appels ni agenda lus"
        }
    }
}

struct GoalongAgendaSection: View {
    let agenda: GoalongAgendaDay
    let day: GoalongLocalAnalytics.Day
    var isPreview = false
    var onSettings: () -> Void = {}
    var onAllowCalendar: () -> Void = {}

    var body: some View {
        GoalongSection(title: "Appels et agenda", subtitle: agenda.lead(isToday: GoalongToday.isToday(day.date))) {
            VStack(alignment: .leading, spacing: 22) {
                if !agenda.events.isEmpty || !agenda.calls.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        legendView
                        GoalongLaneMatrix(rows: rows, range: range, summary: agenda.caption)
                    }
                }
                if !agenda.events.isEmpty { eventList }
                if !agenda.callApplications.isEmpty { callList }
                if !agenda.reminders.isEmpty || agenda.openDueReminders > 0 { reminderList }
                if agenda.isEmpty && notes.isEmpty { emptyDay }
                ForEach(notes, id: \.text) { note in
                    // The action sits under its note, on the text's edge, not alone at the far right.
                    VStack(alignment: .leading, spacing: 8) {
                        GoalongNote(note.text)
                        Button(note.action, action: note.perform).buttonStyle(LHSecondaryButtonStyle())
                            .disabled(isPreview)
                    }
                }
                explanation
            }
        }
        .accessibilityIdentifier("activity-agenda")
    }

    /// What Goalong reads here. R-96 (R4d-15): it sits in the page's one help disclosure, « Comment lire ces chiffres ? ».
    static var readingNotes: [String] { [
        "Un appel n’est pas la preuve d’une réunion. Goalong ne lit ni le son ni l’image.",
        tu("Si vous excluez tout un moment de l’enregistrement, la caméra n’est pas lue et la journée reste incomplète."),
        "Les titres de l’agenda s’affichent ici sans jamais être enregistrés.",
    ] }

    /// One sentence on the page; what Goalong reads waits in the page's help disclosure.
    private var explanation: some View {
        Text("Un appel compte quand le micro ou la caméra sert à une app. Il ne s’ajoute pas au temps actif.")
            .font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 760, alignment: .leading)
    }

    /// A day with nothing read: the waiting thread and the way to the sources, as every empty state.
    private var emptyDay: some View {
        VStack(alignment: .leading, spacing: 12) {
            GoalongThreadPlaceholder()
            Button("Choisir les sources…", action: onSettings).buttonStyle(LHSecondaryButtonStyle())
                .disabled(isPreview).accessibilityIdentifier("activity-agenda-empty-settings")
        }
    }

    /// One line when it fits: « Événement prévu » never sits alone under the thread classes (UI-12C, screen 53).
    private var legendView: some View {
        let threads = day.segments.contains(where: { $0.kind.isActive })
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                if threads { GoalongActivityClassLegend(size: 12) }
                GoalongLaneLegend(items: legend)
            }
            GoalongLaneLegend(items: legend, showsThreadClasses: threads)
        }
    }

    private var legend: [(mark: GoalongLaneMark, title: String)] {
        var items: [(mark: GoalongLaneMark, title: String)] = []
        if !agenda.events.isEmpty { items.append((.outlined, "Événement prévu")) }
        if !agenda.calls.isEmpty { items.append((.solid, "Appel (micro ou caméra)")) }
        return items
    }

    private var rows: [GoalongLaneMatrix.Row] {
        var rows: [GoalongLaneMatrix.Row] = []
        if day.segments.contains(where: { $0.kind.isActive }) { rows.append(.init(id: "you", label: tu("Vous"), segments: day.segments)) }
        if agenda.calendarOn { rows.append(.init(id: "agenda", label: "Agenda", outlined: agenda.events.map(\.interval))) }
        if agenda.callsOn { rows.append(.init(id: "calls", label: "Appels", solid: agenda.calls)) }
        return rows
    }

    private var range: ClosedRange<Date> {
        GoalongLaneMatrix.range(day: day, marks: agenda.events.flatMap { [$0.start, $0.end] } + agenda.calls.flatMap { [$0.start, $0.end] })
    }

    private var eventList: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Prévu").font(.system(size: 13, weight: .semibold))
            // Rows and rules start on the title's edge, without a 6 pt indent (UI-14, écran 53).
            VStack(spacing: 0) {
                ForEach(Array(agenda.events.enumerated()), id: \.element.id) { index, event in
                    if index > 0 { Divider() }
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text("\(GoalongSummaryFormat.time(event.start)) – \(GoalongSummaryFormat.time(event.end))")
                            .font(.system(size: 12)).monospacedDigit().foregroundStyle(LHTheme.secondaryText)
                            .frame(width: 96, alignment: .leading)
                        Text(event.title.isEmpty ? "Sans titre" : event.title).font(.system(size: 13)).lineLimit(1)
                        if event.attendees > 1 {
                            Text(GoalongCodeDay.count(event.attendees, "participant", "participants"))
                                .font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText).lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        // Only a real call is written: the caption above already says when there was none.
                        if agenda.callsOn && event.callSeconds >= 60 {
                            Text("appel \(GoalongAnalyticsFormatting.duration(event.callSeconds))")
                                .font(.system(size: 12)).monospacedDigit()
                        }
                    }
                    .padding(.vertical, 7)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private var callList: some View {
        let total = max(1, agenda.callApplications.reduce(0) { $0 + $1.seconds })
        return VStack(alignment: .leading, spacing: 10) {
            Text("Appels par app").font(.system(size: 13, weight: .semibold))
            ForEach(agenda.callApplications) { share in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(share.id).font(.system(size: 13)).lineLimit(1)
                        Spacer(minLength: 8)
                        Text(GoalongAnalyticsFormatting.duration(share.seconds)).font(.system(size: 13, weight: .semibold)).monospacedDigit()
                    }
                    GoalongShareBar(share: share.seconds / total, color: LHTheme.secondaryText)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var reminderList: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Rappels").font(.system(size: 13, weight: .semibold))
            // Same rows and rules as « Prévu »; each line says whether the reminder is done.
            VStack(spacing: 0) {
                ForEach(Array(agenda.reminders.enumerated()), id: \.element.id) { index, reminder in
                    if index > 0 { Divider() }
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text("fait à \(GoalongSummaryFormat.time(reminder.completedAt))").font(.system(size: 12)).monospacedDigit()
                            .foregroundStyle(LHTheme.secondaryText).frame(width: 96, alignment: .leading)
                        Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(LHTheme.secondaryText).accessibilityHidden(true)
                        Text(reminder.title.isEmpty ? "Sans titre" : reminder.title).font(.system(size: 13)).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 7)
                    .accessibilityElement(children: .combine)
                }
            }
            if agenda.openDueReminders > 0 {
                // Their titles are not read: the count says they are not among the lines above.
                Text(GoalongCodeDay.count(agenda.openDueReminders,
                        "autre rappel prévu ce jour reste ouvert, sans être listé ici.",
                        "autres rappels prévus ce jour restent ouverts, sans être listés ici."))
                    .font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
            }
        }
    }

    private var notes: [(text: String, action: String, perform: () -> Void)] {
        var notes: [(text: String, action: String, perform: () -> Void)] = []
        if !agenda.callsOn {
            notes.append((tu("Pour voir vos appels, activez « Appels » dans Réglages › Enregistrement."), "Réglages…", onSettings))
        }
        if !agenda.calendarOn {
            notes.append((tu("Pour comparer avec ce qui était prévu, activez « Agenda et rappels »."), "Réglages…", onSettings))
        } else if agenda.calendarAccess == .notAsked {
            notes.append(("macOS n’a pas encore donné l’accès à l’agenda et aux rappels.", "Autoriser…", onAllowCalendar))
        } else if agenda.calendarAccess == .denied {
            notes.append((tu("macOS refuse l’accès à l’agenda ou aux rappels. Vous pouvez le donner dans Réglages Système."), "Ouvrir Réglages Système…", onAllowCalendar))
        }
        return notes
    }
}

// MARK: - Sommeil et activité

/// « Sommeil et activité »: an Apple Health import for this date, beside the Mac's day.
struct GoalongSleepDay: Equatable {
    var sleepSeconds: TimeInterval?
    var stages: [GoalongAgendaDay.Share] = []
    var steps: Int?
    var workouts = 0
    var workoutSeconds: TimeInterval = 0
    var label = ""
    var partial = false

    var caption: String {
        var parts: [String] = []
        if let sleepSeconds, sleepSeconds >= 60 { parts.append("\(GoalongAnalyticsFormatting.duration(sleepSeconds)) de sommeil") }
        if let steps, steps > 0 { parts.append(GoalongCodeDay.count(steps, "pas", "pas")) }
        if workouts > 0 { parts.append(GoalongCodeDay.count(workouts, "séance", "séances")) }
        return parts.isEmpty ? "Import Santé sans mesure pour cette date" : parts.joined(separator: ", ")
    }
}

extension GoalongSleepDay {
    /// The sentence shown under the sleep stages: the label has no final full stop, this adds the only one.
    static func note(label: String) -> String {
        "\(label). Données importées depuis Apple Santé : Goalong ne lit pas Santé en continu, et ce sommeil ne compte pas dans le temps actif."
    }
}

struct GoalongSleepSection: View {
    let sleep: GoalongSleepDay

    var body: some View {
        GoalongSection(title: "Sommeil et activité", subtitle: lead) {
            VStack(alignment: .leading, spacing: 16) {
                let total = max(1, sleep.stages.reduce(0) { $0 + $1.seconds })
                ForEach(sleep.stages) { stage in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(stage.id).font(.system(size: 13)).lineLimit(1)
                            Spacer(minLength: 8)
                            Text(GoalongAnalyticsFormatting.duration(stage.seconds)).font(.system(size: 13, weight: .semibold)).monospacedDigit()
                            // R-91 (R4d-11): each bar says its share, as the task bars do.
                            Text(Self.share(stage.seconds, of: total)).font(.system(size: 12)).monospacedDigit()
                                .foregroundStyle(LHTheme.secondaryText).frame(minWidth: 36, alignment: .trailing)
                        }
                        GoalongShareBar(share: stage.seconds / total, color: LHTheme.secondaryText)
                    }
                    .accessibilityElement(children: .combine)
                }
                Text(GoalongSleepDay.note(label: sleep.label))
                    .font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityIdentifier("activity-sleep")
    }

    /// « 23 % »: the share of one stage in the night, rounded, with a non-breaking space.
    nonisolated static func share(_ seconds: TimeInterval, of total: TimeInterval) -> String {
        "\(Int((max(0, min(1, seconds / max(1, total))) * 100).rounded()))\u{00A0}%"
    }

    private var lead: String {
        var parts: [String] = []
        if let seconds = sleep.sleepSeconds, seconds >= 60 { parts.append("\(GoalongAnalyticsFormatting.duration(seconds)) de sommeil") }
        if let steps = sleep.steps, steps > 0 { parts.append(GoalongCodeDay.count(steps, "pas", "pas")) }
        if sleep.workouts > 0 {
            parts.append(GoalongCodeDay.count(sleep.workouts, "séance d’entraînement", "séances d’entraînement")
                + (sleep.workoutSeconds >= 60 ? " (\(GoalongAnalyticsFormatting.duration(sleep.workoutSeconds)))" : ""))
        }
        guard !parts.isEmpty else { return "L’import Santé ne contient aucune mesure pour cette date." }
        let list = parts.count > 1 ? parts.dropLast().joined(separator: ", ") + " et " + parts[parts.count - 1] : parts[0]
        return list.prefix(1).uppercased() + list.dropFirst() + (sleep.partial ? ". Import partiel." : ".")
    }
}

// MARK: - Pendant les trous du Mac

/// Other Apple devices while the Mac was idle or unobserved, from the Screen Time archive.
struct GoalongOtherDevicesDay: Equatable {
    struct Device: Identifiable, Equatable {
        let id: String
        let name: String
        let screenOnSeconds: TimeInterval
        let duringGapsSeconds: TimeInterval
        let estimated: Bool
    }
    var devices: [Device] = []
    var partial = false

    var duringGapsSeconds: TimeInterval { devices.reduce(0) { $0 + $1.duringGapsSeconds } }
}

struct GoalongOtherDevicesSection: View {
    let value: GoalongOtherDevicesDay

    var body: some View {
        GoalongSection(title: "Pendant les trous du Mac", subtitle: lead) {
            VStack(alignment: .leading, spacing: 14) {
                VStack(spacing: 0) {
                    ForEach(Array(value.devices.enumerated()), id: \.element.id) { index, device in
                        if index > 0 { Divider() }
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(device.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                            Text("\(GoalongAnalyticsFormatting.duration(device.screenOnSeconds)) d’écran en tout")
                                .font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText).lineLimit(1)
                            Spacer(minLength: 8)
                            Text(GoalongAnalyticsFormatting.duration(device.duringGapsSeconds) + (device.estimated ? " env." : ""))
                                .font(.system(size: 13, weight: .semibold)).monospacedDigit()
                        }
                        .padding(.vertical, 9)
                        .accessibilityElement(children: .combine)
                    }
                }
                Text("Écran allumé ne veut pas dire utilisé. Temps d’écran Apple compte par heure : quand une heure chevauche un trou du Mac, sa part est estimée. Ces durées ne s’ajoutent jamais au temps du Mac.")
                    .font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityIdentifier("activity-other-devices")
    }

    private var lead: String {
        let seconds = value.duringGapsSeconds
        guard seconds >= 60 else { return "Aucun autre appareil allumé pendant les trous du Mac." }
        let estimated = value.devices.contains { $0.estimated } ? ", en partie estimé" : ""
        return tu("Quand le Mac était inactif ou sans observation, vos autres appareils ont eu l’écran allumé \(GoalongAnalyticsFormatting.duration(seconds))\(estimated).")
    }
}

// MARK: - Note du jour

/// « Note du jour » on the summary: the note, or a quiet way to write one.
struct GoalongDayNoteBlock: View {
    let note: String?
    var isPreview = false
    var onEdit: () -> Void = {}

    var body: some View {
        if let note, !note.isEmpty {
            GoalongSection(title: "Note du jour") {
                Button("Modifier", action: onEdit).buttonStyle(LHQuietButtonStyle()).font(.system(size: 13))
                    .disabled(isPreview).accessibilityIdentifier("activity-note-edit")
            } content: {
                Text(note).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            .accessibilityIdentifier("activity-note")
        } else {
            Button(action: onEdit) { Label("Ajouter une note sur cette journée", systemImage: "square.and.pencil") }
                .buttonStyle(LHQuietButtonStyle()).font(.system(size: 13))
                .disabled(isPreview).accessibilityIdentifier("activity-note-add")
        }
    }
}

struct GoalongDayNoteSheet: View {
    static let limit = 280
    let day: Date
    let initial: String
    var onSave: (String) throws -> Void
    var onDelete: () throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var problem: String?

    init(day: Date, initial: String, onSave: @escaping (String) throws -> Void, onDelete: @escaping () throws -> Void) {
        self.day = day; self.initial = initial; self.onSave = onSave; self.onDelete = onDelete
        _text = State(initialValue: initial)
    }

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Note du \(GoalongUIFormat.day(day))").font(LHTheme.sheetTitleFont)
            Text(tu("Ce qui a marqué la journée, ou ce que les chiffres ne montrent pas. La note reste sur ce Mac. Elle n’est envoyée que si vous cochez « Note du jour » dans les sources du bilan : elle sert alors au bilan et à l’agent qui classe votre travail."))
                .font(.system(size: 13)).foregroundStyle(LHTheme.secondaryText).fixedSize(horizontal: false, vertical: true)
            GoalongTextArea(text: $text, placeholder: "Par exemple : journée coupée par deux rendez-vous.", minHeight: 96)
                .accessibilityIdentifier("activity-note-text")
            HStack(spacing: 10) {
                Text("\(trimmed.count) / \(Self.limit)").font(.system(size: 12)).monospacedDigit()
                    .foregroundStyle(trimmed.count > Self.limit ? LHTheme.warning : LHTheme.tertiaryText)
                if let problem { Text(problem).font(.system(size: 12)).foregroundStyle(LHTheme.warning).lineLimit(2) }
                Spacer(minLength: 8)
                if !initial.isEmpty {
                    Button("Supprimer", role: .destructive) { attempt(failure: "La note n’a pas pu être supprimée.") { try onDelete() } }.buttonStyle(LHQuietButtonStyle())
                }
                Button("Annuler") { dismiss() }.buttonStyle(LHSecondaryButtonStyle()).keyboardShortcut(.cancelAction)
                Button("Enregistrer") { attempt(failure: "La note n’a pas pu être enregistrée. Vérifie l’espace libre de ton Mac, puis réessaie.") { try onSave(trimmed) } }.buttonStyle(LHPrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .disabled(trimmed.isEmpty || trimmed.count > Self.limit || trimmed == initial)
            }
        }
        .padding(24).frame(width: 480)
        .goalongDismissOnOutsideClick(isDirty: { text != initial })
    }

    private func attempt(failure: String, _ change: () throws -> Void) {
        problem = nil
        do { try change(); dismiss() } catch { problem = failure }
    }
}
#endif
