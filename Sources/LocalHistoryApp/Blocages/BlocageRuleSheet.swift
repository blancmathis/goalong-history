#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// « Nouvelle règle » and « Modifier la règle » of the new interface (T-portage C1): one sentence to fill, then what is
/// optional in rows that open. It is another drawing of `BlockRuleEditor`: same draft, same writes, same refusals.
extension BlockRuleEditor {
    enum Fold: Hashable { case reason, pauses, stop, surveillance, screen, warning }

    static let sheetWidth: CGFloat = 520
    static let alwaysLockedHelp = "Elle n’a pas de fin : impossible de la verrouiller."

    /// Sessions, prepared sessions and the surveillance keep their own window.
    var usesBlocageSheet: Bool {
        guard GoalongNewInterface.current, trigger != .session else { return false }
        switch subject {
        case .new, .rule, .preset: return true
        case .session, .jev, .prepared: return false
        }
    }

    /// A running « Verrouillé » rule can only be read, or made stricter.
    var readsOnly: Bool {
        guard let rule, rule.lock == .locked, rule.runsNow else { return false }
        return !hardening
    }

    @ViewBuilder func blocageBody(now: Date) -> some View {
        if creatingList, let blocking {
            BlocageListForm(controller: blocking, listID: nil, now: now, maxHeight: maxHeight, title: "Nouvelle liste",
                            onMore: nil) { made in
                creatingList = false
                if let made { choose(made) }
            }
        } else {
            VStack(spacing: 0) {
                BlocageSheetHeader(title: readsOnly ? "Règle" : rule == nil && screen?.keyboard == nil ? "Nouvelle règle" : "Modifier la règle", onClose: close)
                    .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 16)
                GoalongSheetScroll(cap: cap) {
                    VStack(alignment: .leading, spacing: 16) {
                        if readsOnly { lockedPart(now: now) } else { formPart(now: now) }
                    }
                    .padding(.horizontal, 24).padding(.bottom, 20).frame(maxWidth: .infinity, alignment: .leading)
                }
                // Out of the scroll: a refusal is always in view.
                if let refusal {
                    BlocageHelp(refusal, error: true).frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 24).padding(.vertical, 10).background(HomeTheme.errorGround)
                        .accessibilityIdentifier("block-rule-refusal")
                }
                HomeLine()
                blocageFooter
            }
            .modifier(BlocageRuleStops(request: $stopRequest, blocking: blocking, braise: braise) { answer in
                if let answer { refusal = answer } else { close() }
            })
        }
    }

    // MARK: Read only

    @ViewBuilder private func lockedPart(now: Date) -> some View {
        if let rule {
            Text(screen == nil ? BlocageWords.phrase(rule, lists: lists) : ScreenWords.phrase(rule, lists: lists)).homeText(14, .medium, HomeTheme.ink).fixedSize(horizontal: false, vertical: true)
            BlocageFoldFrame {
                if screen != nil {
                    BlocageFoldRow(title: "Pour l’arrêter", value: BlocageWords.level(rule.lock), locked: true, id: "stop")
                } else {
                    if let reason = BlocageWords.reason(rule, lists: lists) {
                        BlocageFoldRow(title: "Pourquoi", value: reason, id: "reason")
                        HomeLine()
                    }
                    BlocageFoldRow(title: "Pauses", value: Self.pauseTitle(rule.pause), id: "pauses")
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "lock").font(.system(size: 11, weight: .semibold)).accessibilityHidden(true)
                Text(Self.lockedText(end: rule.runningEnd)).fixedSize(horizontal: false, vertical: true)
            }
            .homeText(12, HomeTheme.ink).padding(.horizontal, 12).padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(HomeTheme.chip))
            .accessibilityElement(children: .combine).accessibilityIdentifier("block-rule-protected")
            HStack(spacing: 16) {
                if onOpenLive != nil { liveLink }
                Button("Durcir la règle…") { hardening = true }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("block-rule-harden")
            }
        }
    }

    static func lockedText(end: Date?) -> String {
        guard let end, !BlockingFormat.isOpenEnded(end) else { return "Verrouillée, sans fin prévue. Tu peux seulement la durcir." }
        return "Verrouillée jusqu’à \(BlocageWords.end(end)). Tu pourras la modifier ensuite."
    }

    private var liveLink: some View {
        Button("Pauses et tentatives →") { onOpenLive?() }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("block-rule-live")
    }

    // MARK: The sentence

    @ViewBuilder private func formPart(now: Date) -> some View {
        if let screen { screenForm(screen) } else {
            phraseBox
            if case .new = subject { startsRow }
            folds
        }
        if let note = othersNote(now: now) { BlocageHelp(note).accessibilityIdentifier("block-rule-others") }
        if let rule, rule.lock != .free, rule.runsNow {
            BlocageHelp("Cette règle est en cours et protégée. Un changement qui l’affaiblit est refusé jusqu’à sa fin.")
                .accessibilityIdentifier("block-rule-protected")
        }
        if let note = Self.surveillanceStopNote(draft, stop: stopLevel) {
            BlocageHelp(note).accessibilityIdentifier("block-rule-surveillance-stop")
        }
        if showsConsent { BlocageHelp(GuardConsent.text).accessibilityIdentifier("block-rule-guard-consent") }
        if let rule, rule.runsNow, !rule.lists.isEmpty, onOpenLive != nil { liveLink }
    }

    private var chosenLists: [BlockList] { lists.filter { draft.listIDs.contains($0.id) } }

    /// The action of the sentence: the one just chosen, else the one of the lists. Nil = the lists differ.
    var shownAction: BlocageAction? {
        if let action = edits.action { return action }
        let actions = Set(chosenLists.map(BlocageAction.of))
        return actions.count > 1 ? nil : actions.first ?? .block
    }

    private func setAction(_ action: BlocageAction) {
        guard action != shownAction else { return }
        edits.action = action
        let mode: BlockList.Mode = action == .allowOnly ? .allowOnly : .block
        draft.listIDs = Set(chosenLists.filter { $0.mode == mode }.map(\.id))
        // The lists that are left may already do this.
        if edits.changed(lists, selected: draft.listIDs).isEmpty, Set(chosenLists.map(BlocageAction.of)) == [action] { edits.action = nil }
    }

    private func choose(_ id: UUID) {
        guard let list = lists.first(where: { $0.id == id }) else { return }
        if let action = shownAction, (list.mode == .allowOnly) != (action == .allowOnly) {
            draft.listIDs = []; edits.action = nil
        }
        draft.listIDs.insert(id)
    }

    private var phraseBox: some View {
        VStack(alignment: .leading, spacing: 8) {
            BlockingFlow(spacing: 8) {
                BlocageMenu(title: shownAction?.title ?? "Selon la liste", label: "Action") {
                    ForEach(BlocageAction.allCases, id: \.self) { action in
                        Toggle(action.title, isOn: Binding(get: { shownAction == action }, set: { _ in setAction(action) }))
                    }
                }
                .accessibilityIdentifier("block-rule-action")
                listMenu
                if shownAction == .limit { limitMenu }
                if shownAction == .slowDown { waitMenu }
                momentMenu
            }
            if trigger == .schedule { hoursRow }
            if edits.quota != nil, otherQuota { quotaStepper }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(HomeTheme.well))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(HomeTheme.border, lineWidth: 1))
        .accessibilityElement(children: .contain).accessibilityIdentifier("block-rule-sentence")
    }

    @ViewBuilder private var listMenu: some View {
        if blocking == nil {
            moduleOff
        } else {
            let names = chosenLists.map(\.name)
            let offered = lists.filter { list in
                draft.listIDs.contains(list.id) || shownAction == nil || (list.mode == .allowOnly) == (shownAction == .allowOnly)
            }
            BlocageMenu(title: names.isEmpty ? "Choisir une liste" : BlockRule.joined(names), label: "Listes", placeholder: names.isEmpty) {
                ForEach(offered) { list in
                    Toggle(list.name, isOn: Binding(get: { draft.listIDs.contains(list.id) }, set: { on in
                        if on { draft.listIDs.insert(list.id) } else { draft.listIDs.remove(list.id) }
                    }))
                }
                if !offered.isEmpty { Divider() }
                Button("+ Nouvelle liste…") { creatingList = true }
            }
            .accessibilityIdentifier("block-rule-lists")
        }
    }

    private var limitMenu: some View {
        let shown = edits.quota(of: chosenLists.first)
        return HStack(spacing: 8) {
            Text("à").homeText(14, HomeTheme.muted)
            BlocageMenu(title: BlockingFormat.duration(minutes: shown), label: "Limite par jour") {
                ForEach(BlocageListEdits.quotas, id: \.self) { minutes in
                    Button(BlockingFormat.duration(minutes: minutes)) { edits.quota = minutes; otherQuota = false }
                }
                Button("Autre…") { edits.quota = shown; otherQuota = true }
            }
            .accessibilityIdentifier("block-rule-quota")
            Text("par jour").homeText(14, HomeTheme.muted)
        }
        .frame(height: 33)
    }

    private var quotaStepper: some View {
        let value = edits.quota(of: chosenLists.first)
        return Stepper(value: Binding(get: { value }, set: { edits.quota = $0 }), in: 1...720, step: value < 10 ? 1 : 5) {
            Text("\(BlockingFormat.duration(minutes: value)) par jour").homeText(13, HomeTheme.ink).monospacedDigit()
        }
        .fixedSize().accessibilityIdentifier("block-rule-quota-other")
    }

    private var waitMenu: some View {
        HStack(spacing: 8) {
            Text("de").homeText(14, HomeTheme.muted)
            BlocageMenu(title: "\(edits.wait(of: chosenLists.first)) s", label: "Attente avant l’ouverture") {
                ForEach(BlocageListEdits.waits, id: \.self) { seconds in Button("\(seconds) s") { edits.wait = seconds } }
            }
            .accessibilityIdentifier("block-rule-wait")
        }
        .frame(height: 33)
    }

    var momentMenu: some View {
        BlocageMenu(title: trigger == .always ? "tout le temps" : "à heures fixes", label: "Moment") {
            Button("à heures fixes") { setMoment(.schedule) }
            Button("tout le temps") { setMoment(.always) }
        }
        .accessibilityIdentifier("block-rule-when")
    }

    private func setMoment(_ next: Trigger) {
        guard next != trigger else { return }
        trigger = next
        // « Toujours » is stored as every day, 00:00 → 24:00: the hours start from a working day.
        if next == .schedule, draft.startMinute == 0, draft.endMinute == 1_440 {
            if screen == nil { draft.weekdays = Set(1...5); draft.startMinute = 9 * 60; draft.endMinute = 18 * 60 }
            else { draft.weekdays = Set(1...7); draft.startMinute = 21 * 60 + 30; draft.endMinute = 7 * 60 }
        }
        if next == .always { unreadableFields = [] }
    }

    var hoursRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                if screen?.action == .keyboard {
                    // The keyboard's range has no days: it is every day.
                    Text("tous les jours").homeText(13, HomeTheme.muted)
                } else { HStack(spacing: 0) {
                    ForEach(1...7, id: \.self) { day in
                        let on = draft.weekdays.contains(day)
                        Button { if on { draft.weekdays.remove(day) } else { draft.weekdays.insert(day) } } label: {
                            Text(["L", "M", "M", "J", "V", "S", "D"][day - 1]).homeText(12, .medium, on ? HomeTheme.onInk : HomeTheme.muted)
                                .frame(width: 28, height: 27)
                                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(on ? HomeTheme.ink : .clear))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).accessibilityLabel(BlockingFormat.weekdayShort[day - 1])
                        .accessibilityAddTraits(on ? .isSelected : []).accessibilityIdentifier("block-rule-day-\(day)")
                    }
                } }
                HStack(spacing: 8) {
                    Text("de").homeText(13, HomeTheme.muted)
                    hour("Début", minute: $draft.startMinute)
                    Text("à").homeText(13, HomeTheme.muted)
                    hour("Fin", minute: Binding(get: { draft.endMinute }, set: { draft.endMinute = $0 == 0 ? 1_440 : $0 }))
                }
            }
            if draft.endMinute < draft.startMinute { BlocageHelp("Jusqu’au lendemain, \(BlocageWords.hour(draft.endMinute)).") }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("block-rule-hours")
    }

    private func hour(_ title: String, minute: Binding<Int>) -> some View {
        BlocageHourField(title: title, minute: minute) { valid in
            if valid { unreadableFields.remove(title) } else { unreadableFields.insert(title) }
        }
    }

    private var startsRow: some View {
        HStack(spacing: 14) {
            Text("Ou partir de").homeText(12, HomeTheme.muted)
            start("Heures de travail", id: "work") { setMoment(.schedule); hours(9 * 60, 18 * 60) }
            start("Limite par jour", id: "limit") {
                setMoment(.always); setAction(.limit)
                if edits.quota == nil, chosenLists.first?.quotaMinutesPerDay == nil { edits.quota = BlocageListEdits.defaultQuota }
            }
            start("Matinée au calme", id: "morning") { setMoment(.schedule); hours(8 * 60, 12 * 60) }
        }
    }

    private func hours(_ start: Int, _ end: Int) { draft.weekdays = Set(1...5); draft.startMinute = start; draft.endMinute = end }

    private func start(_ title: String, id: String, fill: @escaping () -> Void) -> some View {
        Button {
            if draft.listIDs.isEmpty {
                draft.listIDs = BlockRulePreset.templates(lists: lists).first { $0.id == "social-work" }?.draft.listIDs ?? []
            }
            fill()
        } label: { Text(title).underline().homeText(12, .medium, HomeTheme.ink) }
        .buttonStyle(.plain).accessibilityIdentifier("block-rule-start-\(id)")
    }

    // MARK: Rows that open

    func toggle(_ fold: Fold) -> () -> Void { { openFold = openFold == fold ? nil : fold } }

    private var folds: some View {
        BlocageFoldFrame {
            if draft.listIDs.count <= 1 { reasonRow; HomeLine() }
            pausesRow
            HomeLine()
            stopRow
            if trigger == .schedule { HomeLine(); warningRow }
            if showsSurveillance {
                HomeLine()
                BlocageFoldRow(title: "Surveillance", value: draft.surveillance == nil ? "Non" : "Oui", open: openFold == .surveillance,
                               toggle: toggle(.surveillance), id: "surveillance") { surveillancePart }
            }
            if showsScreen {
                HomeLine()
                BlocageFoldRow(title: "Écran", value: Self.screenTitle(draft), open: openFold == .screen, toggle: toggle(.screen), id: "screen") {
                    redPart
                    brightnessPart
                    if let notice = braise?.previewNotice { BlocageHelp(notice).accessibilityIdentifier("block-rule-preview-notice") }
                    if rule != nil, draft.listIDs.isEmpty, draft.hasRedPart {
                        Toggle("Désactiver la règle", isOn: $draft.paused).toggleStyle(.goalongSwitchInline).accessibilityIdentifier("block-rule-paused")
                    }
                }
            }
        }
    }

    /// Off everywhere, the surveillance is turned on in Réglages › Travail et concentration; it shows here once it is.
    private var showsSurveillance: Bool {
        draft.surveillance != nil || rule?.jev != nil || (jevReady && GoalongCapabilityConsentStore.shared.isEnabled(.jevMonitoring))
    }
    private var showsScreen: Bool { draft.hasRedPart || rule?.red != nil || initial.draft.hasRedPart }

    static func screenTitle(_ draft: BlockRuleDraft) -> String {
        let parts = [draft.red ? "Rouge à \(GoalongUIFormat.percent(draft.intensity * 100))" : nil,
                     draft.brightness.map { "Luminosité à \(GoalongUIFormat.percent($0 * 100))" }].compactMap { $0 }
        return parts.isEmpty ? "Non" : parts.joined(separator: " · ")
    }

    private var reasonText: String { edits.reason ?? (chosenLists.count == 1 ? chosenLists.first?.reason : nil) ?? "" }

    private var reasonRow: some View {
        BlocageFoldRow(title: "Pourquoi", value: reasonText.isEmpty ? "Ajouter une raison" : reasonText, open: openFold == .reason,
                       toggle: toggle(.reason), id: "reason") {
            BlocageField(label: "Pourquoi", placeholder: "Une phrase avec tes mots",
                         text: Binding(get: { reasonText }, set: { edits.reason = String($0.prefix(140)) }))
                .accessibilityIdentifier("block-rule-reason")
            BlocageHelp("Tu la reliras si tu veux arrêter ou changer la règle.")
        }
    }

    /// The two quick choices of « Pauses »: pauses of 5 minutes, 2 or 4 a day.
    static func quickPause(_ count: Int, from current: PausePolicy?) -> PausePolicy {
        var value = current ?? PausePolicy()
        value.budgetMinutes = count * 5; value.maxPauseMinutes = 5; value.maxPauses = count; value.period = .day
        return value
    }

    static func pauseTitle(_ pause: PausePolicy?) -> String {
        guard let pause else { return "Aucune" }
        if let longest = pause.maxPauseMinutes, let count = pause.maxPauses, pause.budgetMinutes == longest * count, pause.period == .day {
            return "\(count) × \(longest) min"
        }
        return "\(BlockingFormat.duration(minutes: pause.budgetMinutes)) par \(pause.period.title)"
    }

    private var pausesRow: some View {
        BlocageFoldRow(title: "Pauses", value: Self.pauseTitle(draft.pause), open: openFold == .pauses, toggle: toggle(.pauses), id: "pauses") {
            let quick = [2, 4].first { draft.pause == Self.quickPause($0, from: draft.pause) }
            HStack(spacing: 6) {
                pauseChip("Aucune", selected: draft.pause == nil, value: nil)
                ForEach([2, 4], id: \.self) { count in
                    pauseChip("\(count) × 5 min", selected: draft.pause != nil && !otherPause && quick == count,
                              value: Self.quickPause(count, from: draft.pause ?? draft.originalPause))
                }
                BlocageChip(title: "Autre…", selected: draft.pause != nil && (otherPause || quick == nil), fill: true) {
                    let next = draft.pause ?? draft.originalPause ?? PausePolicy()
                    if pauseAllows(next) { draft.setPause(next); otherPause = true }
                }
                .disabled(!pauseAllows(draft.pause ?? draft.originalPause ?? PausePolicy())).accessibilityIdentifier("block-rule-pause-other")
            }
            if let pause = draft.pause, otherPause || quick == nil { pauseSettings(pause) }
            pauseTimerChoice(chips: true)
            if pausesHardenOnly { BlocageHelp(PausePolicy.hardenOnlyReason).accessibilityIdentifier("block-rule-reason-pause") }
        }
    }

    private func pauseChip(_ title: String, selected: Bool, value: PausePolicy?) -> some View {
        BlocageChip(title: title, selected: selected, fill: true) {
            if pauseAllows(value) { draft.setPause(value); otherPause = false }
        }
        .disabled(!pauseAllows(value)).opacity(pauseAllows(value) || selected ? 1 : 0.4)
    }

    // MARK: Prévenir avant

    private var warningRow: some View {
        BlocageFoldRow(title: "Prévenir avant", value: ClosingNotices.title(draft.warnMinutes), open: openFold == .warning, toggle: toggle(.warning), id: "warning") {
            HStack(spacing: 6) {
                ForEach([nil] + ClosingNotices.choices.map(Optional.some), id: \.self) { minutes in
                    BlocageChip(title: ClosingNotices.title(minutes), selected: draft.warnMinutes == minutes, fill: true) { draft.warnMinutes = minutes }
                        .accessibilityIdentifier("block-rule-warning-\(minutes ?? 0)")
                }
            }
            BlocageHelp("Une petite bannière, en haut à droite. L’heure du blocage ne change pas.")
        }
    }

    // MARK: Stop

    var stopRow: some View {
        BlocageFoldRow(title: "Pour l’arrêter", value: BlocageWords.level(stopLevel, passwordName: chosenPasswordName), locked: stopLevel == .locked,
                       open: openFold == .stop, toggle: toggle(.stop), id: "stop") {
            HStack(spacing: 6) {
                ForEach(BlockLock.ordered, id: \.self) { lock in
                    let reason = lockUnavailable(lock)
                    BlocageChip(title: BlocageWords.level(lock), selected: stopLevel == lock, locked: lock == .locked, fill: true) { draft.lock = lock }
                        .disabled(reason != nil).opacity(reason == nil ? 1 : 0.4).help(reason ?? "")
                        .accessibilityIdentifier("block-rule-stop-\(lock.rawValue)")
                }
            }
            if stopLevel == .password { passwordPart }
            BlocageHelp(Self.stopHelp(stopLevel, pauses: draft.pause != nil)).accessibilityIdentifier("block-rule-stop-help")
            if lockUnavailable(.locked) == Self.alwaysLockedReason { BlocageHelp(Self.alwaysLockedHelp).accessibilityIdentifier("block-rule-reason-stop") }
            if let reason = lockUnavailable(.password) { BlocageHelp(reason) }
        }
    }

    static func stopHelp(_ lock: BlockLock, pauses: Bool) -> String {
        switch lock {
        case .free: return "S’arrête en un clic, à tout moment."
        case .typing: return "Pour arrêter, tu recopies d’abord une ligne de texte tirée au hasard. De quoi y réfléchir à deux fois."
        case .password: return "Impossible de le retrouver : sans lui, il faut attendre la fin."
        case .locked:
            let text = "Impossible d’en sortir tant qu’elle est active, même en quittant Goalong."
            return pauses ? text + " Tes pauses restent possibles." : text
        }
    }

    @ViewBuilder private var passwordPart: some View {
        if let blocking {
            BlockingFlow(spacing: 6) {
                if blocking.hasPassword {
                    BlocageChip(title: "Mot de passe de blocage", selected: draft.passwordProfileID == nil, height: 27) { draft.passwordProfileID = nil }
                }
                ForEach(blocking.passwordProfiles) { summary in
                    BlocageChip(title: summary.defined ? summary.name : "\(summary.name) (illisible)", selected: draft.passwordProfileID == summary.id,
                                height: 27) { draft.passwordProfileID = summary.id }
                }
                if blocking.hasPassword || !blocking.passwordProfiles.isEmpty {
                    if blocking.passwordProfiles.count < BlockPasswordProfile.maximumCount {
                        BlocageChip(title: "+ Un autre mot de passe", selected: false, height: 27) {
                            knownPasswords = Set(blocking.passwordProfiles.map(\.id)); creatingPassword = true
                        }
                        .accessibilityIdentifier("blocking-password-profile-new")
                    }
                } else {
                    BlocageChip(title: "+ Choisir un mot de passe", selected: false, height: 27) { settingPassword = true }
                        .accessibilityIdentifier("blocking-password-set")
                }
            }
            .sheet(isPresented: $creatingPassword) {
                BlockingPasswordSheet(controller: blocking, purpose: .createProfile) {
                    creatingPassword = false
                    if let made = blocking.passwordProfiles.first(where: { !knownPasswords.contains($0.id) }) { draft.passwordProfileID = made.id }
                }
                .goalongControls()
            }
            if draft.passwordProfileID == nil, !blocking.hasPassword {
                BlocageHelp("Pas encore de mot de passe.", error: true)
            } else if let id = draft.passwordProfileID, !blocking.passwordProfiles.contains(where: { $0.id == id }) {
                BlocageHelp("Ce mot de passe n’existe plus : choisis-en un autre.", error: true)
            } else if draft.passwordProfileID != nil, !blocking.passwordAvailable(draft.passwordProfileID) {
                BlocageHelp("Ce mot de passe n’est pas utilisable : la règle serait verrouillée.", error: true)
            }
        }
    }

    // MARK: Footer

    /// The other rules that the changes of the lists touch.
    private func othersNote(now: Date) -> String? {
        let changed = Set(edits.changed(lists, selected: draft.listIDs).map(\.id))
        guard !changed.isEmpty else { return nil }
        let store = JevSurveillanceStore.shared
        let rules = BlockRules.current(blocking: blocking, braise: braise, jev: store.error == nil ? store.document.ranges : [], now: now)
        let count = rules.filter { other in other.id != rule?.id && other.lists.contains { changed.contains($0.id) } }.count
        return count == 0 ? nil : "Change aussi \(FrenchCount.count(count, "autre règle", "autres règles"))."
    }

    /// Why « Enregistrer la règle » is grey, in the words of this sheet. Nil = the engines may judge it.
    var sheetProblem: String? {
        if screen == nil, draft.listIDs.isEmpty, !draft.hasRedPart, draft.surveillance == nil { return "Choisis une liste." }
        if trigger == .schedule {
            if draft.weekdays.isEmpty { return "Choisis au moins un jour." }
            if !unreadableFields.isEmpty { return "Écris l’heure comme 09:00." }
            if draft.startMinute == draft.endMinute { return "Choisis deux heures différentes." }
            if hoursAlwaysLocked { return "Tous les jours, toute la journée : \(Self.alwaysLockedHelp.prefix(1).lowercased() + Self.alwaysLockedHelp.dropFirst())" }
        }
        if screen?.action == .keyboard { return nil }
        if stopLevel == .password, draft.passwordProfileID == nil, blocking?.hasPassword != true { return "Choisis d’abord un mot de passe." }
        return ruleProblem
    }

    private var blocageFooter: some View {
        VStack(alignment: .trailing, spacing: 10) {
            // With « Supprimer » and « Arrêter… » in the row, the reason of a grey button has its own line.
            if rule != nil || screen?.keyboard != nil, !readsOnly { problemText }
            footerButtons
        }
        .padding(.horizontal, 24).padding(.top, 14).padding(.bottom, 18)
    }

    @ViewBuilder private var problemText: some View {
        if let problem = sheetProblem {
            Text(problem).homeText(12, HomeTheme.muted).fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.trailing)
                .accessibilityIdentifier("block-rule-hint")
        }
    }

    private var footerButtons: some View {
        HStack(spacing: 10) {
            if readsOnly {
                Spacer(minLength: 0)
                Button("Fermer", action: close).buttonStyle(HomeMainButtonStyle()).keyboardShortcut(.defaultAction).accessibilityIdentifier("block-rule-close")
            } else {
                if let rule {
                    Button("Supprimer") { confirmingDelete = true }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("block-rule-delete")
                    switch BlockRuleSwitch.of(rule, canVerifyPassword: blocking != nil) {
                    case .on: Button("Arrêter…") { stopRequest = .turnOff(rule) }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("block-rule-turn-off")
                    case .off: Button("Allumer") { stopRequest = .turnOn(rule) }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("block-rule-turn-on")
                    case .hidden: EmptyView()
                    }
                } else if let keyboard = screen?.keyboard {
                    Button("Supprimer") { confirmingDelete = true }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("block-rule-delete")
                    Button(keyboard.enabled ? "Arrêter" : "Allumer") {
                        var next = keyboard; next.enabled.toggle()
                        onKeyboard(next); close()
                    }
                    .buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("block-rule-turn-\(keyboard.enabled ? "off" : "on")")
                }
                Spacer(minLength: 0)
                if rule == nil, screen?.keyboard == nil { problemText }
                Button("Annuler", action: close).buttonStyle(HomeSecondaryButtonStyle(tall: true)).keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("block-rule-cancel")
                Button("Enregistrer la règle") { save() }.buttonStyle(HomeMainButtonStyle()).keyboardShortcut(.defaultAction)
                    .disabled(sheetProblem != nil).opacity(sheetProblem == nil ? 1 : 0.4).accessibilityIdentifier("block-rule-save")
            }
        }
    }
}
#endif
