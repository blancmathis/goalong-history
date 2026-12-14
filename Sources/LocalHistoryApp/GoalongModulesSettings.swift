#if os(macOS)
import SwiftUI

/// Réglages › Modules: one switch per optional part of Goalong.
@MainActor struct GoalongModulesSettings: View {
    var onOpen: (DashboardSection) -> Void
    /// Lets a module stop at once when it is turned off (Ambiance stops its music).
    var onChange: (GoalongModule, Bool) -> Void = { _, _ in }
    var highlightsGuide = false
    var highlightsGuardrails = false
    @ObservedObject var modules = GoalongModuleStore.shared
    /// M3 (R4d-19): injectable so a test can render the delete link's state; the app keeps the shared runtime.
    @ObservedObject var concentration: ConcentrationRuntime = .shared
    @ObservedObject private var blocking = BlockingRuntime.shared
    /// The gallery shows a running locked block without starting the Blocage runtime.
    var blockingController: BlockingController?
    @State private var confirmingDelete = false
    @State private var deleteMessage: String?
    /// Commitments live in the same folder: open ones go too, without a result (T-045 H5-01).
    /// VoiceOver names the module on each « Ouvrir » button; the label starts with the visible word (Voice Control).
    nonisolated static func openAccessibilityLabel(_ module: GoalongModule) -> String { "Ouvrir \(module.title)" }
    static let concentrationKeptData = "Les séances, plans et engagements restent sur ce Mac, même si Garde-fous est désactivé."
    static let concentrationDeleteMessage = "Séances, plans, bilans, engagements (en cours compris) et réglages de ce module. Le reste de Goalong ne change pas."

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            LHCard(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(GoalongModule.listed) { module in
                        if module == .blocking {
                            // Re-evaluate the stop conditions while this pane stays open.
                            ObservedOptional(object: blockingController ?? blocking.controller) { _ in
                                ObservedOptional(object: concentration.controller) { _ in row(module) }
                            }
                            .background(GoalongTargetHighlight(active: highlightsGuardrails))
                            .id("guardrails")
                        } else {
                            row(module)
                        }
                        if module != GoalongModule.listed.last { GoalongRowDivider() }
                    }
                }
            }
            if let error = concentration.error {
                Text(FocusUIError.message(raw: error)).font(.callout)
            } else if let deleteMessage {
                GoalongNote(deleteMessage).accessibilityIdentifier("settings-concentration-delete-result")
            }
            GoalongNote("Un module désactivé ne tourne pas, n’installe rien et ne demande aucun accès.")
            FocusDayGuideModuleSettings(runtime: concentration,
                                        onEnableModule: { turn(.concentration, true) },
                                        onOpen: {
                                            concentration.controller?.requestDayPlan()
                                            onOpen(.concentration)
                                        })
                .background(RoundedRectangle(cornerRadius: 12).fill(LHTheme.accent.opacity(highlightsGuide ? 0.14 : 0)).padding(-8))
                .id("guide")
                .padding(.top, 14)
        }
        .onChange(of: concentration.error) { if $0 != nil { deleteMessage = nil } }
        .alert("Supprimer les données des séances ?", isPresented: $confirmingDelete) {
            Button("Annuler", role: .cancel) {}
            // A failure and a success both show a message above.
            Button("Supprimer", role: .destructive) {
                deleteMessage = nil
                do {
                    try concentration.deleteData()
                    // A failed re-enable sets `concentration.error`; it must not hide behind a success note.
                    if concentration.error == nil { deleteMessage = "Données des séances supprimées." }
                } catch {
                    deleteMessage = FocusUIError.message(error)
                }
            }
        } message: { Text(Self.concentrationDeleteMessage) }
    }

    static func surveillanceStep(_ module: GoalongModule) -> JevStopGate.Step? {
        switch module {
        case .concentration: return JevStopGate.focusStep()
        case .blocking: return JevStopGate.blockStep()
        default: return nil
        }
    }

    /// The switch uses the same refusal as the engine. A future locked rule can also hold it, without a timer running.
    static func switchRestriction(blocking: BlockingController?, sessionLocked: Bool) -> String? {
        if sessionLocked { return "Une séance est verrouillée. Ouvrez Garde-fous pour voir sa fin." }
        guard let blocking else { return nil }
        if blocking.moduleOffRuleStop == .locked {
            return "Une règle ou une séance est verrouillée. Consultez ses horaires dans Garde-fous."
        }
        guard blocking.moduleOffRefusal != nil else { return nil }
        if blocking.activeBlocks.contains(where: { $0.lock == .password }) {
            return "Dans Garde-fous, débloquez d’abord la liste avec son mot de passe."
        }
        if blocking.activeBlocks.contains(where: { $0.lock == .typing }) {
            return "Dans Garde-fous, arrêtez le blocage en recopiant le texte demandé."
        }
        return "Un verrou empêche la désactivation. Ouvrez Garde-fous pour en voir la durée."
    }

    private func row(_ module: GoalongModule) -> some View {
        let parts = Self.parts(of: module)
        let on = parts.contains { modules.isEnabled($0) }
        let restriction = Self.switchRestriction(blocking: parts.contains(.blocking) ? blockingController ?? blocking.controller : nil,
                                                 sessionLocked: parts.contains(.concentration) && concentration.controller?.hasLockedBlock == true)
        return HStack(alignment: .center, spacing: 12) {
            // R-98 (R4d-13): the icon sits on the title's line in every row, also in the taller Concentration row.
            HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: module.symbol).font(.system(size: 14, weight: .medium)).foregroundStyle(LHTheme.secondaryText)
                .frame(width: 22).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(module.title).font(.system(size: 13, weight: .medium))
                Text(restriction ?? module.summary)
                    .font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                // Concentration's data delete sits in its own row, not under every module.
                // Says which data stay on this Mac before offering to delete them (UI-46), then the link on its own line (UI-9 C).
                if parts.contains(.concentration) {
                    let refusal = Self.deletionRefusal(concentration)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(Self.concentrationKeptData).font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                        if let refusal {
                            Text(refusal).font(.callout).foregroundStyle(LHTheme.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        // UI-13C (42): the link says what it deletes.
                        Button("Supprimer les données des séances…", role: .destructive) { confirmingDelete = true }
                            .buttonStyle(.link).font(.system(size: 12))
                            .foregroundStyle(refusal == nil && concentration.hasStoredData ? LHTheme.danger : LHTheme.secondaryText)
                            // R-77 (R9C-54): held back, with the reason, when there is nothing to delete.
                            .disabled(refusal != nil || !concentration.hasStoredData)
                            .help(refusal ?? (concentration.hasStoredData ? "" : "Aucune donnée de séance sur ce Mac."))
                            .onAppearWhenShown { concentration.refreshHasData() }
                    }.padding(.top, 2).padding(.bottom, 6) // The red link keeps clear of the row's divider (UI-11C).
                }
            }
            }
            Spacer(minLength: 12)
            if on {
                // R7 (42): a bordered secondary button, so « Ouvrir » reads as clickable (UI-17A).
                Button("Ouvrir") { onOpen(section(module)) }.buttonStyle(LHSecondaryButtonStyle())
                    // R-265: VoiceOver names the module, not five bare « Ouvrir ».
                    .accessibilityLabel(Self.openAccessibilityLabel(module))
                    .accessibilityIdentifier("settings-module-open-\(module.rawValue)")
            }
            Toggle(module.title, isOn: Binding(get: { on }, set: { value in switchRow(module, value) }))
                .toggleStyle(.goalongSwitchOnly).fixedSize()
                .disabled(restriction != nil)
                .accessibilityHint(restriction ?? module.summary)
                .accessibilityIdentifier("settings-module-\(module.rawValue)")
        }
        .padding(.horizontal, LHTheme.cardInset).padding(.vertical, 10).frame(minHeight: 60)
    }

    static func deletionRefusal(_ runtime: ConcentrationRuntime) -> String? {
        if runtime.controller?.hasLockedBlock == true { return "La suppression sera possible à la fin du blocage." }
        if runtime.hasProtectedSession { return "Arrêtez la séance protégée avant de supprimer ses données." }
        return nil
    }

    /// T-050 lot C: the parts one row switches. « Garde-fous » = Blocage + Concentration.
    static func parts(of module: GoalongModule) -> [GoalongModule] { module == .blocking ? GoalongModule.guardrailParts : [module] }

    /// One switch for « Garde-fous »: every stop is asked first (each distinct stop once), then everything is applied.
    /// A refusal or a cancelled stop changes nothing.
    private func switchRow(_ module: GoalongModule, _ value: Bool) {
        let parts = Self.parts(of: module)
        // T-059 lot 2: switching Garde-fous off stops its protected rules, running or not: their stop first.
        var askedRuleStop = false
        let ruleKeys = (blockingController ?? blocking.controller)?.moduleOffRuleKeys ?? [nil]
        if !value, parts.contains(.blocking), let lock = (blockingController ?? blocking.controller)?.moduleOffRuleStop, lock != .locked,
           !RuleStopGrant.shared.covers(lock, keys: ruleKeys) {
            guard RuleStopGrant.confirm(lock, keys: ruleKeys, action: "Désactiver \(module.title)") else { return }
            askedRuleStop = true
        }
        defer { if askedRuleStop { RuleStopGrant.shared.revoke() } }
        // The runtime's own check reads this flag; the stops come next, so the refusal test lets them through.
        concentration.surveillanceOffConfirmed = !value
        let plan = GuardrailSwitchPlan.plan(parts: parts, turningOn: value, isEnabled: { modules.isEnabled($0) },
                                            refuses: { modules.refusesDisabling($0) }, step: { Self.surveillanceStep($0) ?? .allow })
        concentration.surveillanceOffConfirmed = false
        guard case .go(let stops, _) = plan else { return }
        var answers: [Bool] = []
        for stop in stops {
            let accepted = JevStopGate.confirm(action: "Désactiver \(module.title)", step: stop)
            answers.append(accepted)
            if !accepted { return }
        }
        for part in GuardrailSwitchPlan.parts(plan, stopAnswers: answers) where !turn(part, value) { return }
    }

    /// Applies one part. The stops were already passed.
    private func turn(_ module: GoalongModule, _ value: Bool) -> Bool {
        // The stops were passed (or nothing to ask): the runtime's own check lets this one off through.
        concentration.surveillanceOffConfirmed = !value && module == .concentration
        modules.setEnabled(module, value)
        concentration.surveillanceOffConfirmed = false
        onChange(module, value)
        return modules.isEnabled(module) == value
    }

    private func section(_ module: GoalongModule) -> DashboardSection {
        switch module {
        case .blocking: return .blocking
        case .concentration: return .concentration
        case .ambiance: return .ambiance
        case .braise: return .braise
        }
    }
}
#endif
