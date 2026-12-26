#if os(macOS)
import SwiftUI

/// The two sides of the goals: lime for the time given to them, blue for health.
enum GoalSide: String, Codable, CaseIterable {
    case time, health
    private static let blue = HomeTone(0x8FCBF2, 0x74B9EA, high: (0x2F86BE, 0x9AD2F7)).color
    var tone: Color { self == .health ? Self.blue : HomeTheme.lime }
    var title: String { self == .health ? "Santé" : "Temps d’objectif" }
}

/// The circle of a habit: empty, an arc while it is measured, full with its tick.
struct HabitCircle: View {
    let fraction: Double
    let done: Bool
    var tone: Color = HomeTheme.lime
    var size: CGFloat = 20
    /// Drawn grey: nothing to do today, or nothing measured.
    var quiet = false

    var body: some View {
        ZStack {
            if done {
                Circle().fill(tone)
                HomeIcon(path: HomeIcons.check, size: size * 0.6, stroke: 3).foregroundStyle(HomeTheme.onBrand)
            } else {
                Circle().strokeBorder(quiet || fraction > 0 ? HomeTheme.track : tone, lineWidth: fraction > 0 ? size / 8 : 1.5)
                if fraction > 0 {
                    Circle().inset(by: size / 16).trim(from: 0, to: min(1, fraction))
                        .stroke(tone, style: StrokeStyle(lineWidth: size / 8, lineCap: .round)).rotationEffect(.degrees(-90))
                }
            }
        }
        .frame(width: size, height: size)
    }
}

/// One day of a habit in the week: 24 × 24 with its letter.
struct HabitCell: View {
    let mark: HabitMark
    let letter: String
    let isToday: Bool
    var tone: Color = HomeTheme.lime
    var side: CGFloat = 24

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: side / 4, style: .continuous) }
    private var ink: Color {
        switch mark {
        case .done: return HomeTheme.onBrand
        case .part(let share) where share >= 0.6: return HomeTheme.onBrand
        case .rest, .missed, .unmeasured: return HomeTheme.muted
        default: return HomeTheme.ink
        }
    }

    var body: some View {
        ZStack {
            switch mark {
            case .done: shape.fill(tone)
            case .part(let share):
                shape.fill(HomeTheme.track)
                VStack(spacing: 0) { Spacer(minLength: 0); tone.frame(height: side * min(1, share)) }.clipShape(shape)
            case .missed: shape.strokeBorder(HomeTheme.lineMark, style: StrokeStyle(lineWidth: 1, dash: [3, 2.5]))
            case .ahead, .open: shape.strokeBorder(tone, lineWidth: 1.5)
            case .rest, .unmeasured: EmptyView()
            }
            if !letter.isEmpty { Text(letter).homeText(10, isToday ? .bold : .medium, ink) }
        }
        .frame(width: side, height: side)
        .overlay {
            if isToday { RoundedRectangle(cornerRadius: side / 4 + 2, style: .continuous).strokeBorder(HomeTheme.ink, lineWidth: 1.5).padding(-3) }
        }
    }
}

/// The week of a habit, Monday to Sunday.
struct HabitWeek: View {
    let habit: Habit
    let rules: HabitRules
    let tone: Color

    var body: some View {
        HStack(spacing: 4) {
            ForEach(rules.today.week, id: \.self) { day in
                let mark = rules.mark(habit, day)
                HabitCell(mark: mark, letter: HabitDay.letters[day.weekday - 1], isToday: day == rules.today, tone: tone)
                    .help("\(day.text("EEEE d MMMM")) : \(HabitText.spoken(mark))")
            }
        }
        .frame(width: 192)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Cette semaine")
        .accessibilityValue(rules.today.week.map { "\($0.text("EEEE")) \(HabitText.spoken(rules.mark(habit, $0)))" }.joined(separator: ", "))
    }
}

/// « **4** / 5 »: what is reached in ink, what is asked in grey.
struct HabitFigure: View {
    let got: String
    let of: String
    var size: CGFloat = 14
    var body: some View {
        HStack(spacing: 0) {
            Text(got).homeText(size, .semibold, HomeTheme.ink)
            Text(" / " + of).homeText(size, HomeTheme.muted)
        }
        .monospacedDigit().lineLimit(1).fixedSize().accessibilityElement(children: .ignore).accessibilityLabel("\(got) sur \(of)")
    }
}

extension HabitText {
    static func figures(_ habit: Habit, _ total: HabitRules.Total) -> (got: String, of: String) {
        habit.kind == .time ? (minutes(total.got), minutes(total.aim)) : (number(total.got), number(total.aim))
    }
}

extension HabitRules {
    /// The circle of today; of the week for a count per week.
    func circle(_ habit: Habit) -> (fraction: Double, done: Bool, quiet: Bool) {
        if habit.kind == .count, habit.target.per == .week {
            guard let total = week(habit, of: today) else { return (0, false, true) }
            return (total.got / max(1, total.aim), total.got >= total.aim, false)
        }
        switch mark(habit, today) {
        case .done: return (1, true, false)
        case .part(let share): return (share, false, false)
        case .rest, .unmeasured: return (0, false, true)
        default: return (0, false, false)
        }
    }
}

/// The circle that ticks a habit done by hand; the same drawing, inert, for a measured one.
struct HabitCheckButton: View {
    let habit: Habit
    let rules: HabitRules
    let tone: Color
    var size: CGFloat = 20
    let onToggle: () -> Void

    var body: some View {
        let state = rules.circle(habit)
        let circle = HabitCircle(fraction: state.fraction, done: state.done, tone: tone, size: size, quiet: state.quiet)
        if habit.kind == .simple {
            Button(action: onToggle) { circle.padding(4).contentShape(Circle()) }
                .buttonStyle(.plain).padding(-4)
                .help(state.done ? "Enlever la coche d’aujourd’hui" : "Marquer comme fait aujourd’hui")
                .accessibilityLabel(habit.name).accessibilityValue(state.done ? "Fait aujourd’hui" : "Pas encore fait aujourd’hui")
                .accessibilityIdentifier("habit-check-\(habit.id.uuidString)")
        } else {
            circle.help(habit.kind == .time ? "Mesuré par Goalong" : "Compté par Concentration").accessibilityHidden(true)
        }
    }
}

/// One line at the top of the page about its own file.
struct PageNotice: View {
    let text: String
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            HomeIcon(path: HomeIcons.alert, size: 14, stroke: 2).foregroundStyle(HomeTheme.muted)
            Text(text).homeText(13, HomeTheme.body).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16).padding(.vertical, 12).homeCard().accessibilityElement(children: .combine)
    }
}

/// « Chaque semaine, je … », « Je veux … »: a sentence to finish, and its button.
struct PageSentenceField: View {
    let lead: String
    let placeholder: String
    let button: String
    @Binding var text: String
    let limit: Int
    let id: String
    /// Asked once, when the person opened the field by a click.
    var takesFocus = false
    let onSubmit: () -> Void
    @FocusState private var focused: Bool

    private var isEmpty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        HStack(spacing: 10) {
            Text(lead).homeText(17, .medium, tracking: -0.2, HomeTheme.ink).fixedSize().accessibilityHidden(true)
            TextField("", text: $text)
                .textFieldStyle(.plain).homeText(17, tracking: -0.2, HomeTheme.ink).focused($focused)
                .overlay(alignment: .leading) {
                    if text.isEmpty { Text(placeholder).homeText(17, tracking: -0.2, HomeTheme.faint).lineLimit(1).allowsHitTesting(false).accessibilityHidden(true) }
                }
                .onChange(of: text) { if $0.count > limit { text = String($0.prefix(limit)) } }
                .onSubmit { if !isEmpty { onSubmit() } }
                .accessibilityLabel("\(lead)…").accessibilityIdentifier("\(id)-field")
            Button(button, action: onSubmit).buttonStyle(HomeMainButtonStyle()).disabled(isEmpty).accessibilityIdentifier("\(id)-submit")
        }
        .onAppearWhenShown { if takesFocus { focused = true } }
    }
}
#endif
