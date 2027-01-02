#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// « Ta journée »: today by the hour, what has no hour, and one line to add. A click opens the same small window as the
/// calendar. What is set once for all lives in « Réglages ».
@MainActor struct CalendarTodaySheet: View {
    static let size = CGSize(width: 580, height: 620)
    let links: CalendarLinks
    let onJournal: (Date) -> Void
    let onSettings: () -> Void
    let onClose: () -> Void
    @StateObject private var calendar: CalendarModel
    @ObservedObject private var goals = GoalsCenter.current
    @ObservedObject private var training = TrainingStore.shared
    @State private var loose = ""
    @FocusState private var writing: Bool
    @Environment(\.focusHold) private var hold
    private let refreshTimer = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    /// `calendar`: tests give theirs. Else its own model: the page under it keeps its days and opens nothing. Nothing of it is kept in the preferences.
    init(links: CalendarLinks = CalendarLinks(), calendar: CalendarModel? = nil,
         onJournal: @escaping (Date) -> Void, onSettings: @escaping () -> Void, onClose: @escaping () -> Void) {
        self.links = CalendarLinks(openGoal: links.openGoal, openRoutine: links.openRoutine.map { open in { id in onClose(); open(id) } })
        self.onJournal = onJournal; self.onSettings = onSettings; self.onClose = onClose
        _calendar = StateObject(wrappedValue: calendar ?? CalendarModel(span: .day, defaults: nil))
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                BlocageSheetHeader(title: "Ta journée", onClose: leave)
                Text(HomeDate.text(calendar.now.date, "EEEE d MMMM")).homeText(13, HomeTheme.soft)
            }
            .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 12)
            ScrollView {
                VStack(alignment: .leading, spacing: 24) { content }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 24).padding(.bottom, 20)
            }
            HomeLine()
            footer
        }
        .frame(width: Self.size.width, height: Self.size.height).background(HomeTheme.card)
        .overlayPreferenceValue(CalendarAnchors.self) { anchors in
            CalendarPopoverLayer(calendar: calendar, anchors: anchors, links: links, onPlan: nil, onJournal: onJournal)
        }
        .overlay(alignment: .bottom) {
            if let done = calendar.done {
                PageDoneBar(text: done.text, identifier: "calendar-day-undo", onUndo: done.undoes ? { calendar.undo() } : nil)
                    .onHover { calendar.holdsDone = $0 }.padding(.bottom, 92)
            }
        }
        .environment(\.calendarSides, CalendarSides(goals: goals.rules, workouts: training.book.workouts.map(\.name)))
        .environment(\.focusHold, hold?.leaving(onClose))
        .goalongDismissOnOutsideClick(isDirty: { !loose.isEmpty || calendar.hasUnsavedDraft }, onCancel: leave)
        .taskWhenShown(id: calendar.revision) { calendar.showTypical(true); await calendar.load() }
        .onReceive(refreshTimer) { _ in calendar.tick() }
        .accessibilityElement(children: .contain).accessibilityIdentifier("calendar-today-sheet")
    }
    /// Échap and the cross: the small window first.
    private func leave() { if calendar.panel != nil { calendar.abandon() } else { onClose() } }

    // MARK: Parts

    @ViewBuilder private var content: some View {
        if let day = calendar.today {
            if day.isUnreadable {
                JournalNotice(title: "Ton plan du jour ne se lit pas", text: "Goalong n’y écrit rien pour ne rien perdre.", action: "Réessayer") { calendar.refresh() }
            }
            let asking = calendar.agents.filter(\.needsAnswer)
            if !asking.isEmpty { part("On attend ta réponse") { ForEach(asking) { CalendarAgentRow(calendar: calendar, agent: $0) } } }
            VStack(alignment: .leading, spacing: 0) {
                if day.blocks.isEmpty, day.anytime.isEmpty { Text("Rien à heure fixe aujourd’hui.").homeText(13, HomeTheme.soft).frame(minHeight: 40) }
                ForEach(day.anytime) { item in moment(time: "Journée", title: item.title, note: item.calendarName); HomeLine() }
                ForEach(Array(day.blocks.enumerated()), id: \.element.id) { index, block in
                    if index == next(day) { nowRow } else if index > 0 { HomeLine() }
                    CalendarMomentRow(calendar: calendar, block: block)
                }
                if !day.blocks.isEmpty, next(day) == day.blocks.count { nowRow }
            }
            .accessibilityElement(children: .contain).accessibilityIdentifier("calendar-moments")
            if !calendar.waiting.isEmpty || !calendar.finished.isEmpty {
                part("Sans heure") {
                    ForEach(calendar.waiting) { value in waiting(value) }
                    ForEach(calendar.finished) { item in finished(item) }
                }
            }
            let others = calendar.agents.filter { !$0.needsAnswer && !$0.status.isFinished }
            if !others.isEmpty {
                part("Tes agents") { ForEach(others) { CalendarAgentRow(calendar: calendar, agent: $0) } }
            }
        } else { Color.clear.frame(height: 300).accessibilityLabel("Lecture de ta journée") }
    }
    private func part<Content: View>(_ title: String, @ViewBuilder _ rows: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).homeText(12, .medium, HomeTheme.muted).padding(.bottom, 6).accessibilityAddTraits(.isHeader)
            rows()
        }
    }
    /// Now comes before the first moment that has not started.
    private func next(_ day: CalendarDay) -> Int { day.blocks.firstIndex { $0.start > calendar.now.minute } ?? day.blocks.count }
    private var nowRow: some View {
        HStack(spacing: 10) {
            Text(GoalongUIFormat.time(minuteOfDay: calendar.now.minute)).homeText(11, .semibold, HomeTheme.ink).monospacedDigit()
            Rectangle().fill(HomeTheme.ink).frame(height: 1.5)
        }
        .frame(height: 13).accessibilityElement(children: .ignore).accessibilityLabel("Maintenant, \(GoalongUIFormat.time(minuteOfDay: calendar.now.minute))")
    }
    private func moment(time: String, title: String, note: String?) -> some View {
        HStack(spacing: 0) {
            Text(time).homeText(12, HomeTheme.soft).frame(width: CalendarMomentRow.time, alignment: .leading)
            Color.clear.frame(width: CalendarMomentRow.mark, height: 1)
            Text(title).homeText(14, HomeTheme.ink).lineLimit(2)
            Spacer(minLength: 12)
            if let note { Text(note).homeText(12, HomeTheme.soft).lineLimit(1) }
        }
        .frame(minHeight: 44).accessibilityElement(children: .combine)
    }
    private func waiting(_ value: CalendarWaiting) -> some View {
        HStack(spacing: 0) {
            CalendarMark(isDone: false, canPress: !value.isSlot, title: value.title) { calendar.finish(value) }.frame(width: CalendarMomentRow.mark, alignment: .leading)
            Button { calendar.open(value) } label: {
                HStack(spacing: 12) {
                    Text(value.title).homeText(14, HomeTheme.ink).lineLimit(2)
                    Spacer(minLength: 8)
                    if let note = value.note { Text(note).homeText(12, HomeTheme.soft).lineLimit(1) }
                }
                .frame(minHeight: 40).contentShape(Rectangle()).calendarAnchor(calendar.panel == .waiting(value.id))
            }
            .buttonStyle(HomeRowButtonStyle(radius: 6, spread: 6)).accessibilityHint("Voir les actions").accessibilityIdentifier("calendar-day-waiting")
        }
    }
    private func finished(_ item: FocusPlanItem) -> some View {
        HStack(spacing: 0) {
            CalendarMark(isDone: true, canPress: true, title: item.title) { calendar.reopen(item) }.frame(width: CalendarMomentRow.mark, alignment: .leading)
            Text(item.title).homeText(14, HomeTheme.muted).lineLimit(1)
            Spacer(minLength: 0)
        }
        .frame(minHeight: 40)
    }

    private var footer: some View {
        let over = GoalText.over(loose, CalendarDraft.nameLimit)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                TextField("", text: $loose, axis: .vertical).lineLimit(1...3).textFieldStyle(.plain).homeText(14, HomeTheme.ink).focused($writing)
                    .overlay(alignment: .leading) {
                        if loose.isEmpty { Text("Une chose à faire, sans heure").homeText(14, HomeTheme.faint).lineLimit(1).allowsHitTesting(false).accessibilityHidden(true) }
                    }
                    .onSubmit(addLoose).padding(.horizontal, 12).padding(.vertical, 9).frame(minHeight: 36)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(HomeTheme.well))
                    .accessibilityLabel("Une chose à faire, sans heure").accessibilityIdentifier("calendar-day-field")
                Button("+ Ajouter") { if loose.isEmpty { calendar.add() } else { addLoose() } }.buttonStyle(HomeSecondaryButtonStyle())
                    .disabled(over > 0).calendarAnchor(true, CalendarAnchors.add)
                    .help("Avec un nom écrit : sans heure. Vide : à l’heure que tu veux.").accessibilityIdentifier("calendar-day-add")
            }
            if over > 0 { Text(GoalText.tooLong(over)).homeText(12, HomeTheme.error) }
            Button("Rappels et réglages →", action: onSettings).buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("calendar-day-settings")
        }
        .padding(.horizontal, 24).padding(.top, 14).padding(.bottom, 16)
    }
    /// The field empties and keeps the keyboard: the next one is written at once.
    private func addLoose() {
        if calendar.addLoose(loose) { loose = "" }
        DispatchQueue.main.async { writing = true; FieldCursor.toTheEnd() }
    }
}

/// Done or not: a ring to click, or a full one.
private struct CalendarMark: View {
    let isDone, canPress: Bool
    let title: String
    let action: () -> Void
    @State private var hovered = false
    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().fill(isDone ? HomeTheme.ink : .clear)
                Circle().strokeBorder(isDone ? HomeTheme.ink : hovered && canPress ? HomeTheme.ink : canPress ? HomeTheme.muted : HomeTheme.lineStrong, lineWidth: 1.5)
                if isDone || (hovered && canPress) {
                    Image(systemName: "checkmark").font(.system(size: 8, weight: .bold)).foregroundStyle(isDone ? HomeTheme.onInk : HomeTheme.ink)
                }
            }
            .frame(width: 17, height: 17).frame(width: 26, height: 30, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!canPress).onHover { hovered = $0 }.help(!canPress ? "" : isDone ? "Remettre à faire" : "C’est fait")
        .accessibilityLabel(isDone ? "\(title), fait" : "\(title), pas encore fait").accessibilityHint(!canPress ? "" : isDone ? "Remettre à faire" : "C’est fait")
        .accessibilityIdentifier("calendar-day-mark")
    }
}

/// A moment: its hour, done or not, its name; its button only when it is time.
struct CalendarMomentRow: View {
    static let time: CGFloat = 104, mark: CGFloat = 30
    @ObservedObject var calendar: CalendarModel
    let block: CalendarBlock
    @Environment(\.calendarSides) private var sides
    @Environment(\.focusHold) private var hold

    private var isOpen: Bool { calendar.panel == .detail(block.id) || (calendar.panel == .editor && calendar.draft?.editing?.id == block.id) }
    private var note: String? {
        if block.isRunning { return "En cours" }
        switch block.kind {
        case .agenda: return block.calendarName ?? "Ton calendrier"
        case .routine: return block.routine == nil ? "Chaque jour" : "Routine"
        case .own: return block.project
        }
    }
    var body: some View {
        let quiet = block.isDone || block.isTypical || block.isOver(calendar.now)
        let held = block.startsSession && calendar.canBegin(block) ? hold : nil
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Text(CalendarText.hours(block.start, block.end)).homeText(12, HomeTheme.soft).monospacedDigit().lineLimit(1)
                    .frame(width: Self.time, alignment: .leading).accessibilityHidden(true)
                Group {
                    if block.slot != nil || block.isDone {
                        CalendarMark(isDone: block.isDone, canPress: calendar.canFinish(block), title: block.title) { calendar.finish(block) }
                    } else { CalendarDot(block: block) }
                }
                .frame(width: Self.mark, alignment: .leading)
                Button { calendar.open(block) } label: {
                    HStack(spacing: 12) {
                        Text(block.title).homeText(14, block.isRunning ? .semibold : .regular, quiet ? HomeTheme.soft : HomeTheme.ink).lineLimit(2).multilineTextAlignment(.leading)
                        Spacer(minLength: 8)
                        if let note { Text(note).homeText(12, HomeTheme.soft).lineLimit(1) }
                    }
                    .frame(minHeight: 44).contentShape(Rectangle()).calendarAnchor(isOpen)
                }
                .buttonStyle(HomeRowButtonStyle(radius: 6, spread: 6))
                .accessibilityLabel(CalendarText.spoken(block, now: calendar.now) + sides.spoken(block)).accessibilityIdentifier("calendar-row")
                if calendar.canBegin(block) {
                    Button(block.beginTitle) { calendar.begin(block) }.buttonStyle(HomeMainButtonStyle(small: true)).padding(.leading, 12)
                        .disabled(held != nil).accessibilityIdentifier("calendar-row-begin")
                }
            }
            if let held { FocusHoldLine(hold: held).padding(.leading, Self.time + Self.mark).padding(.bottom, 12) }
        }
    }
}

extension CalendarBlock {
    /// The word of Accueil. A moment without an action (a break, a meeting) starts no session.
    var beginTitle: String { startsSession ? "Se concentrer" : "Démarrer" }
    var startsSession: Bool { slot?.itemID != nil }
}

/// An agent at work for today: where it is, and its question with the place to answer.
private struct CalendarAgentRow: View {
    @ObservedObject var calendar: CalendarModel
    let agent: FocusAgentProcess
    @State private var text = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Text(agent.title).homeText(14, HomeTheme.ink).lineLimit(2)
                Spacer(minLength: 8)
                if !agent.needsAnswer { Text(agent.status.title).homeText(12, HomeTheme.soft).lineLimit(1) }
                if let value = agent.contextURL, let url = URL(string: value) {
                    Button("Ouvrir ↗") { if !GoalongWorkspaceOpenPolicy.open(url, purpose: .plannedContext) { calendar.tell("Ce lien n’est pas pris en charge.") } }
                        .buttonStyle(HomeLinkButtonStyle())
                }
            }
            if agent.needsAnswer {
                if let question = agent.question, !question.isEmpty { Text(question).homeText(13, HomeTheme.body).fixedSize(horizontal: false, vertical: true) }
                HStack(spacing: 10) {
                    TextField("", text: $text, axis: .vertical).lineLimit(1...4).textFieldStyle(.plain).homeText(13, HomeTheme.ink)
                        .overlay(alignment: .leading) { if text.isEmpty { Text("Ta réponse").homeText(13, HomeTheme.faint).allowsHitTesting(false).accessibilityHidden(true) } }
                        .onSubmit(send).padding(.horizontal, 10).padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(HomeTheme.well))
                        .accessibilityLabel("Ta réponse à \(agent.title)").accessibilityIdentifier("calendar-agent-answer").goalongUnsaved(!text.isEmpty)
                    Button("Répondre", action: send).buttonStyle(HomeSecondaryButtonStyle())
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .padding(.vertical, 8)
    }
    private func send() { if calendar.answer(agent, text) { text = "" } }
}
#endif
