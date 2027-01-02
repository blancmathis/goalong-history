#if os(macOS)
import SwiftUI

/// The small window beside a block: its detail, or the editor.
struct CalendarPopover: View {
    @Environment(\.calendarSides) private var sides
    @Environment(\.focusHold) private var hold
    static let width: CGFloat = 320
    @ObservedObject var calendar: CalendarModel
    let links: CalendarLinks
    /// Nil: « Ta journée » is already there.
    let onPlan: (() -> Void)?
    let onJournal: (Date) -> Void

    var body: some View {
        Group {
            switch calendar.panel {
            case .detail(let id): if let block = calendar.block(id) { detail(block) }
            case .waiting(let id): if let value = calendar.waiting.first(where: { $0.id == id }) { waiting(value) }
            case .editor: if calendar.draft != nil { CalendarEditor(calendar: calendar) }
            case .module: module
            case nil: EmptyView()
            }
        }
        .padding(18).frame(width: Self.width, alignment: .leading).calendarPopover()
        .accessibilityElement(children: .contain).accessibilityAddTraits(.isModal).accessibilityIdentifier("calendar-popover")
    }

    // MARK: Detail

    private func detail(_ block: CalendarBlock) -> some View {
        let past = block.day < calendar.now.key, held = block.startsSession && calendar.canBegin(block) ? hold : nil
        return VStack(alignment: .leading, spacing: 0) {
            head((block.isDone ? "✓ " : "") + block.title,
                 "\(CalendarText.when(block.date, block.start, block.end)) (\(BlockingFormat.duration(minutes: block.end - block.start)))")
            if let project = block.project { dot(project, sides.tone(block)) }
            if let note = block.slot?.instructions, !note.isEmpty { why(note) }
            switch block.kind {
            case .agenda:
                why("Vient de ton calendrier\(block.calendarName.map { " « \($0) »" } ?? ""). Modifie-le là-bas.")
            case .routine: why(block.routine == nil ? "Un bloc de ta journée type : il revient chaque jour." : "Une de tes routines.")
            case .own: EmptyView()
            }
            if let slot = block.slot, let url = slot.contextURL { context(url) }
            if acts(block) {
                HStack(spacing: 14) {
                    if calendar.canBegin(block) {
                        Button(block.beginTitle) { calendar.begin(block) }.buttonStyle(HomeMainButtonStyle(small: true))
                            .disabled(held != nil).accessibilityIdentifier("calendar-begin")
                    }
                    if calendar.canFinish(block) {
                        Button("C’est fait") { calendar.finish(block) }.buttonStyle(HomeSecondaryButtonStyle()).accessibilityIdentifier("calendar-finish")
                    }
                    if calendar.canExtend(block) {
                        Button("15 min de plus") { calendar.extend(block) }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("calendar-extend")
                    }
                }
                .padding(.top, 16)
                if let held { FocusHoldLine(hold: held).padding(.top, 10) }
            }
            if changes(block, past: past) {
                HStack(spacing: 14) {
                    Button("Modifier") { calendar.modify(block) }.buttonStyle(HomeSecondaryButtonStyle()).accessibilityIdentifier("calendar-modify")
                    Button("Supprimer") { calendar.remove(block) }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("calendar-remove")
                }
                .padding(.top, acts(block) ? 10 : 16)
            }
            if let id = block.routine, let open = links.openRoutine {
                link("Ouvrir la routine →") { calendar.close(); open(id) }
            } else if block.slot != nil, let link = Self.planLink(block.day, today: calendar.now.key, span: calendar.span) {
                switch link {
                case .plan: if let onPlan { self.link("Ta journée →") { calendar.close(); onPlan() } }
                case .day: self.link("Voir toute cette journée →") { calendar.close(); calendar.showDay(block.date) }
                }
            }
            if past || (block.kind == .agenda && block.isOver(calendar.now)) {
                link("Voir dans le Journal →") { calendar.close(); onJournal(block.date) }
            }
        }
    }
    enum PlanLink { case plan, day }
    /// « Ta journée » is always about today. Another day opens in the page itself; in the view of one day, it is already there.
    static func planLink(_ day: String, today: String, span: CalendarSpan) -> PlanLink? {
        if day == today { return .plan }
        return span != .day ? .day : nil
    }
    private func acts(_ block: CalendarBlock) -> Bool {
        block.day == calendar.now.key && (calendar.canBegin(block) || calendar.canFinish(block))
    }
    private func changes(_ block: CalendarBlock, past: Bool) -> Bool { block.kind == .own && !past && !block.isDone && !block.isRunning }

    private func waiting(_ value: CalendarWaiting) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            head(value.title, value.isSlot ? "Ce bloc n’a plus d’heure." : value.minutes.map { "Encore \(BlockingFormat.duration(minutes: $0)) à prévoir." } ?? "Pas encore d’heure.")
            if let project = value.project { dot(project) }
            if let url = value.contextURL { context(url) }
            HStack(spacing: 14) {
                Button("Trouver un créneau") { Task { await calendar.find(value) } }.buttonStyle(HomeMainButtonStyle(small: true))
                if !value.isSlot {
                    Button("C’est fait") { calendar.finish(value) }.buttonStyle(HomeSecondaryButtonStyle())
                }
            }
            .padding(.top, 16)
            HStack(spacing: 14) {
                if !value.isSlot { Button("Reporter à demain") { calendar.postpone(value) }.buttonStyle(HomeLinkButtonStyle()) }
                Button("Supprimer") { calendar.remove(value) }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("calendar-waiting-remove")
                if let onPlan { Button("Ta journée →") { calendar.close(); onPlan() }.buttonStyle(HomeLinkButtonStyle()) }
            }
            .padding(.top, 10)
        }
    }

    private var module: some View {
        VStack(alignment: .leading, spacing: 0) {
            head("Allume Concentration pour prévoir tes journées", nil)
            why("Tes blocs vivent dans ton plan du jour, sur ce Mac. Rien ne se bloque tout seul.")
            HStack(spacing: 14) {
                Button("Allumer") { calendar.turnOnPlanning() }.buttonStyle(HomeMainButtonStyle(small: true)).accessibilityIdentifier("calendar-module-on")
                Button("Annuler") { calendar.close() }.buttonStyle(HomeLinkButtonStyle())
            }
            .padding(.top, 16)
        }
    }

    // MARK: Parts

    private func head(_ title: String, _ when: String?) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).homeText(15, .semibold, HomeTheme.ink).accessibilityAddTraits(.isHeader)
            if let when { Text(when).homeText(13, HomeTheme.body).monospacedDigit() }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
    private func dot(_ text: String, _ tone: Color = HomeTheme.rest) -> some View {
        HStack(spacing: 7) { Circle().fill(tone).frame(width: 7, height: 7); Text(text).homeText(13, HomeTheme.body) }.padding(.top, 9)
    }
    private func why(_ text: String) -> some View {
        Text(text).homeText(13, HomeTheme.soft).lineSpacing(3).fixedSize(horizontal: false, vertical: true).padding(.top, 9)
    }
    private func link(_ text: String, _ action: @escaping () -> Void) -> some View {
        Button(text, action: action).buttonStyle(HomeLinkButtonStyle()).padding(.top, 10)
    }
    @ViewBuilder private func context(_ value: String) -> some View {
        if let url = URL(string: value) {
            link("Ouvrir le lien ↗") {
                if !GoalongWorkspaceOpenPolicy.open(url, purpose: .plannedContext) { calendar.tell("Ce lien n’est pas pris en charge.") }
            }
        }
    }
}

/// « Que vas-tu faire ? », when, and the rest on demand.
struct CalendarEditor: View {
    @ObservedObject var calendar: CalendarModel
    @FocusState private var naming: Bool

    private var draft: Binding<CalendarDraft> {
        let fallback = CalendarDraft(date: calendar.now.date, start: 0, end: 60)
        return Binding(get: { calendar.draft ?? fallback }, set: { if calendar.draft != nil { calendar.draft = $0 } })
    }

    var body: some View {
        let value = draft.wrappedValue
        VStack(alignment: .leading, spacing: 0) {
            TextField("", text: Binding(get: { value.title }, set: { draft.wrappedValue.title = $0 }), axis: .vertical)
                // 17 pt, not the 16 of the mock-up: AppKit gives a 16 pt field another height than its line.
                .lineLimit(1...5).textFieldStyle(.plain).homeText(17, .medium, HomeTheme.ink).fixedSize(horizontal: false, vertical: true).focused($naming)
                .overlay(alignment: .leading) { hint("Que vas-tu faire ?", 17, shown: value.title.isEmpty) }
                .padding(.horizontal, 12).padding(.vertical, 10).frame(minHeight: 42)
                .background(shape(7).fill(HomeTheme.card))
                .overlay(shape(7).strokeBorder(naming ? HomeTheme.ink : HomeTheme.border, lineWidth: naming ? 1.5 : 1))
                .accessibilityLabel("Que vas-tu faire ?").accessibilityIdentifier("calendar-title")
                .onSubmit(save)
            tooLong(value.nameOver)
            VStack(spacing: 0) {
                fold("Quand", CalendarText.when(value.date, value.start, value.end), isOpen: value.showsWhen, id: "calendar-when") { draft.wrappedValue.showsWhen.toggle() }
                if value.showsWhen { when }
                HomeLine()
                fold("Plus d’options", options, isOpen: value.showsOptions, id: "calendar-options") { draft.wrappedValue.showsOptions.toggle() }
                if value.showsOptions { more }
            }
            .background(shape(7).fill(HomeTheme.card)).clipShape(shape(7)).overlay(shape(7).strokeBorder(HomeTheme.border, lineWidth: 1))
            .padding(.top, 12)
            if let refusal = calendar.refusal {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(refusal.text).homeText(12, HomeTheme.error).fixedSize(horizontal: false, vertical: true)
                    if let start = refusal.instead {
                        Button("Prendre \(GoalongUIFormat.time(minuteOfDay: start))") { Task { await calendar.takeInstead() } }
                            .buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("calendar-instead")
                    }
                }
                .padding(.top, 10).accessibilityElement(children: .contain).accessibilityIdentifier("calendar-refusal")
            }
            HStack(spacing: 12) {
                if let block = value.editing {
                    Button("Supprimer") { calendar.remove(block) }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("calendar-delete")
                    Spacer(minLength: 0)
                }
                Button("Annuler") { calendar.abandon() }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("calendar-cancel")
                if value.isNew { Spacer(minLength: 0) }
                Button(value.isNew ? "Ajouter" : "Enregistrer", action: save).buttonStyle(HomeMainButtonStyle(small: true))
                    .keyboardShortcut(.defaultAction).disabled(value.nameOver > 0 || value.noteOver > 0).accessibilityIdentifier("calendar-save")
            }
            .padding(.top, 20)
        }
        .takesKeyboardWhenShown($naming, atEnd: true)
        // What was refused is being put right: the red line goes with the first letter.
        .onChange(of: value.title) { _ in calendar.clearRefusal() }
        .onChange(of: value.instructions) { _ in calendar.clearRefusal() }
        .onChange(of: calendar.refusal) { refusal in if refusal == .noName { naming = true } }
    }

    private func shape(_ radius: CGFloat) -> RoundedRectangle { RoundedRectangle(cornerRadius: radius, style: .continuous) }
    private func save() { Task { await calendar.save() } }
    @ViewBuilder private func tooLong(_ over: Int) -> some View {
        if over > 0 {
            Text(GoalText.tooLong(over)).homeText(12, HomeTheme.error).fixedSize(horizontal: false, vertical: true).padding(.top, 6)
                .accessibilityIdentifier("calendar-too-long")
        }
    }
    @ViewBuilder private func hint(_ text: String, _ size: CGFloat, shown: Bool) -> some View {
        if shown { Text(text).homeText(size, HomeTheme.faint).lineLimit(1).allowsHitTesting(false).accessibilityHidden(true) }
    }

    private func fold(_ name: String, _ text: String, isOpen: Bool, id: String, toggle: @escaping () -> Void) -> some View {
        Button(action: toggle) {
            HStack(spacing: 8) {
                Text(name).homeText(13, HomeTheme.body)
                Spacer(minLength: 8)
                Text(text).homeText(13, .medium, HomeTheme.ink).monospacedDigit().lineLimit(1).minimumScaleFactor(0.9)
                HomeIcon(path: HomeIcons.chevron, size: 13, stroke: 1.8).foregroundStyle(HomeTheme.muted).rotationEffect(.degrees(isOpen ? -90 : 90))
            }
            .padding(.horizontal, 14).frame(height: 42).background(isOpen ? HomeTheme.well : .clear).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(name).accessibilityValue("\(text)\(isOpen ? ", ouvert" : "")").accessibilityIdentifier(id)
    }

    // MARK: When

    private var when: some View {
        VStack(alignment: .leading, spacing: 10) {
            field("Jour") {
                DatePicker("Jour", selection: Binding(get: { draft.wrappedValue.date }, set: { draft.wrappedValue.date = Calendar.current.startOfDay(for: $0) }),
                           in: calendar.now.date..., displayedComponents: .date)
            }
            HStack(spacing: 10) {
                field("De") { DatePicker("De", selection: time(\.start) { draft.wrappedValue.begin(at: $0) }, displayedComponents: .hourAndMinute) }
                field("À") { DatePicker("À", selection: time(\.end) { draft.wrappedValue.end = $0 == 0 ? CalendarLayout.dayMinutes : $0 }, displayedComponents: .hourAndMinute) }
            }
        }
        .padding(.horizontal, 14).padding(.top, 4).padding(.bottom, 14)
        .onChange(of: draft.wrappedValue.date) { _ in calendar.clearRefusal() }
        .onChange(of: draft.wrappedValue.start) { _ in calendar.clearRefusal() }
        .onChange(of: draft.wrappedValue.end) { _ in calendar.clearRefusal() }
    }
    /// Minutes of a day as the date a picker wants. The day is a plain one, so no hour is missing.
    private static let plainDay = Calendar.current.date(from: DateComponents(year: 2_024, month: 1, day: 10)) ?? Date(timeIntervalSinceReferenceDate: 0)
    private func time(_ path: KeyPath<CalendarDraft, Int>, _ set: @escaping (Int) -> Void) -> Binding<Date> {
        Binding(get: { Self.plainDay.addingTimeInterval(Double(draft.wrappedValue[keyPath: path] % CalendarLayout.dayMinutes) * 60) }, set: { date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            set((parts.hour ?? 0) * 60 + (parts.minute ?? 0))
        })
    }
    private func field<Content: View>(_ name: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(name).homeText(12, HomeTheme.soft).accessibilityHidden(true)
            content().labelsHidden().datePickerStyle(.stepperField).font(.system(size: 13))
                .padding(.horizontal, 8).frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
                .background(shape(6).fill(HomeTheme.well)).overlay(shape(6).strokeBorder(HomeTheme.border, lineWidth: 1))
        }
    }

    // MARK: Options

    private var options: String {
        let value = draft.wrappedValue
        return !value.instructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || value.reminder != .inherit ? "Choisies" : ""
    }
    private var reminder: CalendarReminder { .of(draft.wrappedValue, guided: calendar.isGuided(draft.wrappedValue.date)) }
    private var more: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Consigne").homeText(12, HomeTheme.soft).accessibilityHidden(true)
                TextField("", text: Binding(get: { draft.wrappedValue.instructions }, set: { draft.wrappedValue.instructions = $0 }),
                          axis: .vertical)
                    .textFieldStyle(.plain).homeText(13, HomeTheme.ink).lineLimit(1...4)
                    .overlay(alignment: .topLeading) { hint("Par quoi commencer", 13, shown: draft.wrappedValue.instructions.isEmpty) }
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .background(shape(6).fill(HomeTheme.well)).overlay(shape(6).strokeBorder(HomeTheme.border, lineWidth: 1))
                    .accessibilityLabel("Consigne")
                tooLong(draft.wrappedValue.noteOver)
            }
            VStack(alignment: .leading, spacing: 5) {
                Text("Rappel").homeText(12, HomeTheme.soft).accessibilityHidden(true)
                Picker("Rappel", selection: Binding(get: { reminder }, set: { $0.set(&draft.wrappedValue) })) {
                    ForEach(CalendarReminder.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .labelsHidden().pickerStyle(.menu).accessibilityIdentifier("calendar-reminder")
                if reminder != .none, calendar.remindersAreOff {
                    HStack(spacing: 10) {
                        Text("Les rappels sont éteints.").homeText(12, HomeTheme.soft)
                        Button("Les allumer") { calendar.turnOnReminders() }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("calendar-reminders-on")
                    }
                }
            }
        }
        .padding(.horizontal, 14).padding(.top, 4).padding(.bottom, 14)
    }
}
#endif
