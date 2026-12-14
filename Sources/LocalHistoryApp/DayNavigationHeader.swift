#if os(macOS)
    import SwiftUI

    /// Keep a single calendar and a single segmented control alive across window resizes.
    /// Only the second group wraps, so neither the arrow under the pointer nor keyboard focus moves.
    struct DayNavigationRow: Layout {
        private let gap: CGFloat = 12
        /// A title, its subtitle and the optional explanation for a disabled share button.
        static let headingHeight: CGFloat = 58

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            guard subviews.count == 2 else { return .zero }
            let date = subviews[0].sizeThatFits(.unspecified)
            let choices = subviews[1].sizeThatFits(.unspecified)
            let together = date.width + gap + choices.width
            let available = proposal.width ?? together
            let width = available.isFinite ? max(available, date.width, choices.width) : together
            let height = together <= width ? max(date.height, choices.height) : date.height + gap + choices.height
            return CGSize(width: width, height: height)
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            guard subviews.count == 2 else { return }
            let date = subviews[0].sizeThatFits(.unspecified)
            let choices = subviews[1].sizeThatFits(.unspecified)
            let together = date.width + gap + choices.width <= bounds.width
            subviews[0].place(at: CGPoint(x: bounds.minX, y: together ? bounds.midY : bounds.minY + date.height / 2),
                              anchor: .leading, proposal: .unspecified)
            subviews[1].place(at: CGPoint(x: together ? bounds.maxX - choices.width : bounds.minX,
                                         y: together ? bounds.midY : bounds.minY + date.height + gap + choices.height / 2),
                              anchor: .leading, proposal: .unspecified)
        }
    }

    /// The two pages share positions and hit targets, but keep their own day/period stepping rules.
    struct DashboardDateControls: View {
        let picker: DateSelectionControl
        let onToday: () -> Void

        var body: some View {
            HStack(spacing: 8) {
                picker
                Button("Aujourd’hui", action: onToday)
                    .modifier(GoalongHeaderButtonState(enabled: !GoalongToday.isToday(picker.date)))
                    .help("Revenir à aujourd’hui (T)")
                    .accessibilityIdentifier("\(picker.identifierPrefix ?? "day")-today")
            }
            .controlSize(.regular)
        }
    }

    struct DayNavigationHeader<Sources: View>: View {
        let title: String
        let day: Date
        let isRefreshing: Bool
        let onSelectDay: (Date) -> Void
        let onShare: () -> Void
        var sharingEnabled = true
        /// Why sharing is grey; nil keeps the preview wording.
        var sharingDisabledReason: String? = nil
        @ViewBuilder var sources: () -> Sources

        var body: some View {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    heading
                    Spacer(minLength: 8)
                    actions
                }
                .frame(minHeight: DayNavigationRow.headingHeight, alignment: .top)
                DayNavigationRow {
                    DashboardDateControls(
                        picker: DateSelectionControl(date: day, onChange: onSelectDay, identifierPrefix: "history",
                                                     showsToday: false, stableWidth: true),
                        onToday: { onSelectDay(GoalongToday.now) })
                    sources()
                }
            }
            .frame(maxWidth: LHTheme.pageWidth, alignment: .leading)
            .padding(.horizontal, LHTheme.pageInset)
            .padding(.top, 28).padding(.bottom, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(LHTheme.pageBackground).clipped()
        }

        private var heading: some View {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).goalongPageTitle()
                Text(day.formatted(.dateTime.weekday(.wide).locale(GoalongUIFormat.locale)).capitalized(with: GoalongUIFormat.locale))
                    .font(.system(size: 13))
                    .foregroundStyle(LHTheme.secondaryText)
            }
            .fixedSize(horizontal: true, vertical: false)
        }

        private var actions: some View {
            // Lot 2b (3, 14): no refresh button (the page reads again on activation, ⌘R stays in the menu);
            // the reason the share button is grey is written under it.
            VStack(alignment: .trailing, spacing: 6) {
                Button(action: onShare) {
                    Label("Partager cette journée…", systemImage: "square.and.arrow.up")
                }
                .modifier(GoalongHeaderButtonState(enabled: sharingEnabled))
                .help(sharingEnabled ? "Partager cette journée. Rien n’est envoyé sans votre validation."
                      : sharingDisabledReason ?? "Les données fictives ne peuvent pas être partagées")
                if !sharingEnabled {
                    GoalongDisabledReason(text: sharingDisabledReason ?? "Les données fictives ne peuvent pas être partagées")
                        .accessibilityIdentifier("history-share-reason")
                }
            }
            .controlSize(.regular)
        }
    }

    /// Lot 2b (14): the short reason written beside a grey button, readable without hovering.
    struct GoalongDisabledReason: View {
        let text: String
        var body: some View {
            Text(text).font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                .multilineTextAlignment(.trailing).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 260, alignment: .trailing)
                .fixedSize(horizontal: true, vertical: false)
        }
    }

    /// UI-13B (13, 17): a header button that is off must still read (≥ 3:1, DESIGN §12). The secondary
    /// buttons share one disabled look (T-043 R-5): disabledText at full opacity on a dashed outline.
    struct GoalongHeaderButtonState: ViewModifier {
        let enabled: Bool

        func body(content: Content) -> some View {
            if enabled {
                content.buttonStyle(LHSecondaryButtonStyle())
            } else {
                content.buttonStyle(GoalongReadableDisabledButtonStyle()).disabled(true)
            }
        }
    }

    private struct GoalongReadableDisabledButtonStyle: ButtonStyle {
        @Environment(\.controlSize) private var controlSize
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .font(.system(size: GoalongControlMetrics.font(controlSize), weight: .medium))
                .lineLimit(1)
                .padding(.horizontal, GoalongControlMetrics.inset(controlSize))
                .frame(minHeight: GoalongControlMetrics.height(controlSize))
                // The shared disabled look of every button style (T-043 R-5).
                .foregroundStyle(LHTheme.disabledText)
                .background { GoalongDisabledControlSurface() }
        }
    }
#endif
