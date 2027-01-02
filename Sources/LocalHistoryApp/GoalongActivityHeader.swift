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
    /// T-057 M1: « Plan du jour » and « Bilan » under the period controls. Nil = not shown.
    var onPlan: (() -> Void)? = nil
    var onRecap: (() -> Void)? = nil
    var endOfDayHint: String? = nil
    /// New interface: the tabs of « Journal » over this page, and the margin they share with « Jour ».
    var onTab: ((JournalTab) -> Void)? = nil
    var margin: CGFloat = LHTheme.pageInset
    /// Opened from « Tendances » as its detail: a title and the way back, without the tabs of the page behind.
    var onTrends: (() -> Void)? = nil

    var body: some View {
        if let onTrends { detail(onTrends) } else if GoalongNewInterface.current, let onTab { journal(onTab) } else { classic }
    }

    /// Journal › Tendances: the common header, then the same controls.
    private func journal(_ onTab: @escaping (JournalTab) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            JournalHeader(tab: .trends, isNarrow: false, onSelect: onTab) {
                EmptyView()
            } trailing: {
                share
            }
            VStack(alignment: .leading, spacing: 16) { controls }
        }
        .frame(maxWidth: JournalMetrics.pageWidth, alignment: .leading)
        .padding(.horizontal, margin).padding(.top, margin < 48 ? 24 : 32).padding(.bottom, 16)
        .frame(maxWidth: .infinity)
        .background(LHTheme.pageBackground)
        .accessibilityIdentifier("activity-header")
    }

    private var share: some View {
        JournalIconButton(path: HomeIcons.share, help: (isPreview ? "Aperçu fictif : rien à partager" : shareReason) ?? "Partager ce jour", action: onShare)
            .disabled(isPreview || shareReason != nil).accessibilityIdentifier("journal-share")
    }

    /// The same head as the review of the week, the other page opened from « Tendances ».
    private func detail(_ onTrends: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 14) {
                Text("Détail").homeText(26, .medium, tracking: -0.6, HomeTheme.ink).lineLimit(1).fixedSize().accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                share
                Button("← Tendances", action: onTrends).buttonStyle(HomeLinkButtonStyle()).keyboardShortcut("[", modifiers: .command)
                    .accessibilityLabel("Revenir aux tendances").accessibilityIdentifier("trends-detail-back")
            }
            .frame(height: HomeLayout.titleHeight)
            VStack(alignment: .leading, spacing: 16) { controls }
        }
        .frame(maxWidth: JournalMetrics.pageWidth, alignment: .leading)
        .padding(.horizontal, margin).padding(.top, margin < 48 ? 24 : 32)
        .frame(maxWidth: .infinity)
        .background(LHTheme.pageBackground)
        .accessibilityIdentifier("activity-header")
    }

    private var classic: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(isPreview ? "Aperçu de l’activité" : "Activité").goalongPageTitle()
                    Text(rangeLabel).font(.system(size: 13)).foregroundStyle(LHTheme.secondaryText)
                        .accessibilityIdentifier("activity-date-range")
                }
                Spacer(minLength: 8)
                actions
            }
            controls
        }
        .padding(.horizontal, LHTheme.pageInset).padding(.top, 28).padding(.bottom, 16)
        .background(LHTheme.pageBackground)
        .accessibilityIdentifier("activity-header")
    }

    @ViewBuilder private var controls: some View {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    period
                    Spacer(minLength: 8)
                    dateControls
                }
                VStack(alignment: .leading, spacing: 12) {
                    period
                    dateControls
                }
            }
            if onPlan != nil || onRecap != nil {
                ActivityQuickAccessBar(onPlan: onPlan, onRecap: onRecap, endOfDayHint: endOfDayHint)
            }
            if let previous = selection.returnContext {
                Button(action: onReturn) {
                    Label("Retour aux \(GoalongUIFormat.count(previous.period, "jour"))", systemImage: "arrow.uturn.backward")
                }.buttonStyle(LHQuietButtonStyle()).font(.system(size: 13))
                    .accessibilityIdentifier("activity-return-period")
            }
    }

    private var period: some View {
        GoalongSegmentedControl("Période", selection: Binding(get: { selection.period }, set: onPeriod),
                                options: [1, 7, 28], animatesContent: false) { $0 == 1 ? "Jour" : GoalongUIFormat.count($0, "jour") }
            .accessibilityIdentifier("analytics-period")
    }

    private var dateControls: some View {
        HStack(spacing: 8) {
            DateSelectionControl(date: selection.day, onChange: onDay, onStep: onStep,
                                 previousLabel: selection.period == 1 ? "Jour précédent" : "Période précédente",
                                 nextLabel: selection.period == 1 ? "Jour suivant" : "Période suivante",
                                 identifierPrefix: "activity", showsToday: false,
                                 dateLabel: selection.period == 1 ? nil : periodLabel, earliest: earliestDay,
                                 periodDays: selection.period)
            // A period ending today already shows today: the button goes grey, as for the day itself.
            Button("Aujourd’hui", action: onToday)
                .modifier(GoalongHeaderButtonState(enabled: !GoalongToday.isToday(selection.day)))
                .accessibilityIdentifier("activity-today")
        }
        .controlSize(.regular)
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
            .help(shareReason ?? tu("Partager la journée du \(shortDate(selection.day)). Rien n’est envoyé sans votre validation."))
            .accessibilityHint(shareReason ?? "")
            if let reason = isPreview ? "Aperçu fictif : rien à partager" : shareReason {
                GoalongDisabledReason(text: reason).accessibilityIdentifier("activity-share-reason")
            }
        }
        .controlSize(.regular)
    }

    /// A period is shared day by day; the page says why the button is grey.
    private var shareReason: String? {
        selection.period == 1 ? shareBlockedReason : tu("Le partage se fait par journée : choisissez « Jour » pour partager un jour.")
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
