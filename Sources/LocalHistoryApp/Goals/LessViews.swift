#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// One « Moins de » that speaks, drawn like the lists of Blocage beside it. The whole line opens its sheet.
struct LessRow: View {
    let limit: LessLimit
    let day: LessRules.Day
    let narrow: Bool
    let onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 12) {
                HStack(spacing: 10) {
                    BlockingIconStack(items: [limit.thing.item], size: 20)
                    Text(limit.thing.name).homeText(14, .medium, HomeTheme.ink).lineLimit(1).truncationMode(.tail)
                }
                Spacer(minLength: 0)
                HomeBar(fraction: day.isKnown ? day.fraction : 0, color: day.mark == .over ? HomeTheme.muted : HomeTheme.rest, height: 6).frame(width: 84)
                HabitFigure(got: day.isKnown ? LessText.minutes(day.minutes) : "–", of: LessText.minutes(day.maximum)).frame(width: 112, alignment: .trailing)
                Text(LessText.rest(day)).homeText(13, HomeTheme.muted).lineLimit(1).frame(width: narrow ? 110 : 136, alignment: .leading)
                if !narrow { LessKind(end: .warns) }
            }
            .monospacedDigit().padding(.trailing, narrow ? 0 : 28).frame(height: 44)
        }
        .buttonStyle(HomeRowButtonStyle(radius: 8, spread: 12)).accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton).accessibilityAction { onOpen() }
        .accessibilityLabel(limit.thing.name).accessibilityValue(LessText.today(day) + ", te prévient seulement").accessibilityHint("Ouvre ce maximum")
        .accessibilityIdentifier("less-row-\(limit.thing.key)")
    }
}

/// At the end of a line: what happens when the time is over.
struct LessKind: View {
    enum End: String { case warns = "Te prévient", blocks = "Bloque après", blocked = "Bloqué" }
    let end: End
    var body: some View {
        Text(end.rawValue).homeText(13, HomeTheme.muted).lineLimit(1).frame(width: GoalRow.restWidth, alignment: .trailing)
    }
}

/// The seven days before today, without a colour that judges. A day Goalong did not see is an empty frame.
struct LessWeek: View {
    let days: [LessRules.Day]
    private static let height: CGFloat = 40

    var body: some View {
        HStack(spacing: 8) {
            ForEach(days) { day in
                VStack(spacing: 6) {
                    ZStack(alignment: .bottom) {
                        if day.mark == .unmeasured || day.mark == .unsure {
                            RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(HomeTheme.border, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        } else {
                            RoundedRectangle(cornerRadius: 4, style: .continuous).fill(HomeTheme.track).opacity(day.mark == .before ? 0.4 : 1)
                        }
                        if day.seconds > 0, day.mark != .before {
                            RoundedRectangle(cornerRadius: 4, style: .continuous).fill(day.mark == .over ? HomeTheme.muted : HomeTheme.rest)
                                .frame(height: max(4, Self.height * day.fraction))
                        }
                    }.frame(height: Self.height)
                    Text(day.day.text("EEEEE")).homeText(12, HomeTheme.muted)
                }
                .frame(maxWidth: .infinity)
                .help("\(day.day.text("EEE d MMM")) : \(LessText.past(day))")
                .accessibilityElement(children: .ignore).accessibilityLabel(day.day.text("EEEE d MMMM")).accessibilityValue(LessText.past(day))
            }
        }
        .accessibilityElement(children: .contain).accessibilityLabel("Les sept derniers jours").accessibilityIdentifier("less-week")
    }
}
#endif
