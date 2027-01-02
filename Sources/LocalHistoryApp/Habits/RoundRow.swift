#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// What a click on a round opens over the page.
enum RoundSheet: Identifiable {
    case new(name: String, goalID: UUID?), edit(Round), step(UUID, UUID), ready(UUID)
    var id: String {
        switch self {
        case .new: return "new"
        case .edit(let round): return "edit-\(round.id)"
        case .step(_, let step): return "step-\(step)"
        case .ready(let id): return "ready-\(id)"
        }
    }
}

extension HabitsCenter {
    func tone(_ round: Round) -> Color { (round.goalID.map(healthGoals.contains) == true ? GoalSide.health : .time).tone }
    /// « pour « Lancer la v2 » ».
    func goalNote(_ round: Round) -> String? { goalChoices.first { $0.id == round.goalID }.map { "pour « \($0.name) »" } }
}

/// The circle of a round: a click checks one that is a single thing to do; the others fill step by step.
struct RoundCheck: View {
    let round: Round
    let rules: RoundRules
    let tone: Color
    var size: CGFloat = 20
    let onToggle: () -> Void
    var body: some View {
        let state = rules.circle(round), circle = HabitCircle(fraction: state.fraction, done: state.done, tone: tone, size: size, quiet: state.quiet)
        if rules.look(round).isSimple {
            Button(action: onToggle) { circle.padding(6).contentShape(Rectangle()) }.buttonStyle(.plain).padding(-6)
                .accessibilityLabel(round.name).accessibilityValue(state.done ? "Fait" : "Pas encore fait").accessibilityHint("Coche ou décoche")
                .accessibilityIdentifier("round-check-\(round.name)")
        } else { circle.help("Se remplit étape par étape").accessibilityHidden(true) }
    }
}

/// The days of the round, without a letter: done, today, to come. A long round is one bar.
struct RoundDays: View {
    let round: Round
    let rules: RoundRules
    let tone: Color
    /// The thin line of Accueil.
    var isThin = false

    var body: some View {
        let state = rules.look(round), height: CGFloat = isThin ? 5 : 24
        Group {
            if round.every > 31 {
                HomeBar(fraction: Double(max(0, state.day)) / Double(round.every), color: tone, height: isThin ? 5 : 8).frame(height: height)
            } else {
                HStack(spacing: min(3, max(1, 36 / CGFloat(round.every)))) {
                    ForEach(Array(rules.days(round).enumerated()), id: \.offset) { index, day in
                        cell(day.mark, isToday: index + 1 == state.day).help(([ "Jour \(index + 1)", (round.start + index).text("EEEE d MMMM")] + day.names).joined(separator: " · "))
                    }
                }.frame(height: height)
            }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("Ces \(RoundText.days(round.every))")
        .accessibilityValue(state.isSimple ? RoundText.line(round, rules) : "\(RoundText.status(round, rules)), \(state.count) sur \(FrenchCount.count(state.of, "étape", "étapes"))")
    }

    @ViewBuilder private func cell(_ mark: HabitMark, isToday: Bool) -> some View {
        let radius: CGFloat = isThin ? 2 : 4, shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        ZStack {
            switch mark {
            case .done: shape.fill(tone)
            case .missed: if isThin { shape.fill(HomeTheme.rest) } else { shape.strokeBorder(HomeTheme.lineMark, style: StrokeStyle(lineWidth: 1, dash: [3, 2.5])) }
            case .open, .ahead: if isThin, mark == .ahead { shape.fill(HomeTheme.track) } else { shape.strokeBorder(tone, lineWidth: isThin ? 1 : 1.5) }
            case .rest, .part, .unmeasured: shape.fill(HomeTheme.track)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            if isToday, !isThin { RoundedRectangle(cornerRadius: radius + 2, style: .continuous).strokeBorder(HomeTheme.ink, lineWidth: 1.5).padding(-3) }
        }
    }
}

/// « Sur plusieurs jours », under the habits: only once there is a round.
struct RoundsSection: View {
    @ObservedObject var center: RoundsCenter
    @ObservedObject var habits: HabitsCenter
    let narrow: Bool
    let hasTop: Bool
    let onSheet: (RoundSheet) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Text("Sur plusieurs jours").homeText(14, .semibold, tracking: -0.1, HomeTheme.ink).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Text("Jours").homeText(12, HomeTheme.muted)
            }.frame(height: 24).padding(.top, hasTop ? 34 : 6).padding(.bottom, 6)
            ForEach(Array(center.rounds.enumerated()), id: \.element.id) { index, round in
                if index > 0 { HomeLine() }
                RoundRow(round: round, center: center, habits: habits, narrow: narrow, onSheet: onSheet)
            }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("rounds-section")
    }
}

/// A round with its days; one click shows its steps under it.
struct RoundRow: View {
    let round: Round
    @ObservedObject var center: RoundsCenter
    @ObservedObject var habits: HabitsCenter
    let narrow: Bool
    let onSheet: (RoundSheet) -> Void

    private var isOpen: Bool { center.unfolded == round.id }
    /// The line where the next step is written: the page scrolls to it.
    static func writingID(_ round: UUID) -> String { "round-write-\(round.uuidString)" }

    var body: some View {
        let rules = center.rules, state = rules.look(round), tone = habits.tone(round)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                RoundCheck(round: round, rules: rules, tone: tone) { center.toggle(round.id) }
                Button { center.unfolded = isOpen ? nil : round.id } label: {
                    HStack(spacing: narrow ? 14 : 20) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(alignment: .center, spacing: 8) {
                                Text(round.name).homeText(13, .medium, HomeTheme.active).lineLimit(1).truncationMode(.tail).layoutPriority(1)
                                HomeIcon(path: HomeIcons.chevron, size: 11, stroke: 2).foregroundStyle(HomeTheme.muted).rotationEffect(.degrees(isOpen ? -90 : 90))
                                if let note = habits.goalNote(round) { Text(note).homeText(12, HomeTheme.muted).lineLimit(1).truncationMode(.tail) }
                            }
                            Text(RoundText.line(round, rules)).homeText(12, HomeTheme.muted).lineLimit(1).truncationMode(.tail).help(RoundText.line(round, rules))
                        }
                        Spacer(minLength: 0)
                        RoundDays(round: round, rules: rules, tone: tone).frame(width: 192)
                        HabitFigure(got: state.isSimple ? (round.closed == nil ? "0" : "1") : "\(state.count)", of: state.isSimple ? "1" : "\(state.of)")
                            .frame(width: narrow ? 104 : 124, alignment: .trailing)
                    }
                    .padding(.leading, 18).frame(height: 63)
                }
                .buttonStyle(HomeRowButtonStyle(radius: 6, spread: 6))
                .accessibilityValue(isOpen ? "Ouvert" : "Fermé").accessibilityHint("Montre ses étapes").accessibilityIdentifier("round-row-\(round.name)")
            }
            .frame(height: 63)
            if isOpen { RoundBody(round: round, center: center, tone: tone, onSheet: onSheet).padding(.leading, 38).padding(.bottom, 18) }
        }
    }
}

/// The current round: its name, its steps, the next one to write, and the rounds before it.
private struct RoundBody: View {
    let round: Round
    @ObservedObject var center: RoundsCenter
    let tone: Color
    let onSheet: (RoundSheet) -> Void
    @State private var step = ""
    /// Why the session of this step did not start.
    @State private var focus: (step: UUID, answer: RoundFocus.Answer)?
    @Environment(\.focusHold) private var hold

    var body: some View {
        let rules = center.rules, state = rules.look(round)
        return VStack(alignment: .leading, spacing: 0) {
            top(rules, state).padding(.top, 2).padding(.bottom, 16)
            if !state.isSimple {
                HomeLine()
                ForEach(state.items) { item in
                    let isNow = round.closed == nil && state.todo.first?.id == item.id
                    row(item, rules, isNow: isNow)
                    if isNow, let hold {
                        RoundFocusHold(step: item.step.name, hold: hold)
                    } else if isNow, let focus, focus.step == item.id {
                        RoundFocusStrip(answer: focus.answer, step: item.step.name) { answered($0, item.id) }.padding(.bottom, 12)
                    }
                    HomeLine()
                }
            }
            add(isFirst: state.isSimple).padding(.top, state.isSimple ? 0 : 16)
            if let list = RoundReadyList.offered(round) { ready(list).padding(.top, 14) } else if let late = rules.late(round) { strip(late).padding(.top, 14) }
            if !round.past.isEmpty, !round.steps.isEmpty { past.padding(.top, 20) }
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private func top(_ rules: RoundRules, _ state: RoundRules.Look) -> some View {
        HStack(alignment: .top, spacing: 16) {
            if state.isSimple {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Que fais-tu à chaque fois ?").homeText(13, .semibold, HomeTheme.ink)
                    Text("Écris une étape après l’autre. Goalong les répartit sur \(RoundText.days(round.every)). Une seule chose à faire ? Laisse la liste vide.")
                        .homeText(12, HomeTheme.muted).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                }
            } else {
                VStack(alignment: .leading, spacing: 3) {
                    RoundTitleField(title: round.title, number: round.number, every: round.every) { center.title(round.id, $0) }.id("\(round.id)-\(round.number)")
                    if let closed = round.closed {
                        (Text(RoundText.finished(round, closed)).fontWeight(.semibold).foregroundColor(HomeTheme.ink)
                            + Text(" Ça recommence \(RoundText.sentence(RoundText.soon(state.again, rules.today)))")).homeText(12, HomeTheme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    } else { Text(RoundText.status(round, rules)).homeText(12, HomeTheme.muted).monospacedDigit().fixedSize(horizontal: false, vertical: true) }
                }
            }
            Spacer(minLength: 0)
            Button("Modifier") { onSheet(.edit(round)) }.buttonStyle(HomeLinkButtonStyle()).padding(.top, 4).accessibilityIdentifier("round-edit")
            if !state.isSimple, round.closed != nil {
                Button("Recommencer maintenant") { center.begin(round.id) }.buttonStyle(HomeMainButtonStyle(small: true)).accessibilityIdentifier("round-begin")
            } else if !state.isSimple, state.over > 0 {
                Button("Recommencer") { center.begin(round.id) }.buttonStyle(HomeSecondaryButtonStyle()).accessibilityIdentifier("round-begin")
            }
        }
    }

    private func row(_ item: RoundRules.Item, _ rules: RoundRules, isNow: Bool) -> some View {
        HStack(spacing: 14) {
            Button { center.toggle(item.id, in: round.id) } label: {
                HabitCircle(fraction: 0, done: item.done != nil, tone: tone, size: 18, quiet: item.isSkipped).padding(8).contentShape(Rectangle())
            }
            .buttonStyle(.plain).padding(-8).disabled(item.isSkipped)
            .accessibilityLabel("\(item.step.name), fait").accessibilityAddTraits(item.done != nil ? .isSelected : []).accessibilityIdentifier("round-step-check-\(item.step.name)")
            Button { onSheet(.step(round.id, item.id)) } label: {
                HStack(spacing: 14) {
                    Text(item.step.name).homeText(13, isNow ? .semibold : .regular, item.isSkipped ? HomeTheme.faint : item.done != nil ? HomeTheme.soft : isNow ? HomeTheme.ink : HomeTheme.active)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Text("Jour \(item.at)").frame(width: 52, alignment: .trailing)
                    Text(RoundText.when(item, round, rules)).lineLimit(1).frame(width: 118, alignment: .trailing)
                }
                .homeText(12, item.isSkipped ? HomeTheme.faint : HomeTheme.muted).monospacedDigit().padding(.vertical, 10).frame(minHeight: 46)
            }
            .buttonStyle(HomeRowButtonStyle(radius: 6, spread: 6)).accessibilityHint("Modifie l’étape").accessibilityIdentifier("round-step-\(item.step.name)")
            if isNow { RoundFocusButton(step: item.step.name) { answered($0, item.id) } }
        }
    }
    private func answered(_ answer: RoundFocus.Answer?, _ step: UUID) { focus = answer.map { (step, $0) } }

    private func add(isFirst: Bool) -> some View {
        HStack(spacing: 8) {
            PageLinesField(text: $step, label: "Nouvelle étape", id: "round-new-step", onSubmit: submit,
                           onKeyboard: center.writing == round.id ? { if center.writing == round.id { center.writing = nil } } : nil) { center.add($0, to: round.id) }
                .overlay(alignment: .leading) {
                    if step.isEmpty {
                        Text(isFirst ? "Écris la première étape" : "Écris l’étape suivante").homeText(13, HomeTheme.faint).allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                .padding(.horizontal, 12).frame(height: 34)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(HomeTheme.canvas))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(HomeTheme.border, lineWidth: 1))
                .onChange(of: step) { if $0.count > Round.stepNameLimit { step = String($0.prefix(Round.stepNameLimit)) } }
            Button("Ajouter", action: submit).buttonStyle(HomeSecondaryButtonStyle(tall: true))
                .disabled(Round.lines(step).isEmpty || round.steps.count >= Round.stepLimit).accessibilityIdentifier("round-add-step")
        }
        .id(RoundRow.writingID(round.id))
    }
    private func submit() {
        if Round.lines(step).isEmpty { step = "" } else if center.add(step, to: round.id) { step = "" }
    }

    private func strip(_ late: RoundRules.Late) -> some View {
        RoundStrip(text: "« \(late.item.step.name) » a pris du retard \(late.times) fois.", close: "La laisser", id: "round-leave", onClose: { center.leave(late, in: round.id) }) {
            Button("La mettre au jour \(late.item.at - 1)") { center.earlier(late, in: round.id) }.buttonStyle(HomeSecondaryButtonStyle()).accessibilityIdentifier("round-earlier")
        }
    }
    /// One idea at a time: a first list while there is no step.
    private func ready(_ list: RoundReadyList) -> some View {
        RoundStrip(text: list.title, detail: list.steps.joined(separator: " · "), close: "Pas de liste", id: "round-ready-refuse", onClose: { center.refuseList(round.id) }) {
            Button("Voir et modifier") { onSheet(.ready(round.id)) }.buttonStyle(HomeSecondaryButtonStyle()).accessibilityIdentifier("round-ready-open")
        }
    }

    private var past: some View {
        let mean = Int((Double(round.past.map(\.days).reduce(0, +)) / Double(round.past.count)).rounded()), most = max(round.every, round.past.map(\.days).max() ?? 0)
        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Les fois d’avant").homeText(13, .semibold, HomeTheme.ink)
                Text("\(RoundText.days(mean)) en moyenne").homeText(12, HomeTheme.muted).monospacedDigit()
            }
            ForEach(round.past.suffix(4).reversed(), id: \.number) { value in
                HStack(spacing: 14) {
                    Text(value.title.isEmpty ? RoundText.time(value.number) : value.title).homeText(12, HomeTheme.active).lineLimit(1).frame(width: 150, alignment: .leading)
                    HomeBar(fraction: Double(value.days) / Double(max(1, most)), color: tone, height: 6)
                    Text(value.left > 0 ? FrenchCount.count(value.left, "étape restante", "étapes restantes") : RoundText.days(value.days))
                        .homeText(12, HomeTheme.muted).monospacedDigit().frame(width: 118, alignment: .trailing)
                }.accessibilityElement(children: .combine)
            }
        }
    }
}

/// « Nommer ces 10 jours »: written when the person leaves the field.
private struct RoundTitleField: View {
    let title: String
    let number: Int
    let every: Int
    let onChange: (String) -> Void
    @State private var text: String

    init(title: String, number: Int, every: Int, onChange: @escaping (String) -> Void) {
        self.title = title; self.number = number; self.every = every; self.onChange = onChange
        _text = State(initialValue: title)
    }
    var body: some View {
        PageLinesField(text: $text, label: "Nom de ces \(RoundText.days(every))", id: "round-title", onEnd: write, font: .systemFont(ofSize: 15, weight: .semibold)) {
            text = Round.lines($0).joined(separator: " ")
        }
            .overlay(alignment: .leading) {
                if text.isEmpty { Text("Nommer ces \(RoundText.days(every))").homeText(15, tracking: -0.2, HomeTheme.faint).allowsHitTesting(false).accessibilityHidden(true) }
            }
            .frame(height: 24)
            .onChange(of: text) { if $0.count > Round.titleLimit { text = String($0.prefix(Round.titleLimit)) } }
            .onChange(of: title) { text = $0 }
            .onDisappear(perform: write)
    }
    private func write() { if text.trimmingCharacters(in: .whitespacesAndNewlines) != title { onChange(text) } }
}
#endif
