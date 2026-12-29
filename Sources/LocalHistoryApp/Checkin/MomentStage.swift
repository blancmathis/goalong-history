#if os(macOS)
import AppKit
import Combine
import LocalHistoryCore
import SwiftUI

/// What takes the whole window for a moment: questions, a routine, or the review of a week.
@MainActor final class MomentStage: ObservableObject {
    enum Moment: Equatable { case questions(CheckinKind), set(UUID), routine(UUID), week(HabitDay) }
    static let shared = MomentStage()

    @Published private(set) var moment: Moment?
    /// Opens a page of the window behind, on a day for the Journal.
    private(set) var go: (DashboardSection, Date?) -> Void = { _, _ in }
    private var watch: AnyCancellable?

    func ask(_ kind: CheckinKind, go: @escaping (DashboardSection, Date?) -> Void) { self.go = go; moment = .questions(kind) }
    /// The questions the person wrote.
    func ask(_ id: UUID, go: @escaping (DashboardSection, Date?) -> Void) {
        guard QuestionSetCenter.current.set(id) != nil else { return }
        self.go = go; moment = .set(id)
    }
    /// The review of the week of this day; nil, the one to look back on now.
    func review(_ day: HabitDay? = nil, go: @escaping (DashboardSection, Date?) -> Void) {
        self.go = go; moment = .week((day ?? WeekReviewRules.week(WeekReviewCenter.current.today)).monday)
    }
    func play(_ id: UUID, again: Bool = false, go: @escaping (DashboardSection, Date?) -> Void) {
        RoutinePlayer.current.start(id, again: again)
        guard RoutinePlayer.current.routine != nil else { return }
        self.go = go; moment = .routine(id)
        // Closed from the menu bar: there is nothing left to show here.
        watch = RoutinePlayer.current.$routine.sink { [weak self] in if $0 == nil { self?.leave() } }
    }
    /// A routine keeps its place.
    func close() {
        if case .routine? = moment { RoutinePlayer.current.close() }
        leave()
    }
    private func leave() { watch = nil; moment = nil; go = { _, _ in } }
}

extension DashboardViewModel {
    /// For the stage: a page, and the day the Journal shows.
    var openPage: (DashboardSection, Date?) -> Void {
        { [weak self] section, day in
            if let day { self?.selectDay(day) }
            self?.selectSection(section)
        }
    }
}

struct MomentView: View {
    @ObservedObject var stage: MomentStage

    var body: some View {
        ZStack {
            switch stage.moment {
            case .questions(let kind)?:
                CheckinPage(kind: kind, onHome: { leave(.home, nil) }, onJournal: { leave(.history, $0) }).id(kind)
            case .set(let id)?:
                if let set = QuestionSetCenter.current.set(id) {
                    CheckinPage(set: set, onHome: { leave(.home, nil) }, onJournal: { leave(.history, $0) }).id(id)
                }
            case .routine?:
                RoutinePlayerView(player: .current, onClose: stage.close).background(HomeTheme.canvas)
            case .week(let week)?:
                WeekReviewPage(week: week, onClose: stage.close, onOpen: leave).id(week)
            case nil: EmptyView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { if stage.moment != nil { HomeTheme.canvas.ignoresSafeArea() } }
    }

    private func leave(_ section: DashboardSection, _ day: Date?) {
        let go = stage.go
        stage.close()
        go(section, day)
    }
}

/// Over the whole window, menu included: the pages have their own hosting views, so it needs a layer above them
/// (DashboardWindowContent), under the one of a live workout. Hidden, it takes no click and builds nothing.
@MainActor final class MomentLayer: NSHostingView<AnyView> {
    private var watch: AnyCancellable?

    static func make(_ stage: MomentStage? = nil, training: TrainingLive? = nil) -> MomentLayer {
        let stage = stage ?? .shared, training = training ?? .shared
        let layer = MomentLayer(rootView: AnyView(MomentView(stage: stage).environment(\.locale, GoalongUIFormat.locale).goalongControls().goalongMotion()))
        layer.sizingOptions = []
        layer.isHidden = stage.moment == nil
        // A workout started by a step covers this one; at its end the pages behind stay out of VoiceOver.
        layer.watch = stage.$moment.map { $0 != nil }.removeDuplicates()
            .combineLatest(training.$player.map { $0 != nil }.removeDuplicates())
            .sink { [weak layer] open, trains in layer?.set(open: open, covered: trains) }
        return layer
    }

    private func set(open: Bool, covered: Bool) {
        let changed = isHidden == open
        isHidden = !open
        guard changed || open else { return }
        if !covered {
            for other in superview?.subviews ?? [] where other !== self { other.setAccessibilityHidden(open) }
        }
        guard let window else { return }
        if open, !covered { window.makeFirstResponder(self) } else if !open, window.firstResponder === self { window.makeFirstResponder(nil) }
    }
}
#endif
