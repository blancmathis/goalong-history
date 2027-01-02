#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// « Concentration » on the step of today: a session with its name and its length, by the path of Accueil and with its
/// guards. It blocks no list. A session that runs is never replaced without a clear yes.
@MainActor enum RoundFocus {
    enum Answer: Equatable {
        /// Concentration is turned off in Réglages.
        case off
        case busy(Busy)
        case refused(String)
    }
    struct Busy: Equatable {
        let session: UUID
        let name: String
        let end: Date?
        let isLocked: Bool
        /// Its lists stop being blocked with it.
        let blocks: Bool
    }

    /// The length the mock-up gives to a step that says none.
    nonisolated static let usual = 30
    private nonisolated static let length =
        #"(?<![\p{L}\d:,.])(?<!(?:à|vers|avant|après|dès) )(?:(\d{1,2}) ?h(?:eures?)?(?: ?(\d{2})(?!\d)(?: ?min(?:utes?)?)?)?|(\d{1,3}) ?min(?:utes?)?)(?![\p{L}\d])"#

    /// « Renforcement 40 min », « Écrire 1 h 30 »: the length is in the name of the step. « à 14 h » is an hour of the day.
    nonisolated static func minutes(in name: String) -> Int {
        let text = name.lowercased().replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression) as NSString
        guard let expression = try? NSRegularExpression(pattern: length) else { return usual }
        for match in expression.matches(in: text as String, range: NSRange(location: 0, length: text.length)) {
            func number(_ group: Int) -> Int? {
                let range = match.range(at: group)
                return range.location == NSNotFound ? nil : Int(text.substring(with: range))
            }
            let value = number(3) ?? (number(1) ?? 0) * 60 + (number(2) ?? 0)
            if (5...240).contains(value) { return value }
        }
        return usual
    }

    static func busy(_ controller: ConcentrationController) -> Busy? {
        controller.currentSession.map {
            Busy(session: $0.id, name: $0.intent, end: $0.plannedEndAt, isLocked: controller.hasLockedSessionBlock, blocks: !$0.blockListIds.isEmpty)
        }
    }

    /// Nil: the session has started.
    static func start(_ step: String, in controller: ConcentrationController?) -> Answer? {
        guard let controller else { return absent }
        controller.refresh()
        if let busy = busy(controller) { return .busy(busy) }
        return begin(step, controller)
    }
    /// The person said yes to stopping `asked`. Another session since, or a locked one: nothing is stopped. The stop of its
    /// « Surveillance » is asked as on Accueil.
    static func replace(_ asked: Busy, with step: String, in controller: ConcentrationController?,
                        confirm: @MainActor () -> Bool = { JevStopGate.confirm(action: "Arrêter la séance", step: JevStopGate.focusStep()) }) -> Answer? {
        guard let controller else { return absent }
        controller.refresh()
        guard let now = busy(controller) else { return begin(step, controller) }
        guard now.session == asked.session, !now.isLocked, confirm() else { return .busy(now) }
        do { try controller.stopSession(surveillanceConfirmed: true) } catch { return .refused(FocusUIError.message(error)) }
        return begin(step, controller)
    }
    /// Turned off, or turned on but unable to start: its own reason, then.
    static var absent: Answer { ConcentrationRuntime.shared.error.map { .refused(FocusUIError.message(raw: $0)) } ?? .off }
    private static func begin(_ step: String, _ controller: ConcentrationController) -> Answer? {
        do {
            try controller.startSession(intent: step, mode: FocusMode(minutes: minutes(in: step)), ambiance: SoundsWithSessions.isOn)
            return nil
        } catch { return .refused(FocusUIError.message(error)) }
    }

    nonisolated static func text(_ answer: Answer) -> String {
        switch answer {
        case .off: return "Concentration est désactivé."
        case .refused(let text): return text
        case .busy(let busy):
            let end = busy.end.map { ", jusqu’à \(BlockingFormat.time($0))" } ?? ""
            return "Une séance \(busy.isLocked ? "verrouillée " : "")est en cours\(end) : « \(busy.name) »."
        }
    }
    nonisolated static func detail(_ answer: Answer) -> String? {
        guard case .busy(let busy) = answer, !busy.isLocked, busy.blocks else { return nil }
        return "L’arrêter arrête aussi son blocage."
    }
}

/// The button of the step that waits today; « En cours » while its session runs.
struct RoundFocusButton: View {
    let step: String
    let onAnswer: (RoundFocus.Answer?) -> Void
    @ObservedObject var runtime = ConcentrationRuntime.shared
    @Environment(\.focusHold) private var hold

    var body: some View {
        if let controller = runtime.controller {
            RoundFocusState(step: step, controller: controller) { button }
        } else { button }
    }
    private var button: some View {
        let length = BlockingFormat.duration(minutes: RoundFocus.minutes(in: step))
        return Button("Se concentrer") { onAnswer(RoundFocus.start(step, in: runtime.controller)) }.buttonStyle(HomeSecondaryButtonStyle())
            .disabled(hold != nil).help("Commencer une séance de \(length)").accessibilityLabel("Se concentrer, \(step)").accessibilityHint("Commence une séance de \(length)")
            .accessibilityIdentifier("round-focus")
    }
}

/// Under the step whose button is grey: why. Nothing while its own session runs.
struct RoundFocusHold: View {
    let step: String
    let hold: FocusHold
    @ObservedObject var runtime = ConcentrationRuntime.shared

    var body: some View {
        if let controller = runtime.controller {
            RoundFocusState(step: step, controller: controller, saysRunning: false) { line }
        } else { line }
    }
    private var line: some View { FocusHoldLine(hold: hold).padding(.bottom, 12) }
}

private struct RoundFocusState<Start: View>: View {
    let step: String
    @ObservedObject var controller: ConcentrationController
    var saysRunning = true
    @ViewBuilder let start: () -> Start

    var body: some View {
        if let session = controller.currentSession, session.intent == step {
            if saysRunning {
                Text(session.plannedEndAt.map { "En cours, jusqu’à \(BlockingFormat.time($0))" } ?? "En cours").homeText(12, .medium, HomeTheme.ink)
                    .monospacedDigit().lineLimit(1).fixedSize().accessibilityIdentifier("round-focus-running")
            }
        } else { start() }
    }
}

/// Under the step, when its session did not start: why, and what can be done.
struct RoundFocusStrip: View {
    let answer: RoundFocus.Answer
    let step: String
    let onAnswer: (RoundFocus.Answer?) -> Void

    var body: some View {
        RoundStrip(text: RoundFocus.text(answer), detail: RoundFocus.detail(answer), close: closing, id: "round-focus-close", onClose: { onAnswer(nil) }) {
            switch answer {
            case .busy(let busy) where !busy.isLocked:
                Button("L’arrêter et commencer") { onAnswer(RoundFocus.replace(busy, with: step, in: ConcentrationRuntime.shared.controller)) }
                    .buttonStyle(HomeSecondaryButtonStyle()).accessibilityIdentifier("round-focus-replace")
            case .off:
                Button("L’activer") {
                    GoalongModuleStore.shared.setEnabled(.concentration, true)
                    onAnswer(ConcentrationRuntime.shared.controller == nil ? RoundFocus.absent : nil)
                }
                .buttonStyle(HomeSecondaryButtonStyle()).accessibilityIdentifier("round-focus-enable")
            default: EmptyView()
            }
        }
    }
    private var closing: String { if case .busy = answer { return "Garder la séance en cours" }; return "Fermer" }
}
#endif
