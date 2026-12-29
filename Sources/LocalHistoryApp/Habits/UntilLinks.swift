#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// Between the habits, the routines and the rules « tant que je n’ai pas fait… » of « Blocage » (T-deblocage D1b). The engine
/// knows no habit and the habits know no engine: `BlockingRuntime.apply` wires the two. Blocage off: nothing is held.
@MainActor enum UntilLinks {
    /// A rule that waits for a habit or a routine, as its sheet says it.
    struct Rule: Identifiable, Equatable {
        let id: UUID
        /// The names of the lists it opens.
        let lists: [String]
    }

    /// Something was ticked, unticked, finished, renamed or deleted: the engine reads again at once.
    static var onChange: (() -> Void)?
    /// Why a protected rule that blocks now refuses that this thing be deleted or lightened. Nil: it can.
    static var holdRefusal: ((BlockUntilThing.Kind, String) -> String?)?
    /// Why « Nouvelle interface » cannot be switched off now (`GoalongNewInterface.offRefusal`). Nil: it can.
    static var interfaceRefusal: (() -> String?)?
    /// Why time cannot be classed as work now: a rule that is not « Libre » waits for it (`GoalongWorkStore`). Nil: it can.
    static var reclassifyRefusal: (() -> String?)?
    /// Every rule that waits for this thing.
    static var rules: ((BlockUntilThing.Kind, String) -> [Rule])?
    /// Shows one rule. Nil: the page « Blocage » opens.
    static var openRule: ((UUID) -> Void)?

    static func open(_ rule: UUID) {
        if let openRule { openRule(rule) } else { RoutineBlockLinks.current.openBlocage() }
    }

    /// What the engine is told of one thing (`BlockingController.untilFacts`).
    static func fact(_ thing: BlockUntilThing) -> BlockUntilFact {
        GoalongNewInterface.current ? known(thing) : .off
    }
    /// The same, whatever the interface (`BlockingController.untilFactsWhenOff`).
    static func known(_ thing: BlockUntilThing) -> BlockUntilFact {
        switch thing.kind {
        case .habit: return HabitsCenter.current.untilFact(thing.id)
        case .routine: return RoutinesCenter.current.untilFact(thing.id)
        case .work, .focus, .training: return UntilMeasures.shared.fact(thing)
        case .other: return .missing
        }
    }
    /// « C’est fait » or its undo, on a day of the engine (`BlockingController.markUntil`). A routine is only followed, never declared.
    static func mark(_ thing: BlockUntilThing, on day: String, done: Bool) -> Bool {
        guard thing.kind == .habit, GoalongNewInterface.current else { return false }
        return HabitsCenter.current.markUntil(thing.id, on: day, done: done)
    }
}

extension RoutineRun {
    /// Brought to its last step, with one step done at least. Stopped on the way, or all passed over: not done.
    var isWhole: Bool { total > 0 && steps.count == total && done > 0 }
}

extension Routine {
    /// The day of the engine (4 h to 4 h) of something started on `day` at `minute`. An evening after midnight is on the day
    /// before already (`RoutineRules.day`); any other routine started before 4 h is on its civil day.
    func untilDay(_ day: HabitDay, minute started: Int) -> HabitDay {
        started < RoutineRules.night && order < RoutineRules.evening ? day - 1 : day
    }
}

/// « Ouvre Jeux → » in the sheet of a habit or of a routine: a link to the rule, not a second setting.
struct UntilRuleLinks: View {
    let kind: BlockUntilThing.Kind
    let id: UUID
    /// Something typed would be lost: the link waits.
    var waits = false
    let onClose: () -> Void

    var body: some View {
        ForEach(UntilLinks.rules?(kind, id.uuidString) ?? []) { rule in
            Button("Ouvre \(BlockRule.joined(rule.lists)) →") { onClose(); UntilLinks.open(rule.id) }
                .buttonStyle(HomeLinkButtonStyle()).disabled(waits)
                .help(waits ? "Enregistre d’abord ce que tu as changé" : "Voir la règle dans Blocage")
                .accessibilityHint("Montre la règle dans Blocage").accessibilityIdentifier("until-rule-\(rule.id.uuidString)")
        }
    }
}
#endif
