#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// The review open in Journal › Tendances, in the place of the curves; the menu stays.
@MainActor final class WeekReviewRoute: ObservableObject {
    enum Place: Hashable { case week(HabitDay), month(HabitDay) }
    static let shared = WeekReviewRoute()
    /// Nil: the curves.
    @Published private(set) var place: Place?

    /// The review of the week of this day; nil, the one to look back on now.
    func show(_ day: HabitDay? = nil) { place = .week((day ?? WeekReviewRules.week(WeekReviewCenter.current.today)).monday) }
    func showMonth() { place = .month(WeekReviewRules.month(WeekReviewCenter.current.today)) }
    func close() { if place != nil { place = nil } }
}

struct WeekReviewHost: View {
    let model: DashboardViewModel
    let place: WeekReviewRoute.Place
    @ObservedObject private var navigationStore: DashboardNavigation
    @ObservedObject private var concentration = ConcentrationRuntime.shared

    init(model: DashboardViewModel, place: WeekReviewRoute.Place) {
        self.model = model; self.place = place
        _navigationStore = ObservedObject(wrappedValue: model.navigationStore)
    }

    var body: some View {
        WeekReviewPage(place: place, reading: WeekReviewReading(analytics: model.analyticsReader),
                       plan: GoalongModuleStore.shared.isEnabled(.concentration) ? concentration.controller : nil,
                       requests: navigationStore.sectionRequests, onClose: WeekReviewRoute.shared.close, onOpen: model.openPage)
            .id(place)
    }
}

/// Under the overview of Tendances.
struct WeekReviewLink: View {
    var body: some View {
        HStack {
            Spacer(minLength: 0)
            Button("Bilan de la semaine →") { WeekReviewRoute.shared.show() }.buttonStyle(HomeLinkButtonStyle())
                .accessibilityLabel(WeekReviewText.title).accessibilityIdentifier("trends-week-review")
        }
    }
}

/// In the Journal, under a day: the review of its week.
struct JournalWeekRow: View {
    let day: HabitDay
    let go: (DashboardSection, Date?) -> Void

    var body: some View {
        let dates = WeekReviewText.dates(day.monday)
        Button {
            go(.overview, nil)
            WeekReviewRoute.shared.show(day)
        } label: {
            HStack(spacing: 12) {
                Text(WeekReviewText.title).homeText(13, .medium, HomeTheme.active).lineLimit(1)
                Spacer(minLength: 12)
                Text(dates).homeText(12, HomeTheme.muted).monospacedDigit().lineLimit(1)
                HomeIcon(path: HomeIcons.chevron, size: 12, stroke: 2).foregroundStyle(HomeTheme.soft).accessibilityHidden(true)
            }
            .padding(.vertical, 14)
        }
        .buttonStyle(HomeRowButtonStyle(spread: 10))
        .padding(.horizontal, 24).padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading).homeCard()
        .accessibilityLabel("\(WeekReviewText.title), \(dates)").accessibilityIdentifier("journal-week-review")
    }
}
#endif
