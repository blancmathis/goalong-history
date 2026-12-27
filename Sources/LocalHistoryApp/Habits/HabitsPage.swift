#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// « Habitudes »: what the person wants to do again and again, today and over the week.
struct HabitsPage: View {
    let model: DashboardViewModel
    @ObservedObject private var runtimeStore: DashboardRuntimeState
    @ObservedObject private var navigationStore: DashboardNavigation
    @ObservedObject private var center: HabitsCenter
    @ObservedObject private var work = GoalongWorkStore.shared
    @State private var adding = false
    @State private var sentence = ""
    @State private var editing: HabitDraft?
    private let timer = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    #if DEBUG
    /// Test gallery only: the field of « + Nouvelle habitude » open.
    static var galleryAdding = false
    #endif

    init(model: DashboardViewModel) {
        self.model = model
        _runtimeStore = ObservedObject(wrappedValue: model.runtimeStore)
        _navigationStore = ObservedObject(wrappedValue: model.navigationStore)
        _center = ObservedObject(wrappedValue: HabitsCenter.current)
        #if DEBUG
        _adding = State(initialValue: Self.galleryAdding)
        #endif
    }

    var body: some View {
        GeometryReader { area in
            let narrow = area.size.width <= 840, margin: CGFloat = narrow ? 24 : 48
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header
                    if let notice = center.notice { PageNotice(text: notice) }
                    if !center.isReadOnly {
                        if adding || center.habits.isEmpty { field }
                        if center.habits.isEmpty {
                            Text("Tes habitudes s’affichent ici. Écris la première ci-dessus, avec tes mots.")
                                .homeText(13, HomeTheme.soft).frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 24).padding(.vertical, 22).homeCard()
                                .accessibilityIdentifier("habits-empty")
                        } else { list(narrow: narrow) }
                    }
                }
                .frame(maxWidth: 1_024)
                .padding(.horizontal, margin).padding(.top, narrow ? 24 : 32).padding(.bottom, narrow ? 36 : 48)
                .frame(maxWidth: .infinity)
            }
        }
        .background(HomeTheme.canvas)
        .overlay(alignment: .bottom) { PageUndoBar(undo: $center.undo) }
        .sheet(item: $editing) { draft in
            HabitEditor(draft: draft, center: center) { editing = nil }.goalongControls()
        }
        // The goals tell the habits their names and their sides: read even when the window reopens here.
        .onAppearWhenShown { _ = GoalsCenter.current; center.refresh() }
        .onReceiveWhileShown(timer) { _ in if runtimeStore.dashboardIsVisible { center.refresh() } }
        .onChange(of: work.verdicts) { _ in center.refresh() }
        .onChange(of: runtimeStore.dashboardIsVisible) { if $0 { center.refresh() } }
        .onReceive(NotificationCenter.default.publisher(for: .goalongRefreshPageRequested)) { _ in
            if navigationStore.selectedSection == .habits { center.refresh(force: true) }
        }
        .onDisappear { editing = nil }
        .accessibilityIdentifier("habits-page")
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            Text("Habitudes").homeText(26, .medium, tracking: -0.6, HomeTheme.ink).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if !center.habits.isEmpty, !center.isReadOnly {
                Button { adding.toggle(); sentence = "" } label: {
                    HStack(spacing: 7) {
                        HomeIcon(path: adding ? HomeIcons.close : HomeIcons.plus, size: 12, stroke: 2.2)
                        Text(adding ? "Fermer" : "Nouvelle habitude")
                    }
                }
                .buttonStyle(HomeSecondaryButtonStyle(tall: true)).accessibilityIdentifier("habits-new")
            }
        }.frame(height: 34)
    }

    private var field: some View {
        PageSentenceField(lead: "Chaque semaine, je", placeholder: "écris une habitude avec tes mots…", button: "Ajouter une habitude",
                          text: $sentence, limit: Habit.nameLimit, id: "habits-add", takesFocus: !center.habits.isEmpty) {
            let name = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
            editing = HabitDraft(new: name.prefix(1).uppercased() + name.dropFirst()) {
                sentence = ""; adding = false
            }
        }
        .padding(.horizontal, 24).padding(.vertical, 20).homeCard(shadow: true)
    }

    // MARK: The list

    private func list(narrow: Bool) -> some View {
        let rules = center.rules, digest = center.digest, advice = rules.advice
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Group {
                    if digest.due == 0 { Text("Rien de prévu aujourd’hui") } else {
                        Text("\(digest.done) sur \(digest.due) \(FrenchCountWords.done(digest.done)) aujourd’hui")
                    }
                }
                .homeText(17, .semibold, tracking: -0.2, HomeTheme.ink).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Text("Cette semaine").homeText(12, HomeTheme.muted)
            }.frame(height: 24).padding(.bottom, 10)
            ForEach(Array(center.habits.enumerated()), id: \.element.id) { index, habit in
                if index > 0 { HomeLine() }
                HabitRow(habit: habit, center: center, narrow: narrow, note: center.goalNote(habit), onOpen: { editing = HabitDraft(habit) },
                         onClassify: { model.openSettingsPane(.work) })
                if let advice, advice.habit.id == habit.id { adviceRow(advice.habit, advice.minutes) }
            }
        }
        .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .leading).homeCard(shadow: true)
        .accessibilityElement(children: .contain).accessibilityIdentifier("habits-list")
    }

    private func adviceRow(_ habit: Habit, _ minutes: Int) -> some View {
        let time = HabitText.minutes(Double(minutes))
        return HStack(spacing: 12) {
            HomeOtto(width: 28).foregroundStyle(HomeTheme.ink)
            Text("Tu atteins \(time) la plupart des jours. On part de là ?").homeText(13, HomeTheme.body)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button("Fixer à \(time)") { center.lower(habit.id, to: minutes) }.buttonStyle(HomeSecondaryButtonStyle())
                .accessibilityIdentifier("habit-advice-accept")
            Button { center.refuseAdvice(habit.id) } label: { HomeIcon(path: HomeIcons.close, size: 12, stroke: 2) }
                .buttonStyle(HomeIconButtonStyle()).help("Pas maintenant").accessibilityLabel("Pas maintenant")
                .accessibilityIdentifier("habit-advice-refuse")
        }
        .padding(.leading, 38).padding(.bottom, 14).accessibilityElement(children: .contain)
    }
}

enum FrenchCountWords {
    /// « 1 sur 7 faite », « 2 sur 7 faites ».
    static func done(_ count: Int) -> String { FrenchCount.word(count, "faite", "faites") }
}

extension HabitsCenter {
    func tone(_ habit: Habit) -> Color { (isHealth(habit) ? GoalSide.health : .time).tone }
    /// « pour « Lancer la v2 » »: the goals it serves.
    func goalNote(_ habit: Habit) -> String? {
        let names = goalChoices.filter { habit.goalIDs.contains($0.id) }.map { "« \($0.name) »" }
        return names.isEmpty ? nil : "pour \(names.joined(separator: ", "))"
    }
}
#endif
