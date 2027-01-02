#if os(macOS)
import SwiftUI

/// « Entraînement » (T-portage C5): the workout of the day, the week, every workout written.
@MainActor struct TrainingPage: View {
    var links: TrainingLinks
    let live: TrainingLive
    @ObservedObject var store: TrainingStore
    @ObservedObject private var habits = HabitsCenter.current
    @ObservedObject private var goals = GoalsCenter.current
    /// The gallery only: the day chosen first.
    static var startDay: Int?
    @State private var chosen = TrainingPage.startDay
    @State private var editing: Editing?
    /// « Démarrer » in the sheet: the workout starts once the sheet is gone.
    @State private var starting: Workout?

    struct Editing: Identifiable { let id = UUID(); let workout: Workout? }

    init(links: TrainingLinks? = nil, live: TrainingLive? = nil) {
        let live = live ?? .shared
        (self.links, self.live) = (links ?? .shared, live)
        _store = ObservedObject(wrappedValue: live.store)
    }

    var body: some View {
        GeometryReader { area in
            ScrollView { content(width: area.size.width, now: GoalongToday.now) }
        }
        .background(HomeTheme.canvas)
        .accessibilityIdentifier("training-page")
        .onAppearWhenShown { store.reload() }
        .onReceiveWhileShown(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in
            chosen = nil; store.reload()
        }
        .overlay(alignment: .bottom) { PageUndoBar(undo: $store.undo) }
        .sheet(item: $editing, onDismiss: { if let next = starting { starting = nil; live.start(next) } }) { item in
            WorkoutEditorSheet(workout: item.workout, store: store, onStart: { starting = $0; editing = nil; chosen = nil }) { editing = nil; chosen = nil }.goalongControls()
        }
    }

    private func content(width: CGFloat, now: Date) -> some View {
        let layout = HomeLayout(width: width), column = max(0, min(HomeLayout.column, width - 2 * layout.margin))
        let day = chosen.flatMap { store.workout(weekday: $0) == nil ? nil : $0 } ?? store.firstDay(now: now)
        return VStack(alignment: .leading, spacing: 28) {
            VStack(alignment: .leading, spacing: 20) {
                Text(GoalongPageName.of(.training)).homeText(26, .medium, tracking: -0.6, HomeTheme.ink)
                    .frame(height: HomeLayout.titleHeight).accessibilityAddTraits(.isHeader)
                if let notice = store.notice {
                    BlocageNoticeCard(notice: .init(id: "training-notice", text: notice, onClose: { store.notice = nil }))
                }
                if store.isBlank { blank } else if let shown = day.flatMap({ store.workout(weekday: $0) }) ?? store.book.workouts.first {
                    hero(shown, day: day, now: now)
                }
            }
            if store.hasPlan { week(selected: day, columns: column < 760 ? 4 : 7, now: now) }
            if !store.isBlank { workouts }
        }
        .frame(width: column, alignment: .leading)
        .padding(.top, layout.top).padding(.bottom, 56).frame(maxWidth: .infinity)
    }

    private var blank: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Écris ta première séance").homeText(22, .semibold, tracking: -0.5, HomeTheme.strong).accessibilityAddTraits(.isHeader)
            Text("Avec tes mots : « Footing 5 km », ou « Squats 4 × 10, 90 s de repos ». Goalong en fait des étapes avec un minuteur.")
                .homeText(13, HomeTheme.soft).lineSpacing(4).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 508, alignment: .leading).padding(.top, 8)
            Button("Nouvelle séance") { editing = .init(workout: nil) }.buttonStyle(HomeMainButtonStyle()).padding(.top, 20).accessibilityIdentifier("training-first")
        }
        .padding(.horizontal, 28).padding(.top, 34).padding(.bottom, 28).frame(maxWidth: .infinity, alignment: .leading).homeCard(shadow: true)
    }

    // MARK: The workout shown

    private func hero(_ workout: Workout, day: Int?, now: Date) -> some View {
        let today = TrainingStore.weekday(now), state = day.map { store.state(weekday: $0, now: now) } ?? .none
        let when = day.map { $0 == today ? "Aujourd’hui" : TrainingText.longDays[$0 - 1] } ?? "Séance"
        let line: [String?] = [when, workout.measure, state == .done ? "Fait" : nil]
        let served = WorkoutGoal.shown(chosen: store.chosenGoals(workout.id), habit: habits.goals(ofHabit: workout.name), rules: goals.rules)
        return VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .top, spacing: 24) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(line.compactMap { $0 }.joined(separator: " · ")).homeText(12, .medium, HomeTheme.muted)
                    Text(workout.name).homeText(22, .semibold, tracking: -0.5, HomeTheme.strong).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                    if !served.isEmpty {
                        BlockingFlow(spacing: 6) {
                            ForEach(served) { goal in
                                GoalTag(name: goal.name, side: goal.side, open: links.openGoal.map { open in { open(goal.id) } }).accessibilityIdentifier("training-goal")
                            }
                        }.padding(.top, 2)
                    }
                }
                Spacer(minLength: 0)
                HStack(spacing: 8) { actions(workout, day: day, isToday: day == today, done: state == .done, now: now) }
            }
            WorkoutBar(segments: workout.segments)
            steps(workout)
        }
        .padding(.horizontal, 24).padding(.top, 24).padding(.bottom, 16).homeCard(shadow: true).accessibilityElement(children: .contain).accessibilityIdentifier("training-hero")
    }

    @ViewBuilder private func actions(_ workout: Workout, day: Int?, isToday: Bool, done: Bool, now: Date) -> some View {
        if done {
            Button("Recommencer") { live.start(workout) }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("training-again")
            if let open = links.openResult, let day,
               let date = Calendar.current.date(byAdding: .day, value: day - TrainingStore.weekday(now), to: now) {
                Button("Voir le résultat →") { open(date) }.buttonStyle(HomeSecondaryButtonStyle(tall: true))
            }
        } else {
            Button("Modifier") { editing = .init(workout: workout) }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("training-edit")
            if isToday || !store.hasPlan {
                Button("Démarrer") { live.start(workout) }.buttonStyle(HomeMainButtonStyle()).accessibilityIdentifier("training-start")
            } else {
                Button("Démarrer") { live.start(workout) }.buttonStyle(HomeSecondaryButtonStyle(tall: true)).accessibilityIdentifier("training-start")
            }
        }
    }

    private func steps(_ workout: Workout) -> some View {
        let rests = workout.steps.contains { $0.restSeconds > 0 }
        return VStack(spacing: 0) {
            ForEach(Array(workout.steps.enumerated()), id: \.element.id) { index, step in
                if index > 0 { HomeLine() }
                HStack(spacing: 16) {
                    Text(step.name).homeText(13, HomeTheme.ink).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                    Text(TrainingText.sets(step)).homeText(13, HomeTheme.muted).monospacedDigit().lineLimit(1).fixedSize().frame(minWidth: 120, alignment: .trailing)
                    if rests {
                        Text(step.restSeconds > 0 ? "Repos \(TrainingText.clock(step.restSeconds))" : "").homeText(13, HomeTheme.muted).monospacedDigit()
                            .frame(width: 110, alignment: .trailing)
                    }
                }
                .frame(height: 34).accessibilityElement(children: .combine)
            }
        }
    }

    // MARK: The week

    private func week(selected: Int?, columns: Int, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            heading("Cette semaine")
            VStack(spacing: 8) {
                ForEach(Array(stride(from: 1, through: 7, by: columns)), id: \.self) { first in
                    HStack(spacing: 8) {
                        ForEach(first..<first + columns, id: \.self) { day in
                            if day <= 7 { tile(day, selected: day == selected, now: now) } else { Color.clear.frame(maxWidth: .infinity) }
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityElement(children: .contain).accessibilityLabel("Cette semaine")
    }

    @ViewBuilder private func tile(_ day: Int, selected: Bool, now: Date) -> some View {
        let isToday = day == TrainingStore.weekday(now), shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        if let workout = store.workout(weekday: day), !store.wasNotPlanned(weekday: day, now: now) {
            let state = store.state(weekday: day, now: now)
            let said: String? = state == .done ? "fait" : state == .missed ? "manqué" : nil
            let spoken: [String?] = [TrainingText.longDays[day - 1], isToday ? "aujourd’hui" : nil, workout.name, workout.measure, said]
            Button { chosen = day } label: {
                tileText(day, isToday: isToday, state: state) {
                    Text(workout.name).homeText(12, HomeTheme.ink).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    if let measure = workout.measure { Text(measure).homeText(12, HomeTheme.muted) }
                }
            }
            .buttonStyle(TrainingTileStyle(selected: selected))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken.compactMap { $0 }.joined(separator: ", "))
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton).accessibilityAction { chosen = day }
            .accessibilityIdentifier("training-day-\(day)")
        } else {
            tileText(day, isToday: isToday, state: .none) {
                Text(store.workout(weekday: day) == nil ? "Repos" : "–").homeText(12, HomeTheme.faint)
                    .accessibilityLabel(store.workout(weekday: day) == nil ? "Repos" : "Rien de prévu")
            }
                .overlay(shape.strokeBorder(HomeTheme.hairline, lineWidth: 1)).accessibilityElement(children: .combine)
        }
    }

    private func tileText<Below: View>(_ day: Int, isToday: Bool, state: TrainingStore.DayState, @ViewBuilder _ below: () -> Below) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            // « mer. » and « Manqué » both fit in the narrowest window (900).
            HStack(spacing: 0) {
                Text(TrainingText.shortDays[day - 1]).homeText(12, isToday ? .semibold : .regular, isToday ? HomeTheme.strong : HomeTheme.muted).lineLimit(1).fixedSize()
                Spacer(minLength: 4)
                switch state {
                case .done:
                    HomeIcon(path: HomeIcons.check, size: 10, stroke: 3).foregroundStyle(HomeTheme.onHealth).frame(width: 16, height: 16).background(Circle().fill(HomeTheme.health))
                case .missed: Text("Manqué").homeText(12, HomeTheme.muted).lineLimit(1).fixedSize()
                case .none: EmptyView()
                }
            }
            .frame(height: 16)
            below()
        }
        .padding(12).frame(maxWidth: .infinity, minHeight: 84, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: Every workout

    private var workouts: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                heading("Mes séances")
                Spacer(minLength: 0)
                if let open = links.openPast { Button("Séances passées →", action: open).buttonStyle(HomeLinkButtonStyle()) }
                Button("+ Nouvelle séance") { editing = .init(workout: nil) }.buttonStyle(HomeLinkButtonStyle()).accessibilityLabel("Nouvelle séance")
                    .accessibilityIdentifier("training-new")
            }
            .frame(height: 27)
            VStack(spacing: 0) {
                ForEach(Array(store.book.workouts.enumerated()), id: \.element.id) { index, workout in
                    if index > 0 { HomeLine() }
                    HStack(spacing: 0) {
                        Button { editing = .init(workout: workout) } label: {
                            HStack(spacing: 20) {
                                Text(workout.name).homeText(13, .medium, HomeTheme.ink).lineLimit(1)
                                Spacer(minLength: 0)
                                if let measure = workout.measure { Text(measure).homeText(12, HomeTheme.muted).lineLimit(1).fixedSize() }
                            }
                            .padding(.leading, 24).padding(.trailing, 16).frame(height: 44)
                        }
                        .buttonStyle(HomeRowButtonStyle(radius: 0)).accessibilityHint("Modifier la séance").accessibilityIdentifier("training-row")
                        Button("Démarrer") { live.start(workout) }.buttonStyle(HomeLinkButtonStyle()).fixedSize().padding(.trailing, 16)
                            .accessibilityLabel("Démarrer « \(workout.name) »").accessibilityIdentifier("training-row-start")
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: HomeTheme.cardRadius, style: .continuous)).homeCard(shadow: true)
        }
    }

    private func heading(_ text: String) -> some View { Text(text).homeText(14, .semibold, HomeTheme.ink).accessibilityAddTraits(.isHeader) }
}

private struct TrainingTileStyle: ButtonStyle {
    let selected: Bool
    func makeBody(configuration: Configuration) -> some View { Tile(selected: selected, label: configuration.label) }
    private struct Tile<Label: View>: View {
        let selected: Bool
        let label: Label
        @State private var hovered = false
        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
            label.background(shape.fill(HomeTheme.card))
                .overlay(shape.strokeBorder(selected ? HomeTheme.ink : hovered ? HomeTheme.lineStrong : HomeTheme.border, lineWidth: 1))
                .contentShape(shape).onHover { hovered = $0 }
        }
    }
}

/// The menu entry « Entraînement »: a blue dot while today's workout is not done.
@MainActor struct TrainingMenuMark: ViewModifier {
    let section: DashboardSection
    let compact: Bool

    @ViewBuilder func body(content: Content) -> some View {
        if section == .training { content.modifier(TrainingDueMark(compact: compact)) } else { content }
    }
}

/// Apart, so the other entries of the menu do not follow the workouts.
@MainActor private struct TrainingDueMark: ViewModifier {
    let compact: Bool
    @ObservedObject private var store = TrainingStore.shared
    @State private var day = 0

    init(compact: Bool) { self.compact = compact }

    func body(content: Content) -> some View {
        let _ = day // read, so the mark is drawn again at midnight
        let due = store.due(now: GoalongToday.now)
        return content
            .overlay(alignment: compact ? .topTrailing : .trailing) {
                if due != nil { Circle().fill(HomeTheme.health).frame(width: 7, height: 7).padding(compact ? 7 : 12).allowsHitTesting(false).accessibilityHidden(true) }
            }
            .help(due.map { "À faire aujourd’hui : \($0.name)" } ?? DashboardSection.training.homeMenuTooltip)
            .accessibilityValue(due.map { "À faire aujourd’hui : \($0.name)" } ?? "")
            .onAppearWhenShown { store.reload() }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in day += 1 }
    }
}
#endif
