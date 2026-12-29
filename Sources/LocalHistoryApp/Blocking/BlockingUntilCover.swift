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
    static let resume = "Reprendre"
    static let resumed = "L’enregistrement a repris."
    static let notResumed = "L’enregistrement n’a pas repris. Ouvre Goalong pour voir pourquoi."

    /// « Courir d’abord · 1 fois sur 3 cette semaine ».
    static func line(_ offer: BlockUntilOffer) -> String { ([offer.line] + [offer.progress].compactMap { $0 }).joined(separator: " · ") }
    static func routine(_ offer: BlockUntilOffer) -> String { offer.hasBegun ? "Continuer la routine" : "Commencer la routine" }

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
        case .pass: return nil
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

/// The routine to finish, first on the screen, as for a routine that blocks by itself.
struct BlockingUntilRoutineButton: View {
    let offer: BlockUntilOffer
    let now: Date
    var isDefault = false
    let onRoutine: (UUID) -> Void

    var body: some View {
        if let id = offer.routineID, !offer.isMarked {
            VStack(spacing: 10) {
                Button(BlockingUntilWords.routine(offer)) { onRoutine(id) }.buttonStyle(BlockingCoverButtonStyle(main: true))
                    .keyboardShortcut(isDefault ? .defaultAction : nil).accessibilityIdentifier("blocking-cover-until-routine")
                BlockingUntilNote(text: BlockingUntilWords.opens(offer, now: now), id: "blocking-cover-until-opens")
            }
        }
    }
}

/// « C’est fait ». Never on Return: the member may be typing when the screen comes.
struct BlockingUntilDoneButton: View {
    let offer: BlockUntilOffer
    let now: Date
    /// The only strong button of the screen. False beside « Masquer ».
    let main: Bool
    let onAct: (BlockScreenAct) -> Void

    var body: some View {
        if offer.isMarked {
            VStack(spacing: 10) {
                Text(BlockingUntilWords.marked).homeText(15, .medium, HomeTheme.ink).accessibilityIdentifier("blocking-cover-until-marked")
                BlockingUntilNote(text: BlockingUntilWords.opens(offer, now: now), id: "blocking-cover-until-opens")
            }
        } else if offer.canDeclare {
            VStack(spacing: 10) {
                Button(BlockingUntilWords.done) { onAct(.declare(offer.ruleID)) }.buttonStyle(BlockingCoverButtonStyle(main: main, tall: true))
                    .accessibilityLabel("\(BlockingUntilWords.done) : \(offer.line)").accessibilityIdentifier("blocking-cover-done")
                BlockingUntilNote(text: BlockingUntilWords.opens(offer, now: now), id: "blocking-cover-until-opens")
            }
        }
    }
}

/// Several things, or a measure: one line each, with what is left to do, then « Vérifier maintenant ».
struct BlockingUntilSteps: View {
    let offer: BlockUntilOffer
    let now: Date
    let onAct: (BlockScreenAct) -> Void
    let onRoutine: (UUID) -> Void

    var body: some View {
        if !offer.steps.isEmpty {
            VStack(spacing: 12) {
                VStack(spacing: 0) {
                    ForEach(Array(offer.steps.enumerated()), id: \.offset) { index, step in
                        if index > 0 { HomeLine() }
                        row(step, index: index)
                    }
                }
                .frame(maxWidth: 440).accessibilityElement(children: .contain).accessibilityIdentifier("blocking-cover-until-steps")
                if offer.canCheck {
                    Button(BlockingUntilWords.check) { onAct(.check(offer.ruleID)) }.buttonStyle(BlockingCoverButtonStyle())
                        .accessibilityHint("Relit ce que Goalong a mesuré").accessibilityIdentifier("blocking-cover-until-check")
                }
                BlockingUntilNote(text: BlockingUntilWords.opens(offer, now: now), id: "blocking-cover-until-opens")
            }
        }
    }

    private func row(_ step: BlockUntilStep, index: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: step.isDone ? "checkmark" : "circle").font(.system(size: 12, weight: .semibold))
                .foregroundStyle(step.isDone ? HomeTheme.ink : HomeTheme.muted).frame(width: 16).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(step.title).homeText(14, .medium, step.isDone ? HomeTheme.muted : HomeTheme.ink).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if let detail = step.detail { Text(detail).homeText(13, HomeTheme.muted).monospacedDigit().multilineTextAlignment(.trailing) }
                }
                if let reason = step.reason { Text(reason).homeText(12, HomeTheme.muted).fixedSize(horizontal: false, vertical: true) }
                if step.canResume || step.canDeclare || step.routineID != nil { buttons(step, index: index) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .contain).accessibilityLabel(Self.spoken(step))
    }

    private func buttons(_ step: BlockUntilStep, index: Int) -> some View {
        HStack(spacing: 8) {
            if step.canResume {
                Button(BlockingUntilWords.resume) { onAct(.resume(offer.ruleID)) }
                    .accessibilityLabel("Reprendre l’enregistrement").accessibilityIdentifier("blocking-cover-until-resume-\(index)")
            }
            if step.canDeclare {
                Button(BlockingUntilWords.done) { onAct(.declareThing(offer.ruleID, step.thing)) }
                    .accessibilityLabel("\(BlockingUntilWords.done) : \(step.title)").accessibilityIdentifier("blocking-cover-until-done-\(index)")
            }
            if let id = step.routineID {
                Button(step.hasBegun ? "Continuer la routine" : "Commencer la routine") { onRoutine(id) }
                    .accessibilityIdentifier("blocking-cover-until-routine-\(index)")
            }
        }
        .buttonStyle(BlockingCoverButtonStyle()).padding(.top, 5)
    }

    static func spoken(_ step: BlockUntilStep) -> String {
        [step.title, step.isDone ? step.detail ?? "fait" : "pas encore fait", step.isDone ? nil : step.detail, step.reason].compactMap { $0 }.joined(separator: ", ")
    }
}

/// « Passer aujourd’hui · il en reste 1 », its question in place, or why not. Then what the last click gave.
struct BlockingPassRow: View {
    let pass: BlockPassOffer?
    let said: String?
    @Binding var asks: Bool
    let onAct: (BlockScreenAct) -> Void

    var body: some View {
        if let pass {
            if pass.left <= 0 {
                BlockingUntilNote(text: pass.refusal ?? "", id: "blocking-cover-pass-refusal")
            } else if let refusal = pass.refusal {
                VStack(spacing: 6) {
                    Button(pass.button) {}.buttonStyle(BlockingCoverButtonStyle()).disabled(true).accessibilityIdentifier("blocking-cover-pass")
                    BlockingUntilNote(text: refusal, id: "blocking-cover-pass-refusal")
                }
            } else if asks {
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
            } else {
                Button(pass.button) { asks = true }.buttonStyle(BlockingCoverButtonStyle()).accessibilityIdentifier("blocking-cover-pass")
            }
        }
        if let said {
            Text(said).homeText(13, .medium, HomeTheme.ink).multilineTextAlignment(.center).frame(maxWidth: 420)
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
