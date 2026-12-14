#if os(macOS)
import SwiftUI

struct GoalongActivityHeader: View {
    let selection: GoalongActivityNavigation
    let isPreview: Bool
    let isRefreshing: Bool
    /// Nil while sharing makes sense; otherwise why the day cannot be shared.
    var shareBlockedReason: String? = nil
    /// First day with history: the day selector stops there (M3, UI-17A). Nil: no bound.
    var earliestDay: Date? = nil
    var onDay: (Date) -> Void
    var onPeriod: (Int) -> Void
    var onStep: (Int) -> Void
    var onToday: () -> Void
    var onReturn: () -> Void
    var onShare: () -> Void
    /// T-057 M1: « Plan du jour » and « Bilan » stay one click away. Nil = not shown.
    var onPlan: (() -> Void)? = nil
    var onRecap: (() -> Void)? = nil
    var endOfDayHint: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if onPlan != nil || onRecap != nil {
                ViewThatFits(in: .horizontal) {
                    titleRow(inline: true)
                    VStack(alignment: .leading, spacing: 12) {
                        titleRow(inline: false)
                        shortcuts
                    }
                }
            } else {
                titleRow(inline: false)
            }
            DayNavigationRow {
                dateControls
                period
            }
            if let previous = selection.returnContext {
                Button(action: onReturn) {
                    Label("Retour aux \(GoalongUIFormat.count(previous.period, "jour"))", systemImage: "arrow.uturn.backward")
                }.buttonStyle(LHQuietButtonStyle()).font(.system(size: 13))
                    .accessibilityIdentifier("activity-return-period")
            }
        }
        .frame(maxWidth: LHTheme.pageWidth, alignment: .leading)
        .padding(.horizontal, LHTheme.pageInset).padding(.top, 28).padding(.bottom, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LHTheme.pageBackground)
        // Otherwise SwiftUI propagates this identifier over the date buttons and shortcuts.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("activity-header")
    }

    private func titleRow(inline: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text(isPreview ? "Aperçu de l’activité" : "Activité").goalongPageTitle()
                Text(rangeLabel).font(.system(size: 13)).foregroundStyle(LHTheme.secondaryText)
                    .accessibilityIdentifier("activity-date-range")
            }
            Spacer(minLength: 8)
            if inline { shortcuts.fixedSize() }
            actions
        }
        // Reserve one line for the disabled share reason so changing period doesn't move the arrows.
        .frame(minHeight: DayNavigationRow.headingHeight, alignment: .top)
    }

    private var shortcuts: some View {
        ActivityQuickAccessBar(onPlan: onPlan, onRecap: onRecap, endOfDayHint: endOfDayHint)
    }

    private var period: some View {
        GoalongSegmentedControl("Période", selection: Binding(get: { selection.period }, set: onPeriod),
                                options: [1, 7, 28], animatesContent: false) { $0 == 1 ? "Jour" : GoalongUIFormat.count($0, "jour") }
            .accessibilityIdentifier("analytics-period")
    }

    private var dateControls: some View {
        DashboardDateControls(picker: DateSelectionControl(
            date: selection.day, onChange: onDay, onStep: onStep,
            previousLabel: selection.period == 1 ? "Jour précédent" : "Période précédente",
            nextLabel: selection.period == 1 ? "Jour suivant" : "Période suivante",
            identifierPrefix: "activity", showsToday: false,
            dateLabel: selection.period == 1 ? nil : periodLabel, earliest: earliestDay,
            periodDays: selection.period, stableWidth: true), onToday: onToday)
    }

    private var actions: some View {
        // Lot 2b (14): the reason a button is grey is written beside it, not only in its tooltip.
        VStack(alignment: .trailing, spacing: 6) {
            // Lot 2b (3): no refresh button; the page reads again when the window becomes active, and ⌘R stays in the menu.
            // Always present, grey when there is nothing to share: the same rule on every page.
            Button(action: onShare) {
                Label(selection.period == 1 ? "Partager cette journée…" : "Partager cette période…", systemImage: "square.and.arrow.up")
            }
            .modifier(GoalongHeaderButtonState(enabled: !isPreview && shareReason == nil))
            .help(shareReason ?? "Partager la journée du \(shortDate(selection.day)). Rien n’est envoyé sans votre validation.")
            .accessibilityHint(shareReason ?? "")
            if let reason = isPreview ? "Aperçu fictif : rien à partager" : shareReason {
                GoalongDisabledReason(text: reason).accessibilityIdentifier("activity-share-reason")
            }
        }
        .controlSize(.regular)
    }

    /// A period is shared day by day; the page says why the button is grey.
    private var shareReason: String? {
        selection.period == 1 ? shareBlockedReason : "Pour partager, passez à « Jour »."
    }

    private var periodLabel: String {
        let format = Date.FormatStyle.dateTime.locale(Locale(identifier: "fr_FR")).day().month(.abbreviated)
        return "\(selection.interval().start.formatted(format)) – \(selection.day.formatted(format))"
    }

    private var rangeLabel: String {
        if selection.period == 1 {
            return GoalongToday.isToday(selection.day)
                ? "Aujourd’hui"
                : GoalongUIFormat.day(selection.day)
        }
        return "\(shortDate(selection.interval().start)) – \(shortDate(selection.day))"
    }

    private func shortDate(_ day: Date) -> String {
        day.formatted(.dateTime.locale(Locale(identifier: "fr_FR")).day().month(.abbreviated).year())
    }
}
#endif
