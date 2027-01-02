#if os(macOS)
import SwiftUI

/// « La seule chose à finir · Envoyer le devis »: the answer of the morning, in view all day.
struct HomeOnlyLine: View {
    let text: String
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("La seule chose à finir").homeText(12, HomeTheme.soft).lineLimit(1).fixedSize()
            Text(text).homeText(13, .medium, HomeTheme.ink).lineLimit(2).truncationMode(.tail).fixedSize(horizontal: false, vertical: true).help(text)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 12).accessibilityElement(children: .combine).accessibilityIdentifier("home-only")
    }
}

/// The day: what is on now and its one button, what is blocked, the other slots, tomorrow.
struct HomeTodayCard: View {
    let today: HomeToday?
    let tomorrow: HomeTomorrow?
    let blocks: [HomeBlock]
    let refusal: String?
    let onAction: (HomeToday.Now.Action) -> Void
    let onFinish: (UUID) -> Void
    let onReplan: () -> Void
    let onPlan: () -> Void
    let onTomorrow: () -> Void
    let onBlocks: () -> Void
    /// What the running session allows besides its stop.
    var controls: FocusSessionControls?
    var sessionAnswer: String?
    var onPause: () -> Void = {}
    var onResume: () -> Void = {}
    var onExtend: () -> Void = {}
    /// « Revenir à la séance »: the page where it runs.
    var onReturn: () -> Void = {}
    /// « Se concentrer » without a slot, « Faire autre chose » on the one of now.
    var onFocus: (HomeFocusSheet.Reason) -> Void = { _ in }
    /// « + Note pour ce soir ». Nil: the card has no place for it.
    var notes: QuickNotes?
    /// The habits of today, when they have no card of their own.
    var pills: HomeHabitPills?
    /// « Questions du matin · 3 questions → ».
    var moment: HomeMomentLine?
    /// What the person answered this morning: « la seule chose à finir ».
    var only: String?
    /// Nothing measured and nothing planned: « Se concentrer » is the one main button.
    var isFirstDay = false
    /// The recording is suspended: no session starts, as in the menu bar, and why.
    var suspended: String?
    /// Nil: the banner above the page resumes.
    var onResumeRecording: (() -> Void)?

    /// The answer of the morning. Nil: not answered, or skipped.
    static func only(_ book: CheckinBook, _ day: HabitDay) -> String? { book.record(.morning, day)?.answers["one"]?.words }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Text("Aujourd’hui").homeText(14, .semibold, tracking: -0.1, HomeTheme.ink).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if today?.canReplan == true {
                    Button(action: onReplan) {
                        HStack(spacing: 7) { HomeIcon(path: HomeIcons.replan, size: 13, stroke: 2); Text("Replanifier") }
                    }
                    .buttonStyle(HomeSecondaryButtonStyle()).help("Replace les créneaux qui restent dans le temps qui reste")
                    .accessibilityIdentifier("home-replan")
                }
            }.frame(height: 29)
            if let now = today?.now { nowBlock(now) } else { quiet }
            if let only { HomeLine(); HomeOnlyLine(text: only) }
            if let moment, !moment.closes { HomeLine(); moment }
            if let today {
                ForEach(today.slots) { slot in HomeLine(); row(slot) }
                if !today.unplaced.isEmpty { HomeLine(); unplacedRow(today.unplaced) }
            }
            let adds = today.map { !$0.isEmpty && !$0.sessionRuns } == true
            if adds || notes != nil {
                HomeLine()
                HStack(spacing: 18) {
                    if adds {
                        addButton
                        if today?.now == nil {
                            Button { onFocus(.start) } label: {
                                HStack(spacing: 6) { HomeIcon(path: HomeIcons.play, size: 11, stroke: 2.2); Text("Se concentrer") }
                            }
                            .buttonStyle(HomeLinkButtonStyle()).disabled(suspended != nil).accessibilityIdentifier("home-focus")
                        }
                    }
                    if let notes { HomeNoteBar(notes: notes) }
                }
                .padding(.vertical, 4).frame(minHeight: 43)
                if adds, today?.now == nil { suspendedLine.padding(.bottom, 10) }
            }
            if let moment, moment.closes { HomeLine(); moment }
            if let pills { HomeLine(); pills }
            if let tomorrow { HomeLine(); tomorrowRow(tomorrow) }
        }
        .padding(.horizontal, 24).padding(.top, 16).padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .leading).homeCard()
        .accessibilityElement(children: .contain).accessibilityIdentifier("home-today")
    }

    private var addButton: some View {
        Button(action: onPlan) {
            HStack(spacing: 6) { HomeIcon(path: HomeIcons.plus, size: 11, stroke: 2.2); Text("Ajouter un créneau") }
        }
        .buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("home-add-slot")
    }

    private var emptyAdd: some View {
        Button(action: onPlan) {
            HStack(spacing: 7) { HomeIcon(path: HomeIcons.plus, size: 12, stroke: 2.2); Text("Ajouter un créneau") }
        }
        .accessibilityIdentifier("home-add-slot")
    }
    private var emptyFocus: some View {
        Button { onFocus(.start) } label: {
            HStack(spacing: 7) { HomeIcon(path: HomeIcons.play, size: 12, stroke: 2); Text("Se concentrer") }
        }
        .disabled(suspended != nil).accessibilityIdentifier("home-focus")
    }
    /// The words of the menu bar, under the grey button.
    @ViewBuilder private var suspendedLine: some View {
        if let suspended {
            HStack(spacing: 10) {
                Text(tu(suspended)).homeText(12, HomeTheme.soft).fixedSize(horizontal: false, vertical: true)
                if let onResumeRecording {
                    Button("Reprendre", action: onResumeRecording).buttonStyle(HomeLinkButtonStyle())
                        .accessibilityLabel("Reprendre l’enregistrement").accessibilityIdentifier("home-focus-resume")
                }
            }
        }
    }

    /// No slot now: an empty day says so and offers its button; else only the blocks and a refusal, if any.
    @ViewBuilder private var quiet: some View {
        let empty = today?.isEmpty == true
        if empty || !blocks.isEmpty || refusal != nil {
            VStack(alignment: .leading, spacing: 12) {
                if empty {
                    Text("Rien de prévu aujourd’hui").homeText(13, HomeTheme.soft)
                    if isFirstDay {
                        HStack(spacing: 8) {
                            emptyFocus.buttonStyle(HomeMainButtonStyle())
                            emptyAdd.buttonStyle(HomeSecondaryButtonStyle(tall: true))
                        }
                    } else {
                        HStack(spacing: 8) { emptyAdd; emptyFocus }.buttonStyle(HomeSecondaryButtonStyle(tall: true))
                    }
                    suspendedLine
                }
                if !blocks.isEmpty || refusal != nil { notices }
            }
            .padding(.top, 8).padding(.bottom, 14)
        } else { Color.clear.frame(height: 10) }
    }

    private func nowBlock(_ now: HomeToday.Now) -> some View {
        HStack(alignment: .top, spacing: 12) {
            HStack(alignment: .top, spacing: 8) {
                circle(now.finishes, done: false, title: now.title).padding(.top, 5)
                VStack(alignment: .leading, spacing: 0) {
                    Text(now.heading).homeText(12, .semibold, HomeTheme.ink)
                    Text(now.time).homeText(12, HomeTheme.soft).monospacedDigit()
                    if let fraction = now.fraction { HomeBar(fraction: fraction).padding(.top, 10) }
                    Text(now.remaining).homeText(12, HomeTheme.soft).monospacedDigit().padding(.top, 10)
                    if let lock = now.lock { Text(lock).homeText(12, HomeTheme.muted).lineLimit(2).fixedSize(horizontal: false, vertical: true).padding(.top, 2) }
                }.lineLimit(1).accessibilityElement(children: .combine)
            }.frame(width: 156, alignment: .leading)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center, spacing: 10) {
                    Text(now.title).homeText(20, .semibold, tracking: -0.5, HomeTheme.strong).lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    if let project = now.project { chip(project) }
                    if now.action != .stop {
                        Button(action: onPlan) { HomeIcon(path: HomeIcons.pencil, size: 14) }
                            .buttonStyle(HomeIconButtonStyle()).help("Modifier le plan du jour").accessibilityLabel("Modifier le plan du jour")
                    }
                }
                if let note = now.note {
                    Text("« \(note) »").homeText(13, HomeTheme.soft).lineLimit(3).fixedSize(horizontal: false, vertical: true).padding(.top, 5)
                }
                if now.action == .stop { sessionButtons(locked: now.lock != nil) } else {
                    HStack(spacing: 8) {
                        mainButton(now.action)
                        Button("Faire autre chose") { onFocus(.instead) }.buttonStyle(HomeSecondaryButtonStyle(tall: true))
                            .disabled(suspended != nil).accessibilityIdentifier("home-now-else")
                    }
                    .padding(.top, 16)
                    suspendedLine.padding(.top, 10)
                }
                notices.padding(.top, 6)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.top, 12).padding(.bottom, 20)
    }

    /// Locked: no stop to click for nothing, the engine would refuse it.
    @ViewBuilder private func sessionButtons(locked: Bool) -> some View {
        let value = controls ?? FocusSessionControls()
        let stop = Button("Arrêter") { onAction(.stop) }.buttonStyle(HomeSecondaryButtonStyle(tall: true)).accessibilityIdentifier("home-now-action")
        // `BlockingFlow`: on a narrow page the last button goes under the others, none is cut.
        BlockingFlow(spacing: 8) {
            if value.resting != nil {
                Button(action: onResume) {
                    HStack(spacing: 7) { HomeIcon(path: HomeIcons.play, size: 13, stroke: 2); Text("Continuer") }
                }
                .buttonStyle(HomeMainButtonStyle()).accessibilityIdentifier("home-session-resume")
                if !locked { stop }
            } else {
                Button("Revenir à la séance", action: onReturn).buttonStyle(HomeMainButtonStyle()).accessibilityIdentifier("home-session-return")
                if value.pause != nil {
                    Button(value.pauseTitle, action: onPause).buttonStyle(HomeSecondaryButtonStyle(tall: true)).help(value.pauseHelp)
                        .accessibilityHint(value.pauseHelp).accessibilityIdentifier("home-session-pause")
                }
                if value.canExtend {
                    Button("+ 15 min", action: onExtend).buttonStyle(HomeSecondaryButtonStyle(tall: true)).help("La séance finit 15 minutes plus tard")
                        .accessibilityLabel("Prolonger de 15 minutes").accessibilityIdentifier("home-session-extend")
                }
                if !locked { stop }
            }
        }
        .padding(.top, 16)
        if case .lists(_, let until)? = value.resting {
            Text("En pause jusqu’à \(GoalongUIFormat.time(until)). \(value.restingText ?? "")").homeText(12, HomeTheme.soft).monospacedDigit().padding(.top, 8)
                .accessibilityIdentifier("home-session-resting")
        }
        if let sessionAnswer {
            Text(sessionAnswer).homeText(12, HomeTheme.soft).fixedSize(horizontal: false, vertical: true).padding(.top, 8)
                .accessibilityIdentifier("home-session-answer")
        }
    }

    private func mainButton(_ action: HomeToday.Now.Action) -> some View {
        let label: String, icon: Path
        var startsSession = false
        switch action {
        case .focus: label = "Se concentrer"; icon = HomeIcons.play; startsSession = true
        // A moment without an action (a break, a meeting) starts no session.
        case .begin: label = "Démarrer"; icon = HomeIcons.play
        case .finish: label = "Terminer"; icon = HomeIcons.check
        case .stop: label = "Arrêter"; icon = HomeIcons.stop
        }
        return Button { onAction(action) } label: {
            HStack(spacing: 7) { HomeIcon(path: icon, size: 13, stroke: 2); Text(label) }
        }
        .buttonStyle(HomeMainButtonStyle()).disabled(startsSession && suspended != nil).accessibilityIdentifier("home-now-action")
    }

    /// What the engine refused, then the lists that block now, with their real end.
    @ViewBuilder private var notices: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let refusal {
                Text(refusal).homeText(12, HomeTheme.error).fixedSize(horizontal: false, vertical: true).padding(.vertical, 6)
                    .accessibilityIdentifier("home-refusal")
            }
            ForEach(blocks.prefix(3)) { block in
                Button(action: onBlocks) {
                    HStack(spacing: 8) {
                        HomeListStack(lists: block.lists)
                        Text(block.names).homeText(12, HomeTheme.active).lineLimit(1).truncationMode(.tail)
                        Text(block.text).homeText(12, HomeTheme.muted).lineLimit(1).fixedSize()
                        HomeIcon(path: HomeIcons.chevron, size: 12, stroke: 2).foregroundStyle(HomeTheme.muted)
                    }.frame(height: 28)
                }
                .buttonStyle(HomeRowButtonStyle(radius: 6, spread: 6)).accessibilityElement(children: .ignore)
                .accessibilityLabel("\(block.names) : \(block.text)").accessibilityAddTraits(.isButton).accessibilityAction { onBlocks() }
            }
        }
    }

    private func row(_ slot: HomeToday.Slot) -> some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                circle(slot.canFinish && today?.sessionRuns == false ? slot.id : nil, done: slot.state == .done, title: slot.title)
                Text(slot.time ?? "").homeText(12, HomeTheme.soft).monospacedDigit().lineLimit(1)
            }.frame(width: 156, alignment: .leading)
            Text(slot.title).homeText(13, HomeTheme.active).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 0)
            if let state = slot.stateText { Text(state).homeText(12, HomeTheme.muted) }
        }
        .frame(height: 40).accessibilityElement(children: .contain)
    }

    @ViewBuilder private func circle(_ id: UUID?, done: Bool, title: String) -> some View {
        if let id {
            Button { onFinish(id) } label: { HomeTick(done: done).contentShape(Circle()) }
                .buttonStyle(.plain).help("Marquer comme fait").accessibilityLabel("Marquer « \(title) » comme fait")
        } else { HomeTick(done: done).accessibilityHidden(true) }
    }

    private func chip(_ name: String) -> some View {
        HStack(spacing: 6) {
            Circle().fill(HomeTheme.lime).frame(width: 8, height: 8)
            Text(name).homeText(12, .medium, HomeTheme.body).lineLimit(1).truncationMode(.tail)
        }
        .padding(.horizontal, 9).frame(height: 23).background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(HomeTheme.chip))
        .accessibilityElement(children: .ignore).accessibilityLabel("Projet \(name)")
    }

    /// What no longer fits in the day, by name: the plan gives each one an hour again, or another day.
    private func unplacedRow(_ titles: [String]) -> some View {
        Button(action: onPlan) {
            HStack(spacing: 12) {
                Text("À replacer").homeText(12, HomeTheme.soft).padding(.leading, 26).frame(width: 156, alignment: .leading)
                Text(titles.joined(separator: ", ")).homeText(13, HomeTheme.body).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 0)
                HomeIcon(path: HomeIcons.arrow, size: 12, stroke: 2).foregroundStyle(HomeTheme.muted)
            }.frame(height: 40)
        }
        .buttonStyle(HomeRowButtonStyle(radius: 6, spread: 8)).help("Ne tient plus dans la journée : \(titles.joined(separator: ", "))")
        .accessibilityIdentifier("home-unplaced")
    }

    private func tomorrowRow(_ value: HomeTomorrow) -> some View {
        Button(action: onTomorrow) {
            HStack(spacing: 12) {
                Text("Demain").homeText(13, .medium, HomeTheme.ink)
                Text(value.time.map { "\(value.title) à \($0)" } ?? value.title).homeText(13, HomeTheme.body).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 0)
                HomeIcon(path: HomeIcons.arrow, size: 12, stroke: 2).foregroundStyle(HomeTheme.muted)
            }.frame(height: 40)
        }
        .buttonStyle(HomeRowButtonStyle(radius: 6, spread: 8)).accessibilityIdentifier("home-tomorrow")
    }
}
#endif
