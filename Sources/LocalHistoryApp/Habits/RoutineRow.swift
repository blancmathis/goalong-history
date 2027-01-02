#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// What a click on the page opens over it.
enum RoutineSheet: Identifiable {
    case new, edit(Routine), step(UUID, Routine.Step), addStep(UUID)
    /// Back from « Blocage ».
    case resume(ParkedRoutine)
    var id: String {
        switch self {
        case .new: return "new"
        case .edit(let routine): return "edit-\(routine.id)"
        case .step(_, let step): return "step-\(step.id)"
        case .addStep(let id): return "add-\(id)"
        case .resume(let parked): return "resume-\(parked.draft.id)"
        }
    }
}

extension RoutineRules {
    func circle(_ routine: Routine) -> (fraction: Double, done: Bool, quiet: Bool) {
        if isKept(routine) { return (1, true, false) }
        switch mark(routine, day(routine)) {
        case .part(let share): return (share, false, false)
        case .rest: return (0, false, true)
        default: return (0, false, false)
        }
    }
    /// « Aujourd’hui 6 sur 7, à 07:02 ».
    func today(_ routine: Routine) -> String? {
        guard let run = book.run(routine.id, day(routine)) else { return nil }
        return "Aujourd’hui \(run.done) sur \(run.total), à \(GoalongUIFormat.time(minuteOfDay: run.minute))"
    }
    func startTitle(_ routine: Routine) -> String {
        if let place = place(routine) { return "Continuer · \(min(routine.steps.count, place.results.count + 1)) sur \(routine.steps.count)" }
        return isDone(routine) ? "Recommencer" : "Démarrer"
    }
}

/// A routine with its week; one click shows its steps under it.
struct RoutineRow: View {
    let routine: Routine
    @ObservedObject var center: RoutinesCenter
    let narrow: Bool
    let onPlay: (UUID, Bool) -> Void
    let onSheet: (RoutineSheet) -> Void

    private var isOpen: Bool { center.unfolded == routine.id }
    private var gap: CGFloat { narrow ? 14 : 20 }
    private var figureWidth: CGFloat { narrow ? 104 : 124 }

    var body: some View {
        let rules = center.rules, state = rules.circle(routine)
        // At its time, one click starts it. Unfolded, its button is just under.
        let start = !isOpen && rules.due?.routine.id == routine.id ? rules.startTitle(routine) : nil
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                HabitCircle(fraction: state.fraction, done: state.done, size: 20, quiet: state.quiet)
                    .help("Se coche quand tu la suis").accessibilityHidden(true)
                Button { center.unfolded = isOpen ? nil : routine.id } label: {
                    HStack(spacing: gap) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(alignment: .center, spacing: 8) {
                                Text(RoutineText.title(routine)).homeText(13, .medium, HomeTheme.active).lineLimit(1).truncationMode(.tail).layoutPriority(1)
                                HomeIcon(path: HomeIcons.chevron, size: 11, stroke: 2).foregroundStyle(HomeTheme.muted).rotationEffect(.degrees(isOpen ? -90 : 90))
                                Text(rules.partial(routine) ?? RoutineText.size(routine)).homeText(12, HomeTheme.muted).lineLimit(1).truncationMode(.tail)
                            }
                            Text(RoutineText.detail(routine)).homeText(12, HomeTheme.muted).lineLimit(1).truncationMode(.tail)
                        }
                        Spacer(minLength: 0)
                        // The room of the button, as wide as it.
                        if let start { Text(start).homeText(12, .medium).lineLimit(1).fixedSize().padding(.horizontal, 11).hidden() }
                        week(rules)
                        figure(rules).frame(width: figureWidth, alignment: .trailing)
                    }
                    .padding(.leading, 18).frame(height: 63)
                }
                .buttonStyle(HomeRowButtonStyle(radius: 6, spread: 6))
                .accessibilityValue(isOpen ? "Ouverte" : "Fermée").accessibilityHint("Montre ses étapes").accessibilityIdentifier("routine-row-\(routine.name)")
                // Over the row, not in it: a button in the label of another one does not always get its click.
                .overlay(alignment: .trailing) {
                    if let start {
                        Button(start) { onPlay(routine.id, false) }.buttonStyle(HomeMainButtonStyle(small: true)).padding(.trailing, figureWidth + 192 + gap * 2)
                            .accessibilityLabel("\(start) : \(RoutineText.title(routine))").accessibilityIdentifier("routine-start-now")
                    }
                }
            }
            .frame(height: 63)
            if isOpen { RoutineSteps(routine: routine, center: center, onPlay: onPlay, onSheet: onSheet).padding(.leading, 38).padding(.bottom, 18) }
        }
    }

    private func week(_ rules: RoutineRules) -> some View {
        HStack(spacing: 4) {
            ForEach(rules.today.week, id: \.self) { day in
                let mark = rules.mark(routine, day)
                HabitCell(mark: mark, letter: HabitDay.letters[day.weekday - 1], isToday: day == rules.today)
                    .help("\(day.text("EEEE d MMMM")) : \(RoutineText.spoken(mark, rules.book.run(routine.id, day)))")
            }
        }
        .frame(width: 192).accessibilityElement(children: .ignore).accessibilityLabel("Cette semaine")
        .accessibilityValue(rules.today.week.map { "\($0.text("EEEE")) \(RoutineText.spoken(rules.mark(routine, $0), rules.book.run(routine.id, $0)))" }.joined(separator: ", "))
    }
    @ViewBuilder private func figure(_ rules: RoutineRules) -> some View {
        let week = rules.week(routine)
        // Added after its last day of the week: nothing is asked yet, and it says when it begins.
        if week.asked == 0, let first = rules.first(routine) {
            Text("Dès \(first.text("EEEE"))").homeText(12, HomeTheme.muted).lineLimit(1)
        } else { HabitFigure(got: "\(week.kept)", of: "\(week.asked)") }
    }
}

extension RoutineText {
    static func spoken(_ mark: HabitMark, _ run: RoutineRun?) -> String { run.map(went) ?? HabitText.spoken(mark) }
}

/// Its steps, its 14 last days, and what it could lose.
private struct RoutineSteps: View {
    let routine: Routine
    @ObservedObject var center: RoutinesCenter
    let onPlay: (UUID, Bool) -> Void
    let onSheet: (RoutineSheet) -> Void
    /// « La retirer » was refused, just now.
    @State private var dropRefused = false

    var body: some View {
        let rules = center.rules, run = rules.book.run(routine.id, rules.day(routine)), place = rules.place(routine)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                if let today = rules.today(routine) { Text(today).homeText(13, HomeTheme.soft).monospacedDigit() }
                Spacer(minLength: 0)
                Button("Modifier") { onSheet(.edit(routine)) }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("routine-edit")
                if !routine.steps.isEmpty {
                    let again = rules.isDone(routine) && place == nil
                    if again { play(rules, again).buttonStyle(HomeSecondaryButtonStyle()) } else { play(rules, again).buttonStyle(HomeMainButtonStyle(small: true)) }
                }
            }
            .frame(height: 34).padding(.top, 2)
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                Text("Durée").frame(width: 90, alignment: .trailing)
            }.homeText(11, HomeTheme.muted).frame(height: 30).accessibilityHidden(true)
            HomeLine()
            ForEach(Array(routine.steps.enumerated()), id: \.element.id) { index, step in
                row(index, step, result: run?.steps.first { $0.id == step.id } ?? place?.results.first { $0.id == step.id })
                HomeLine()
            }
            Button("+ Ajouter une étape") { onSheet(.addStep(routine.id)) }.buttonStyle(HomeLinkButtonStyle()).padding(.vertical, 10)
                .disabled(routine.steps.count >= Routine.stepLimit).accessibilityIdentifier("routine-add-step")
            history(rules)
            tip(rules)
        }
        .accessibilityElement(children: .contain)
    }

    private func play(_ rules: RoutineRules, _ again: Bool) -> some View {
        Button(rules.startTitle(routine)) { onPlay(routine.id, again) }.accessibilityIdentifier("routine-start")
    }

    private func row(_ index: Int, _ step: Routine.Step, result: RoutineRun.Step?) -> some View {
        Button { onSheet(.step(routine.id, step)) } label: {
            HStack(spacing: 0) {
                Group {
                    if result?.by != nil { HabitCircle(fraction: 0, done: true, size: 18) } else { Text("\(index + 1)").homeText(12, HomeTheme.muted).monospacedDigit() }
                }.frame(width: 36, alignment: .leading)
                Text(step.name).homeText(13, HomeTheme.active).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 8)
                // Who ticks it is in its sheet; here, only that it was skipped.
                if let result, result.by == nil { Text(RoutineText.by(result.by)).homeText(12, HomeTheme.muted) }
                Text(RoutineText.length(step.seconds)).homeText(12, HomeTheme.soft).monospacedDigit().frame(width: 90, alignment: .trailing)
            }.frame(height: 46)
        }
        .buttonStyle(HomeRowButtonStyle(radius: 6, spread: 6)).accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
        .accessibilityHint("Modifie l’étape").accessibilityIdentifier("routine-step-\(index + 1)")
    }

    @ViewBuilder private func history(_ rules: RoutineRules) -> some View {
        let past = rules.fortnight(routine)
        if past.kept > 0 {
            VStack(alignment: .leading, spacing: 4) {
                Text("14 derniers jours").homeText(12, .semibold, HomeTheme.ink)
                Text([ "\(FrenchCount.count(past.kept, "jour", "jours")) sur \(past.asked)", past.seconds.map { "\(RoutineText.length(max(60, $0))) en moyenne" } ]
                    .compactMap { $0 }.joined(separator: " · ")).homeText(12, HomeTheme.muted).monospacedDigit()
                HStack(alignment: .bottom, spacing: 6) {
                    ForEach(past.days, id: \.self) { day in bar(rules, day) }
                }.padding(.top, 8)
            }
            .padding(.top, 14).accessibilityElement(children: .combine)
        }
    }
    private func bar(_ rules: RoutineRules, _ day: HabitDay) -> some View {
        let run = rules.book.run(routine.id, day), shape = RoundedRectangle(cornerRadius: 4, style: .continuous)
        return VStack(spacing: 6) {
            ZStack(alignment: .bottom) {
                if run == nil, !rules.isAsked(routine, day) { shape.strokeBorder(HomeTheme.border, style: StrokeStyle(lineWidth: 1, dash: [3, 2.5])) } else { shape.fill(HomeTheme.track) }
                if let run { HomeTheme.lime.frame(height: 44 * run.share) }
            }.frame(height: 44).clipShape(shape)
            Text(HabitDay.letters[day.weekday - 1]).homeText(10, HomeTheme.muted)
        }.frame(maxWidth: .infinity).help("\(day.text("EEEE d MMMM")) : \(RoutineText.spoken(rules.mark(routine, day), run))")
    }

    @ViewBuilder private func tip(_ rules: RoutineRules) -> some View {
        if let skipped = rules.skipped(routine) {
            HomeLine().padding(.top, 16)
            HStack(spacing: 12) {
                Text("Tu sautes surtout « \(skipped.step.name) » : \(skipped.times) fois.").homeText(13, HomeTheme.soft).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if skipped.step.seconds > 60 {
                    Button("Passer à 1 minute") { var step = skipped.step; step.seconds = 60; center.save(step, in: routine.id) }.buttonStyle(HomeSecondaryButtonStyle())
                        .accessibilityIdentifier("routine-shorten")
                }
                Button("La retirer") { dropRefused = !center.remove(skipped.step.id, from: routine.id) }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("routine-drop")
            }.padding(.top, 14)
            if dropRefused, let why = center.refusal { BlocageHelp(why, error: true).padding(.top, 8).accessibilityIdentifier("routine-drop-refused") }
        }
    }
}

/// « Commence par une routine »: the two ready ones, side by side, while there is none.
struct RoutineStarters: View {
    @ObservedObject var center: RoutinesCenter

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Commence par une routine").homeText(17, .semibold, tracking: -0.2, HomeTheme.ink).accessibilityAddTraits(.isHeader)
            Text("Quelques étapes dans le même ordre, au même moment. Goalong te guide de l’une à l’autre. Tu peux tout changer.")
                .homeText(13, HomeTheme.soft).lineSpacing(4).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 500, alignment: .leading).padding(.top, 14)
            HStack(alignment: .top, spacing: 12) { ForEach(Routine.Template.allCases) { starter($0) } }.fixedSize(horizontal: false, vertical: true).padding(.top, 26)
        }
        .padding(24).frame(maxWidth: .infinity, alignment: .leading).homeCard(shadow: true)
        .accessibilityElement(children: .contain).accessibilityIdentifier("routine-starters")
    }

    private func starter(_ template: Routine.Template) -> some View {
        let routine = Routine.ready(template, training: RoutinesCenter.hasTraining, today: center.rules.today), shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return Button { center.add(template, training: RoutinesCenter.hasTraining) } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(routine.name).homeText(15, .semibold, HomeTheme.ink)
                    Spacer(minLength: 8)
                    Text(RoutineText.length(routine.seconds)).homeText(12, HomeTheme.muted).monospacedDigit()
                }
                Text(routine.steps.filter { $0.kind != .training }.prefix(4).map(\.name).joined(separator: " · ") + "…").homeText(13, HomeTheme.soft).lineSpacing(4)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 18).padding(.vertical, 16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .overlay(shape.strokeBorder(HomeTheme.border, lineWidth: 1)).contentShape(shape)
        }
        .buttonStyle(HomeRowButtonStyle(radius: 10)).accessibilityHint("Ajoute cette routine").accessibilityIdentifier("routine-starter-\(template.rawValue)")
    }
}

/// « Mes questions »: the two lists of Goalong, then the ones the person wrote; when they are asked, and their answers.
struct CheckinQuestionsCard: View {
    @ObservedObject var center: CheckinCenter
    @ObservedObject var routines: RoutinesCenter
    @ObservedObject var sets: QuestionSetCenter
    let onAsk: (CheckinKind) -> Void
    let onAskSet: (UUID) -> Void
    let onSheet: (QuestionSheet) -> Void
    let onAnswers: () -> Void
    @ObservedObject private var notices = MomentNoticeCenter.current

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Text("Mes questions").homeText(14, .semibold, tracking: -0.1, HomeTheme.ink).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if !sets.isReadOnly {
                    Button("+ Nouvelles questions") { onSheet(.new) }.buttonStyle(HomeLinkButtonStyle()).disabled(!sets.canAdd).accessibilityIdentifier("checkin-new-set")
                }
            }
            VStack(spacing: 0) {
                ForEach(CheckinKind.allCases) { kind in
                    if kind != .morning { HomeLine().padding(.horizontal, -24) }
                    row(kind)
                }
                ForEach(sets.sets) { set in
                    HomeLine().padding(.horizontal, -24)
                    row(set)
                }
            }
            .padding(.horizontal, 24).homeCard(shadow: true)
        }
        .padding(.top, 8).accessibilityElement(children: .contain).accessibilityIdentifier("checkin-questions")
    }

    private func detail(_ kind: CheckinKind) -> String {
        let count = FrenchCount.count(center.book.questions(kind).count, "question", "questions")
        if center.book.paused.contains(kind) { return "En pause" }
        if let routine = routines.rules.ordered.first(where: { $0.asks(kind) }) { return "Dans \(RoutineText.title(routine)) · \(count)" }
        return "\(kind.moment) · \(count)"
    }
    private func row(_ kind: CheckinKind) -> some View {
        let paused = center.book.paused.contains(kind)
        return HStack(spacing: 20) {
            Button { onAsk(kind) } label: {
                HStack(spacing: 12) {
                    Text(kind.title).homeText(13, HomeTheme.active)
                    Spacer(minLength: 0)
                    Text(detail(kind)).homeText(12, HomeTheme.muted).lineLimit(1)
                }.frame(height: 45)
            }
            .buttonStyle(HomeRowButtonStyle(radius: 6, spread: 6)).accessibilityHint("Ouvre les questions").accessibilityIdentifier("checkin-open-\(kind.rawValue)")
            Button("Modifier") { onSheet(.checkin(kind)) }.buttonStyle(HomeLinkButtonStyle()).accessibilityLabel("Modifier : \(kind.title)").accessibilityIdentifier("checkin-edit-\(kind.rawValue)")
            // In a routine, its own setting says it.
            if !paused, !notices.isReadOnly, !routines.routines.contains(where: { $0.asks(kind) }) { MomentNoticeBell(id: kind.rawValue, title: kind.title, center: notices) }
            Button(paused ? "Reprendre" : "Pause") { center.pause(kind, !paused) }.buttonStyle(HomeLinkButtonStyle())
                .accessibilityLabel("\(paused ? "Reprendre" : "Mettre en pause") : \(kind.title)").accessibilityIdentifier("checkin-pause-\(kind.rawValue)")
            Button("Réponses →", action: onAnswers).buttonStyle(HomeLinkButtonStyle()).accessibilityLabel("Réponses : \(kind.title)")
                .accessibilityIdentifier("checkin-answers-\(kind.rawValue)")
        }
    }
    private func row(_ set: QuestionSet) -> some View {
        HStack(spacing: 20) {
            Button { onAskSet(set.id) } label: {
                HStack(spacing: 12) {
                    Text(set.name).homeText(13, HomeTheme.active).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 0)
                    Text(set.paused ? "En pause" : "\(set.moment) · \(set.size)").homeText(12, HomeTheme.muted).lineLimit(1).layoutPriority(1)
                }.frame(height: 45)
            }
            .buttonStyle(HomeRowButtonStyle(radius: 6, spread: 6)).accessibilityHint("Ouvre les questions").accessibilityIdentifier("checkin-open-set")
            Button("Modifier") { onSheet(.edit(set)) }.buttonStyle(HomeLinkButtonStyle()).accessibilityLabel("Modifier : \(set.name)").accessibilityIdentifier("checkin-edit-set")
            if !set.paused, !notices.isReadOnly { MomentNoticeBell(id: set.id.uuidString, title: set.name, center: notices) }
            Button(set.paused ? "Reprendre" : "Pause") { sets.pause(set.id, !set.paused) }.buttonStyle(HomeLinkButtonStyle())
                .accessibilityLabel("\(set.paused ? "Reprendre" : "Mettre en pause") : \(set.name)")
            Button("Réponses →", action: onAnswers).buttonStyle(HomeLinkButtonStyle()).accessibilityLabel("Réponses : \(set.name)")
        }
    }
}
#endif
