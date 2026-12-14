#if os(macOS)
import AppKit
import SwiftUI

// MARK: - Lists

/// The lists as small cards: what they hold and how they act. A card opens its editor in a sheet;
/// when there is none yet, the catalog of starters is one tap from a ready list.
@MainActor struct BlockingListsSection: View {
    @ObservedObject var controller: BlockingController
    let now: Date
    @Binding var editing: UUID?

    var body: some View {
        GoalongSection(title: "Listes", subtitle: controller.lists.isEmpty ? "Regroupez les sites et les apps à bloquer ensemble." : nil) {
            Button { create(from: nil) } label: { Label("Nouvelle liste", systemImage: "plus") }
                .buttonStyle(LHQuietButtonStyle()).fixedSize()
                .accessibilityIdentifier("blocking-new-list")
        } content: {
            if controller.lists.isEmpty {
                BlockingFlow(spacing: 8) {
                    ForEach(controller.suggestions) { suggestion in
                        Button { create(from: suggestion) } label: { Label(suggestion.title, systemImage: suggestion.symbol) }
                            .accessibilityIdentifier("blocking-suggestion-\(suggestion.id)")
                    }
                }
            } else {
                LHCard(padding: 0) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(controller.lists) { list in
                            if list.id != controller.lists.first?.id { GoalongRowDivider(inset: LHTheme.cardInset) }
                            listRow(list)
                        }
                    }
                }
            }
            if let removed = controller.undoableDeletion {
                HStack(spacing: 10) {
                    Text("« \(removed.name) » supprimée.").font(.system(size: 13))
                    Button("Annuler") { controller.undoDeletion() }
                        .buttonStyle(LHQuietButtonStyle()).accessibilityIdentifier("blocking-undo-delete")
                    Spacer(minLength: 0)
                }
                .padding(.top, 6)
                .accessibilityElement(children: .contain).accessibilityIdentifier("blocking-undo-bar")
            }
        }
    }

    private func create(from suggestion: BlockSuggestion?) {
        let list = BlockList(name: suggestion?.title ?? (controller.lists.isEmpty ? "Ma liste" : "Nouvelle liste"),
                             sites: suggestion?.sites.map { BlockSiteRule(pattern: $0) } ?? [],
                             apps: suggestion?.apps ?? [])
        guard controller.save(list) == nil, controller.list(list.id) != nil else { return }
        editing = list.id
    }

    private func listRow(_ list: BlockList) -> some View {
        let locked = list.program.isLocked(at: now)
            || controller.activeBlocks.contains { $0.end > now && $0.lock == .locked && $0.listIDs.contains(list.id) }
        return Button { editing = list.id } label: {
            HStack(spacing: 12) {
                BlockingIconCluster(lists: [list], size: 20, limit: 3)
                    .frame(width: 92, alignment: .leading)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(list.name).font(.system(size: 13, weight: .semibold))
                            .fixedSize(horizontal: false, vertical: true)
                        if locked {
                            Image(systemName: "lock.fill").font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(LHTheme.secondaryText).accessibilityLabel("Verrouillée")
                        }
                    }
                    Text(Self.contents(list)).font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(Self.behaviour(list)).font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                    .multilineTextAlignment(.trailing).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 216, alignment: .trailing)
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(LHTheme.tertiaryText).accessibilityHidden(true)
            }
            .padding(.horizontal, LHTheme.cardInset).padding(.vertical, 11)
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(LHNavigationButtonStyle(cornerRadius: 0))
        .accessibilityIdentifier("blocking-list-\(list.name)")
        .accessibilityHint("Modifier la liste")
        // Lot 2b (A8): right-click. The card is already a button: one click, and so a double-click, opens the editor.
        .contextMenu {
            Button("Modifier") { editing = list.id }
            Button("Supprimer", role: .destructive) { requestDelete(list) }
                .disabled(controller.isStricterOnly(list.id))
        }
    }

    /// A harmless list goes at once (« Annuler » for 5 s); a list that protects something opens its editor, whose
    /// « Supprimer » asks for confirmation.
    private func requestDelete(_ list: BlockList) {
        if !controller.deleteWithUndo(list.id) { editing = list.id }
    }

    static func contents(_ list: BlockList) -> String {
        let sites = list.sites.count, apps = list.apps.count
        let words = list.keywords?.count ?? 0
        let parts = [sites > 0 ? (sites == 1 ? "1 site" : "\(sites) sites") : nil,
                     apps > 0 ? (apps == 1 ? "1 app" : "\(apps) apps") : nil,
                     words > 0 ? (words == 1 ? "1 mot-clé" : "\(words) mots-clés") : nil].compactMap { $0 }
        if list.mode == .allowOnly { return parts.isEmpty ? "Tout bloqué" : "Tout sauf " + parts.joined(separator: " et ") }
        return parts.isEmpty ? "Vide" : parts.joined(separator: ", ")
    }

    /// R4d-26: « Bloque l’accès » names what it blocks, as « Ralentit de N secondes » names its delay.
    static func blockedSubject(_ list: BlockList) -> String {
        if list.mode == .allowOnly { return "à tout le reste" }
        let hasSites = !list.sites.isEmpty, hasApps = !list.apps.isEmpty
        if !hasSites, !hasApps, list.keywords?.isEmpty == false { return "selon le titre ou l’adresse de la page" }
        if hasSites && !hasApps { return "à ces sites" }
        if hasApps && !hasSites { return "à ces apps" }
        return "à ces sites et apps"
    }

    /// « Pauses de séance : 3 × 5 min » (the list's former pauses, D1b).
    static func legacyBreaksTitle(_ breaks: BlockBreaks) -> String { "Pauses de séance : \(breaks.count) × \(breaks.minutes) min" }

    static func behaviour(_ list: BlockList) -> String {
        // R4d-26 (tour 2): a block list with nothing in it blocks nothing yet; it must not claim « ces sites et apps ».
        let empty = list.sites.isEmpty && list.apps.isEmpty && (list.keywords?.isEmpty ?? true)
        let blocks = empty && list.mode != .allowOnly ? "Ne bloque encore rien" : "Bloque l’accès \(blockedSubject(list))"
        var parts = [list.effectiveAction == .slowDown ? "Ralentit de \(list.delaySeconds) secondes"
                     : list.effectiveAction == .cover && !(empty && list.mode != .allowOnly) ? "Recouvre sans fermer \(blockedSubject(list))" : blocks]
        if let quota = list.quotaMinutesPerDay { parts.append("\(BlockingFormat.duration(minutes: quota)) libres par jour") }
        if let breaks = list.breaks { parts.append("\(breaks.count) pause\(breaks.count > 1 ? "s" : "")") }
        return parts.joined(separator: ", ")
    }
}

/// Edits a list in a sheet; every change is saved at once, and a lock only lets it get stricter.
/// What the list holds and what it does are visible; the rarer settings are folded.
@MainActor struct BlockListEditor: View {
    @ObservedObject var controller: BlockingController
    let list: BlockList
    let now: Date
    var onDone: () -> Void = {}
    /// T-052 lot 1c: tells the sheet that a site, exception or word was typed and not added yet (closing would drop it).
    var hasPendingEntry: Binding<Bool>? = nil
    @State private var newSite = ""
    @State private var siteError: String?
    @State private var newException = ""
    @State private var newKeyword = ""
    @State private var addingException = false
    @State private var addingKeyword = false
    @State private var ruleError: String?
    @State private var graceSitesText = ""
    @State private var openTitle = ""
    @State private var openTarget = ""
    @State private var reasonDraft: String
    @State private var nameDraft: String
    @State private var nameError: String?
    @State private var pickingTrigger = false
    @State private var pickingApp = false
    @State private var confirmingDelete = false
    @State private var lockingProgram = false
    @State private var moreOpen: Bool

    init(controller: BlockingController, list: BlockList, now: Date, onDone: @escaping () -> Void = {},
         hasPendingEntry: Binding<Bool>? = nil) {
        self.controller = controller
        self.list = list
        self.now = now
        self.onDone = onDone
        self.hasPendingEntry = hasPendingEntry
        _moreOpen = State(initialValue: list.mode == .allowOnly || list.quotaMinutesPerDay != nil || list.breaks != nil)
        _reasonDraft = State(initialValue: list.reason ?? "")
        _nameDraft = State(initialValue: list.name)
        _graceSitesText = State(initialValue: (list.softLimit?.graceSites ?? []).map(\.pattern).joined(separator: ", "))
    }

    private var stricterOnly: Bool { controller.isStricterOnly(list.id) }

    /// Typed, not added: the only input this editor can lose (names and reasons save when it closes, the rest saves at once).
    private var hasPending: Bool {
        [newSite, newException, newKeyword].contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 12) {
                BlockingIconCluster(lists: [list], size: 22, limit: 4)
                // A draft: erasing the name to retype it saves nothing until return or close.
                TextField("Nom de la liste", text: $nameDraft)
                // 14 pt semibold text is 17 pt high: 8 + 17 + 9 fills the 34 pt field.
                .textFieldStyle(GoalongFieldStyle(textFont: .semibold14))
                .onSubmit(saveName)
                .onDisappear(perform: saveName)
                .onChange(of: nameDraft) { value in
                    if value.count > 40 { nameDraft = String(value.prefix(40)) }
                    nameError = nil
                }
                .accessibilityIdentifier("blocking-list-name")
            }
            if let nameError {
                Text(nameError).font(.system(size: 12)).foregroundStyle(LHTheme.warning)
                    .accessibilityIdentifier("blocking-list-name-error")
            }
            TextField("Pourquoi ? ex. Finir le mémoire avant vendredi", text: $reasonDraft)
                .textFieldStyle(GoalongFieldStyle())
                .onSubmit(saveReason)
                .onDisappear(perform: saveReason)
                .onChange(of: reasonDraft) { value in
                    if value.count > 140 { reasonDraft = String(value.prefix(140)) }
                }
                .accessibilityIdentifier("blocking-list-reason")
                .accessibilityHint("Affiché sur l’écran de blocage")
            if stricterOnly {
                GoalongNote(lockNote, symbol: "lock.fill", tone: .neutral)
            }
            if let error = controller.error {
                BlockingNoteButton(note: GoalongNote(error, tone: .warning), hint: "Fermer l’erreur") { controller.error = nil }
            }
            part(list.mode == .block ? "Sites" : "Sites permis") {
                VStack(alignment: .leading, spacing: 10) {
                    BlockingFlow(spacing: 6) {
                        ForEach(list.sites) { site in
                            BlockingItemChip(item: .site(site.pattern), removable: canRemove) {
                                var next = list; next.sites.removeAll { $0 == site }; controller.save(next)
                            }
                        }
                        TextField("Ajouter un site, ex. youtube.com", text: $newSite)
                            .textFieldStyle(GoalongFieldStyle()).controlSize(.small).frame(width: 220)
                            .onSubmit(addSite)
                            .onChange(of: newSite) { _ in siteError = nil }
                            .disabled(!canAdd)
                            .accessibilityIdentifier("blocking-add-site")
                    }
                    if let siteError {
                        Text(siteError).font(.system(size: 12)).foregroundStyle(LHTheme.warning)
                    }
                    if list.mode == .block {
                        suggestionRow
                        exceptionRow
                    }
                    keywordRow
                    if let ruleError {
                        Text(ruleError).font(.system(size: 12)).foregroundStyle(LHTheme.warning)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            part(list.mode == .block ? "Apps" : "Apps permises") {
                BlockingFlow(spacing: 6) {
                    ForEach(list.apps) { app in
                        HStack(spacing: 2) {
                            BlockingItemChip(item: .app(app), label: BlockingWindowTitleEditor.chipLabel(app), removable: canRemove) {
                                var next = list; next.apps.removeAll { $0 == app }; controller.save(next)
                            }
                            BlockingWindowTitleButton(list: list, app: app) { controller.save($0) }
                        }
                    }
                    Button { pickingApp = true } label: { Label("Ajouter une app", systemImage: "plus") }
                        .buttonStyle(LHQuietButtonStyle())
                        .disabled(!canAdd)
                        .popover(isPresented: $pickingApp) {
                            BlockingAppPicker(excluded: Set(list.apps.map(\.bundleIdentifier))) { app in
                                var next = list; next.apps.append(app); controller.save(next)
                            }
                            .goalongMotion()
                        }
                        .accessibilityIdentifier("blocking-add-app")
                }
                triggerRow.padding(.top, 4)
            }
            part("Quand on l’ouvre") {
                VStack(alignment: .leading, spacing: 12) {
                    GoalongSegmentedControl("Action", selection: Binding(get: { list.effectiveAction }, set: { action in
                        // Under a lock only a stronger action is offered (slowDown < cover < block, T-060 L1).
                        guard !stricterOnly || action.strength >= list.effectiveAction.strength else { return }
                        var next = list; next.action = action == .block ? nil : action; controller.save(next)
                    }), options: [BlockList.Action.block, .cover, .slowDown]) {
                        switch $0 { case .block: return "Bloquer"; case .cover: return "Recouvrir sans fermer"; case .slowDown: return "Ralentir" }
                    }
                    .disabled(stricterOnly && list.effectiveAction == .block)
                    .accessibilityIdentifier("blocking-list-action")
                    BlockingActionPicture(list: list)
                    if list.effectiveAction == .slowDown {
                        HStack(spacing: 16) {
                            Stepper(value: Binding(get: { list.delaySeconds }, set: { value in
                                var next = list; next.slowDownSeconds = value; controller.save(next)
                            }), in: (stricterOnly ? list.delaySeconds : 3)...60) {
                                Text("Attendre \(list.delaySeconds) s").monospacedDigit()
                            }.fixedSize()
                            Stepper(value: Binding(get: { list.allowanceMinutes }, set: { value in
                                var next = list; next.continueMinutes = value; controller.save(next)
                            }), in: 1...(stricterOnly ? list.allowanceMinutes : 60)) {
                                Text("Puis libre \(list.allowanceMinutes) min").monospacedDigit()
                            }.fixedSize()
                        }
                        if let counts = frictionLine {
                            Text(counts).font(.system(size: 12).monospacedDigit()).foregroundStyle(LHTheme.secondaryText)
                                .accessibilityIdentifier("blocking-friction-counts")
                        }
                    }
                }
            }
            GoalongDisclosureGroup("Plus de réglages", isExpanded: $moreOpen) {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 10) {
                        GoalongSegmentedControl("Mode", selection: Binding(get: { list.mode }, set: { mode in
                            var next = list; next.mode = mode; controller.save(next)
                        }), options: BlockList.Mode.allCases) {
                            $0 == .block ? "Bloquer ces éléments" : "Tout bloquer sauf"
                        }
                        .disabled(stricterOnly)
                        BlockingModePicture(mode: list.mode, slowed: list.effectiveAction == .slowDown)
                    }
                    limitRow(on: list.quotaMinutesPerDay != nil, title: "Laisser du temps chaque jour",
                             detail: list.effectiveAction == .slowDown
                                 ? "Ralenti jusqu’à ce temps, puis bloqué."
                                 : "Ouvert jusqu’à ce temps, puis bloqué.") { on in
                        var next = list; next.quotaMinutesPerDay = on ? 30 : nil; controller.save(next)
                    } value: {
                        if let quota = list.quotaMinutesPerDay {
                            Stepper(value: Binding(get: { quota }, set: { value in
                                var next = list; next.quotaMinutesPerDay = value; controller.save(next)
                            }), in: Self.quotaRange(current: quota, stricterOnly: stricterOnly), step: 5) {
                                Text("\(BlockingFormat.duration(minutes: quota)) par jour").monospacedDigit()
                            }.fixedSize()
                        }
                    }
                    if list.quotaMinutesPerDay != nil {
                        limitRow(on: list.earn != nil, title: "Gagner du temps en travaillant",
                                 detail: earnDetail) { on in
                            ruleError = message(controller.setEarn(on ? BlockEarn() : nil, for: list.id))
                        }
                        value: { EmptyView() }
                        .accessibilityIdentifier("blocking-list-earn")
                        softLimitRows
                    }
                    openActionRows
                    if let breaks = list.breaks {
                        // D1b: pauses belong to rules and sessions now. The former list line stays readable; it can
                        // only be removed (stricter), never turned on or raised here.
                        HStack(alignment: .center, spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(BlockingListsSection.legacyBreaksTitle(breaks)).font(.system(size: 13, weight: .medium))
                                Text("Ancien réglage. Les pauses se règlent dans chaque règle ou séance.")
                                    .font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 8)
                            Button("Retirer") { var next = list; next.breaks = nil; controller.save(next) }
                                .buttonStyle(LHQuietButtonStyle())
                        }
                        .accessibilityIdentifier("blocking-list-breaks")
                    }
                }
                .padding(.top, 12)
            }
            .accessibilityIdentifier("blocking-list-more")
            Rectangle().fill(LHTheme.separator).frame(height: 1)
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(programLine).font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                    if !list.program.ranges.isEmpty {
                        Button(list.program.isLocked(at: now) ? "Prolonger le verrou…" : "Verrouiller le programme…") { lockingProgram = true }
                            .buttonStyle(LHQuietButtonStyle())
                            .popover(isPresented: $lockingProgram) {
                                BlockingProgramLock(current: list.program.lockedUntil, now: now,
                                                    consent: controller.guardNeedsConsent) { date in
                                    controller.recordGuardConsent()
                                    controller.lockProgram(listID: list.id, until: date)
                                    lockingProgram = false
                                }
                                .goalongMotion()
                            }
                            .accessibilityIdentifier("blocking-lock-program")
                    }
                }
                Spacer()
                if !stricterOnly {
                    Button("Supprimer", role: .destructive) {
                        // Lot 2b (A7): nothing protected goes at once, with « Annuler » for 5 s; the rest keeps its confirmation.
                        if controller.deleteWithUndo(list.id) { onDone() } else { confirmingDelete = true }
                    }
                        .buttonStyle(LHQuietButtonStyle())
                }
                Button("Terminé", action: onDone)
                    .buttonStyle(LHPrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
            }
        }
        .font(.system(size: 13))
        .onChange(of: hasPending) { hasPendingEntry?.wrappedValue = $0 }
        .alert("Supprimer « \(list.name) » ?", isPresented: $confirmingDelete) {
            Button("Annuler", role: .cancel) {}
            Button("Supprimer", role: .destructive) { controller.delete(list.id); onDone() }
        } message: { Text("Son programme s’arrête aussi.") }
    }

    private var programLine: String {
        guard let first = list.program.ranges.first else { return "Pas de programme. Glissez sur la semaine, ou utilisez le bouton + d’un jour, pour en créer un." }
        let more = list.program.ranges.count > 1 ? " et \(list.program.ranges.count - 1) autre\(list.program.ranges.count > 2 ? "s" : "")" : ""
        return "Programme : \(BlockingFormat.weekdays(first.weekdays)) \(BlockingFormat.range(first))\(more)"
    }

    /// Today's « Ralentir » counts for this list, as facts.
    private var frictionLine: String? {
        let usage = controller.frictionCounts(day: BlockingController.dayKey(now))
        let shown = usage.slowDownShown?[list.id] ?? 0
        guard shown > 0 else { return nil }
        let renounced = usage.renounced?[list.id] ?? 0, continued = usage.continued?[list.id] ?? 0
        return "Aujourd’hui : ralenti \(shown) fois, \(renounced) renoncement\(renounced > 1 ? "s" : ""), continué \(continued) fois."
    }

    /// Under a lock, removing from « Tout bloquer sauf » is stricter; adding to it is not.
    private var canRemove: Bool { !stricterOnly || list.mode == .allowOnly }
    private var canAdd: Bool { !stricterOnly || list.mode == .block }

    private var lockNote: String {
        if let until = list.program.lockedUntil, until > now {
            return "Programme verrouillé jusqu’au \(BlockingFormat.day(until)). La liste peut seulement devenir plus stricte."
        }
        return "Un blocage en cours utilise cette liste. Elle peut seulement devenir plus stricte jusqu’à son arrêt."
    }

    private var suggestionRow: some View {
        let present = Set(list.sites.map(\.pattern))
        // A suggestion already named by the list (« Vidéo » in Vidéo) is not offered again.
        let options = controller.suggestions.filter { !Set($0.sites).isSubset(of: present) && $0.title != list.name }
        return Group {
            if !options.isEmpty {
                BlockingFlow(spacing: 6) {
                    Text("Ajouter").font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText).frame(height: 22)
                    ForEach(options) { suggestion in
                        Button("+ \(suggestion.title)") {
                            var next = list
                            for site in suggestion.sites where !present.contains(site) { next.sites.append(BlockSiteRule(pattern: site)) }
                            for app in suggestion.apps where !next.apps.contains(app) { next.apps.append(app) }
                            controller.save(next)
                        }
                        .buttonStyle(LHQuietButtonStyle()).font(.system(size: 12))
                        .disabled(!canAdd)
                    }
                }
            }
        }
    }

    /// « Sauf » : pages a blocked site keeps open. Only for « Bloquer ces éléments »; under a lock they can only go.
    private var exceptionRow: some View {
        let exceptions = list.exceptions ?? []
        return ruleRow(label: "Sauf", symbol: "checkmark.circle", empty: "Autoriser une page…",
                       detail: "Une page qui reste ouverte, ex. reddit.com/r/swift. Le reste du site reste bloqué.",
                       items: exceptions.map(\.pattern), adding: $addingException, text: $newException,
                       placeholder: "ex. youtube.com/@cours", canAdd: !stricterOnly, canRemove: true,
                       identifier: "exception") { value in
            ruleError = message(controller.addException(value, to: list.id), input: value, kind: "une adresse de page")
        } remove: { pattern in
            ruleError = message(controller.removeException(BlockSiteRule(pattern: pattern), from: list.id))
        }
    }

    /// « Mots-clés » : any page whose address or tab title holds the word. Under a lock they can only be added.
    private var keywordRow: some View {
        ruleRow(label: "Mots-clés", symbol: "textformat", empty: "Bloquer des mots…",
                detail: "Bloque toute page dont l’adresse ou le titre contient ce mot. Mot entier, accents ignorés.",
                items: list.keywords ?? [], adding: $addingKeyword, text: $newKeyword,
                placeholder: "ex. résumé du match", canAdd: (list.keywords?.count ?? 0) < 50, canRemove: !stricterOnly,
                identifier: "keyword") { value in
            ruleError = message(controller.addKeyword(value, to: list.id), input: value, kind: "un mot-clé de 2 à 40 caractères")
        } remove: { keyword in
            ruleError = message(controller.removeKeyword(keyword, from: list.id))
        }
    }

    private func saveReason() {
        let trimmed = reasonDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != (list.reason ?? "") else { return }
        ruleError = message(controller.setReason(trimmed, for: list.id))
    }

    /// T-060 L3: a warning before the quota ends, and one grace a day once it is used.
    @ViewBuilder private var softLimitRows: some View {
        let soft = list.softLimit ?? BlockSoftLimit()
        limitRow(on: soft.warnMinutes != nil, title: "Prévenir avant la fin",
                 detail: "Un bandeau discret, une fois par jour, quand il reste ce temps.") { on in
            saveSoft { $0.warnMinutes = on ? 5 : nil }
        } value: {
            if let warn = soft.warnMinutes {
                // The warning never weakens a block: free even under a lock.
                Stepper(value: Binding(get: { warn }, set: { value in saveSoft { $0.warnMinutes = value } }),
                        in: BlockSoftLimit.minutesRange) {
                    Text("\(warn) min avant").monospacedDigit()
                }.fixedSize()
            }
        }
        .accessibilityIdentifier("blocking-list-warn")
        limitRow(on: soft.graceMinutes != nil, title: "Sursis pour finir",
                 detail: "Une fois par jour, le temps écoulé : « Finir en cours », puis blocage.") { on in
            saveSoft { $0.graceMinutes = on ? 5 : nil; if !on { $0.graceSites = [] } }
        } value: {
            if let grace = soft.graceMinutes {
                Stepper(value: Binding(get: { grace }, set: { value in saveSoft { $0.graceMinutes = value } }),
                        in: BlockSoftLimit.minutesRange.lowerBound...(stricterOnly ? grace : BlockSoftLimit.minutesRange.upperBound)) {
                    Text("+\(grace) min").monospacedDigit()
                }.fixedSize()
            }
        }
        .accessibilityIdentifier("blocking-list-grace")
        if soft.graceMinutes != nil {
            VStack(alignment: .leading, spacing: 4) {
                Text("Pendant le sursis, seulement ces sites").font(.system(size: 13, weight: .medium))
                TextField("Tous (laisser vide) ou exemple.org, autre.org", text: $graceSitesText)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { saveSoft { $0.graceSites = Self.graceSites(graceSitesText) } }
                    .accessibilityIdentifier("blocking-list-grace-sites")
                Text(controller.graceUsedToday(listID: list.id) ? "Sursis déjà pris aujourd’hui." : "Sursis pas encore pris aujourd’hui.")
                    .font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
            }
        }
    }
    /// T-063 point 2: buttons shown on this list's block screen. Never a protection: free even under a lock.
    @ViewBuilder private var openActionRows: some View {
        let actions = list.openActions ?? []
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Boutons de l’écran de blocage").font(.system(size: 13, weight: .medium))
                Text("Ouvrent une app ou une adresse au clic. Une cible bloquée reste bloquée.")
                    .font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(actions) { action in
                HStack(spacing: 8) {
                    Label(action.title, systemImage: action.url == nil ? "app" : "link").font(.system(size: 13))
                    Text(action.bundleIdentifier ?? action.url ?? "").font(.system(size: 12))
                        .foregroundStyle(LHTheme.secondaryText).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 8)
                    Button("Retirer") {
                        var next = list; next.openActions = actions.filter { $0.id != action.id }; ruleError = controller.save(next)
                    }
                    .buttonStyle(LHQuietButtonStyle())
                }
            }
            if actions.count < BlockOpenAction.maxCount {
                HStack(spacing: 8) {
                    TextField("Titre, ex. Ouvrir Context Room", text: $openTitle).textFieldStyle(.roundedBorder)
                        .accessibilityIdentifier("blocking-list-open-title")
                    TextField("App (com.exemple.app) ou adresse", text: $openTarget).textFieldStyle(.roundedBorder)
                        .onSubmit(addOpenAction)
                        .accessibilityIdentifier("blocking-list-open-target")
                    Button("Ajouter", action: addOpenAction)
                        .disabled(openTitle.trimmingCharacters(in: .whitespaces).isEmpty || openTarget.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .accessibilityIdentifier("blocking-list-open-actions")
    }
    private func addOpenAction() {
        guard let action = Self.openAction(title: openTitle, target: openTarget) else { return }
        var next = list; next.openActions = (list.openActions ?? []) + [action]
        ruleError = controller.save(next)
        if ruleError == nil { openTitle = ""; openTarget = "" }
    }
    /// « https://… » or « http://127.0.0.1:… » = an address; anything else = an app identifier.
    nonisolated static func openAction(title: String, target: String) -> BlockOpenAction? {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !value.isEmpty else { return nil }
        return value.contains("://") ? BlockOpenAction(title: name, url: value) : BlockOpenAction(title: name, bundleIdentifier: value)
    }
    private func saveSoft(_ change: (inout BlockSoftLimit) -> Void) {
        var next = list; var soft = list.softLimit ?? BlockSoftLimit(); change(&soft); next.softLimit = soft
        ruleError = controller.save(next)
        graceSitesText = (controller.list(list.id)?.softLimit?.graceSites ?? []).map(\.pattern).joined(separator: ", ")
    }
    nonisolated static func graceSites(_ text: String) -> [BlockSiteRule] {
        text.split(whereSeparator: { $0 == "," || $0 == " " || $0 == "\n" }).map { BlockSiteRule(pattern: String($0)) }
    }

    private var earnDetail: String {
        let earn = list.earn ?? BlockEarn()
        var line = "Chaque séance de Concentration terminée : +\(earn.rewardMinutes) min toutes les \(earn.workMinutes) min, jusqu’à \(earn.capMinutes) min par jour."
        if let earned = controller.earnedMinutesToday[list.id], earned >= 1 { line += " Aujourd’hui : +\(Int(earned)) min." }
        return line
    }

    /// « Démarrer seule » : the list runs while one of these apps is open. Under a lock they can only be added.
    private var triggerRow: some View {
        let apps = list.triggers?.apps ?? []
        return Group {
            if apps.isEmpty {
                Button { pickingTrigger = true } label: { Label("Démarrer quand j’ouvre une app…", systemImage: "app.badge") }
                    .buttonStyle(LHQuietButtonStyle()).font(.system(size: 12))
                    .accessibilityIdentifier("blocking-open-trigger")
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    BlockingFlow(spacing: 6) {
                        Text("Démarre quand j’ouvre").font(.system(size: 12, weight: .medium)).foregroundStyle(LHTheme.secondaryText)
                            .frame(height: 26)
                        ForEach(apps) { app in
                            BlockingItemChip(item: .app(app), removable: !stricterOnly) {
                                ruleError = message(controller.removeAppTrigger(app, from: list.id))
                            }
                        }
                        Button { pickingTrigger = true } label: { Image(systemName: "plus").frame(height: 26) }
                            .buttonStyle(LHQuietButtonStyle()).accessibilityLabel("Ajouter une app déclencheuse")
                    }
                    Text(list.mode == .block
                         ? "La liste bloque tant qu’une de ces apps est ouverte. « Arrêter » la coupe jusqu’à leur prochaine ouverture."
                         : "Tout est bloqué sauf la liste tant qu’une de ces apps est ouverte. Elles doivent faire partie des apps permises.")
                        .font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .popover(isPresented: $pickingTrigger) {
            BlockingAppPicker(excluded: Set(apps.map(\.bundleIdentifier) + (list.mode == .block ? list.apps.map(\.bundleIdentifier) : []))) { app in
                ruleError = message(controller.addAppTrigger(app, to: list.id))
            }
            .goalongMotion()
        }
    }

    private func message(_ check: BlockingEditCheck, input: String? = nil, kind: String = "") -> String? {
        Self.refusalMessage(check, input: input, kind: kind)
    }

    /// Only a malformed entry is rewritten with the typed text; a lock or file refusal keeps its own reason.
    static func refusalMessage(_ check: BlockingEditCheck, input: String? = nil, kind: String = "") -> String? {
        guard case .refused(let reason) = check else { return nil }
        let malformed = ["Chaque mot-clé doit contenir de 2 à 40 caractères.", "Adresse d’exception invalide."]
        if let input, malformed.contains(reason) { return "« \(input) » n’est pas \(kind)." }
        return reason
    }

    /// Under a lock a stepper stops at the current value: the controller would refuse any rise.
    static func quotaRange(current: Int, stricterOnly: Bool) -> ClosedRange<Int> { 5...(stricterOnly ? max(5, current) : 720) }

    private func saveName() {
        let entry = Self.commitName(nameDraft, of: list, controller: controller)
        nameDraft = entry.text; nameError = entry.error
    }

    /// The field then shows the stored name: `list` is the snapshot from before the save,
    /// so writing it back would undo a trimmed name at the next return or close.
    static func commitName(_ draft: String, of list: BlockList, controller: BlockingController) -> SiteEntry {
        guard draft != list.name else { return SiteEntry(text: draft) }
        let error = controller.rename(list.id, to: draft)
        return SiteEntry(text: controller.list(list.id)?.name ?? list.name, error: error)
    }

    /// A folded row: a quiet button while empty, then chips and a field.
    private func ruleRow(label: String, symbol: String, empty: String, detail: String, items: [String],
                         adding: Binding<Bool>, text: Binding<String>, placeholder: String,
                         canAdd: Bool, canRemove: Bool, identifier: String,
                         add: @escaping (String) -> Void, remove: @escaping (String) -> Void) -> some View {
        Group {
            if items.isEmpty && !adding.wrappedValue {
                Button { adding.wrappedValue = true } label: { Label(empty, systemImage: symbol) }
                    .buttonStyle(LHQuietButtonStyle()).font(.system(size: 12))
                    .disabled(!canAdd)
                    .accessibilityIdentifier("blocking-open-\(identifier)")
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    BlockingFlow(spacing: 6) {
                        Text(label).font(.system(size: 12, weight: .medium)).foregroundStyle(LHTheme.secondaryText)
                            .frame(height: 26)
                        ForEach(items, id: \.self) { item in
                            BlockingItemChip(item: .symbol(symbol), label: item, removable: canRemove) { remove(item) }
                        }
                        if canAdd {
                            TextField(placeholder, text: text)
                                .textFieldStyle(GoalongFieldStyle()).controlSize(.small).frame(width: 200)
                                .onSubmit {
                                    let value = text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)
                                    guard !value.isEmpty else { return }
                                    add(value)
                                    if ruleError == nil { text.wrappedValue = "" }
                                }
                                .accessibilityIdentifier("blocking-add-\(identifier)")
                        }
                    }
                    Text(detail).font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func addSite() {
        let entry = Self.addSite(newSite, to: list, controller: controller)
        newSite = entry.text; siteError = entry.error
    }

    struct SiteEntry: Equatable { var text: String; var error: String? }

    /// The typed text stays in the field when the site is refused, with the reason next to it.
    static func addSite(_ input: String, to list: BlockList, controller: BlockingController) -> SiteEntry {
        guard let pattern = BlockingRules.normalizeSite(input) else {
            return SiteEntry(text: input, error: input.isEmpty ? nil : "« \(input) » n’est pas une adresse de site.")
        }
        guard !list.sites.contains(where: { $0.pattern == pattern }) else { return SiteEntry(text: "") }
        var next = list; next.sites.append(BlockSiteRule(pattern: pattern))
        if let refusal = controller.save(next) { return SiteEntry(text: input, error: refusal) }
        return SiteEntry(text: "")
    }

    private func part<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(LHTheme.secondaryText)
                .accessibilityAddTraits(.isHeader)
            content()
        }
    }

    private func limitRow<Value: View>(on: Bool, title: String, detail: String, toggle: @escaping (Bool) -> Void,
                                       @ViewBuilder value: () -> Value) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .medium))
                Text(detail).font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            value()
            Toggle(title, isOn: Binding(get: { on }, set: { toggle($0) }))
                .toggleStyle(.goalongSwitchOnly).fixedSize()
                .disabled(stricterOnly && !on)
        }
    }
}

/// The list editor as a sheet: scrolls when the list is long.
@MainActor struct BlockListSheet: View {
    @ObservedObject var controller: BlockingController
    let listID: UUID
    let now: Date
    /// Tallest the sheet may grow before it scrolls (760 pt in the app). `.infinity` lets the content decide, which the gallery uses to capture the whole list.
    var maxHeight: CGFloat = 760
    var onDone: () -> Void
    @State private var hasPendingEntry = false

    /// The sheet's title: a locked list says why it can only get stricter.
    nonisolated static func title(locked: Bool) -> String { locked ? "Liste verrouillée" : "Modifier la liste" }

    var body: some View {
        Group {
            if let list = controller.list(listID) {
                VStack(spacing: 0) {
                    HStack {
                        Text(Self.title(locked: controller.isStricterOnly(listID)))
                            .font(.system(size: 15, weight: .semibold)).foregroundStyle(LHTheme.text)
                            .accessibilityAddTraits(.isHeader)
                        Spacer()
                        Button("Fermer", action: onDone).buttonStyle(LHQuietButtonStyle())
                            .accessibilityIdentifier("blocking-list-close")
                    }
                    .padding(.horizontal, 28).padding(.top, 20).padding(.bottom, 4)
                    ScrollView {
                        BlockListEditor(controller: controller, list: list, now: now, onDone: onDone, hasPendingEntry: $hasPendingEntry).padding(28)
                    }
                }
            } else {
                Color.clear.onAppearWhenShown(perform: onDone)
            }
        }
        .frame(width: 600).frame(minHeight: 420, idealHeight: maxHeight.isFinite ? min(640, maxHeight) : nil, maxHeight: maxHeight)
        .background(LHTheme.pageBackground)
        .background(Button("") { onDone() }.keyboardShortcut(.cancelAction).opacity(0).frame(width: 0, height: 0).accessibilityHidden(true))
        // T-052 lot 1c: « Fermer ». A locked list only gets stricter whatever closes it; nested password sheets and alerts block the click.
        .goalongDismissOnOutsideClick(isDirty: { hasPendingEntry }, onCancel: onDone)
    }
}

/// What the mode does, drawn: four tiles, the blocked ones struck through.
struct BlockingModePicture: View {
    let mode: BlockList.Mode
    var slowed = false
    var body: some View {
        let verb = slowed ? "ralenti" : "bloqué"
        return HStack(spacing: 10) {
            HStack(spacing: 4) {
                ForEach(0..<5) { index in
                    let listed = index < 2
                    let blocked = mode == .block ? listed : !listed
                    ZStack {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(listed ? LHTheme.controlBackground : LHTheme.insetBackground)
                            .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .strokeBorder(listed ? LHTheme.controlBorder : LHTheme.separator))
                        if blocked {
                            Path { path in path.move(to: CGPoint(x: 4, y: 14)); path.addLine(to: CGPoint(x: 14, y: 4)) }
                                .stroke(LHTheme.text, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                        }
                    }
                    .frame(width: 18, height: 18)
                }
            }
            Text(mode == .block ? "Ce qui est dans la liste est \(verb). Le reste est libre."
                                : "Tout est \(verb), sauf ce qui est dans la liste. Goalong et le Finder restent ouverts.")
                .font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(mode == .block ? "Mode : la liste est \(slowed ? "ralentie" : "bloquée")" : "Mode : tout est \(verb) sauf la liste")
    }
}

/// What happens when something on the list opens, drawn: struck at once, or a wait then a choice.
struct BlockingActionPicture: View {
    let list: BlockList
    /// An app is asked to quit, never force-quit: one that asks to save is hidden instead.
    static let blockText = "Bloqué tout de suite : le site est couvert, l’app est recouverte ou masquée. Goalong ne la ferme jamais seul : rien n’est perdu."
    /// T-060 L1: nothing closes, nothing hides; Goalong covers the app and takes the keyboard.
    static let coverText = "Recouvert tout de suite : Goalong couvre l’app et prend le clavier, le site est voilé. Rien n’est fermé ni masqué : l’app et l’onglet restent ouverts."
    var body: some View {
        HStack(spacing: 10) {
            ZStack(alignment: .leading) {
                if list.effectiveAction == .cover {
                    Image(systemName: "rectangle.on.rectangle").font(.system(size: 14, weight: .semibold)).foregroundStyle(LHTheme.text)
                        .frame(width: 18, height: 18)
                } else if list.effectiveAction == .block {
                    // A « no entry » sign, not a box: it must not read as a checkbox or a close button.
                    Image(systemName: "nosign").font(.system(size: 14, weight: .semibold)).foregroundStyle(LHTheme.text)
                        .frame(width: 18, height: 18)
                } else {
                    HStack(spacing: 4) {
                        tile
                        ZStack(alignment: .leading) {
                            Capsule().fill(LHTheme.text.opacity(0.16)).frame(width: 40, height: 4)
                            Capsule().fill(LHTheme.text).frame(width: 26, height: 4)
                            Circle().fill(LHTheme.accent).frame(width: 8, height: 8).offset(x: 22)
                        }
                    }
                }
            }
            .frame(width: list.effectiveAction == .slowDown ? 66 : 18, alignment: .leading)
            Text(list.effectiveAction == .block ? Self.blockText
                 : list.effectiveAction == .cover ? Self.coverText
                 : "Attendre \(list.delaySeconds) s, puis renoncer ou continuer \(list.allowanceMinutes) min. Une app est masquée, jamais fermée.")
                .font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(list.effectiveAction == .block ? "Action : bloquer"
                            : list.effectiveAction == .cover ? "Action : recouvrir sans fermer" : "Action : ralentir de \(list.delaySeconds) secondes")
    }

    private var tile: some View {
        RoundedRectangle(cornerRadius: 4, style: .continuous).fill(LHTheme.controlBackground)
            .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(LHTheme.controlBorder))
            .frame(width: 18, height: 18)
    }
}

struct BlockingProgramLock: View {
    let current: Date?
    let now: Date
    /// Shows `GuardConsent.text` while consent is needed (`guardNeedsConsent`).
    var consent = false
    var onLock: (Date) -> Void
    @State private var until: Date

    init(current: Date?, now: Date, consent: Bool = false, onLock: @escaping (Date) -> Void) {
        self.current = current
        self.now = now
        self.consent = consent
        self.onLock = onLock
        _until = State(initialValue: Self.initialUntil(current: current, now: now))
    }

    /// The button only acts when it moves the end of the lock later.
    static func extends(until: Date, current: Date?) -> Bool {
        BlockingWallClock.endOfDay(until) > (current ?? .distantPast)
    }

    /// Two weeks from now, never before the lock in place: the button must name the real end.
    static func initialUntil(current: Date?, now: Date, calendar: Calendar = .current) -> Date {
        max(current ?? now, calendar.date(byAdding: .day, value: 14, to: now) ?? now)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Verrouiller le programme").font(LHTheme.cardTitleFont)
            Text("Jusqu’à cette date, la liste et son programme peuvent seulement devenir plus stricts. Les plages programmées ne peuvent pas être arrêtées.")
                .font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText).fixedSize(horizontal: false, vertical: true)
            if consent {
                Text(GuardConsent.text)
                    .font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText).fixedSize(horizontal: false, vertical: true)
            }
            DatePicker("Jusqu’au", selection: $until, in: max(now, current ?? now)..., displayedComponents: .date)
                .goalongDateField(label: "Jusqu’au")
            HStack {
                Spacer()
                Button("Verrouiller jusqu’au \(BlockingFormat.day(until))") { onLock(BlockingWallClock.endOfDay(until)) }
                    .disabled(!Self.extends(until: until, current: current))
            }
        }
        .padding(18).frame(width: 340)
        .goalongControls()
    }
}

// MARK: - Chips, icons, layout

enum BlockingItem: Hashable {
    case site(String)
    case app(BlockAppRule)
    /// A thing without an icon of its own.
    case symbol(String)
}

/// The icons of what a list holds: apps first, then sites, overlapping a little.
struct BlockingIconCluster: View {
    let lists: [BlockList]
    var size: CGFloat = 22
    var limit = 5
    /// Size of the « +N » count; nil keeps half the icon size, 10 pt at least.
    var overflowFont: CGFloat?

    /// Each app or host once, in list order: several rules can share a host and lists can share an app.
    static func items(for lists: [BlockList]) -> [BlockingItem] {
        var seen = Set<BlockingItem>()
        // One icon per app, whatever its window-title conditions (T-060 L4).
        return lists.flatMap { list in list.apps.map { BlockingItem.app(BlockAppRule(bundleIdentifier: $0.bundleIdentifier, name: $0.name)) }
            + list.sites.map { .site($0.host) } }
            .filter { seen.insert($0).inserted }
    }

    var body: some View {
        let items = Self.items(for: lists)
        if items.isEmpty, lists.contains(where: { $0.keywords?.isEmpty == false }) {
            Image(systemName: "text.magnifyingglass")
                .font(.system(size: size * 0.75, weight: .medium)).foregroundStyle(LHTheme.secondaryText)
                .frame(width: size, height: size).accessibilityHidden(true)
        } else if items.isEmpty {
            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .strokeBorder(LHTheme.controlBorder, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        } else {
            BlockingIconStack(items: Array(items.prefix(limit)), size: size, overflow: max(0, items.count - limit), overflowFont: overflowFont)
        }
    }
}

struct BlockingIconStack: View {
    let items: [BlockingItem]
    var size: CGFloat = 22
    var overflow = 0
    var overflowFont: CGFloat?

    var body: some View {
        HStack(spacing: max(2, size * 0.14)) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in icon(item) }
            if overflow > 0 {
                // 12 pt floor: « +3 » reads like the chip's name, not as a micro caption (UI-15B, 1).
                Text("+\(overflow)").font(.system(size: overflowFont ?? max(12, size * 0.5), weight: .medium).monospacedDigit())
                    .foregroundStyle(LHTheme.secondaryText).fixedSize().padding(.leading, 2)
            }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder private func icon(_ item: BlockingItem) -> some View {
        switch item {
        case .site(let host): BlockingSiteTile(host: host, size: size)
        case .symbol(let name):
            let shape = RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
            Image(systemName: name).font(.system(size: size * 0.45, weight: .medium)).foregroundStyle(LHTheme.secondaryText)
                .frame(width: size, height: size)
                .background(shape.fill(LHTheme.insetBackground)).overlay(shape.strokeBorder(LHTheme.separator))
        case .app(let app): AppIconView(bundleIdentifier: app.bundleIdentifier, appName: app.name, size: size)
        }
    }
}

/// A site has no icon offline: its monogram (`WebsiteIconView`), the same shape as an app icon.
struct BlockingSiteTile: View {
    let host: String
    var size: CGFloat = 22
    var body: some View { WebsiteIconView(host: host, size: size) }
}

/// One site or app in a list: icon, name, and a remove cross when removing is allowed.
/// T-060 L4: opens the window-title condition of one app rule.
struct BlockingWindowTitleButton: View {
    let list: BlockList
    let app: BlockAppRule
    let save: (BlockList) -> String?
    @State private var open = false

    var body: some View {
        Button { open = true } label: {
            Image(systemName: app.windowTitle == nil ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill")
                .font(.system(size: 11, weight: .semibold)).foregroundStyle(LHTheme.secondaryText)
                .frame(width: 22, height: 26).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Condition de titre pour \(app.name)")
        .help("Seulement si le titre de la fenêtre…")
        .popover(isPresented: $open) {
            BlockingWindowTitleEditor(list: list, app: app, save: save) { open = false }
                .goalongMotion()
        }
        .accessibilityIdentifier("blocking-app-window-title")
    }
}

struct BlockingWindowTitleEditor: View {
    let list: BlockList
    let app: BlockAppRule
    let save: (BlockList) -> String?
    var onDone: () -> Void
    @State private var match: BlockWindowTitleFilter.Match
    @State private var pattern: String
    @State private var error: String?

    init(list: BlockList, app: BlockAppRule, save: @escaping (BlockList) -> String?, onDone: @escaping () -> Void) {
        self.list = list; self.app = app; self.save = save; self.onDone = onDone
        _match = State(initialValue: app.windowTitle?.match ?? .contains)
        _pattern = State(initialValue: app.windowTitle?.pattern ?? "")
    }

    static func matchTitle(_ match: BlockWindowTitleFilter.Match) -> String {
        switch match { case .prefix: return "commence par"; case .contains: return "contient"; case .regex: return "correspond à (regex)" }
    }
    static func chipLabel(_ app: BlockAppRule) -> String {
        guard let filter = app.windowTitle else { return app.name }
        return "\(app.name) · \(matchTitle(filter.match)) « \(filter.pattern) »"
    }

    private var filter: BlockWindowTitleFilter { .init(match: match, pattern: pattern) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Seulement si le titre de la fenêtre…").font(.system(size: 13, weight: .semibold))
            GoalongSegmentedControl("Condition", selection: $match, options: BlockWindowTitleFilter.Match.allCases) { Self.matchTitle($0) }
                .accessibilityIdentifier("blocking-window-title-match")
            TextField(match == .regex ? "Expression régulière" : "Texte du titre", text: $pattern)
                .textFieldStyle(GoalongFieldStyle())
                .onChange(of: pattern) { value in
                    if value.count > BlockingRules.windowTitlePatternLimit { pattern = String(value.prefix(BlockingRules.windowTitlePatternLimit)) }
                    error = nil
                }
                .onSubmit { apply(adding: false) }
                .accessibilityIdentifier("blocking-window-title-pattern")
            Text(list.mode == .block ? "\(app.name) est bloquée seulement quand le titre de sa fenêtre répond à la condition."
                 : "\(app.name) est permise seulement quand le titre de sa fenêtre répond à la condition.")
                .font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText).fixedSize(horizontal: false, vertical: true)
            if let error {
                Text(error).font(.system(size: 12)).foregroundStyle(LHTheme.warning).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                if app.windowTitle != nil {
                    Button("Retirer la condition") { replace(with: nil) }.buttonStyle(LHQuietButtonStyle())
                    Button("Ajouter en plus") { apply(adding: true) }.buttonStyle(LHQuietButtonStyle())
                        .help("Garde la condition actuelle et en ajoute une autre : l’une ou l’autre suffit.")
                }
                Spacer(minLength: 0)
                Button("Enregistrer") { apply(adding: false) }.buttonStyle(LHPrimaryButtonStyle())
                    .accessibilityIdentifier("blocking-window-title-save")
            }
        }
        .padding(16).frame(width: 380)
    }

    private func apply(adding: Bool) {
        guard BlockingRules.validWindowTitle(filter) else {
            error = match == .regex ? "Cette expression régulière n’est pas valide." : "Écrivez un texte d’au moins un caractère."
            return
        }
        if adding {
            var next = list
            var rule = app; rule.windowTitle = filter
            if !next.apps.contains(rule) { next.apps.append(rule) }
            finish(next)
        } else { replace(with: filter) }
    }

    private func replace(with value: BlockWindowTitleFilter?) {
        var next = list
        guard let index = next.apps.firstIndex(of: app) else { onDone(); return }
        var rule = app; rule.windowTitle = value
        if next.apps.contains(rule) { next.apps.remove(at: index) } else { next.apps[index] = rule }
        finish(next)
    }

    private func finish(_ next: BlockList) {
        if let refusal = save(next) { error = refusal } else { onDone() }
    }
}

struct BlockingItemChip: View {
    let item: BlockingItem
    /// Shown instead of the item's own name, e.g. a keyword next to its symbol.
    var label: String? = nil
    var removable = true
    var onRemove: () -> Void = {}

    var body: some View {
        HStack(spacing: 6) {
            BlockingIconStack(items: [item], size: 16)
            Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1)
            if removable {
                Button(action: onRemove) {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(LHTheme.secondaryText)
                        .frame(width: 16, height: 16).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Retirer \(title)")
                .help("Retirer \(title)")
            }
        }
        .padding(.leading, 6).padding(.trailing, removable ? 4 : 9).frame(height: 26)
        .background(GoalongSurface(corner: LHTheme.controlRadius - 1, fill: LHTheme.controlBackground, highlighted: true))
        .accessibilityElement(children: .contain)
    }

    private var title: String {
        if let label { return label }
        switch item {
        case .site(let pattern): return pattern
        case .app(let app): return app.name
        case .symbol(let name): return name
        }
    }
}

/// A list to include in « Bloquer maintenant »: selected = lime outline and a check.
struct BlockingListChip: View {
    let list: BlockList
    let selected: Bool
    var action: () -> Void
    @Environment(\.goalongReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                BlockingIconCluster(lists: [list], size: 16, limit: 3)
                Text(list.mode == .allowOnly ? "Seulement \(list.name)" : list.name)
                    .font(.system(size: 13, weight: .medium))
                    .multilineTextAlignment(.leading).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                // Both symbols contribute their size, so a change of state cannot reflow the next chip.
                ZStack {
                    Image(systemName: "plus").foregroundStyle(LHTheme.tertiaryText).opacity(selected ? 0 : 1)
                    Image(systemName: "checkmark").foregroundStyle(LHTheme.accent)
                        .scaleEffect(selected || reduceMotion ? 1 : 0.75).opacity(selected ? 1 : 0)
                }
                .font(.system(size: 10, weight: .bold))
                .animation(reduceMotion ? nil : LHTheme.hover, value: selected)
                .accessibilityHidden(true)
            }
            .padding(.horizontal, 10).padding(.vertical, 4).frame(minHeight: 32)
        }
        .buttonStyle(ListChoiceStyle(selected: selected))
        .help("\(list.name) · \(BlockingListsSection.contents(list)) · \(BlockingListsSection.behaviour(list))")
        .accessibilityLabel(list.mode == .allowOnly ? "Autoriser seulement \(list.name)" : list.name)
        .accessibilityHint(BlockingListsSection.behaviour(list))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("blocking-pick-\(list.name)")
    }

    private struct ListChoiceStyle: ButtonStyle {
        let selected: Bool
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.isFocused) private var isFocused
        @Environment(\.goalongReduceMotion) private var reduceMotion
        @State private var hovered = false

        func makeBody(configuration: Configuration) -> some View {
            let shape = RoundedRectangle(cornerRadius: LHTheme.controlRadius, style: .continuous)
            let pressed = isEnabled && configuration.isPressed
            let fill = selected ? LHTheme.selectionBackground : hovered && isEnabled ? LHTheme.hoverBackground : LHTheme.controlBackground
            return configuration.label
                .background {
                    shape.fill(pressed ? LHTheme.pressedBackground : fill)
                        .overlay(shape.strokeBorder(selected ? LHTheme.accent : LHTheme.controlBorder, lineWidth: selected ? 1.5 : 1))
                        .animation(reduceMotion ? nil : LHTheme.hover, value: selected)
                }
                .overlay { shape.strokeBorder(isFocused ? LHTheme.accent : .clear, lineWidth: 2).padding(-3) }
                .opacity(isEnabled ? 1 : 0.6)
                .scaleEffect(pressed && !reduceMotion ? 0.98 : 1)
                .contentShape(shape)
                .onHover { hovered = $0 }
                .animation(reduceMotion ? nil : LHTheme.hover, value: hovered)
                .animation(reduceMotion ? nil : LHTheme.press, value: pressed)
        }
    }
}

/// Installed apps, searchable, with their icons.
@MainActor struct BlockingAppPicker: View {
    let excluded: Set<String>
    /// Given by a test or the gallery: shown as is, and no scan of the installed apps.
    private let fixedApps: [BlockAppRule]?
    var onPick: (BlockAppRule) -> Void
    @State private var apps: [BlockAppRule]
    @State private var search = ""

    init(excluded: Set<String>, apps: [BlockAppRule]? = nil, onPick: @escaping (BlockAppRule) -> Void) {
        self.excluded = excluded; fixedApps = apps; self.onPick = onPick
        _apps = State(initialValue: apps ?? [])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            GoalongSearchField("Rechercher une app…", text: $search, accessibilityLabel: "Rechercher une app")
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(apps.filter { !excluded.contains($0.bundleIdentifier) && (search.isEmpty || $0.name.localizedStandardContains(search)) }) { app in
                        Button { onPick(app) } label: {
                            HStack(spacing: 10) {
                                AppIconView(bundleIdentifier: app.bundleIdentifier, appName: app.name, size: 22)
                                Text(app.name).font(.system(size: 13))
                                Spacer()
                            }
                            .padding(.horizontal, 8).frame(height: 32).contentShape(Rectangle())
                        }
                        .buttonStyle(LHNavigationButtonStyle(cornerRadius: 6))
                    }
                }
            }
            .frame(height: 300)
        }
        .padding(14).frame(width: 300)
        .taskWhenShown { if fixedApps == nil { apps = await BlockingController.installedApps() } }
        .goalongControls()
    }
}

/// Lays chips out in lines, wrapping at the available width.
struct BlockingFlow: Layout {
    var spacing: CGFloat = 8

    /// Ask long chips to wrap before deciding the row height. Use the same proposal for placement.
    private func size(_ view: LayoutSubview, within width: CGFloat) -> CGSize {
        let ideal = view.sizeThatFits(.unspecified)
        guard width.isFinite, ideal.width > width else { return ideal }
        let fitted = view.sizeThatFits(ProposedViewSize(width: width, height: nil))
        return CGSize(width: min(width, fitted.width), height: fitted.height)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = size(view, within: width)
            if x > 0, x + size.width > width { y += line + spacing; x = 0; line = 0 }
            x += size.width + spacing; line = max(line, size.height); widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width ?? widest, height: y + line)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, line: CGFloat = 0
        for view in subviews {
            let size = size(view, within: bounds.width)
            if x > bounds.minX, x + size.width > bounds.maxX { y += line + spacing; x = bounds.minX; line = 0 }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing; line = max(line, size.height)
        }
    }
}
#endif
