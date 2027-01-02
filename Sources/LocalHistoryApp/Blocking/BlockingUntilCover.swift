#if os(macOS)
import LocalHistoryCore
import SwiftUI

// What the screen of a blocked app or site says of « tant que je n’ai pas fait… » and of the passes (T-deblocage D1b), and
// what its buttons do. The app stays covered, never closed: a click writes, then the engine alone decides what opens.

/// A click of the member on the screen.
enum BlockScreenAct: Hashable {
    /// « C’est fait », for a rule « tant que ».
    case declare(UUID)
    /// The same, for one thing of a rule that has several, or that Goalong cannot verify now.
    case declareThing(UUID, BlockUntilThing)
    /// « Vérifier maintenant »: the measures are read again.
    case check(UUID)
    /// « Reprendre »: the recording goes on.
    case resume(UUID)
    /// « Passer », for a running block.
    case pass(UUID)
    /// « Désactiver cette fois », for a block without a lock.
    case stopFree
}

/// What the click gave. It counts only while the screen still shows what was asked.
struct BlockScreenAnswer: Hashable {
    var asked: BlockScreenOffer
    /// Read again after the click: a cover is not drawn again by itself while Goalong is in front.
    var screen: BlockScreenOffer
    /// A refusal, or what was written when the screen stays.
    var said: String?
    /// The measures are being read: the screen asks again in a second.
    var waits = false

    static func shown(_ answer: Self?, over screen: BlockScreenOffer) -> Self {
        answer.flatMap { $0.asked == screen ? $0 : nil } ?? .init(asked: screen, screen: screen)
    }
    /// After a click: no answer is said too, and VoiceOver reads what is said.
    /// One click, then the same question each second while the measures are read. A screen that is gone asks nothing more.
    @MainActor static func ask(_ act: BlockScreenAct, over screen: BlockScreenOffer, tries: Int = 30, _ onAct: @escaping (BlockScreenAct) -> Self?,
                               show: @escaping (Self) -> Void) {
        let first = onAct(act)
        show(heard(first, over: screen))
        guard first?.waits == true else { return }
        func again(_ left: Int) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                MainActor.assumeIsolated {
                    guard let next = onAct(act) else { return }
                    if next.waits, left > 0 { again(left - 1) } else { show(heard(next, over: screen)) }
                }
            }
        }
        again(tries)
    }
    @MainActor static func heard(_ answer: Self?, over screen: BlockScreenOffer) -> Self {
        let value = answer ?? .init(asked: screen, screen: screen, said: BlockingUntilWords.lost)
        if let said = value.said {
            NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                                 userInfo: [.announcement: said, .priority: NSAccessibilityPriorityLevel.high.rawValue])
        }
        return value
    }
}

extension BlockingController {
    /// One click on the screen of a blocked app or site: one write, then what the screen says next.
    func answer(_ act: BlockScreenAct, asked: BlockScreenOffer, target: BlockingObservation?) -> BlockScreenAnswer {
        let refusal: String?
        switch act {
        case .declare(let rule): refusal = declareUntil(rule)
        case .declareThing(let rule, let thing): refusal = declareUntil(rule, thing: thing)
        case .pass(let block): refusal = takePass(blockID: block, target: target)
        case .stopFree: refusal = asked.listID.flatMap { stopFree(listID: $0, over: target) }
        case .check:
            if untilCheck?() == true { return .init(asked: asked, screen: asked, said: BlockingUntilWords.checking, waits: true) }
            untilFactsChanged(); refusal = nil
        case .resume:
            refusal = untilResume?() == true ? nil : BlockingUntilWords.notResumed
            if refusal == nil { untilFactsChanged() }
        }
        var screen = asked
        screen.until = asked.listID.flatMap { untilOffer(listID: $0, target: target) }
        screen.routine = asked.listID.flatMap { routineOffer(listID: $0) }
        screen.freeStop = asked.freeStop && asked.listID.map(offersFreeStop) == true
        screen.pass = asked.pass.flatMap { passOffer(blockID: $0.blockID, target: target) }
        return .init(asked: asked, screen: screen, said: refusal ?? BlockingUntilWords.written(act, screen: screen))
    }
}

enum BlockingUntilWords {
    static let done = "C’est fait"
    static let marked = "Fait aujourd’hui"
    static let lost = "Ce n’est pas enregistré. Réessaie."
    static let check = "Vérifier maintenant"
    static let checking = "Goalong relit tes mesures…"
    static let checked = "Vérifié à l’instant."
    static let resumeRecording = "Reprendre l’enregistrement"
    static let others = "Autres choix"
    static let resumed = "L’enregistrement a repris."
    static let notResumed = "L’enregistrement n’a pas repris. Ouvre Goalong pour voir pourquoi."

    /// « Courir d’abord · 1 fois sur 3 cette semaine ».
    static func line(_ offer: BlockUntilOffer) -> String { ([offer.line] + [offer.progress].compactMap { $0 }).joined(separator: " · ") }
    static func routine(_ offer: BlockUntilOffer) -> String { routine(begun: offer.hasBegun) }
    static func routine(begun: Bool) -> String { begun ? "Continuer la routine" : "Commencer la routine" }

    /// A goal of the week opens at its count, not at the next time.
    static func opens(_ offer: BlockUntilOffer, now: Date) -> String {
        let what = offer.steps.count > 1 ? (offer.isAny ? "Ouvre dès que l’une est faite" : "Ouvre quand tout est fait") : offer.isMarked || (offer.routineID == nil && offer.progress != nil) ? "Ouvre quand le compte y est" : "Ouvre quand c’est fait"
        guard let limit = offer.limit else { return what + "." }
        return "\(what), au plus tard à \(BlockingFormat.deadline(limit, now: now)).".replacingOccurrences(of: "à demain", with: "demain")
    }

    /// The same rule still closes the list after « C’est fait »: a day counts once.
    static func written(_ act: BlockScreenAct, screen: BlockScreenOffer) -> String? {
        switch act {
        case .declare(let rule): return screen.until?.ruleID == rule ? "C’est noté. Une journée compte une seule fois." : "C’est noté."
        case .declareThing: return "C’est noté."
        case .check: return checked
        case .resume: return resumed
        case .pass, .stopFree: return nil
        }
    }

    /// The passes of the rule that closes the list; with a rule « tant que » over it, those of the hours would open nothing.
    static func pass(_ screen: BlockScreenOffer) -> BlockPassOffer? { if let until = screen.until { return until.pass } else { return screen.pass } }
    static func asks(_ pass: BlockPassOffer) -> String { "\(pass.isDay ? "Passer aujourd’hui" : "Passer cette fois") ? Tes autres limites restent." }
    /// « Prochain passage : lundi 4 janvier. », or what is left when it is not the last one.
    static func next(_ pass: BlockPassOffer) -> String {
        let date = HomeDate.text(pass.next, "EEEE d MMMM")
        return pass.left > 1 ? "Il t’en restera \(pass.left - 1). Les suivants : \(date)." : "Prochain passage : \(date)."
    }
}

/// When the rule opens the list, and that today is counted already.
struct BlockingUntilOpens: View {
    let offer: BlockUntilOffer
    let now: Date

    var body: some View {
        VStack(spacing: 10) {
            if offer.isMarked {
                Text(BlockingUntilWords.marked).homeText(15, .medium, HomeTheme.ink).accessibilityIdentifier("blocking-cover-until-marked")
            }
            BlockingUntilNote(text: BlockingUntilWords.opens(offer, now: now), id: "blocking-cover-until-opens")
        }
    }
}

extension BlockUntilStep {
    /// « C’est fait » beside the thing. A measure whose recording is only paused has « Reprendre l’enregistrement » instead:
    /// Goalong measures it. What Goalong says it cannot read keeps its button: nothing else would open the app.
    var offersDone: Bool { canDeclare && !isDone && !(thing.kind.isMeasured && canResume) }
}

/// Several things, or a measure: one line each, with how far it is, and « C’est fait » at the right of what the person says.
struct BlockingUntilSteps: View {
    let offer: BlockUntilOffer
    var onAct: (BlockScreenAct) -> Void = { _ in }

    var body: some View {
        if !offer.steps.isEmpty {
            VStack(spacing: 0) {
                ForEach(Array(offer.steps.enumerated()), id: \.offset) { index, step in
                    if index > 0 { HomeLine() }
                    HStack(alignment: .center, spacing: 14) {
                        row(step, under: step.offersDone)
                        if step.offersDone {
                            Button(BlockingUntilWords.done) { onAct(.declareThing(offer.ruleID, step.thing)) }.buttonStyle(HomeSecondaryButtonStyle())
                                .accessibilityLabel("\(BlockingUntilWords.done) : \(step.title)").accessibilityIdentifier("blocking-cover-until-done-\(index)")
                        }
                    }
                }
            }
            .frame(maxWidth: 440).accessibilityElement(children: .contain).accessibilityIdentifier("blocking-cover-until-steps")
        }
    }

    /// `under`: how far it is goes under the title, the right side is for the button.
    private func row(_ step: BlockUntilStep, under: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: step.isDone ? "checkmark" : "circle").font(.system(size: 12, weight: .semibold))
                .foregroundStyle(step.isDone ? HomeTheme.ink : HomeTheme.muted).frame(width: 16)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(step.title).homeText(14, .medium, step.isDone ? HomeTheme.muted : HomeTheme.ink).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if !under, let detail = step.detail { Text(detail).homeText(13, HomeTheme.muted).monospacedDigit().multilineTextAlignment(.trailing) }
                }
                if under, let detail = step.detail { Text(detail).homeText(12, HomeTheme.muted).monospacedDigit() }
                if let reason = step.reason { Text(reason).homeText(12, HomeTheme.muted).fixedSize(horizontal: false, vertical: true) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .ignore).accessibilityLabel(Self.spoken(step))
    }

    static func spoken(_ step: BlockUntilStep) -> String {
        [step.title, step.isDone ? step.detail ?? "fait" : "pas encore fait", step.isDone ? nil : step.detail, step.reason].compactMap { $0 }.joined(separator: ", ")
    }
}

/// « Passer aujourd’hui · il en reste 1 » under « Autres choix », its question in place, or why not.
struct BlockingPassRow: View {
    let pass: BlockPassOffer?
    @Binding var asks: Bool
    let onAct: (BlockScreenAct) -> Void

    var body: some View {
        if let pass {
            if pass.left <= 0 {
                BlockingCoverChoiceBox { BlockingUntilNote(text: pass.refusal ?? "", id: "blocking-cover-pass-refusal") }
            } else if let refusal = pass.refusal {
                BlockingCoverChoice(title: pass.button, note: refusal, id: "blocking-cover-pass") {}.disabled(true)
            } else if asks {
                BlockingCoverChoiceBox {
                    VStack(spacing: 6) {
                        Text(BlockingUntilWords.asks(pass)).homeText(14, .medium, HomeTheme.ink).multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                        BlockingUntilNote(text: BlockingUntilWords.next(pass), id: "blocking-cover-pass-next")
                        HStack(spacing: 8) {
                            Button("Annuler") { asks = false }.keyboardShortcut(.cancelAction).accessibilityIdentifier("blocking-cover-pass-cancel")
                            Button("Passer") { asks = false; onAct(.pass(pass.blockID)) }.accessibilityIdentifier("blocking-cover-pass-confirm")
                        }
                        .buttonStyle(BlockingCoverButtonStyle()).padding(.top, 6)
                    }
                }
            } else {
                BlockingCoverChoice(title: pass.button, id: "blocking-cover-pass") { asks = true }
            }
        }
    }
}

/// What the last click gave. Always in sight.
struct BlockingCoverSaid: View {
    let text: String?
    var body: some View {
        if let text {
            Text(text).homeText(13, .medium, HomeTheme.ink).multilineTextAlignment(.center).frame(maxWidth: 420)
                .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("blocking-cover-said")
        }
    }
}

struct BlockingUntilNote: View {
    let text: String
    let id: String
    var body: some View {
        Text(text).homeText(12, HomeTheme.muted).monospacedDigit().multilineTextAlignment(.center).frame(maxWidth: 460)
            .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier(id)
    }
}
#endif
