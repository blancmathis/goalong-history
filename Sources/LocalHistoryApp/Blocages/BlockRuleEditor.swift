#if os(macOS)
import AppKit
import SwiftUI
import LocalHistoryCore

/// Observes an object that may be absent (a module that is off): the content is drawn again on each of its
/// changes, and still draws without it.
struct ObservedOptional<Object: ObservableObject, Content: View>: View {
    let object: Object?
    let content: (Object?) -> Content

    init(object: Object?, @ViewBuilder content: @escaping (Object?) -> Content) {
        self.object = object
        self.content = content
    }

    var body: some View {
        if let object { Present(object: object, content: content) } else { content(nil) }
    }

    private struct Present: View {
        @ObservedObject var object: Object
        let content: (Object?) -> Content
        var body: some View { content(object) }
    }
}

/// The one window of « Blocages » (T-050 A1, spec `t050/spec.md`): the same frame for a new rule, a rule, Jev and a
/// session. Three titled boxes, always in this order — « Quand », « Quoi », « Arrêt » — and one footer. A block that
/// the engine cannot do for this « Quand » stays shown, greyed, with a sentence that says why; a stop level a session's
/// engine refuses is hidden (T-050 B2, P4), a rule's stays greyed. The engines
/// keep every check and every refusal: « Toujours » and « Horaires » write ranges through `BlockRulePlan`, a « Séance »
/// starts through `BlockingNowStart` (Continu without an intention) or Concentration (Pomodoro, or an intention).
@MainActor struct BlockRuleEditor: View {
    enum Subject: Identifiable {
        case new
        /// A one-off block, independent of the last Pomodoro or prepared session.
        case quickBlock
        case session(FocusComposerDraft)
        case rule(BlockRule)
        case jev
        /// A prepared session (T-050 B2), saved or the last one started.
        case prepared(PreparedSession)
        /// A new rule already filled: a template or a copy (T-050 B2b, A1 and A8).
        case preset(BlockRulePreset)

        var id: String {
            switch self {
            case .new: return "new"
            case .quickBlock: return "quick-block"
            case .session: return "session"
            case .rule(let rule): return "rule-\(rule.id)"
            case .jev: return "jev"
            case .prepared(let session): return "prepared-\(session.id)"
            case .preset(let preset): return "preset-\(preset.id)"
            }
        }
    }

    enum Trigger: Hashable, CaseIterable {
        case always, schedule, session
        var title: String {
            switch self {
            case .always: return "Toujours"
            case .schedule: return "Planifié"
            case .session: return "Séance"
            }
        }
    }

    static let width: CGFloat = 660
    /// The « Jev » sheet keeps only what all rules share (T-050 B1 point 8).
    static let jevTitle = "Réglages de la surveillance"
    static let surveillanceToggle = "Prévenir quand je décroche"
    static let surveillanceHelp = "Un rappel quand une distraction dure, puis un voile sur l’écran si elle continue."
    static let surveillanceSetupReason = "La surveillance demande d’abord la clé de Jev et l’historique local."
    static let alwaysSentence = "Actif tout le temps, jusqu’à ce que vous l’arrêtiez."
    /// Product question raised in T-050: a locked rule without an end would never stop.
    static let alwaysLockedReason = "Une règle « Toujours » verrouillée ne s’arrêterait jamais."
    /// A range typed by hand in « Horaires » with the form of « Toujours » (every day, 00:00 → 24:00) and « Verrouillé ».
    static let hoursAlwaysLockedReason = "Tous les jours, de 00:00 à 24:00, c’est une règle « Toujours » : verrouillée, elle ne s’arrêterait jamais. Changez les heures ou le niveau d’arrêt."
    static let focusLockReason = "En séance de travail, l’arrêt est libre ou verrouillé. Les autres choix sont dans « Blocage ponctuel »."
    static let focusScreenReason = "Pour régler l’écran, choisissez « Blocage ponctuel »."
    static let freezeScreenReason = "Tout le Mac couvre déjà l’écran."
    static let freezeLockReason = "Tout le Mac est toujours verrouillé."
    static let wholeMacReason = "Tout le Mac ne se bloque que dans un « Blocage ponctuel »."
    /// A session started without an intention still needs one for Concentration.
    static let defaultIntent = "Séance"

    let subject: Subject
    var blocking: BlockingController?
    var braise: BraiseController?
    var focus: ConcentrationController?
    /// Fixed in the gallery and the tests; the clock otherwise.
    var now: Date?
    /// The gallery shows the whole form: it replaces the height limit of the sheet.
    var maxHeight: CGFloat?
    var onOpenRecording: () -> Void
    var onOpenWork: () -> Void
    var onPrepareRed: () -> Void
    var onClose: () -> Void
    /// Where « Enregistrer pour plus tard » and « Relancer » keep the sessions; renders give their own.
    let preparedStore: PreparedSessionStore
    @State private var sessionMode: SessionMode

    @State private var trigger: Trigger
    @State private var draft: BlockRuleDraft
    @State private var refusal: String?
    @State private var unreadableFields: Set<String> = []
    @State private var confirmingDelete = false
    // Séance
    @State private var sessionDraft: FocusComposerDraft
    /// « Pendant »: a length in minutes. « Autre… » opens the precise input; the four shortcuts leave it closed.
    @State private var minutes = 60
    @State private var otherDuration = false
    @State private var wholeMac = false
    @State private var freezeMode: BlockFreeze.Mode = .shield
    @State private var kept: [BlockAppRule] = []
    @State private var picking = false
    @State private var settingPassword = false
    @State private var confirmingLock = false
    @State private var confirmingFreeze = false
    @State private var confirmingFocusLock = false
    @State private var confirmingJev = false
    @State private var showEffects = false
    // Séance préparée (T-050 B2)
    @State private var naming = false
    @State private var name = ""
    /// The window as it opened: a click outside asks first once it differs.
    private let initial: Snapshot
    @State private var configuringJev = false
    private enum LinkedSettings { case recording, work }
    @State private var requestedSettings: LinkedSettings?
    @State private var confirmingLeave = false
    /// The plan the open alert promises: a click on it keeps this end (R5-regressions-01).
    @State private var pending: BlockingNowPlan?
    @State private var pendingFreezePromise: BlockingFreezePromise?
    @State private var pendingFreezeAt = GoalongToday.now

    init(subject: Subject, blocking: BlockingController?, braise: BraiseController?, focus: ConcentrationController?,
         now: Date? = nil, trigger: Trigger? = nil, draft startDraft: BlockRuleDraft? = nil, maxHeight: CGFloat? = nil, sessionDraft: FocusComposerDraft? = nil,
         preparedStore: PreparedSessionStore? = nil, sessionMode startMode: SessionMode? = nil, onOpenRecording: @escaping () -> Void = {},
         onOpenWork: @escaping () -> Void = {}, onPrepareRed: @escaping () -> Void = {}, onClose: @escaping () -> Void) {
        self.subject = subject
        self.blocking = blocking
        self.braise = braise
        self.focus = focus
        self.now = now
        self.maxHeight = maxHeight
        self.onOpenRecording = onOpenRecording
        self.onOpenWork = onOpenWork
        self.onPrepareRed = onPrepareRed
        self.onClose = onClose
        self.preparedStore = preparedStore ?? .shared
        // Nil = the remembered session draft (the app). A render gives a fixed one: it reads no preference.
        var first = Trigger.schedule, composer = sessionDraft, rule = BlockRuleDraft()
        switch subject {
        case .new: break
        case .quickBlock:
            first = .session
            composer = FocusComposerDraft()
        case .session(let value):
            first = .session; composer = value
            rule.listIDs = value.blockListIds
            rule.lock = value.lock ? .locked : .free
        case .rule(let value): first = value.key.isAlways ? .always : .schedule; rule = BlockRuleDraft(value)
        case .jev: break
        case .prepared(let value): first = .session; composer = value.composer; rule = value.ruleDraft
        case .preset(let value):
            first = value.trigger; rule = value.draft
            if first == .session { composer = FocusComposerDraft() }
        }
        switch subject {
        case .rule, .prepared, .preset: break
        case .new, .quickBlock, .session, .jev: if (trigger ?? first) == .session { rule.surveillance = Self.sessionSurveillance }
        }
        let clock = now ?? GoalongToday.now
        var start = Snapshot(trigger: trigger ?? first, draft: startDraft ?? rule, session: composer ?? .remembered(),
                             minutes: 60, wholeMac: false, freezeMode: .shield, kept: [], name: "")
        if case .preset(let value) = subject, let minutes = value.minutes { start.minutes = minutes }
        if case .quickBlock = subject { start.minutes = 25 }
        if case .prepared(let value) = subject {
            (start.name, start.wholeMac, start.freezeMode, start.kept) = (value.name, value.wholeMac, value.freezeMode, value.kept)
            start.minutes = Self.minutes(of: value.span, now: clock)
        }
        _trigger = State(initialValue: start.trigger)
        _sessionDraft = State(initialValue: start.session)
        // T-057 idée 2: the app opens a new session on the last type used (« Séance de travail » the first time). A given
        // draft (a render, a prepared session, a preset) opens on the type it already implies.
        var firstMode = SessionMode.implied(kind: start.session.kind, intent: start.session.intent, focusAvailable: focus != nil)
        if case .prepared(let value) = subject { firstMode = value.mode }
        if sessionDraft == nil, trigger == nil, startDraft == nil {
            switch subject {
            case .new, .session: firstMode = focus == nil ? .block : SessionMode.remembered()
            default: break
            }
        }
        let mode = startMode ?? firstMode
        start.sessionMode = mode
        initial = start
        _sessionMode = State(initialValue: mode)
        _draft = State(initialValue: start.draft)
        _minutes = State(initialValue: start.minutes)
        _otherDuration = State(initialValue: !Self.shortcuts.contains(start.minutes))
        _name = State(initialValue: start.name)
        _wholeMac = State(initialValue: start.wholeMac)
        _showEffects = State(initialValue: start.draft.hasRedPart || start.draft.surveillance != nil)
        _freezeMode = State(initialValue: start.freezeMode)
        _kept = State(initialValue: start.kept)
    }

    /// The prepared session this window opened, if any.
    private var prepared: PreparedSession? {
        if case .prepared(let session) = subject { return session }
        return nil
    }

    /// A saved prepared session: « Modifier la séance », with « Enregistrer » and « Supprimer ».
    private var savedPrepared: PreparedSession? {
        prepared.flatMap { preparedStore.contains($0.id) ? $0 : nil }
    }

    /// « Surveillance » in a new session: checked as in the last one started (T-050 B1 point 4).
    static var sessionSurveillance: JevInterventionSettings? {
        let store = JevSurveillanceStore.shared
        return store.error == nil && store.document.sessionDefault ? store.document.sessionSettings : nil
    }

    private var rule: BlockRule? {
        if case .rule(let rule) = subject { return rule }
        return nil
    }

    private var isQuickBlock: Bool {
        if case .quickBlock = subject { return true }
        return false
    }

    /// An existing rule or a direct one-off block keeps its trigger.
    var triggerIsFixed: Bool {
        switch subject {
        case .rule, .prepared, .quickBlock: return true
        case .new, .session, .jev, .preset: return false
        }
    }

    var title: String {
        if savedPrepared != nil { return "Modifier la séance" }
        if trigger == .session { return isQuickBlock ? "Bloquer maintenant" : "Nouvelle séance" }
        switch subject {
        case .rule, .jev: return "Modifier la règle"
        case .new, .session, .quickBlock, .prepared, .preset: return "Nouvelle règle"
        }
    }

    /// « Quand » once the rule exists: only its choice stays shown, the others are hidden (T-050 B2 point 5).
    static func whenOptions(fixed: Bool, current: Trigger) -> [Trigger] {
        fixed ? [current] : Trigger.allCases
    }

    /// « Arrêt » of a session shows only the levels its engine has (P4): the impossible ones are hidden, with their
    /// reason under the control. Rules keep every level, greyed with its reason.
    var stopChoices: [BlockLock] {
        guard trigger == .session else { return BlockLock.ordered }
        return BlockLock.ordered.filter { lockUnavailable($0) == nil || $0 == stopLevel }
    }

    /// What the window holds: a change from the opening asks before a click outside closes it.
    struct Snapshot: Equatable {
        var trigger: Trigger
        var draft: BlockRuleDraft
        var session: FocusComposerDraft
        var minutes: Int
        var wholeMac: Bool
        var freezeMode: BlockFreeze.Mode
        var kept: [BlockAppRule]
        var name: String
        var sessionMode: SessionMode? = nil
    }

    /// A click outside closes the window at once until something changed; then it asks first.
    static func isDirty(initial: Snapshot?, now: Snapshot) -> Bool { initial.map { $0 != now } ?? false }

    private var snapshot: Snapshot {
        Snapshot(trigger: trigger, draft: draft, session: sessionDraft, minutes: minutes, wholeMac: wholeMac,
                 freezeMode: freezeMode, kept: kept, name: name, sessionMode: sessionMode)
    }

    /// The window as a prepared session: what « Enregistrer pour plus tard » keeps, and what « Relancer » starts again.
    func preparedSession(id: UUID = UUID(), name: String = "") -> PreparedSession {
        var value = PreparedSession(id: id, name: name)
        value.sessionMode = sessionMode
        value.pomodoro = usesFocus && sessionDraft.kind == .pomodoro
        switch sessionDraft.rhythm {
        case .classic: value.rhythm = 0
        case .long: value.rhythm = 1
        case .custom: value.rhythm = 2
        }
        (value.work, value.shortBreak, value.longBreak, value.every) = (sessionDraft.work, sessionDraft.shortBreak,
                                                                        sessionDraft.longBreak, sessionDraft.every)
        value.cycles = sessionDraft.cycles
        value.intent = usesFocus ? intent : ""
        value.span = .minutes(minutes)
        value.listIDs = freezing ? [] : chosenIDs
        value.blockDuringBreaks = value.pomodoro && sessionDraft.blockDuringBreaks
        value.wholeMac = freezing
        value.freezeMode = freezeMode
        value.kept = kept
        let screen = screenUnavailable == nil
        value.red = screen && draft.red
        value.intensity = draft.intensity
        value.brightness = screen ? draft.brightness : nil
        value.surveillance = draft.surveillance
        value.lock = stopLevel
        value.passwordProfileID = stopLevel == .password ? draft.passwordProfileID : nil
        value.pause = freezing ? nil : draft.pause
        return value
    }

    private var cap: CGFloat { maxHeight ?? min(680, (NSScreen.main?.visibleFrame.height ?? 900) * 0.75) }

    // MARK: Engines

    private var intent: String { sessionDraft.intent.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// Pomodoro, or an intention: the session runs in Concentration. Continu without an intention is a block.
    var usesFocus: Bool {
        guard focus != nil else { return false }
        return sessionMode == .work
    }
    /// The choice as a binding: « Blocage ponctuel » has no Pomodoro, so choosing it puts the rhythm back to Continu.
    private var sessionModeChoice: Binding<SessionMode> {
        Binding(get: { sessionMode }, set: { sessionMode = $0; if $0 == .block { sessionDraft.kind = .free } })
    }
    private var freezing: Bool { trigger == .session && wholeMac && !usesFocus }
    private var lists: [BlockList] { blocking?.lists ?? [] }
    private var chosenIDs: [UUID] { lists.map(\.id).filter(draft.listIDs.contains) }
    private var missingListIDs: Set<UUID> {
        guard prepared != nil, !freezing else { return [] }
        return draft.listIDs.subtracting(lists.map(\.id))
    }
    private var needsFocus: Bool { prepared != nil && sessionMode == .work && focus == nil }

    /// Why the « Bloquer » block is greyed for this « Quand ». Nil = it works.
    var blockUnavailable: String? {
        nil
    }

    /// Why the red screen and the brightness are greyed for this « Quand ». Nil = they work.
    var screenUnavailable: String? {
        switch trigger {
        case .session:
            if usesFocus { return Self.focusScreenReason }
            if wholeMac { return Self.freezeScreenReason }
        case .always, .schedule: break
        }
        if braise == nil { return "L’écran rouge n’est pas prêt sur ce Mac." }
        return nil
    }

    /// Why a stop level is greyed for this « Quand ». Nil = the engine has it.
    func lockUnavailable(_ lock: BlockLock) -> String? {
        switch trigger {
        case .always: if lock == .locked, !keepsAlwaysLock { return Self.alwaysLockedReason }
        case .session:
            if freezing { return lock == .locked ? nil : Self.freezeLockReason }
            if usesFocus {
                if lock == .typing || lock == .password { return Self.focusLockReason }
                if lock == .locked {
                    if !sessionDraft.canLock { return "Une séance sans fin ne peut pas être verrouillée." }
                    if chosenIDs.isEmpty { return "Le verrou porte sur les listes bloquées : choisissez-en une." }
                }
            }
        case .schedule: break
        }
        if lock == .password, blocking == nil { return "Le mot de passe vient du module Garde-fous." }
        return nil
    }

    /// A rule that already exists keeps its stored level in the form, even where a new rule could not have it: saving
    /// never weakens a stop in silence (T-050 lot A2). The engines still judge any real weakening.
    private var keepsAlwaysLock: Bool { rule?.key.isAlways == true && rule?.key.lock == .locked }

    /// The level the engine receives: the chosen one, or the nearest one it has.
    var stopLevel: BlockLock {
        if freezing { return .locked }
        if let rule, draft.lock == rule.key.lock { return draft.lock }
        if let prepared, draft.lock == prepared.lock { return draft.lock }
        return lockUnavailable(draft.lock) == nil ? draft.lock : .free
    }

    /// « Horaires » only: every day, 00:00 → 24:00, « Verrouillé ». Refused with its reason, never turned into « Libre ».
    var hoursAlwaysLocked: Bool {
        trigger == .schedule && draft.weekdays == Set(1...7) && draft.startMinute == 0 && draft.endMinute == 1_440
            && draft.lock == .locked && !keepsAlwaysLock
    }

    /// Why « Enregistrer » is greyed for a rule. Nil = the engines may judge it.
    var ruleProblem: String? {
        if hoursAlwaysLocked { return Self.hoursAlwaysLockedReason }
        return ruleDraft.problem
    }

    private var showsConsent: Bool {
        trigger != .session
            && RedScreenRangeEditor.showsConsent(lock: stopLevel, needed: BlockingRuntime.shared.guardNeedsConsent)
    }

    // MARK: Body

    var body: some View {
        if case .jev = subject { jevBody } else { ruleBody }
    }

    /// The « Jev » sheet: only what every rule shares — consent, connection, work context (T-050 B1 point 8).
    private var jevBody: some View {
        VStack(spacing: 0) {
            GoalongSheetScroll(cap: cap) {
                VStack(alignment: .leading, spacing: 16) {
                    Text(Self.jevTitle).font(LHTheme.sheetTitleFont).tracking(-0.4).accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("block-rule-title")
                    LHCard {
                        JevMonitoringPage(onOpenRecording: { requestSettings(.recording) }, onOpenWork: { requestSettings(.work) },
                                          part: .when)
                    }
                }
                .padding(28)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            GoalongSheetFooter(inset: 28) {
                Spacer()
                // Jev's global settings are written as they change: there is nothing to cancel or to save.
                Button("Fermer", action: closeJev).buttonStyle(LHPrimaryButtonStyle()).keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("block-rule-close")
            }
        }
        .font(.system(size: 13))
        .frame(width: Self.width)
        .background(LHTheme.pageBackground)
        .foregroundStyle(LHTheme.text)
        .goalongDismissOnOutsideClick(onCancel: closeJev)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("block-rule-editor")
    }

    private func closeJev() {
        if case .jev = subject { onClose() } else { configuringJev = false }
    }

    private func requestSettings(_ destination: LinkedSettings) {
        if case .jev = subject {
            openSettings(destination)
        } else {
            requestedSettings = destination
            configuringJev = false
        }
    }

    private func finishConfiguringJev() {
        guard let requestedSettings else { return }
        if Self.isDirty(initial: initial, now: snapshot) || !unreadableFields.isEmpty {
            confirmingLeave = true
        } else {
            openSettings(requestedSettings)
        }
    }

    private func openSettings(_ destination: LinkedSettings) {
        requestedSettings = nil
        close()
        switch destination {
        case .recording: onOpenRecording()
        case .work: onOpenWork()
        }
    }

    private var ruleBody: some View {
        TimelineView(.periodic(from: Date(), by: 30)) { context in // wall: display tick
            let now = self.now ?? GoalongToday.timeline(context.date)
            ObservedOptional(object: blocking) { _ in
                ObservedOptional(object: braise) { _ in
                    ObservedOptional(object: focus) { _ in
                        VStack(spacing: 0) {
                            GoalongSheetScroll(cap: cap) {
                                VStack(alignment: .leading, spacing: 16) {
                                    HStack {
                                        Text(title).font(LHTheme.sheetTitleFont).tracking(-0.4).accessibilityAddTraits(.isHeader)
                                            .accessibilityIdentifier("block-rule-title")
                                        Spacer()
                                        if case .new = subject {
                                            BlockRuleTemplatesRow(lists: lists, onPick: applyTemplate)
                                        }
                                    }
                                    if isQuickBlock {
                                        box("Sites et apps", id: "what") { blockPart }
                                        box("Durée", id: "when") { durationRow }
                                    } else {
                                        box("Quand", id: "when") { whenBox(now: now) }
                                        box("Quoi", id: "what") { whatBox }
                                    }
                                    box("Arrêt", id: "stop") { stopBox }
                                    if isQuickBlock { extraEffects }
                                    notes
                                }
                                .padding(28)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            // Out of the scroll (Mathis, 2026-11-21): a refused « Supprimer » or « Enregistrer » is
                            // always in view, never below the fold.
                            if let refusal {
                                GoalongNote(refusal, tone: .warning).accessibilityIdentifier("block-rule-refusal")
                                    .padding(.horizontal, 28).padding(.vertical, 10)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            sentence(now: now)
                            footer(now: now)
                        }
                    }
                }
            }
        }
        .font(.system(size: 13))
        .frame(width: Self.width)
        .background(LHTheme.pageBackground)
        .foregroundStyle(LHTheme.text)
        .onChange(of: trigger) { next in
            refusal = nil; braise?.endPreview()
            if rule == nil, next == .session, draft.surveillance == nil { draft.surveillance = Self.sessionSurveillance }
        }
        .onChange(of: draft.hasRedPart) { if $0 { showEffects = true } }
        .onDisappear { braise?.endPreview() }
        .goalongDismissOnOutsideClick(isDirty: { Self.isDirty(initial: initial, now: snapshot) || !unreadableFields.isEmpty }, onCancel: close)
        .sheet(isPresented: $configuringJev, onDismiss: finishConfiguringJev) {
            jevBody.goalongControls()
        }
        .alert("Quitter sans enregistrer ?", isPresented: $confirmingLeave) {
            Button("Continuer la modification", role: .cancel) { requestedSettings = nil }
            Button("Ouvrir les réglages", role: .destructive) {
                if let requestedSettings { openSettings(requestedSettings) }
            }
        } message: {
            Text("Ouvrir les réglages fermera cette fenêtre et supprimera les modifications en cours.")
        }
        .alert(savedPrepared == nil ? "Supprimer cette règle ?" : "Supprimer cette séance ?", isPresented: $confirmingDelete) {
            Button("Supprimer", role: .destructive) { delete() }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text(savedPrepared == nil ? "La règle et ses prochaines plages seront supprimées. Vos listes seront conservées." : "Les listes et les règles restent.")
        }
        .alert("Enregistrer la séance", isPresented: $naming) {
            TextField("Nom", text: $name).accessibilityIdentifier("block-rule-session-name")
            Button("Annuler", role: .cancel) {}
            Button("Enregistrer") { savePrepared(id: UUID(), name: name) }
        } message: {
            Text("Elle sera dans « Séances » et dans la barre des menus, prête à lancer.")
        }
        .alert((pending ?? blockPlan(at: now ?? GoalongToday.now)).lockTitle(stopLevel), isPresented: $confirmingLock) {
            Button("Annuler", role: .cancel) {}
            Button(stopLevel == .password ? "Protéger" : "Verrouiller") {
                if let pending, watchOnly { startWatch(pending) }
                else if let pending, let blocking { blocking.recordGuardConsent(); startBlock(pending, blocking) }
            }
        } message: {
            let plan = pending ?? blockPlan(at: now ?? GoalongToday.now)
            // « Surveillance » alone holds no list and no guard: its own words (T-050 B2b point 5).
            Text(watchOnly ? plan.watchLockMessage(stopLevel)
                           : GuardConsent.message(plan.lockMessage(stopLevel), needed: BlockingRuntime.shared.guardNeedsConsent))
        }
        .alert("Bloquer tout le Mac \(pendingFreeze.phrase(now: pendingFreezeAt)) ?", isPresented: $confirmingFreeze) {
            Button("Annuler", role: .cancel) {}
            Button("Bloquer") { freeze() }
        } message: {
            Text(GuardConsent.message("\(pendingFreeze.phrase(now: pendingFreezeAt).capitalizedFirst), seul\(kept.isEmpty || freezeMode != .shield ? " Goalong reste accessible" : "es les apps gardées restent accessibles"). Impossible d’annuler. Éteindre le Mac reste possible ; au redémarrage, le gel reprend.",
                                      needed: BlockingRuntime.shared.guardNeedsConsent))
        }
        .alert(JevMonitoringPage.consentTitle, isPresented: $confirmingJev) {
            Button("Annuler", role: .cancel) {}
            Button(JevMonitoringPage.consentButton) {
                JevMonitor.shared.setEnabled(true)
                if GoalongCapabilityConsentStore.shared.isEnabled(.jevMonitoring) { draft.surveillance = Self.defaultSurveillance }
            }
        } message: {
            Text(JevMonitoringPage.consentMessage)
        }
        .alert("Verrouiller chaque phase de travail ?", isPresented: $confirmingFocusLock) {
            Button("Annuler", role: .cancel) {}
            Button("Verrouiller") { BlockingRuntime.shared.recordGuardConsent(); beginFocus() }
        } message: {
            Text(FocusComposer.lockMessage(BlockingRuntime.shared))
        }
        .sheet(isPresented: $settingPassword) {
            if let blocking {
                BlockingPasswordSheet(controller: blocking, purpose: .create) { settingPassword = false }.goalongControls()
            }
        }
        // A container: without it the sheet's identifier replaces the ones of the footer buttons.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("block-rule-editor")
    }

    // MARK: Frame

    /// One titled box: the same for every « Quand ».
    private func box<Content: View>(_ title: String, id: String, @ViewBuilder content: () -> Content) -> some View {
        LHCard {
            VStack(alignment: .leading, spacing: 14) {
                Text(title).font(LHTheme.cardTitleFont).accessibilityAddTraits(.isHeader)
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("block-rule-box-\(id)")
    }

    /// The label sits on the centre line of the first row of controls (32 points high).
    private func row<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .top, spacing: 16) {
            Text(label).font(.system(size: 13, weight: .medium)).foregroundStyle(LHTheme.secondaryText)
                .frame(width: 84, height: 32, alignment: .leading)
            content().frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func help(_ text: String, warning: Bool = false) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(warning ? LHTheme.warning : LHTheme.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// A block the engine does not allow here: shown, greyed, with its reason.
    private func greyed(_ reason: String?, id: String) -> some View {
        Group {
            if let reason { help(reason).accessibilityIdentifier("block-rule-reason-\(id)") }
        }
    }

    private var moduleOff: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Activez les listes pour choisir les sites et les apps à bloquer.").foregroundStyle(LHTheme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            Button("Activer les listes") { GoalongModuleStore.shared.setEnabled(.blocking, true) }
                .buttonStyle(LHSecondaryButtonStyle())
                .help("Activer le blocage de sites et d’apps dans Garde-fous")
                .accessibilityIdentifier("block-rule-enable-blocking")
        }
        .frame(minHeight: 32, alignment: .leading)
    }

    // MARK: Quand

    private func applyTemplate(_ preset: BlockRulePreset) {
        braise?.endPreview()
        refusal = nil
        wholeMac = false
        draft = preset.draft
        trigger = preset.trigger
        showEffects = preset.draft.hasRedPart
        if let length = preset.minutes {
            minutes = length
            otherDuration = !Self.shortcuts.contains(length)
        }
        if preset.trigger == .session {
            sessionMode = .block
            sessionDraft = FocusComposerDraft()
            if draft.surveillance == nil { draft.surveillance = Self.sessionSurveillance }
        }
    }

    @ViewBuilder private func whenBox(now: Date) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if let saved = savedPrepared {
                row("Nom") {
                    TextField("", text: $name).textFieldStyle(GoalongFieldStyle())
                        .goalongPlaceholder(saved.name, isEmpty: name.isEmpty)
                        .accessibilityLabel("Nom de la séance")
                        .accessibilityIdentifier("block-rule-session-name")
                        .frame(minHeight: 32)
                }
            }
            if triggerIsFixed {
                Text(trigger.title).font(.system(size: 13, weight: .medium))
                    .accessibilityIdentifier("block-rule-when")
            } else {
                GoalongSegmentedControl("Quand", selection: $trigger, options: Trigger.allCases) { $0.title }
                    .accessibilityIdentifier("block-rule-when")
            }
            switch trigger {
            case .always:
                help(Self.alwaysSentence).accessibilityIdentifier("block-rule-always")
            case .schedule:
                scheduleRows
            case .session:
                sessionRows(now: now)
            }
            if let rule, rule.lock != .free, case .running = rule.state {
                GoalongNote("Cette règle est en cours et protégée. Un changement qui l’affaiblit est refusé jusqu’à sa fin.",
                            symbol: rule.lock.symbol)
                    .accessibilityIdentifier("block-rule-protected")
            }
            if rule != nil, draft.listIDs.isEmpty, draft.hasRedPart {
                row("État") {
                    Toggle("Désactiver la règle", isOn: $draft.paused).toggleStyle(.goalongSwitchInline)
                        .frame(minHeight: 32)
                        .accessibilityIdentifier("block-rule-paused")
                }
            }
        }
    }

    private var hoursHint: String {
        if hoursAlwaysLocked { return Self.hoursAlwaysLockedReason }
        if draft.weekdays.isEmpty || draft.startMinute == draft.endMinute {
            return "Choisissez au moins un jour et deux heures différentes."
        }
        return draft.endMinute <= draft.startMinute ? "La plage finit le lendemain à \(BlockingFormat.rangeEnd(draft.endMinute))."
                                                    : "La plage commence et se termine le même jour."
    }

    private var scheduleRows: some View {
        VStack(alignment: .leading, spacing: 14) {
            row("Jours") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        ForEach(1...7, id: \.self) { day in
                            Toggle(BlockingFormat.weekdayShort[day - 1], isOn: Binding(get: { draft.weekdays.contains(day) }, set: { on in
                                if on { draft.weekdays.insert(day) } else { draft.weekdays.remove(day) }
                            })).toggleStyle(.goalongCheckbox)
                        }
                    }
                    .frame(minHeight: 32)
                    GoalongSegmentedControl("Raccourcis de jours",
                                            selection: Binding(get: { BraiseDayPreset(weekdays: draft.weekdays) },
                                                               set: { if let preset = $0 { draft.weekdays = preset.weekdays } }),
                                            options: BraiseDayPreset.allCases.map(Optional.some), title: { $0?.title ?? "" })
                }
            }
            row("Heures") {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 24) {
                        time("Début", minute: $draft.startMinute)
                        time("Fin", minute: Binding(get: { draft.endMinute % 1_440 }, set: { draft.endMinute = $0 == 0 ? 1_440 : $0 }))
                    }
                    .frame(minHeight: 32)
                    help(hoursHint, warning: hoursAlwaysLocked).accessibilityIdentifier("block-rule-hours-hint")
                }
            }
        }
    }

    private func time(_ title: String, minute: Binding<Int>) -> some View {
        HStack(spacing: 10) {
            Text(title)
            ScheduleTimeField(title: title, minute: minute, onValidity: { valid in
                if valid { unreadableFields.remove(title) } else { unreadableFields.insert(title) }
            })
        }
    }

    // MARK: Séance

    @ViewBuilder private func sessionRows(now: Date) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if needsFocus {
                HStack(spacing: 12) {
                    help("Cette séance de travail nécessite le module Concentration.")
                    Button("Activer les séances") { GoalongModuleStore.shared.setEnabled(.concentration, true) }
                        .buttonStyle(LHSecondaryButtonStyle()).fixedSize()
                        .accessibilityIdentifier("block-rule-enable-focus")
                }
            }
            if usesFocus, focus?.currentSession != nil {
                GoalongNote("Une séance est déjà en cours. Terminez-la pour en lancer une autre.")
                    .accessibilityIdentifier("block-rule-session-running")
            }
            if focus != nil {
                row("Type") {
                    SessionModeChoice(selection: sessionModeChoice, blockUnavailable: nil, workUnavailable: nil)
                }
            }
            if usesFocus {
            row("Rythme") {
                VStack(alignment: .leading, spacing: 10) {
                    GoalongSegmentedControl("Rythme", selection: $sessionDraft.kind, options: [.free, .pomodoro],
                                            unavailable: { $0 == .pomodoro && focus == nil ? "Pomodoro vient du module Concentration." : nil }) {
                        $0 == .free ? "Continu" : "Pomodoro"
                    }
                    .frame(minHeight: 32)
                    .accessibilityIdentifier("block-rule-rhythm")
                    if sessionDraft.kind == .pomodoro { phases }
                }
            }
            }
            row("Pendant") { durationRow }
            if focus != nil, usesFocus {
                row("Intention") {
                    VStack(alignment: .leading, spacing: 6) {
                        TextField("", text: $sessionDraft.intent)
                            .textFieldStyle(GoalongFieldStyle())
                            .goalongPlaceholder("Facultative. Sinon la séance s’appelle « Séance »", isEmpty: sessionDraft.intent.isEmpty)
                            .accessibilityLabel("Intention, facultative")
                            .accessibilityIdentifier("concentration-intent")
                            .frame(minHeight: 32)
                    }
                }
            }
        }
    }

    @ViewBuilder private var durationRow: some View {
        if sessionDraft.kind == .pomodoro {
            GoalongSegmentedControl("Cycles", selection: $sessionDraft.cycles, options: [nil, 2, 4, 6]) {
                $0.map { "\($0) cycles" } ?? "Jusqu’à l’arrêt"
            }
            .frame(minHeight: 32, alignment: .leading)
        } else {
            HStack(spacing: 14) {
                GoalongSegmentedControl("Durée", selection: durationChoice,
                                        options: Self.shortcuts.map(DurationChoice.minutes) + [.other]) {
                    switch $0 {
                    case .minutes(let value): return BlockingFormat.duration(minutes: value)
                    case .other: return "Autre…"
                    }
                }
                .accessibilityIdentifier("block-rule-duration")
                if otherDuration { otherDurationInput }
            }
            .frame(minHeight: 32, alignment: .leading)
        }
    }

    /// The four shortcuts, in minutes.
    static let shortcuts = [25, 60, 120, 240]
    /// « Autre… »: from 5 min to 12 h, in 5-minute steps.
    static let customRange = 5...720

    enum DurationChoice: Hashable { case minutes(Int), other }

    private var durationChoice: Binding<DurationChoice> {
        Binding(get: { otherDuration ? .other : .minutes(minutes) },
                set: {
                    switch $0 {
                    case .minutes(let value): otherDuration = false; minutes = value
                    case .other: otherDuration = true
                    }
                })
    }

    private var otherDurationInput: some View {
        HStack(spacing: 14) {
            Stepper(value: Binding(get: { minutes / 60 }, set: { setCustom(hours: $0, minutes: minutes % 60) }), in: 0...12) {
                Text("\(minutes / 60) h").monospacedDigit()
            }
            .fixedSize().accessibilityLabel("Heures").accessibilityIdentifier("block-rule-duration-hours")
            Stepper(value: Binding(get: { minutes % 60 }, set: { setCustom(hours: minutes / 60, minutes: $0) }), in: 0...55, step: 5) {
                Text("\(minutes % 60) min").monospacedDigit()
            }
            .fixedSize().accessibilityLabel("Minutes").accessibilityIdentifier("block-rule-duration-minutes")
        }
    }

    private func setCustom(hours: Int, minutes value: Int) {
        minutes = Self.clampedCustom(hours * 60 + value)
    }

    static func clampedCustom(_ total: Int) -> Int {
        let stepped = (total / 5) * 5
        return min(max(stepped, customRange.lowerBound), customRange.upperBound)
    }

    /// A prepared session saved with an end time (older versions) opens as the time left until that end.
    static func minutes(of span: PreparedSession.Span, now: Date) -> Int {
        switch span {
        case .minutes(let value): return value
        case .until(let minute):
            let left = PreparedSession.untilDate(minute: minute, now: now).timeIntervalSince(now) / 60
            return clampedCustom(Int(left.rounded()))
        }
    }

    private var phases: some View {
        VStack(alignment: .leading, spacing: 10) {
            GoalongSegmentedControl("Phases", selection: $sessionDraft.rhythm, options: [.classic, .long, .custom]) {
                switch $0 {
                case .classic: return "25 / 5"
                case .long: return "50 / 10"
                case .custom: return "Autre"
                }
            }
            if sessionDraft.rhythm == .custom {
                HStack(spacing: 14) {
                    stepper("Travail", value: $sessionDraft.work, range: 5...120, unit: "min")
                    stepper("Repos", value: $sessionDraft.shortBreak, range: 1...30, unit: "min")
                    stepper("Longue", value: $sessionDraft.longBreak, range: 5...60, unit: "min")
                    stepper("Toutes les", value: $sessionDraft.every, range: 2...8, unit: "")
                }
            }
        }
    }

    private func stepper(_ title: String, value: Binding<Int>, range: ClosedRange<Int>, unit: String) -> some View {
        Stepper(value: value, in: range) {
            Text("\(title) \(value.wrappedValue)\(unit.isEmpty ? "" : " \(unit)")").monospacedDigit()
        }
        .fixedSize()
    }

    // MARK: Quoi

    @ViewBuilder private var whatBox: some View {
        VStack(alignment: .leading, spacing: 14) {
            row("Bloquer") { blockPart }
            row("Surveillance") { surveillancePart }
            if usesFocus && trigger == .session {
                greyed(Self.focusScreenReason, id: "red")
            } else if freezing {
                greyed(Self.freezeScreenReason, id: "red")
            } else {
                extraEffects
            }
        }
    }

    /// Keep a simple block short. Existing effects open with their controls and stay named when folded.
    private var extraEffects: some View {
        GoalongDisclosureGroup(isQuickBlock ? "Autres options" : "Écran rouge et luminosité", isExpanded: $showEffects) {
            VStack(alignment: .leading, spacing: 12) {
                if isQuickBlock { row("Surveillance") { surveillancePart } }
                row("Écran rouge") { redPart }
                row("Luminosité") { brightnessPart }
                if let notice = braise?.previewNotice {
                    help(notice).accessibilityIdentifier("block-rule-preview-notice")
                }
            }
        }
        .collapsedSummary(effectsSummary)
        .onChange(of: showEffects) { if !$0 { braise?.endPreview() } }
    }

    private var effectsSummary: String? {
        var active: [String] = []
        if isQuickBlock && draft.surveillance != nil { active.append("Surveillance") }
        if draft.red { active.append("Écran rouge") }
        if draft.brightness != nil { active.append("Luminosité") }
        return active.isEmpty ? (isQuickBlock ? "Surveillance et écran" : nil) : active.joined(separator: " · ")
    }

    // MARK: Surveillance (T-050 B1 points 2 and 5)

    /// The settings a new « Surveillance » starts with: the last ones chosen for a session (the old ones after the
    /// migration).
    static var defaultSurveillance: JevInterventionSettings {
        JevSurveillanceStore.shared.document.sessionSettings
    }

    private var jevReady: Bool {
        JevActivationAvailability(hasKey: JevMonitor.shared.hasKey,
                                  localHistoryEnabled: GoalongCapabilityConsentStore.shared.isEnabled(.localComputerHistory)).isReady
    }

    /// What a press on the « Surveillance » switch does. Pure.
    enum SurveillanceStep: Equatable { case off, on(JevInterventionSettings), askConsent }

    /// Checking « Surveillance » without consent opens the consent request of the Jev page (point 5).
    /// Point 7: the sentence under « Arrêt » when « Surveillance » is checked with a stop other than « Libre ».
    static func surveillanceStopNote(_ draft: BlockRuleDraft, stop: BlockLock) -> String? {
        draft.surveillance != nil && stop != .free ? JevStopGate.editorText : nil
    }

    static func surveillanceStep(_ on: Bool, consented: Bool, defaults: JevInterventionSettings) -> SurveillanceStep {
        guard on else { return .off }
        return consented ? .on(defaults) : .askConsent
    }

    private func setSurveillance(_ on: Bool) {
        switch Self.surveillanceStep(on, consented: GoalongCapabilityConsentStore.shared.isEnabled(.jevMonitoring),
                                     defaults: Self.defaultSurveillance) {
        case .off: draft.surveillance = nil
        case .on(let settings): draft.surveillance = settings
        case .askConsent: confirmingJev = true
        }
    }

    /// The preset whose veils match the settings, if any.
    static func strength(of settings: JevInterventionSettings) -> JevEffectStrength? {
        guard settings.effectsEnabled else { return nil }
        let levels = settings.stages.map(\.intensity)
        return JevEffectStrength.allCases.first { $0.intensities == levels }
    }

    @ViewBuilder private var surveillancePart: some View {
        let consented = GoalongCapabilityConsentStore.shared.isEnabled(.jevMonitoring)
        let blocked = !consented && !jevReady && draft.surveillance == nil
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Toggle(Self.surveillanceToggle, isOn: Binding(get: { draft.surveillance != nil }, set: { setSurveillance($0) }))
                    .toggleStyle(.goalongSwitchInline).frame(minHeight: 32)
                    .disabled(blocked)
                    .accessibilityLabel("Surveillance")
                    .accessibilityIdentifier("block-rule-jev")
                if blocked {
                    Button("Configurer Jev…") { braise?.endPreview(); configuringJev = true }
                        .buttonStyle(LHQuietButtonStyle()).fixedSize()
                        .help(Self.surveillanceSetupReason)
                        .accessibilityHint(Self.surveillanceSetupReason)
                        .accessibilityIdentifier("block-rule-jev-setup")
                }
            }
            if let settings = draft.surveillance {
                GoalongSegmentedControl("Force", selection: Binding(get: { Self.strength(of: settings) }, set: { value in
                    guard let value, var next = draft.surveillance else { return }
                    next.applyStrength(value); next.effectsEnabled = true
                    draft.surveillance = next
                }), options: JevEffectStrength.allCases.map(Optional.some), title: { $0?.title ?? "" })
                    .frame(minHeight: 32, alignment: .leading)
                    .accessibilityIdentifier("block-rule-jev-strength")
                help(Self.surveillanceHelp)
                GoalongDisclosureGroup("Personnaliser") {
                    JevInterventionControls(settings: Binding(get: { draft.surveillance ?? settings },
                                                              set: { draft.surveillance = $0 }))
                }
                .accessibilityIdentifier("block-rule-jev-custom")
            }
        }
    }

    @ViewBuilder private var blockPart: some View {
        if let blocking {
            VStack(alignment: .leading, spacing: 6) {
                if !missingListIDs.isEmpty {
                    HStack(spacing: 10) {
                        help("Certaines listes de cette séance sont introuvables. Vérifiez la sélection.", warning: true)
                        Button("Retirer les absentes") { draft.listIDs.subtract(missingListIDs) }
                            .buttonStyle(LHQuietButtonStyle()).fixedSize()
                            .accessibilityIdentifier("block-rule-remove-missing-lists")
                    }
                }
                BlockingFlow(spacing: 8) {
                    ForEach(blocking.lists) { list in
                        BlockingListChip(list: list, selected: !freezing && draft.listIDs.contains(list.id)) {
                            wholeMac = false
                            if draft.listIDs.contains(list.id) { draft.listIDs.remove(list.id) } else { draft.listIDs.insert(list.id) }
                        }
                    }
                    BlockingNewListChip(source: blocking) { id in wholeMac = false; draft.listIDs.insert(id) }
                    if wholeMacUnavailable == nil, !isQuickBlock {
                        BlockingWholeMacChip(selected: freezing) { wholeMac.toggle() }
                            .accessibilityIdentifier("block-rule-whole-mac")
                    }
                }
                .frame(minHeight: 32, alignment: .leading)
                .disabled(blockUnavailable != nil)
                if let reason = blockUnavailable {
                    greyed(reason, id: "block")
                } else if freezing {
                    freezeRows
                } else {
                    if trigger == .session, sessionDraft.kind == .pomodoro, !chosenIDs.isEmpty {
                        Toggle("Aussi pendant les repos", isOn: $sessionDraft.blockDuringBreaks).toggleStyle(.goalongCheckbox)
                    }
                    if isQuickBlock, blocking.lists.isEmpty {
                        help("Créez une liste avec les sites, les apps ou les mots-clés à bloquer.")
                    } else if draft.listIDs.isEmpty, !draft.hasRedPart, draft.surveillance == nil, trigger != .session {
                        help("Choisissez une liste ou activez une option ci-dessous.")
                    }
                }
            }
        } else if let reason = blockUnavailable {
            greyed(reason, id: "block").frame(minHeight: 32, alignment: .leading)
        } else {
            moduleOff
        }
    }

    private var wholeMacUnavailable: String? {
        if trigger == .session, !usesFocus { return nil }
        return Self.wholeMacReason
    }

    private var freezeRows: some View {
        VStack(alignment: .leading, spacing: 10) {
            GoalongSegmentedControl("Écran", selection: $freezeMode, options: BlockFreeze.Mode.allCases) {
                $0 == .shield ? "Écran Goalong" : "Session verrouillée"
            }
            if freezeMode == .shield {
                BlockingFlow(spacing: 6) {
                    ForEach(kept) { app in
                        BlockingItemChip(item: .app(app), removable: true) { kept.removeAll { $0 == app } }
                    }
                    Button { picking = true } label: { Label("Garder une app", systemImage: "plus") }
                        .buttonStyle(LHQuietButtonStyle())
                        .accessibilityIdentifier("blocking-freeze-keep")
                        .popover(isPresented: $picking) {
                            BlockingAppPicker(excluded: Set(kept.map(\.bundleIdentifier))) { kept.append($0) }
                                .goalongMotion()
                        }
                }
            }
        }
    }

    private var redRange: ClosedRange<Double> {
        trigger == .session ? BraiseController.minimumHoldIntensity...1 : 0.05...1
    }

    @ViewBuilder private var redPart: some View {
        let reason = screenUnavailable
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Teinte rouge", isOn: Binding(get: { reason == nil && draft.red }, set: { draft.red = $0 }))
                .toggleStyle(.goalongSwitchInline).frame(minHeight: 32)
                .disabled(reason != nil)
                .accessibilityLabel("Écran rouge")
                .accessibilityIdentifier("block-rule-red")
            if reason == nil, draft.red {
                level("Rouge à", value: $draft.intensity, in: redRange, spoken: "Intensité du rouge") { value, holding in
                    braise?.showPreview(red: value, holding: holding)
                }
            }
            if let reason {
                // Jev: « Bloquer » already says it, once for the three blocks.
                if reason != blockUnavailable { greyed(reason, id: "red") }
                if braise == nil, trigger != .session || !usesFocus {
                    Button("Préparer l’écran rouge", action: onPrepareRed).buttonStyle(LHSecondaryButtonStyle())
                        .accessibilityIdentifier("block-rule-prepare-red")
                }
            }
        }
    }

    @ViewBuilder private var brightnessPart: some View {
        let reason = screenUnavailable ?? (braise?.canControlBrightness == false && draft.brightness == nil
            ? "Aucun écran de ce Mac ne peut être réglé par Goalong." : nil)
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Niveau fixé", isOn: Binding(get: { reason == nil && draft.brightness != nil },
                                                       set: { draft.brightness = $0 ? 0.4 : nil }))
                .toggleStyle(.goalongSwitchInline).frame(minHeight: 32)
                .disabled(reason != nil)
                .accessibilityLabel("Luminosité bloquée")
                .accessibilityIdentifier("block-rule-brightness")
            if reason == nil, let value = draft.brightness {
                level("Luminosité à", value: Binding(get: { value }, set: { draft.brightness = $0 }),
                      in: BrightnessLockRules.levelRange, spoken: "Luminosité bloquée") { value, holding in
                    braise?.showPreview(brightness: value, holding: holding)
                }
            }
            // The same sentence stands just above, under « Écran rouge »: it covers both blocks.
            if let reason, reason != screenUnavailable { greyed(reason, id: "brightness") }
        }
    }

    /// A slider with its live preview: the screen shows the value while it moves, and `previewHold` after it is let go.
    private func level(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>, spoken: String,
                       preview: @escaping (Double, Bool) -> Void) -> some View {
        BlockRuleLevel(title: title, value: value, range: range, spoken: spoken, preview: preview)
    }

    // MARK: Arrêt

    private var stopBox: some View {
        VStack(alignment: .leading, spacing: 8) {
            GoalongSegmentedControl("Arrêt", selection: Binding(get: { stopLevel }, set: { draft.lock = $0 }),
                                    options: stopChoices, unavailable: lockUnavailable) { $0.title }
                .accessibilityIdentifier("block-rule-stop")
            if freezing {
                BlockingLockExplainer(lock: .locked,
                                      text: freezeMode == .shield
                                          ? "Un écran Goalong couvre tout, sauf les apps gardées. Toujours verrouillé."
                                          : "macOS verrouille la session, et la reverrouille à chaque ouverture. Toujours verrouillé.")
            } else {
                BlockingLockExplainer(lock: stopLevel, text: stopLevel == .locked && draft.pause != nil ? PausePolicy.lockedText : nil,
                                      passwordName: chosenPasswordName)
            }
            if showsPauses { pauseRows }
            let reasons = BlockLock.ordered.compactMap { lock in lockUnavailable(lock).map { (lock, $0) } }
            ForEach(Array(Set(reasons.map(\.1))).sorted(), id: \.self) { reason in
                greyed(reason, id: "stop")
            }
            if stopLevel == .password, !freezing, let blocking {
                BlockingPasswordProfilePicker(controller: blocking, profile: $draft.passwordProfileID)
            }
            if stopLevel == .password, let blocking, draft.passwordProfileID == nil, !blocking.hasPassword {
                HStack(spacing: 10) {
                    Text("Pas encore de mot de passe.").font(.system(size: 12)).foregroundStyle(LHTheme.warning).fixedSize()
                    Button("Le choisir…") { settingPassword = true }
                        .buttonStyle(LHQuietButtonStyle()).fixedSize()
                        .accessibilityIdentifier("blocking-password-set")
                }
            }
            if let note = Self.surveillanceStopNote(draft, stop: stopLevel) {
                help(note).accessibilityIdentifier("block-rule-surveillance-stop")
            }
            if showsConsent {
                help(GuardConsent.text).accessibilityIdentifier("block-rule-guard-consent")
            }
        }
    }

    // MARK: Pauses (T-050 D1)

    /// A pause needs something the rule blocks or watches; a whole-Mac freeze has none (P4: hidden). A focus session
    /// carries its pauses on its blocks (D1b), so it needs a list.
    private var showsPauses: Bool {
        // A quick block always needs a list. Let the member configure pauses before picking one,
        // so selecting a list does not move the primary button under the pointer.
        if isQuickBlock, !lists.isEmpty { return true }
        return !freezing && (usesFocus ? !chosenIDs.isEmpty : (!draft.listIDs.isEmpty || draft.surveillance != nil))
    }

    /// The rule runs under a protected stop: its pauses can only go down (« Durcir seulement »).
    private var pausesHardenOnly: Bool {
        guard let rule else { return false }
        if rule.lock != .free, case .running = rule.state { return true }
        return rule.lists.contains { blocking?.isStricterOnly($0.id) == true }
    }

    /// Whether `next` may replace the opening pause now.
    private func pauseAllows(_ next: PausePolicy?) -> Bool {
        guard pausesHardenOnly else { return true }
        var simulated = draft
        simulated.setPause(next)
        return !simulated.pauseChanged || PauseEngine.weakening(simulated.originalPause, simulated.pause) == nil
    }

    private func pauseChange(_ change: (inout PausePolicy) -> Void) -> PausePolicy? {
        guard var next = draft.pause else { return nil }
        change(&next)
        return next
    }

    private func pauseBinding<T>(_ key: WritableKeyPath<PausePolicy, T>, fallback: T) -> Binding<T> {
        Binding(get: { draft.pause?[keyPath: key] ?? fallback },
                set: { value in
                    let next = pauseChange { $0[keyPath: key] = value }
                    if pauseAllows(next) { draft.setPause(next) }
                })
    }

    /// The highest value a stepper may reach: the opening one under « Durcir seulement ».
    private func pauseCap(_ key: KeyPath<PausePolicy, Int?>, _ range: ClosedRange<Int>) -> ClosedRange<Int> {
        guard pausesHardenOnly, let value = draft.originalPause?[keyPath: key] else { return range }
        return range.lowerBound...max(range.lowerBound, min(range.upperBound, value))
    }

    @ViewBuilder private var pauseRows: some View {
        let on = Binding(get: { draft.pause != nil },
                         set: { value in
                             let next = value ? (draft.originalPause ?? PausePolicy()) : nil
                             if pauseAllows(next) { draft.setPause(next) }
                         })
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Autoriser des pauses", isOn: on).toggleStyle(.goalongSwitchInline)
                .frame(minHeight: 28)
                .disabled(draft.pause == nil && !pauseAllows(PausePolicy()))
                .accessibilityIdentifier("block-rule-pause")
            if let pause = draft.pause {
                GoalongDisclosureGroup("Durée et limites des pauses") {
                    VStack(alignment: .leading, spacing: 10) { pauseSettings(pause) }
                }
                .collapsedSummary(pause.summary)
            }
            if pausesHardenOnly {
                greyed(PausePolicy.hardenOnlyReason, id: "pause")
            }
        }
    }

    @ViewBuilder private func pauseSettings(_ pause: PausePolicy) -> some View {
        let budgetRange = pauseCap(\.optionalBudget, PausePolicy.budgetRange)
        HStack(spacing: 14) {
            Stepper(value: pauseBinding(\.budgetMinutes, fallback: 10), in: budgetRange, step: pause.budgetMinutes < 10 ? 1 : 5) {
                Text("\(pause.budgetMinutes) min").monospacedDigit()
            }
            .fixedSize()
            .accessibilityIdentifier("block-rule-pause-budget")
            GoalongMenuPicker("Période", selection: pauseBinding(\.period, fallback: .day),
                              options: PausePolicy.Period.allCases.filter { period in
                                  pauseAllows(pauseChange { $0.period = period })
                              }.map { ($0, "par \($0.title)") })
                .fixedSize()
                .accessibilityIdentifier("block-rule-pause-period")
        }
        HStack(spacing: 14) {
            GoalongMenuPicker("Durée d’une pause", selection: pauseBinding(\.maxPauseMinutes, fallback: nil),
                              options: PausePolicy.longestChoices(budget: pause.budgetMinutes, current: pause.maxPauseMinutes)
                                  .filter { value in pauseAllows(pauseChange { $0.maxPauseMinutes = value }) }
                                  .map { ($0, $0.map { "Une pause ≤ \($0) min" } ?? "Pauses sans durée max") })
                .fixedSize()
                .accessibilityIdentifier("block-rule-pause-longest")
            GoalongMenuPicker("Nombre de pauses", selection: pauseBinding(\.maxPauses, fallback: nil),
                              options: ([nil] + (1...10).map { Optional($0) })
                                  .filter { value in pauseAllows(pauseChange { $0.maxPauses = value }) }
                                  .map { ($0, $0.map { FrenchCount.count($0, "pause", "pauses") + " au plus" } ?? "Sans nombre max") })
                .fixedSize()
                .accessibilityIdentifier("block-rule-pause-count")
        }
        HStack(spacing: 14) {
            GoalongMenuPicker("Avant une pause", selection: pauseBinding(\.gate, fallback: .none),
                              options: gateChoices(pause).map { ($0, "Avant : \($0.title.lowercased())") })
                .fixedSize()
                .accessibilityIdentifier("block-rule-pause-gate")
            if case .wait(let minutes) = pause.gate {
                Stepper(value: Binding(get: { minutes }, set: { value in
                            let next = pauseChange { $0.gate = .wait(minutes: value) }
                            if pauseAllows(next) { draft.setPause(next) }
                        }), in: PausePolicy.waitRange, step: minutes < 10 ? 1 : minutes < 60 ? 5 : 30) {
                    Text(BlockingFormat.duration(minutes: minutes)).monospacedDigit()
                }
                .fixedSize()
                .accessibilityIdentifier("block-rule-pause-wait")
            }
        }
        if stopLevel == .locked {
            Stepper(value: .constant(0), in: 0...0) { Text("Pauses en plus : 0").monospacedDigit() }
                .fixedSize().disabled(true)
                .accessibilityIdentifier("block-rule-pause-extra")
            greyed(PausePolicy.lockedExtraReason, id: "pause-extra")
        } else {
            let extra = pause.extraPerPeriod ?? PausePolicy.extraRange.upperBound
            Stepper(value: Binding(get: { extra }, set: { value in
                        let next = pauseChange { $0.extraPerPeriod = value }
                        if pauseAllows(next) { draft.setPause(next) }
                    }), in: pauseCap(\.extraPerPeriod, PausePolicy.extraRange)) {
                Text("Pauses en plus : \(extra) par \(pause.period.title)").monospacedDigit()
            }
            .fixedSize()
            .accessibilityIdentifier("block-rule-pause-extra")
            help(PausePolicy.extraHelp(passwordName: chosenPasswordName))
        }
    }

    /// « Mot de passe » is offered once a password exists (P4: hidden otherwise, the stop row says how to set it).
    private func gateChoices(_ pause: PausePolicy) -> [PausePolicy.Gate] {
        let wait: PausePolicy.Gate
        if case .wait = pause.gate { wait = pause.gate } else { wait = .wait(minutes: 5) }
        var choices: [PausePolicy.Gate] = [.none, wait, .typing]
        if blocking?.hasPassword == true || pause.gate == .password { choices.append(.password) }
        return choices.filter { gate in pauseAllows(pauseChange { $0.gate = gate }) }
    }

    // MARK: Notes and footer

    /// The named password profile the rule uses (L2); nil = the default password.
    private var chosenPasswordName: String? {
        guard stopLevel == .password, let id = draft.passwordProfileID else { return nil }
        return blocking?.passwordProfileName(id)
    }

    /// The rule in one sentence, with what its stop will ask (S3). « Verrouillé » is said as a warning.
    private var summaryDraft: BlockRuleDraft {
        var value = ruleDraft
        if trigger == .session, screenUnavailable != nil {
            value.red = false
            value.brightness = nil
        }
        return value
    }

    @ViewBuilder private func sentence(now: Date) -> some View {
        let summary = BlockRuleSentence.text(trigger: trigger, draft: summaryDraft, lists: lists, lock: stopLevel,
                                             passwordName: chosenPasswordName,
                                             session: trigger == .session ? sessionWords(now: now) : nil, now: now)
        if isQuickBlock, chosenIDs.isEmpty {
            if blocking?.lists.isEmpty == false {
                help("Choisissez au moins une liste pour commencer.")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 28).padding(.vertical, 10)
                    .accessibilityIdentifier("block-rule-hint")
            }
        } else if let text = summary, !primaryDisabled || trigger != .session || stopLevel == .locked {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if stopLevel == .locked { Image(systemName: BlockLock.locked.symbol).accessibilityHidden(true) }
                Text(text).fixedSize(horizontal: false, vertical: true)
            }
            .font(.system(size: 12, weight: stopLevel == .locked ? .medium : .regular))
            .foregroundStyle(stopLevel == .locked ? LHTheme.text : LHTheme.secondaryText)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 28).padding(.vertical, 10)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("block-rule-sentence")
        } else if let hint = footerHint(now: now) {
            help(hint)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 28).padding(.vertical, 10)
                .accessibilityIdentifier("block-rule-hint")
        }
    }

    private func sessionWords(now: Date) -> BlockRuleSentence.Session {
        guard usesFocus else { return .init(end: blockPlan(at: now).end, wholeMac: freezing) }
        return .init(end: focusEnd(now: now), rhythm: sessionDraft.kind == .pomodoro ? "en Pomodoro" : nil)
    }

    private func focusEnd(now: Date) -> Date? {
        var mode = sessionDraft
        if mode.kind == .free { mode.free = .minutes(minutes) }
        var session = FocusSession(intent: "·", mode: mode.mode, startedAt: now, events: [.init(kind: .start, at: now)])
        session.plannedEndAt = nil
        return FocusPhases.plannedEnd(session)
    }

    @ViewBuilder private var notes: some View {
        if trigger == .session {
            if usesFocus, let error = focus?.error {
                GoalongNote(FocusUIError.message(raw: error), tone: .warning).accessibilityIdentifier("block-rule-session-error")
            } else if !usesFocus, let error = blocking?.error {
                GoalongNote(error, tone: .warning).accessibilityIdentifier("block-rule-error")
            }
        }
    }

    private func footer(now: Date) -> some View {
        GoalongSheetFooter(inset: 28) {
            if rule != nil || savedPrepared != nil {
                Button("Supprimer", role: .destructive) { confirmingDelete = true }
                    .buttonStyle(LHQuietButtonStyle())
                    .accessibilityIdentifier("block-rule-delete")
            }
            Spacer()
            Button("Annuler", action: close).buttonStyle(LHSecondaryButtonStyle()).keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("block-rule-cancel")
            if let saved = savedPrepared {
                Button("Enregistrer") { savePrepared(id: saved.id, name: name) }
                    .buttonStyle(LHSecondaryButtonStyle())
                    .accessibilityIdentifier("block-rule-session-save")
            } else if trigger == .session && !isQuickBlock {
                // A prepared session starts when it is launched by hand.
                Button("Enregistrer pour plus tard…") { name = ""; naming = true }
                    .buttonStyle(LHSecondaryButtonStyle())
                    .disabled(primaryDisabled)
                    .accessibilityIdentifier("block-rule-session-keep")
            }
            Button(primaryTitle(now: now)) { primary(now: now) }
                .buttonStyle(LHPrimaryButtonStyle()).keyboardShortcut(.defaultAction)
                .disabled(primaryDisabled)
                .accessibilityIdentifier(trigger == .session ? "block-rule-start-session" : "block-rule-save")
        }
    }

    func primaryTitle(now: Date) -> String {
        if isQuickBlock { return stopLevel.protectsLists ? "Bloquer…" : "Bloquer" }
        guard trigger == .session else { return "Enregistrer" }
        return "Démarrer"
    }

    /// What the main button will do, in words: the end of the session, or why it cannot start.
    private func footerHint(now: Date) -> String? {
        guard trigger == .session else { return nil }
        if usesFocus {
            if focus?.currentSession != nil { return nil }
            return workSummary(end: focusEnd(now: now), now: now)
        }
        if watchOnly {
            let plan = blockPlan(at: now)
            return plan.startsLater ? BlockingFormat.period(from: plan.start, to: plan.end, now: now).capitalizedFirst
                                    : BlockingFormat.until(plan.end, now: now).capitalizedFirst
        }
        guard let blocking else { return "Activez les listes pour démarrer un blocage." }
        let hint = BlockingProtectionDetails.startHint(wholeMac: freezing, frozen: blocking.freeze != nil,
                                                       hasLists: !blocking.lists.isEmpty || sessionHoldsScreen,
                                                       anySelected: !chosenIDs.isEmpty || sessionHoldsScreen,
                                                       needsPassword: stopLevel == .password && !blocking.passwordAvailable(draft.passwordProfileID))
        if let hint { return hint }
        if freezing { return BlockingFreezePromise(end: blockPlan(at: now).end, now: now).phrase(now: now).capitalizedFirst }
        let plan = blockPlan(at: now)
        return plan.startsLater ? BlockingFormat.period(from: plan.start, to: plan.end, now: now).capitalizedFirst
                                : BlockingFormat.until(plan.end, now: now).capitalizedFirst
    }

    /// « Séance de travail » in one line: the intention, the timer and the end.
    private func workSummary(end: Date?, now: Date) -> String {
        let name = intent.isEmpty ? Self.defaultIntent : "« \(intent) »"
        let timer: String
        if sessionDraft.kind == .pomodoro {
            let phases = sessionDraft.mode
            timer = "Pomodoro \(phases.workMinutes) + \(phases.shortBreakMinutes) min"
        } else if case .open = sessionDraft.free {
            timer = "minuteur sans fin"
        } else {
            timer = "minuteur \(minutes) min"
        }
        return [name, timer, end.map { BlockingFormat.until($0, now: now) }].compactMap { $0 }.joined(separator: " · ")
    }

    private var sessionHoldsScreen: Bool { braise != nil && screenUnavailable == nil && draft.hasRedPart }
    /// A Continu session with « Surveillance » only: no list, no screen, no whole Mac. Jev watches it alone.
    private var watchOnly: Bool {
        trigger == .session && !usesFocus && !freezing && chosenIDs.isEmpty && !sessionHoldsScreen && draft.surveillance != nil
    }

    var primaryDisabled: Bool {
        switch trigger {
        case .always, .schedule: return ruleProblem != nil || !unreadableFields.isEmpty
        case .session:
            if needsFocus || !missingListIDs.isEmpty { return true }
            if prepared != nil, lockUnavailable(draft.lock) != nil { return true }
            if prepared != nil, !usesFocus, !freezing, draft.hasRedPart, screenUnavailable != nil { return true }
            if isQuickBlock && chosenIDs.isEmpty { return true }
            if usesFocus { return focus?.currentSession != nil }
            if watchOnly { return false }
            guard let blocking else { return true }
            if freezing { return blocking.freeze != nil }
            return (chosenIDs.isEmpty && !sessionHoldsScreen) || (stopLevel == .password && !blocking.passwordAvailable(draft.passwordProfileID))
        }
    }

    private func close() {
        braise?.endPreview()
        onClose()
    }

    private func savePrepared(id: UUID, name typed: String) {
        guard !primaryDisabled else { return }
        let clean = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        let session = preparedSession(id: id, name: clean.isEmpty ? (savedPrepared?.name ?? Self.defaultIntent) : clean)
        preparedStore.save(session)
        if let message = preparedStore.error { refusal = message; return }
        close()
    }

    /// Every session started from this window becomes « la dernière séance ».
    private func recordLast() {
        if !isQuickBlock { SessionMode.remember(sessionMode) }
        preparedStore.recordLast(preparedSession(id: prepared?.id ?? UUID(), name: prepared?.name ?? ""))
    }

    private func primary(now: Date) {
        guard !primaryDisabled else { return }
        switch trigger {
        case .always, .schedule: save()
        case .session: startSession(now: now)
        }
    }

    // MARK: Writes

    /// « Toujours » is a range of every day, 24 hours a day, in the current engines.
    var ruleDraft: BlockRuleDraft {
        var value = draft
        if trigger == .always { value.weekdays = Set(1...7); value.startMinute = 0; value.endMinute = 1_440 }
        value.lock = stopLevel
        return value
    }

    /// Both engines check before either writes (`BlockRulePlan.apply`); a refusal leaves the sheet open.
    private func save() {
        let consent = showsConsent
        let writes = BlockRulePlan.writes(ruleDraft, replacing: rule, lists: lists, red: braise?.ranges)
        if let refusal = BlockRulePlan.apply(writes, blocking: blocking, braise: braise, surveillance: .shared) {
            self.refusal = refusal
            return
        }
        // The consent is recorded only where its text was shown (T-048 B6).
        if consent { BlockingRuntime.shared.recordGuardConsent() }
        close()
    }

    private func delete() {
        if let saved = savedPrepared { preparedStore.delete(saved.id); close(); return }
        guard let rule else { return }
        let writes = BlockRulePlan.writes(nil, replacing: rule, lists: lists, red: braise?.ranges)
        if let refusal = BlockRulePlan.apply(writes, blocking: blocking, braise: braise, surveillance: .shared) {
            self.refusal = refusal
            return
        }
        close()
    }

    // MARK: Séance start

    /// The page's `now` moves every 30 s only: it draws the labels; a click reads the clock again.
    private func blockPlan(at date: Date) -> BlockingNowPlan {
        BlockingNowPlan(later: false, startAt: date, minutes: minutes, now: date)
    }

    private var pendingFreeze: BlockingFreezePromise {
        pendingFreezePromise ?? BlockingFreezePromise(end: blockPlan(at: pendingFreezeAt).end, now: pendingFreezeAt)
    }

    private func startSession(now: Date) {
        refusal = nil
        if usesFocus {
            if stopLevel == .locked { confirmingFocusLock = true } else { beginFocus() }
            return
        }
        let date = Date() // wall: page input; the controller moves it to its trusted frame
        if watchOnly {
            let plan = blockPlan(at: date)
            // « Surveillance » alone with a protected stop asks the same confirmation as the lists (F2).
            pending = plan
            if stopLevel.protectsLists { confirmingLock = true } else { startWatch(plan) }
            return
        }
        guard let blocking else { return }
        if freezing {
            let shown = blockPlan(at: date)
            pending = shown
            pendingFreezePromise = BlockingFreezePromise.alert(end: shown.end, click: date)
            pendingFreezeAt = date
            confirmingFreeze = true
            return
        }
        let shown = blockPlan(at: date)
        pending = shown
        if stopLevel.protectsLists { confirmingLock = true } else { startBlock(shown, blocking) }
    }

    private func startWatch(_ plan: BlockingNowPlan) {
        markSession(.own, id: UUID(), start: plan.start, end: plan.end)
        recordLast()
        close()
    }

    private func startBlock(_ promised: BlockingNowPlan, _ blocking: BlockingController) {
        let holds = sessionHoldsScreen ? braise : nil
        var session: UUID?
        if BlockingNowStart.run(promised, listIDs: chosenIDs, lock: stopLevel, pause: draft.pause,
                                passwordProfileID: stopLevel == .password ? draft.passwordProfileID : nil, controller: blocking, braise: holds,
                                red: draft.red, intensity: draft.intensity, brightness: draft.brightness,
                                refusal: BlockingNowComposer.refusal(.minutes(minutes), freeze: false), started: { session = $0 }) {
            // A block session carries the mark; the red screen alone has no session: the mark keeps its own end.
            if let session { markSession(.block, id: session) }
            else { markSession(.own, id: UUID(), start: promised.start, end: promised.end) }
            recordLast()
            close()
        }
    }

    private func freeze() {
        guard let blocking else { return }
        blocking.recordGuardConsent()
        // Never later than the alert said: an end the engine would push back is refused (B01-R1-02).
        guard let end = pendingFreeze.end(at: Date()) else { // wall: page input; the controller moves it to its trusted frame
            blocking.error = BlockingNowComposer.refusal(.minutes(minutes), freeze: true); return
        }
        blocking.startFreeze(until: end, mode: freezeMode, allowedApps: freezeMode == .shield ? kept : [])
        if blocking.freeze != nil { markSession(.own, id: UUID(), start: Date(), end: end); recordLast(); close() } // wall: same frame as `end`
    }

    /// Concentration: Pomodoro, or Continu with an intention. Without one, the session is named « Séance ».
    private func beginFocus() {
        guard let focus else { return }
        var mode = sessionDraft
        if mode.kind == .free { mode.free = .minutes(minutes) }
        let ids = chosenIDs
        do {
            focus.refresh()  // a new day replaces the plan before the link is checked
            try focus.startSession(intent: intent.isEmpty ? Self.defaultIntent : intent, mode: mode.mode,
                                   planItemId: focus.openPlanItemID(mode.planItemId), blockListIds: ids,
                                   blockDuringBreaks: mode.kind == .pomodoro && mode.blockDuringBreaks,
                                   lock: stopLevel == .locked && mode.canLock && !ids.isEmpty,
                                   pause: ids.isEmpty ? nil : draft.pause)
            sessionDraft.remember()
            if let id = focus.currentSession?.id { markSession(.focus, id: id) }
            recordLast()
            close()
        } catch {
            focus.error = FocusUIError.message(error)
        }
    }
}

extension BlockRuleEditor {
    /// The session's « Surveillance » choice, checked or not: Jev follows it, and the next session starts with it.
    func markSession(_ kind: JevSessionMark.Kind, id: UUID, start: Date? = nil, end: Date? = nil) {
        PreparedSessionLauncher.mark(kind, id: id, surveillance: draft.surveillance, lock: stopLevel, start: start, end: end)
    }
}

/// One slider of « Quoi » with its live preview (T-050 A2-7): each move shows the value and holds it; the release
/// keeps it `BraiseController.previewHold` seconds, then the real state comes back.
@MainActor private struct BlockRuleLevel: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let spoken: String
    let preview: (Double, Bool) -> Void
    @State private var dragging = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                Text(GoalongUIFormat.percent(value * 100)).monospacedDigit().foregroundStyle(LHTheme.secondaryText)
            }
            Slider(value: $value, in: range, onEditingChanged: { editing in
                dragging = editing
                preview(value, editing)
            })
            .accessibilityLabel(spoken)
            .accessibilityValue("\(Int((value * 100).rounded())) pour cent")
            .onChange(of: value) { next in preview(next, dragging) }
        }
    }
}
#endif
