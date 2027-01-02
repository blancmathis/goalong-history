#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// « Calendrier » of the new interface: a day, seven days from today, or a month. The blocks are those of the day plans;
/// the events of macOS are shown beside them and never changed.
struct CalendarPage: View {
    let model: DashboardViewModel
    var links = CalendarLinks()
    @ObservedObject private var runtimeStore: DashboardRuntimeState
    @ObservedObject private var navigationStore: DashboardNavigation
    @ObservedObject private var goals = GoalsCenter.current
    @ObservedObject private var training = TrainingStore.shared
    @StateObject private var calendar = CalendarModel()
    @State private var showsPlan = false
    @State private var shift: CGFloat = 0
    @State private var veil = 1.0
    @FocusState private var focus: String?
    @Environment(\.goalongReduceMotion) private var reduceMotion
    private let refreshTimer = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    init(model: DashboardViewModel, links: CalendarLinks = CalendarLinks()) {
        self.model = model
        self.links = links
        _runtimeStore = ObservedObject(wrappedValue: model.runtimeStore)
        _navigationStore = ObservedObject(wrappedValue: model.navigationStore)
    }

    private struct Request: Equatable { let span: CalendarSpan; let start: Date; let revision: Int; let visible: Bool }
    private var request: Request {
        Request(span: calendar.span, start: calendar.start, revision: calendar.revision, visible: runtimeStore.dashboardIsVisible)
    }

    var body: some View {
        GeometryReader { area in
            ScrollView { content(HomeLayout(width: area.size.width)) }
                .overlayPreferenceValue(CalendarAnchors.self) { anchors in
                    CalendarPopoverLayer(calendar: calendar, anchors: anchors, links: links, onPlan: { showsPlan = true }, onJournal: journal)
                }
        }
        .environment(\.calendarSides, CalendarSides(goals: goals.rules, workouts: training.book.workouts.map(\.name)))
        .background(HomeTheme.canvas)
        .overlay(alignment: .bottom) {
            if let done = calendar.done {
                PageDoneBar(text: done.text, identifier: "calendar-undo", onUndo: done.undoes ? { calendar.undo() } : nil)
                    .onHover { calendar.holdsDone = $0 }.accessibilityIdentifier("calendar-done")
            }
        }
        .sheet(isPresented: $showsPlan, onDismiss: calendar.refresh) { plan }
        .taskWhenShown(id: request) {
            guard request.visible else { return }
            await calendar.load()
            if !Task.isCancelled {
                GoalongSwitchTiming.end(DashboardSection.calendar.rawValue, stage: "data", last: true)
                calendar.addWanted()
            }
        }
        .onChange(of: calendar.span) { _ in slide(1) }
        .onChange(of: calendar.start) { [start = calendar.start] next in slide(next > start ? 1 : -1) }
        .onChange(of: calendar.panel) { [panel = calendar.panel] next in giveBack(panel, next) }
        .onChange(of: calendar.done) { done in if let done { say(done.text) } }
        .onReceive(NotificationCenter.default.publisher(for: .goalongRefreshPageRequested)) { _ in
            if navigationStore.selectedSection == .calendar { calendar.refresh() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .goalongGlobalPauseDidChange)) { _ in calendar.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: .goalongRecordingChoicesDidChange)) { _ in calendar.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if runtimeStore.dashboardIsVisible { calendar.refresh() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: DispatchQueue.main)) { _ in calendar.tick() }
        .onReceiveWhileShown(refreshTimer) { _ in if runtimeStore.dashboardIsVisible, calendar.drag == nil, calendar.sketch == nil { calendar.tick() } }
        .onDisappear { calendar.close(); calendar.cancelDrag(); calendar.drop(); showsPlan = false }
        .focusHold(from: model)
    }

    // MARK: Page

    private func content(_ layout: HomeLayout) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            header(layout)
            otto
            notices
            Group {
                if let days = calendar.days {
                    switch calendar.span {
                    // The day has the same hours as the week, in one column: its free part is drawn on the same way.
                    case .day, .week: CalendarWeek(calendar: calendar, days: days, focus: $focus, onDay: calendar.showDay)
                    case .month: CalendarMonth(calendar: calendar, days: days, month: calendar.start, focus: $focus)
                    }
                } else { Color.clear.frame(height: 640).homeCard(shadow: true).accessibilityLabel("Lecture du calendrier") }
            }
            .offset(x: shift).opacity(veil)
            if calendar.span == .day, let day = calendar.days?.first {
                if day.key < calendar.now.key {
                    Button("Voir ce jour dans le Journal →") { journal(day.date) }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("calendar-journal")
                }
                let deadlines = CalendarDeadline.make(goals.rules, from: HabitDay(day.date))
                if !deadlines.isEmpty { CalendarDeadlinesCard(values: deadlines, onOpen: links.openGoal) }
            }
            if !calendar.waiting.isEmpty { CalendarWaitingCard(calendar: calendar, isNarrow: layout.isNarrow) { showsPlan = true } }
        }
        .frame(maxWidth: 1_024)
        .padding(.horizontal, layout.margin).padding(.top, layout.isNarrow ? 24 : 32).padding(.bottom, layout.isNarrow ? 36 : 48)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private func header(_ layout: HomeLayout) -> some View {
        let picker = CalendarSpanPicker(span: calendar.span, onSelect: calendar.show)
        let add = Group {
            if !ottoAdds {
                Button("+ Ajouter") { calendar.add() }.buttonStyle(HomeSecondaryButtonStyle())
                    .keyboardShortcut("n", modifiers: [.command, .shift]).help("Prévoir quelque chose (⇧⌘N)")
                    .calendarAnchor(true, CalendarAnchors.add).accessibilityLabel("Ajouter").accessibilityIdentifier("calendar-add")
            }
        }
        let typical = Group { if calendar.hasTypical || calendar.showsTypical { CalendarTypicalSwitch(calendar: calendar) } }
        let twoLines = VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) { title; Spacer(minLength: 0); typical; picker }.frame(height: HomeLayout.titleHeight)
            HStack(spacing: 12) { dates; Spacer(minLength: 0); add }.frame(height: 30)
        }
        if layout.isNarrow { twoLines } else {
            // The longest dates (« 28 décembre – 3 janvier 2027 ») leave no place for the switch: two lines then.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { title; dates; Spacer(minLength: 8); typical.padding(.trailing, 4); add; picker }.frame(height: HomeLayout.titleHeight)
                twoLines
            }
        }
    }
    private var title: some View {
        Text("Calendrier").homeText(26, .medium, tracking: -0.6, HomeTheme.ink).lineLimit(1).fixedSize().accessibilityAddTraits(.isHeader)
    }
    private var dates: some View {
        let range = CalendarText.range(calendar.span, start: calendar.start, today: calendar.now.date)
        return HStack(spacing: 3) {
            CalendarArrow(path: HomeIcons.chevronLeft, label: "Plus tôt") { calendar.step(-1) }.accessibilityIdentifier("calendar-earlier")
            CalendarArrow(path: HomeIcons.chevron, label: "Plus tard") { calendar.step(1) }.accessibilityIdentifier("calendar-later")
            Text(range).homeText(14, .medium, HomeTheme.ink).monospacedDigit().lineLimit(1).fixedSize().padding(.leading, 6)
                .accessibilityAddTraits(.isHeader)
            if !calendar.isAtStart {
                Button("Aujourd’hui", action: calendar.showToday).buttonStyle(HomeSecondaryButtonStyle()).padding(.leading, 10)
                    .accessibilityIdentifier("calendar-today")
            }
        }
    }

    /// The big message of the first day has its own button: « + Ajouter » waits.
    private var ottoAdds: Bool { calendar.agenda != .denied && calendar.span != .day && calendar.opensEmpty && calendar.isAtStart }

    /// One line at most: what stops the page, else the first day.
    @ViewBuilder private var otto: some View {
        if calendar.agenda == .denied {
            CalendarOttoLine(title: "macOS ne laisse pas Goalong lire tes agendas.", text: "Autorise-le une fois, et tes rendez-vous arrivent ici.",
                             action: "Ouvrir Réglages Système…") { GoalongCalendarSettings.open() }
        } else if ottoAdds {
            CalendarOttoLine(title: !calendar.isEmpty ? "C’est posé." : calendar.hasTypical ? "Rien de prévu en plus de ta journée type." : "Tes journées sont libres pour l’instant.",
                             text: !calendar.isEmpty ? "Un clic pour le changer. Glisse-le pour le déplacer."
                                : "Un rendez-vous, une chose à faire : ajoute-les ici, à l’heure que tu veux.",
                             action: "Ajouter un créneau", adds: true) { calendar.add() }
        }
    }
    @ViewBuilder private var notices: some View {
        if calendar.agenda == .failed {
            JournalNotice(title: "Tes agendas ne se lisent pas", text: "Tes blocs restent là. Rien n’est perdu.", action: "Réessayer") { calendar.refresh() }
        }
        if let day = calendar.unreadableDays.first {
            let others = calendar.unreadableDays.count - 1
            JournalNotice(title: "Le plan du \(CalendarText.shortDay(day.date))\(others > 0 ? " et de \(FrenchCount.count(others, "autre jour", "autres jours"))" : "") ne se lit pas",
                          text: "Goalong n’y écrit rien pour ne rien perdre.", action: "Réessayer") { calendar.refresh() }
        }
    }

    private func journal(_ date: Date) {
        model.selectDay(date)
        model.selectSection(.history)
    }

    private var plan: some View {
        CalendarTodaySheet(links: links, onJournal: { showsPlan = false; journal($0) },
                           onSettings: { showsPlan = false; model.openWorkFold(.plan) }, onClose: { showsPlan = false })
            .goalongControls()
    }

    // MARK: Popover

    /// At the right of its block, else at its left, else under it; 12 pt from the edges.
    static func place(_ rect: CGRect, in size: CGSize, height: CGFloat, under: Bool) -> CGPoint {
        let width = CalendarPopover.width, edge: CGFloat = 12
        let lowest = max(edge, size.height - height - edge)
        if !under {
            if rect.maxX + 8 + width <= size.width - edge { return CGPoint(x: rect.maxX + 8, y: min(max(edge, rect.minY), lowest)) }
            if rect.minX - 8 - width >= edge { return CGPoint(x: rect.minX - 8 - width, y: min(max(edge, rect.minY), lowest)) }
        }
        let x = under ? rect.maxX - width : rect.minX + min(140, max(0, rect.width - width))
        return CGPoint(x: min(max(edge, x), max(edge, size.width - width - edge)), y: min(max(edge, rect.maxY + 8), lowest))
    }

    // MARK: Moves

    /// The new days come from the side they are on, once; nothing moves with Reduce Motion.
    private func slide(_ side: CGFloat) {
        guard !reduceMotion, runtimeStore.dashboardIsVisible else { return }
        shift = 14 * side; veil = 0.6
        DispatchQueue.main.async { withAnimation(.timingCurve(0.22, 0.68, 0.32, 1, duration: 0.2)) { shift = 0; veil = 1 } }
    }
    /// The keyboard goes back to the block whose window closed.
    private func giveBack(_ old: CalendarModel.Panel?, _ next: CalendarModel.Panel?) {
        if next == nil, case .detail(let id) = old { focus = id }
    }
    private func say(_ text: String) {
        guard let window = NSApplication.shared.keyWindow else { return }
        NSAccessibility.post(element: window, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }
}

/// The small window of the page and of « Ta journée », beside what it is about.
struct CalendarPopoverLayer: View {
    @ObservedObject var calendar: CalendarModel
    let anchors: [String: Anchor<CGRect>]
    let links: CalendarLinks
    let onPlan: (() -> Void)?
    let onJournal: (Date) -> Void
    @State private var height: CGFloat = 200
    var body: some View {
        if calendar.panel != nil, let anchor = anchors[CalendarAnchors.open] ?? anchors[CalendarAnchors.add] {
            GeometryReader { area in
                let place = CalendarPage.place(area[anchor], in: area.size, height: height, under: anchors[CalendarAnchors.open] == nil)
                ZStack(alignment: .topLeading) {
                    Color.clear.contentShape(Rectangle()).onTapGesture { calendar.close() }.accessibilityHidden(true)
                    Button("") { calendar.close() }.keyboardShortcut(.cancelAction).buttonStyle(.plain)
                        .frame(width: 0, height: 0).opacity(0).accessibilityHidden(true)
                    CalendarPopover(calendar: calendar, links: links, onPlan: onPlan, onJournal: onJournal)
                        .background(GeometryReader { box in Color.clear.preference(key: CalendarPopoverHeight.self, value: box.size.height) })
                        .offset(x: place.x, y: place.y)
                }
                .onPreferenceChange(CalendarPopoverHeight.self) { if $0 > 0, abs($0 - height) > 0.5 { height = $0 } }
            }
        }
    }
}

private struct CalendarPopoverHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}
#endif
