#if os(macOS)
import SwiftUI

/// Turning a rule on or off and deleting it, for the new page and its sheet: the same engine calls and the same proofs
/// as the old rows (`BlockRuleSwitch`, `BlockRuleSwitchAction`). « Verrouillé » never gets here: it has no stop.
@MainActor struct BlocageRuleStops: ViewModifier {
    enum Request: Equatable {
        case turnOn(BlockRule), turnOff(BlockRule), delete(BlockRule)
        /// What holds now over one thing, with its own window.
        case stop(BlocageStop)
        /// A free screen rule in progress, this time only: it stays on.
        case stopRed(BlockRule)
    }

    @Binding var request: Request?
    let blocking: BlockingController?
    let braise: BraiseController?
    /// The words of a refusal, or nil once it is done.
    let onResult: (String?) -> Void
    @State private var typing: (rule: BlockRule, text: String)?
    @State private var asking: BlockRule?
    @State private var deleting: BlockRule?
    @State private var stopping: BlocageStop?

    func body(content: Content) -> some View {
        content
            .onChange(of: request) { value in
                guard let value else { return }
                request = nil
                start(value)
            }
            .sheet(isPresented: Binding(get: { typing != nil }, set: { if !$0 { typing = nil } })) {
                if let typing {
                    BlockingTypingChallengeSheet(text: typing.text, onSubmit: { typed in
                        self.typing = nil
                        finish(typing.rule, .typed(typed, challenge: typing.text))
                    }, onCancel: { self.typing = nil })
                    .goalongControls()
                }
            }
            .sheet(isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } })) {
                if let rule = asking {
                    BlockingPasswordPrompt(title: "Arrêter cette règle ?", message: "Son arrêt demande le mot de passe de blocage.",
                                           actionTitle: "Arrêter",
                                           submit: {
                                               let refusal = BlockRuleSwitchAction.turnOff(rule, proof: .password($0), blocking: blocking, braise: braise)
                                               if refusal == nil { DispatchQueue.main.async { onResult(nil) } }
                                               return refusal
                                           },
                                           onClose: { asking = nil }, deriving: blocking)
                    .goalongControls()
                }
            }
            .sheet(item: $stopping) { stop in
                if let blocking {
                    BlocageStopSheet(stop: stop, blocking: blocking) { done in
                        stopping = nil
                        if done { onResult(nil) }
                    }
                    .goalongControls()
                }
            }
            .alert("Supprimer cette règle ?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
                Button("Supprimer", role: .destructive) { if let rule = deleting { delete(rule) } }
                Button("Annuler", role: .cancel) {}
            } message: { Text("Les listes restent. Seules leurs plages à ces heures sont retirées.") }
    }

    private func start(_ value: Request) {
        switch value {
        case .turnOn(let rule): onResult(BlockRuleSwitchAction.turnOn(rule, braise: braise))
        case .delete(let rule): deleting = rule
        case .stop(let stop): begin(stop)
        case .stopRed(let rule): onResult(BlockRuleSheetStop.stopRed(rule, braise: braise))
        case .turnOff(let rule):
            // The lists of a rule: the window that says what stops and until when.
            if BlockRuleSwitch.of(rule, canVerifyPassword: blocking != nil) != .hidden, rule.red == nil,
               let stop = BlocageStop.of(rule, blocking: blocking, now: GoalongToday.now) { begin(stop); return }
            guard case .on(let stop) = BlockRuleSwitch.of(rule, canVerifyPassword: blocking != nil) else { return }
            switch stop {
            case .typing: typing = (rule, BlockRuleSwitchAction.challenge(rule, blocking: blocking))
            case .password: asking = rule
            case .free, .locked: finish(rule, .none)
            }
        }
    }

    /// « Libre » stops at once; the others open their window.
    private func begin(_ stop: BlocageStop) {
        guard let blocking else { return }
        if stop.isFree { onResult(stop.submit(blocking: blocking)) } else { stopping = stop }
    }

    private func finish(_ rule: BlockRule, _ proof: BlockRuleStopProof) {
        onResult(BlockRuleSwitchAction.turnOff(rule, proof: proof, blocking: blocking, braise: braise))
    }

    private func delete(_ rule: BlockRule) {
        let writes = BlockRulePlan.writes(nil, replacing: rule, lists: blocking?.lists ?? [], red: braise?.ranges)
        onResult(BlockRulePlan.apply(writes, blocking: blocking, braise: braise, surveillance: .shared))
    }
}
#endif
