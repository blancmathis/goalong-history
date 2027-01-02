#if os(macOS)
import SwiftUI

/// What « Travail et concentration » and « Blocage et surveillance » open in Réglages: everything the page « Blocage » of the new interface no longer
/// shows. Each part is the one of its engine, unchanged: same writes, same refusals, same stops.
enum SettingsWorkPart: String, Identifiable, CaseIterable {
    case start, plan, commitments, past, review, jev, words, level, passwords, redSafety
    var id: String { rawValue }

    /// The part of Réglages that has its line.
    var fold: SettingsFold {
        switch self {
        case .start, .plan, .commitments, .past, .review: return .work
        case .jev, .words, .level, .passwords, .redSafety: return .blocking
        }
    }

    var title: String {
        switch self {
        case .start: return "Lancer une séance"
        case .plan: return "Plan et rappels"
        case .commitments: return "Limites et engagements"
        case .past: return "Séances préparées et passées"
        case .review: return "Bilan du soir"
        case .jev: return BlockRuleEditor.jevTitle
        case .words: return "Mots de distraction"
        case .level: return "Niveau de protection"
        case .passwords: return "Mots de passe"
        case .redSafety: return BlocagesPageContent.redSafetyTitle
        }
    }
}

/// A link to the fold: it opens, then the sheet of `part` if there is one.
struct SettingsWorkRequest: Equatable { var part: SettingsWorkPart? }

@MainActor struct SettingsWorkFold: View {
    /// `.work` or `.blocking`: the two parts share their engines.
    let half: SettingsFold
    let context: SettingsFoldContext
    let onOpen: (SettingsWorkPart) -> Void
    let onDefinition: () -> Void
    let onModules: () -> Void
    let onBlocking: () -> Void
    @ObservedObject private var blocking = BlockingRuntime.shared
    @ObservedObject private var work = JevWorkContextStore.shared

    var body: some View {
        ObservedOptional(object: blocking.controller) { blocking in
            SettingsFoldCard(title: half.title, summary: half == .work ? Self.summary(defined: !work.context.isEmpty) : Self.summary(blocks: blocking?.activeBlocks ?? [], now: GoalongToday.now),
                             open: context.open(half), id: half.rawValue) {
                SettingsWorkRows(half: half, context: context, onOpen: onOpen, onDefinition: onDefinition, onModules: onModules, onBlocking: onBlocking)
            }
        }
    }

    static func summary(defined: Bool) -> SettingsSummary { SettingsSummary(defined ? "Définition écrite" : "Définition à écrire") }

    /// « Verrouillé jusqu’à 18:00 · Protection, mots de passe ».
    static func summary(blocks: [BlockingActiveBlock], now: Date) -> SettingsSummary {
        let end = blocks.filter { $0.lock == .locked && $0.end > now }.map(\.end).max()
        let lock = end.map { BlockingFormat.isOpenEnded($0) ? "Verrouillé" : "Verrouillé jusqu’à \(BlocageWords.end($0))" }
        return SettingsSummary(strong: lock, "Protection, mots de passe")
    }
}

@MainActor struct SettingsWorkRows: View {
    @ObservedObject private var blocking = BlockingRuntime.shared
    @ObservedObject private var focus = ConcentrationRuntime.shared
    @ObservedObject private var modules = GoalongModuleStore.shared
    let half: SettingsFold
    let context: SettingsFoldContext
    let onOpen: (SettingsWorkPart) -> Void
    let onDefinition: () -> Void
    let onModules: () -> Void
    let onBlocking: () -> Void

    var body: some View {
        ObservedOptional(object: blocking.controller) { blocking in
            ObservedOptional(object: modules.isEnabled(.concentration) ? focus.controller : nil) { focus in
                SettingsWorkContent(half: half, blocking: blocking, focus: focus, focusFailed: self.focus.error != nil && modules.isEnabled(.concentration),
                                    filter: context.filter, context: context, onOpen: onOpen, onDefinition: onDefinition, onModules: onModules, onBlocking: onBlocking)
            }
        }
    }
}

/// The rows, with the controllers given: the gallery and the tests give their own.
@MainActor struct SettingsWorkContent: View {
    let half: SettingsFold
    let blocking: BlockingController?
    let focus: ConcentrationController?
    var focusFailed = false
    var now: Date?
    var filter = SettingsFilter()
    /// Nil in the gallery: the line of the instructions needs the page.
    var context: SettingsFoldContext?
    let onOpen: (SettingsWorkPart) -> Void
    let onDefinition: () -> Void
    let onModules: () -> Void
    let onBlocking: () -> Void
    @ObservedObject private var consents = GoalongCapabilityConsentStore.shared
    @ObservedObject private var work = JevWorkContextStore.shared
    @ObservedObject private var jev = JevMonitor.shared

    /// « Travail : verrouillé. Les réglages qui peuvent l’affaiblir rouvrent à 18:00. » Nil = nothing is locked now.
    static func lockNotice(_ blocks: [BlockingActiveBlock], name: (UUID) -> String?, now: Date) -> String? {
        guard let block = blocks.filter({ $0.lock == .locked && $0.end > now }).max(by: { $0.end < $1.end }) else { return nil }
        let names = block.listIDs.compactMap(name)
        let what = names.isEmpty ? "Un blocage" : BlockRule.joined(names)
        let opens = BlockingFormat.isOpenEnded(block.end) ? "restent fermés tant qu’il est actif" : "rouvrent à \(BlocageWords.end(block.end))"
        return "\(what) : verrouillé. Les réglages qui peuvent l’affaiblir \(opens)."
    }

    var body: some View { if half == .work { workRows } else { blockingRows } }

    @ViewBuilder private var workRows: some View {
        if filter.shows(.definition) {
            SettingsFoldRow(title: "Ce qui compte comme travail", detail: "Goalong trie ton temps d’après ça. Tu peux toujours corriger.", first: filter.first(.definition, true)) {
                button(work.context.isEmpty ? "Définir…" : "Modifier…", id: "definition", action: onDefinition)
            }
        }
        group("Séances")
        sessions
        if let context, filter.shows(.guidance) {
            group("Bilan")
            SettingsGuidanceRow(context: context)
        }
    }

    private var surveillanceDetail: String {
        guard consents.isEnabled(.jevMonitoring) else { return "Éteinte. Un rappel quand une distraction dure : elle demande d’abord ton accord." }
        return jev.hasKey ? "Allumée. Jev repère les distractions : ses rappels, ce qu’il reçoit et sa connexion." : "En attente : Jev n’est pas connecté, aucun rappel ne part."
    }

    @ViewBuilder private var blockingRows: some View {
        let now = self.now ?? GoalongToday.now
        if let notice = Self.lockNotice(blocking?.activeBlocks ?? [], name: { blocking?.list($0)?.name }, now: now) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "lock").font(.system(size: 11, weight: .semibold)).accessibilityHidden(true)
                Text(notice).fixedSize(horizontal: false, vertical: true)
            }
            .homeText(12, HomeTheme.ink).padding(.horizontal, 12).padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(HomeTheme.chip)).padding(.bottom, 14)
            .accessibilityElement(children: .combine).accessibilityIdentifier("settings-work-locked")
        }
        group("Surveillance", first: true)
        row(.surveillance, surveillanceDetail, "Régler…", first: true)
        row(.words, "Des exemples de ce qui te distrait, pour que la surveillance le reconnaisse.", "Modifier…")
        group("Protection")
        protection
        row(.redSafety, "⌃ ⌥ ⌘ R te rend les couleurs normales. Ici aussi : lancer Goalong à l’ouverture de session.", "Voir…")
        if filter.shows(.modules) {
            // Off, « Blocage · Allumer » is just above: this line keeps only what that one does not do. A search finds the full line.
            let onlyData = blocking == nil && !filter.searching
            SettingsFoldRow(title: onlyData ? "Données des séances" : SettingsRow.modules.title,
                            detail: onlyData ? "Plans, bilans et engagements, gardés sur ce Mac."
                                : "Les séances aussi s’allument et s’éteignent ici. Tes règles et tes données sont gardées.", first: filter.first(.modules)) {
                button("Ouvrir…", id: "modules", action: onModules)
            }
        }
    }

    @ViewBuilder private func group(_ title: String, first: Bool = false) -> some View {
        if !filter.searching { SettingsGroupTitle(title, first: first) }
    }

    @ViewBuilder private var sessions: some View {
        if let focus {
            if let session = focus.currentSession {
                if filter.shows(.start) {
                    SettingsFoldRow(title: "Séance en cours", detail: session.intent, first: filter.first(.start, true)) {
                        button("Voir dans \(GoalongPageName.blocking)", id: "session", action: onBlocking)
                    }
                }
            } else {
                row(.start, "Travail ou Pomodoro, avec ou sans blocage.", "Lancer…", first: true)
            }
            row(.plan, "Plan du jour, journée guidée, rappels du matin et du soir. \(BlocagesPageContent.planSummary(focus.plan)).", "Ouvrir…")
            row(.commitments, "Heures par jour et par semaine, fin de journée, et ce que tu promets de tenir.", "Ouvrir…")
            row(.past, "Relancer une séance préparée, relire celles d’aujourd’hui, faire le bilan du soir.", "Ouvrir…")
        } else {
            if filter.shows([.plan, .commitments]) {
                SettingsFoldRow(title: "Séances et plan du jour",
                                detail: focusFailed ? "Les séances n’ont pas pu démarrer. Tes données restent intactes."
                                    : "Éteints. Allume-les pour planifier ta journée.", first: true) {
                    if !focusFailed {
                        button("Allumer", id: "enable-concentration") { GoalongModuleStore.shared.setEnabled(.concentration, true) }
                    }
                }
            }
            row(.start, "Un blocage ponctuel, avec tes listes.", "Lancer…")
            row(.past, "Relancer une séance préparée.", "Ouvrir…")
        }
    }

    @ViewBuilder private var protection: some View {
        if let blocking {
            row(.level, "\(BlockingProtectionDetails.levelLabel(blocking.protection)). Ce que Goalong fait si on le ferme de force, et ce qui reste contournable.",
                "Voir…", first: true)
            if filter.shows(.browsers) {
                SettingsFoldRow(title: SettingsRow.browsers.title,
                                detail: blocking.browsers.isEmpty ? "Aucun navigateur trouvé." : Self.browsers(blocking.browsers), first: filter.first(.browsers)) { EmptyView() }
            }
            row(.passwords, blocking.hasPassword || !blocking.passwordProfiles.isEmpty ? "Défini. Il protège l’arrêt de tes règles. Goalong ne peut pas te le redonner." : "Aucun. Il sert à protéger l’arrêt d’une règle.",
                blocking.hasPassword ? "Changer…" : "Choisir…")
            if filter.shows(.passwords) { BlockDefaultLockRow(hasPassword: blocking.hasPassword) }
        } else if filter.shows([.level, .browsers, .passwords]) {
            SettingsFoldRow(title: "Blocage", detail: BlocagesPageContent.continuityRunsWithModuleOff ? BlocagesPageContent.continuityOffText
                                : "Éteint. Tes règles et tes listes sont gardées.", first: true) {
                button("Allumer", id: "enable-blocking") { GoalongModuleStore.shared.setEnabled(.blocking, true) }
            }
        }
    }

    /// « Safari, Chrome. Couvert pendant un blocage : Arc. »
    static func browsers(_ all: [BlockingBrowserSupport]) -> String {
        let good = all.filter(\.supported).map(\.name), other = all.filter { !$0.supported }.map(\.name)
        return [good.isEmpty ? nil : "\(BlockRule.joined(good)) : sites bloqués un par un.",
                other.isEmpty ? nil : "\(BlockRule.joined(other)) : \(other.count == 1 ? "couvert" : "couverts") pendant un blocage de sites."]
            .compactMap { $0 }.joined(separator: " ")
    }

    @ViewBuilder private func row(_ row: SettingsRow, _ detail: String, _ action: String, first: Bool = false) -> some View {
        if let part = row.workPart, filter.shows(row) {
            SettingsFoldRow(title: row.title, detail: detail, first: filter.first(row, first)) { button(action, id: part.rawValue) { onOpen(part) } }
        }
    }

    private func button(_ title: String, id: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action).buttonStyle(HomeSecondaryButtonStyle()).fixedSize().accessibilityIdentifier("settings-work-\(id)")
    }
}

/// One part of the fold, in its sheet.
@MainActor struct SettingsWorkSheet: View {
    let part: SettingsWorkPart
    var maxHeight: CGFloat?
    /// Renders and tests give their own controllers and clock; the app follows the real ones.
    var fixture: Fixture?
    let onRecording: () -> Void
    let onWork: () -> Void
    let onClose: () -> Void
    @ObservedObject private var blockingRuntime = BlockingRuntime.shared
    @ObservedObject private var focusRuntime = ConcentrationRuntime.shared
    @ObservedObject private var braiseRuntime = BraiseRuntime.shared
    @ObservedObject private var modules = GoalongModuleStore.shared
    @State private var reviewing = false
    @State private var editingCommitment: FocusCommitmentEditRequest?
    @State private var editing: BlockRuleEditor.Subject?

    struct Fixture {
        var blocking: BlockingController?
        var focus: ConcentrationController?
        var braise: BraiseController?
        var prepared: PreparedSessionStore
        var now: Date
        var session: FocusComposerDraft
    }

    private var blocking: BlockingController? { fixture.map(\.blocking) ?? blockingRuntime.controller }
    private var focus: ConcentrationController? {
        fixture.map(\.focus) ?? (modules.isEnabled(.concentration) ? focusRuntime.controller : nil)
    }
    private var braise: BraiseController? { fixture.map(\.braise) ?? braiseRuntime.controller }
    private var prepared: PreparedSessionStore { fixture?.prepared ?? .shared }
    private var now: Date { fixture?.now ?? GoalongToday.now }

    var body: some View {
        switch part {
        case .start: editor(.session(fixture?.session ?? .remembered()), onClose: onClose)
        case .jev: editor(.jev, onClose: onClose)
        case .review: if let focus { review(focus, onClose: onClose) } else { off }
        default:
            SettingsSheetFrame(title: part.title, width: width, maxHeight: maxHeight, onClose: onClose) {
                TimelineView(.periodic(from: Date(), by: 30)) { context in // wall: display tick
                    let now = fixture?.now ?? GoalongToday.timeline(context.date)
                    VStack(alignment: .leading, spacing: 18) { content(now: now) }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .sheet(isPresented: $reviewing) { if let focus { review(focus) { reviewing = false }.goalongControls() } }
            .sheet(item: $editingCommitment) { request in
                if let focus {
                    FocusCommitmentEditor(controller: focus, request: request, now: GoalongToday.now, onClose: { editingCommitment = nil }).goalongControls()
                }
            }
            .sheet(item: $editing) { subject in editor(subject) { editing = nil }.goalongControls() }
        }
    }

    private var width: CGFloat { Self.width(part) }
    static func width(_ part: SettingsWorkPart) -> CGFloat {
        switch part {
        case .commitments: return 760
        case .plan, .past, .words: return 680
        case .level, .redSafety: return 560
        case .passwords: return 440
        case .start, .jev: return BlockRuleEditor.width
        case .review: return 640
        }
    }

    @ViewBuilder private func content(now: Date) -> some View {
        switch part {
        case .plan:
            if let focus {
                ObservedOptional(object: focus) { _ in
                    if GoalongNewInterface.current { CalendarPlanSettings(controller: focus) } else {
                        ConcentrationDayView(controller: focus, now: now, onReview: { reviewing = true })
                        // The guided day is set here, where its plan is: nothing sends the member elsewhere.
                        FocusDayGuideModuleSettings(runtime: focusRuntime, onEnableModule: {
                            modules.setEnabled(.concentration, true)
                            return modules.isEnabled(.concentration)
                        }, onOpen: { focusRuntime.controller?.requestDayPlan() })
                    }
                    FocusSettingsSection(controller: focus, open: .constant(true), part: .reminders)
                }
            } else { off }
        case .commitments:
            if let focus {
                FocusCommitmentsSection(controller: focus, now: now, onEdit: { editingCommitment = $0 }).environment(\.goalongSectionTitleHidden, true)
                FocusSettingsSection(controller: focus, open: .constant(true), part: .limits)
            } else { off }
        case .past:
            PreparedSessionsList(store: prepared, lists: blocking?.lists ?? [],
                                 launch: { PreparedSessionLauncher.launch($0, blocking: blocking, braise: braise, focus: focus, store: prepared) },
                                 onOpen: { editing = .prepared($0) })
            ObservedOptional(object: focus) { focus in
                if let focus {
                    FocusSessionsSection(controller: focus, now: now).environment(\.goalongSectionTitleHidden, true)
                    if !focus.sessions.contains(where: { $0.endedAt != nil }) {
                        Text("Aucune séance terminée aujourd’hui.").homeText(12, HomeTheme.muted)
                    }
                    Button(focus.review == nil ? "Faire le bilan du soir" : "Modifier le bilan du soir") { reviewing = true }
                        .buttonStyle(HomeSecondaryButtonStyle()).accessibilityIdentifier("blocages-open-review")
                } else { off }
            }
        case .words:
            if let focus { FocusDistractionSuggestionsCard(controller: focus) }
            DistractionWordsSection().environment(\.goalongSectionTitleHidden, true)
            JevConnectHint(text: "Jev repère aussi les distractions qu’aucune liste ne contient, avec ces exemples.")
        case .level, .passwords:
            if let blocking {
                BlockingProtectionDetails(controller: blocking, part: part == .level ? .level : .passwords)
                    .environment(\.goalongSectionTitleHidden, true)
            } else {
                Text(BlocagesPageContent.continuityRunsWithModuleOff ? BlocagesPageContent.continuityOffText : "Blocage est éteint. Tes règles et tes listes sont gardées.")
                    .homeText(13, HomeTheme.body).fixedSize(horizontal: false, vertical: true)
                Button("Allumer Blocage") { GoalongModuleStore.shared.setEnabled(.blocking, true) }.buttonStyle(HomeSecondaryButtonStyle())
            }
        case .redSafety:
            if let braise {
                if GoalongNewInterface.current { ScreenFilterRow(controller: braise); HomeLine() }
                BraisePageContent(controller: braise, showsTitle: false, part: .safety)
            } else { BlocagesRedOff() }
        case .start, .jev, .review: EmptyView()
        }
    }

    @ViewBuilder private var off: some View {
        if modules.isEnabled(.concentration), focusRuntime.error != nil {
            Text("Les séances n’ont pas pu démarrer. Tes données restent intactes.").homeText(13, HomeTheme.body)
        } else {
            VStack(alignment: .leading, spacing: 12) {
                Text("Les séances de travail, le plan du jour et le bilan du soir viennent du module Concentration.")
                    .homeText(13, HomeTheme.body).fixedSize(horizontal: false, vertical: true)
                Button("Allumer Concentration") { GoalongModuleStore.shared.setEnabled(.concentration, true) }.buttonStyle(HomeSecondaryButtonStyle())
            }
            .padding(part == .review ? 22 : 0)
        }
    }

    private func review(_ focus: ConcentrationController, onClose: @escaping () -> Void) -> some View {
        ConcentrationReviewSheet(controller: focus, plan: focus.plan, review: focus.review, onClose: onClose)
    }

    private func editor(_ subject: BlockRuleEditor.Subject, onClose: @escaping () -> Void) -> some View {
        BlockRuleEditor(subject: subject, blocking: blocking, braise: braise, focus: focus, now: fixture?.now, maxHeight: maxHeight,
                        sessionDraft: fixture?.session, preparedStore: prepared, onOpenRecording: onRecording, onOpenWork: onWork,
                        onPrepareRed: { _ = BraiseRuntime.shared.ensureController() }, onClose: onClose)
    }
}
#endif
