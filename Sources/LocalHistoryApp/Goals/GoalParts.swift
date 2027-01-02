#if os(macOS)
import SwiftUI

/// Two choices side by side: « À terminer | En continu », « Temps d’objectif | Santé ».
struct GoalSegment<Value: Hashable>: View {
    let label: String
    let values: [(value: Value, title: String)]
    let selected: Value
    let id: String
    let onSelect: (Value) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(values, id: \.value) { value, title in
                let isOn = value == selected
                Button { onSelect(value) } label: {
                    Text(title).homeText(12, .medium, isOn ? HomeTheme.ink : HomeTheme.muted).lineLimit(1).fixedSize()
                        .padding(.horizontal, 11).frame(height: 25)
                        .background {
                            if isOn { RoundedRectangle(cornerRadius: 5, style: .continuous).fill(HomeTheme.thumb).shadow(color: HomeTheme.shadow, radius: 1, y: 1) }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityAddTraits(isOn ? .isSelected : []).accessibilityIdentifier("\(id)-\(value)")
            }
        }
        .padding(3).background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(HomeTheme.sidebar))
        .accessibilityElement(children: .contain).accessibilityLabel(label)
    }
}

extension Goal.Kind { var title: String { self == .finish ? "À terminer" : "En continu" } }

/// How far: a bar with the plan of today for a goal to finish, a small curve for one without an end.
struct GoalProgress: View {
    let goal: Goal
    let rules: GoalRules

    var body: some View {
        let tone = rules.side(goal).tone
        if let way = rules.way(goal) {
            GeometryReader { area in
                let done = Double(way.percent) / 100, plan = way.planPercent.map { Double($0) / 100 }, width = area.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(HomeTheme.track).frame(height: 6)
                    if let plan, plan > done { Capsule().fill(HomeTheme.rest).frame(width: width * plan, height: 6) }
                    if done > 0 { Capsule().fill(tone).frame(width: max(6, width * done), height: 6) }
                    if let plan { Rectangle().fill(HomeTheme.soft).frame(width: 2, height: 12).offset(x: min(width - 2, max(0, width * plan - 1))) }
                }.frame(height: area.size.height)
            }
            .frame(width: 84, height: 18)
            .help("\(way.percent)\u{00A0}% du chemin." + (way.planPercent.map { " Le trait est le plan pour aujourd’hui : \($0)\u{00A0}%." } ?? ""))
        } else if goal.kind == .ongoing, rules.trend(goal) != nil {
            GoalSpark(points: rules.book.values(goal.id), tone: tone).frame(width: 84, height: 18)
        } else { Color.clear.frame(width: 84, height: 18) }
    }
}

/// The values one after the other, stretched between the lowest and the highest.
private struct GoalSpark: View {
    let points: [GoalPoint]
    let tone: Color
    var body: some View {
        GeometryReader { area in
            let low = points.map(\.value).min() ?? 0, high = points.map(\.value).max() ?? 1, from = points[0].day, days = max(1, points[points.count - 1].day - from)
            let size = CGSize(width: area.size.width - 6, height: area.size.height - 6)
            let places = points.map { point in
                CGPoint(x: size.width * CGFloat(point.day - from) / CGFloat(days),
                        y: 3 + size.height * (high > low ? 1 - (point.value - low) / (high - low) : 0.5))
            }
            Path { $0.addLines(places) }.stroke(tone, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            Circle().fill(tone).frame(width: 6, height: 6).position(places[places.count - 1])
        }.accessibilityHidden(true)
    }
}

extension GoalText {
    /// « 412 k€ » and « / 1 M€ »; « 4 » and « par semaine ». Nil: nothing is counted.
    static func figure(_ goal: Goal, _ rules: GoalRules) -> (got: String, rest: String)? {
        guard let measure = goal.measure else { return nil }
        let got = rules.book.values(goal.id).last.map { value($0.value, measure.unit) } ?? "–"
        let isWord = !["€", "$", "%", "min"].contains(measure.unit)
        if goal.kind == .ongoing, isWord, !measure.unit.isEmpty { return (got, " \(measure.unit)") }
        if measure.unit == "%", measure.target == 100, got != "–" { return (got, "") }
        return (got, measure.target.map { " / \(value($0, measure.unit))" } ?? "")
    }
}

/// One goal of a list: its name, how far, the figure, the state, the time left, « ⋯ ».
struct GoalRow: View {
    let goal: Goal
    let rules: GoalRules
    /// Steps to the right: one for each goal over it.
    var indent = 0
    /// « Encore 11 semaines », « Pas encore de date » at their full size.
    static let restWidth: CGFloat = 126
    var isTop = false
    let narrow: Bool
    let onOpen: () -> Void
    let menu: GoalMenu
    @State private var hovered = false
    @FocusState private var menuFocused: Bool

    var body: some View {
        let state = rules.state(goal), rest = GoalText.rest(goal, today: rules.today)
        // « Dans les temps » is the ordinary: the list says nothing of it.
        let stateText = state == .onTime ? nil : GoalText.state(state)
        ZStack(alignment: .trailing) {
            Button(action: onOpen) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(goal.title).homeText(isTop ? 17 : 14, isTop ? .semibold : .medium, tracking: isTop ? -0.2 : 0, isTop ? HomeTheme.strong : HomeTheme.ink)
                            .lineLimit(2).truncationMode(.tail).multilineTextAlignment(.leading).help(goal.title)
                        if narrow, let line = narrowLine(stateText, rest) { Text(line).homeText(12, HomeTheme.muted).lineLimit(1) }
                    }
                    .padding(.leading, CGFloat(indent) * 24)
                    Spacer(minLength: 0)
                    // Nothing counted: its name takes the room.
                    if goal.measure != nil {
                        GoalProgress(goal: goal, rules: rules)
                        figure.frame(width: 112, alignment: .trailing)
                    }
                    if !narrow {
                        Text(stateText ?? "").homeText(13, isLate(state) ? .semibold : .regular, isLate(state) ? HomeTheme.strong : HomeTheme.muted)
                            .lineLimit(1).minimumScaleFactor(0.9).frame(width: 136, alignment: .leading)
                        Text(rest ?? "").homeText(13, HomeTheme.muted).lineLimit(1).minimumScaleFactor(0.9).frame(width: Self.restWidth, alignment: .trailing)
                            .help(goal.due.map { "Échéance : \(GoalText.day($0, today: rules.today))" } ?? "")
                    }
                }
                .monospacedDigit().padding(.trailing, 28).padding(.vertical, 3).frame(minHeight: narrow ? 50 : 44)
            }
            .buttonStyle(HomeRowButtonStyle(radius: 8, spread: 12))
            .accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton).accessibilityAction { onOpen() }
            .accessibilityLabel(goal.title).accessibilityValue(spoken(state, rest)).accessibilityHint("Ouvre l’objectif")
            .accessibilityIdentifier("goal-row-\(goal.id.uuidString)")
            GoalMenuButton(menu: menu).focused($menuFocused).opacity(hovered || menuFocused ? 1 : 0.001)
        }
        .onHover { hovered = $0 }
        .contextMenu { menu }
    }

    private func isLate(_ state: GoalRules.State) -> Bool { if case .late = state { return true }; return false }
    private func narrowLine(_ state: String?, _ rest: String?) -> String? {
        let parts = [state, rest].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
    private func spoken(_ state: GoalRules.State, _ rest: String?) -> String {
        let figure = GoalText.figure(goal, rules).map { $0.got == "–" ? "pas encore de valeur" : $0.got + $0.rest.replacingOccurrences(of: " / ", with: " sur ") }
        return [figure, GoalText.state(state), rest].compactMap { $0 }.joined(separator: ", ")
    }

    @ViewBuilder private var figure: some View {
        if let text = GoalText.figure(goal, rules) {
            HStack(spacing: 0) {
                Text(text.got).homeText(14, .semibold, HomeTheme.ink)
                Text(text.rest).homeText(14, HomeTheme.muted)
            }.lineLimit(1).minimumScaleFactor(0.75)
        }
    }
}

/// What one can do with a goal. The same menu on its line and on its page.
struct GoalMenu: View {
    let goal: Goal
    let center: GoalsCenter
    let onChild: () -> Void
    let onMove: () -> Void
    let onEdit: () -> Void

    var body: some View {
        let isTop = center.rules.parent(goal) == nil
        switch goal.status {
        case .active:
            Button("Ajouter un sous-objectif", action: onChild)
            Button("Modifier…", action: onEdit)
            if !center.rules.places(for: goal.id).isEmpty || !isTop { Button("Déplacer…", action: onMove) }
            if isTop {
                let other: GoalSide = goal.side == .time ? .health : .time
                Button(other == .health ? "Compter pour la santé" : "Compter comme temps d’objectif") { center.count(goal.id, as: other) }
            }
            Divider()
            if goal.kind == .finish { Button("Terminer l’objectif") { center.finish(goal.id) } }
            Button("Mettre en pause") { center.pause(goal.id) }
        case .paused: Button("Reprendre") { center.resume(goal.id) }
        case .finished, .dropped: Button("Rouvrir l’objectif") { center.resume(goal.id) }
        }
        if goal.status != .dropped { Button("Abandonner l’objectif") { center.drop(goal.id) } }
    }
}

struct GoalMenuButton: View {
    let menu: GoalMenu
    var body: some View {
        Menu { menu } label: {
            Text("⋯").homeText(15, .semibold, HomeTheme.muted).frame(width: 24, height: 26).contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .help("Actions").accessibilityLabel("Actions pour \(menu.goal.title)").accessibilityIdentifier("goal-menu-\(menu.goal.id.uuidString)")
    }
}

/// « 12 livres d’ici le 31 déc. Où en es-tu aujourd’hui ? », and the date when the sentence had none.
struct GoalAsk: View {
    let goal: Goal
    @ObservedObject var center: GoalsCenter
    /// Nil: always there, on the page of the goal.
    var onClose: (() -> Void)?
    @State private var text = ""
    /// Zero: the end of the year.
    @State private var months = 0
    @State private var wrong = false

    private var needsDate: Bool { onClose != nil && goal.kind == .finish && goal.due == nil }

    var body: some View {
        let unit = goal.measure?.unit ?? ""
        VStack(alignment: .leading, spacing: 8) {
            BlockingFlow(spacing: 10) {
                HStack(spacing: 6) {
                    if onClose != nil, let quantity { Text(quantity).homeText(13, .semibold, HomeTheme.ink) }
                    if needsDate {
                        BlocageMenu(title: title(months), label: "Pour quand") {
                            ForEach([0, 3, 6, 12], id: \.self) { count in Button(title(count)) { months = count } }
                        }
                    }
                    Text("Où en es-tu aujourd’hui ?").homeText(13, HomeTheme.body).accessibilityHidden(true)
                }.frame(height: 34)
                HStack(spacing: 8) {
                    BlocageField(label: "Où en es-tu aujourd’hui ?", placeholder: placeholder, text: $text)
                        .frame(width: 110).onSubmit(save).accessibilityIdentifier("goal-value")
                        .keepsTyping($text, as: "goal-value-\(goal.id)", in: .of(center), from: "")
                    if !["", "€", "$", "%", "min"].contains(unit) { Text(unit).homeText(13, HomeTheme.muted).lineLimit(1) }
                    Button("Enregistrer", action: save).buttonStyle(HomeSecondaryButtonStyle(tall: true))
                        .disabled(!needsDate && text.trimmingCharacters(in: .whitespaces).isEmpty).accessibilityIdentifier("goal-value-save")
                    if let onClose {
                        Button { onClose() } label: { HomeIcon(path: HomeIcons.close, size: 12, stroke: 2) }
                            .buttonStyle(HomeIconButtonStyle()).help("Plus tard").accessibilityLabel("Plus tard")
                    }
                }
            }
            if wrong { Text("Écris un nombre, par exemple « \(example) ».").homeText(12, HomeTheme.error).accessibilityIdentifier("goal-value-wrong") }
        }
        .onChange(of: text) { _ in wrong = false }
        .accessibilityElement(children: .contain).accessibilityIdentifier("goal-ask")
    }

    private func title(_ months: Int) -> String {
        months == 0 ? "fin \(GoalPhrase.yearEnd(center.rules.today).text("yyyy"))" : months == 12 ? "dans 1 an" : "dans \(months) mois"
    }
    private var quantity: String? {
        GoalPhrase(target: goal.measure?.target, unit: goal.measure?.unit ?? "", lowerIsBetter: goal.measure?.lowerIsBetter == true, due: goal.due, kind: goal.kind)
            .summary(today: center.rules.today).map { needsDate ? $0 : $0.hasSuffix(".") ? $0 : $0 + "." }
    }
    private var placeholder: String { Self.placeholder(center.book.values(goal.id).last?.value, unit: goal.measure?.unit ?? "") }
    /// The last value given, as one would type it; « 0 » only while there is none.
    static func placeholder(_ last: Double?, unit: String) -> String {
        last.map { GoalEditSheet.typed($0, unit) } ?? (unit == "min" ? "0 h 30" : "0")
    }
    private var example: String { goal.measure?.unit == "min" ? "1 h 45" : goal.measure?.unit == "€" ? "412 k€" : "3" }

    private func save() {
        let typed = text.trimmingCharacters(in: .whitespaces)
        var value: Double?
        if !typed.isEmpty {
            value = GoalPhrase.value(typed, unit: goal.measure?.unit ?? "")
            if value == nil { wrong = true; return }
        } else if !needsDate { return }
        let due = !needsDate ? goal.due : months == 0 ? GoalPhrase.yearEnd(center.today) : GoalPhrase.after(center.today, months: months), today = center.today
        let isSaved = center.change { book in
            book.update(goal.id) { $0.due = due }
            if let value { book.set(goal.id, value, on: today) }
        }
        if isSaved { text = ""; onClose?() }
    }
}

/// « + Ajouter une action… »: a link that becomes a field. A list pasted in it gives one action a line.
struct GoalInlineAdd: View {
    let title: String
    let placeholder: String
    let id: String
    let center: GoalsCenter
    let goal: UUID
    /// Escape: the field is a link again. Whoever opened it from elsewhere takes note.
    let onClose: () -> Void
    @ObservedObject private var drafts: GoalDrafts
    @State private var isOpen: Bool
    @FocusState private var focused: Bool

    /// `startsOpen`: the person already asked for it, or there is nothing else to do here. One click is enough.
    init(title: String, placeholder: String, id: String, center: GoalsCenter, goal: UUID, startsOpen: Bool = false, onClose: @escaping () -> Void = {}) {
        self.title = title; self.placeholder = placeholder; self.id = id; self.center = center; self.goal = goal; self.onClose = onClose
        _drafts = ObservedObject(wrappedValue: center.drafts)
        _isOpen = State(initialValue: startsOpen || !center.drafts.text(.action(goal)).isEmpty)
    }

    private var text: Binding<String> { Binding { drafts.text(.action(goal)) } set: { drafts.set($0, for: .action(goal)) } }
    private var lines: [String] { GoalList.lines(drafts.text(.action(goal))) }
    private var over: Int { lines.map { GoalText.over($0) }.max() ?? 0 }

    var body: some View {
        if isOpen {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    TextField("", text: text, axis: .vertical).lineLimit(1...6).textFieldStyle(.plain).homeText(13, HomeTheme.ink).focused($focused)
                        .overlay(alignment: .leading) {
                            if text.wrappedValue.isEmpty { Text(placeholder).homeText(13, HomeTheme.faint).lineLimit(1).allowsHitTesting(false).accessibilityHidden(true) }
                        }
                        .onSubmit(add).onExitCommand { isOpen = false; drafts.set("", for: .action(goal)); onClose() }
                        .accessibilityLabel(title).accessibilityIdentifier("\(id)-field")
                    Button("Ajouter", action: add).buttonStyle(HomeSecondaryButtonStyle()).disabled(lines.isEmpty || over > 0).accessibilityIdentifier("\(id)-submit")
                }.frame(minHeight: 40)
                if over > 0 { Text(GoalText.tooLong(over)).homeText(12, HomeTheme.error).accessibilityIdentifier("\(id)-too-long") }
            }
            .takesKeyboardWhenShown($focused)
        } else {
            Button { isOpen = true } label: {
                Text("+ \(title)…").homeText(13, HomeTheme.faint).frame(maxWidth: .infinity, alignment: .leading).frame(height: 40)
            }.buttonStyle(HomeRowButtonStyle(radius: 6, spread: 12)).accessibilityLabel(title).accessibilityIdentifier(id)
        }
    }
    private func add() {
        if !lines.isEmpty, center.addActions(lines, to: goal) { drafts.set("", for: .action(goal)) }
        DispatchQueue.main.async { focused = true; FieldCursor.toTheEnd() }
    }
}

/// One step of a goal, with its tick.
struct GoalActionRow: View {
    let action: GoalAction
    let tone: Color
    let today: HabitDay
    let onToggle: () -> Void
    let onDelete: () -> Void
    @State private var hovered = false
    @FocusState private var deleteFocused: Bool

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onToggle) {
                HStack(spacing: 12) {
                    HabitCircle(fraction: 0, done: action.done != nil, tone: tone, size: 18)
                    Text(action.title).homeText(13, .medium, action.done == nil ? HomeTheme.active : HomeTheme.muted).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 0)
                    if let done = action.done { Text(done == today ? "Fait aujourd’hui" : "Fait le \(GoalText.day(done, today: today, short: true))").homeText(12, HomeTheme.muted) }
                }.frame(height: 44)
            }
            .buttonStyle(HomeRowButtonStyle(radius: 6, spread: 12))
            .accessibilityElement(children: .ignore).accessibilityLabel(action.title).accessibilityAddTraits(.isButton).accessibilityAction { onToggle() }
            .accessibilityValue(action.done == nil ? "À faire" : "Fait").accessibilityIdentifier("goal-action-\(action.id.uuidString)")
            Button(action: onDelete) { HomeIcon(path: HomeIcons.close, size: 12, stroke: 2) }
                .buttonStyle(HomeIconButtonStyle()).focused($deleteFocused).opacity(hovered || deleteFocused ? 1 : 0.001).help("Supprimer l’action").accessibilityLabel("Supprimer « \(action.title) »")
        }.onHover { hovered = $0 }
    }
}
#endif
