#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// The one line of Accueil for the morning or the evening: the questions, or the routine that asks them.
enum HomeMoment: Equatable {
    case questions(CheckinKind)
    /// `isLive`: started, and closed before its end.
    case routine(Routine, isLive: Bool)

    @MainActor static func now(checkin: CheckinCenter, routines: RoutineRules, today: HomeToday?) -> HomeMoment? {
        if let next = routines.next, next.isLive { return .routine(next.routine, isLive: true) }
        let kind = checkin.asked(dayIsOver: today.map(isOver) ?? false)
        // A routine that is due comes first: it asks its own questions.
        if let due = routines.due, kind == nil || kind.map(due.routine.asks) == true { return .routine(due.routine, isLive: false) }
        guard let kind else { return nil }
        // The routine of these questions is still to come today: it will ask them.
        let later = routines.ordered.contains { $0.asks(kind) && routines.isAsked($0, routines.day($0)) && !routines.isDone($0) }
        return later ? nil : .questions(kind)
    }
    /// The day had slots, and nothing is left of them.
    static func isOver(_ today: HomeToday) -> Bool {
        today.hasAgenda && today.now == nil && !today.sessionRuns && today.slots.allSatisfy { $0.state.isFinished }
    }

    var title: String {
        switch self {
        case .questions(let kind): return kind.title
        case .routine(let routine, _): return RoutineText.title(routine)
        }
    }
    var detail: String {
        switch self {
        case .questions(let kind): return FrenchCount.count(kind.questions.count, "question", "questions")
        case .routine(let routine, let isLive): return isLive ? "continuer" : RoutineText.length(routine)
        }
    }
    var closesTheDay: Bool {
        switch self {
        case .questions(let kind): return kind == .evening
        case .routine(let routine, _): return routine.order >= RoutineRules.evening
        }
    }
}

struct HomeMomentLine: View {
    let moment: HomeMoment
    let onOpen: (HomeMoment) -> Void
    /// Its place: the evening closes the card.
    var closes: Bool { moment.closesTheDay }

    var body: some View {
        Button { onOpen(moment) } label: {
            HStack(spacing: 6) {
                Text(moment.title).homeText(13, .medium, HomeTheme.ink)
                Text(moment.detail.isEmpty ? "" : "· \(moment.detail)").homeText(13, HomeTheme.muted)
                HomeIcon(path: HomeIcons.arrow, size: 12, stroke: 2).foregroundStyle(HomeTheme.muted)
                Spacer(minLength: 0)
            }.frame(height: 40)
        }
        .buttonStyle(HomeRowButtonStyle(radius: 6, spread: 8)).accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("home-moment")
    }
}
#endif
