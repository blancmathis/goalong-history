#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// A thing a rule « tant que… » can wait for: a habit done by a click, a routine, or what the Mac measures.
struct BlocageUntilChoice: Identifiable, Equatable {
    var kind: BlockUntilThing.Kind
    var thingID: String
    var title: String
    var id: String { "\(kind.raw)-\(thingID)" }

    /// A measured habit has no « C’est fait »: not in this lot. A routine without a step can never be finished: the lists
    /// would stay closed.
    static func all(habits: [Habit], routines: [Routine]) -> [Self] {
        habits.filter { $0.kind == .simple }.map { Self(kind: .habit, thingID: $0.id.uuidString, title: $0.name) }
            + routines.filter { !$0.steps.isEmpty }.map { Self(kind: .routine, thingID: $0.id.uuidString, title: RoutineText.title($0)) }
    }

    /// What the Mac measures by itself (T-deblocage D2): always there.
    static let measured: [Self] = [
        .init(kind: .work, thingID: BlockUntilThing.workID, title: "Temps de travail"),
        .init(kind: .focus, thingID: BlockUntilThing.focusSessions, title: "Séances de concentration"),
        .init(kind: .focus, thingID: BlockUntilThing.focusMinutes, title: "Minutes de concentration"),
        .init(kind: .training, thingID: BlockUntilThing.trainingID, title: "Entraînement guidé")
    ]

    /// The thing with the first amount proposed for a period.
    func thing(_ per: BlockUntilThing.Per = .day) -> BlockUntilThing {
        var thing = BlockUntilThing(kind: kind, id: thingID, amount: 1, per: per)
        if thing.countsMinutes { thing.amount = per == .day ? 60 : 300 } else if per == .week { thing.amount = kind == .focus ? 5 : 3 }
        return thing
    }

    func names(_ thing: BlockUntilThing?) -> Bool { thing.map { $0.kind == kind && $0.id == thingID } ?? false }
}

private struct OpenHabitsKey: EnvironmentKey { static let defaultValue: (() -> Void)? = nil }
extension EnvironmentValues {
    /// Shows « Habitudes », where a habit or a routine is made. Nil: no link.
    var openHabits: (() -> Void)? {
        get { self[OpenHabitsKey.self] }
        set { self[OpenHabitsKey.self] = newValue }
    }
}

/// « Bloquer Jeux tant que je n’ai pas fait… » (T-deblocage D1b): the same sheet as the other rules, for the rules the
/// engine keeps apart (`BlockUntilRule`). Every check is the engine's (`untilRefusal`, `saveUntilRule`).
@MainActor struct BlocageUntilForm: View {
    enum Fold: Hashable { case reason, passes, stop }
    static let kindTitle = "tant que je n’ai pas fait…"
    static let foreignText = "Cette règle vient d’une version plus récente de Goalong. Tu peux seulement la supprimer."
    static let hourText = "Écris l’heure comme 09:00."
    static let most = 3
    static let farText = "Rien à bloquer dans les huit prochains jours."

    @ObservedObject var blocking: BlockingController
    let now: Date
    let cap: CGFloat
    /// Back to « à heures fixes » or « tout le temps », with the lists chosen. Nil: the kind of a saved rule stays.
    var onMoment: ((BlockRuleEditor.Trigger, Set<UUID>) -> Void)?
    /// Says whether something was changed: a click outside then asks first.
    var onDirty: (Bool) -> Void
    let onClose: () -> Void
    private let choices: [BlocageUntilChoice]
    private let initial: BlockUntilRule

    @State private var draft: BlockUntilRule
    /// « Pourquoi », as typed. Nil: untouched.
    @State private var reason: String?
    @State private var openFold: Fold?
    @State private var refusal: String?
    @State private var unreadableFields: Set<String> = []
    @State private var creatingList = false
    @State private var confirmingDelete = false
    @Environment(\.openHabits) private var openHabits

    init(blocking: BlockingController, rule: BlockUntilRule, now: Date, cap: CGFloat, choices: [BlocageUntilChoice]? = nil, fold: Fold? = nil,
         refusal: String? = nil, onMoment: ((BlockRuleEditor.Trigger, Set<UUID>) -> Void)? = nil,
         onDirty: @escaping (Bool) -> Void = { _ in }, onClose: @escaping () -> Void) {
        _blocking = ObservedObject(wrappedValue: blocking)
        self.now = now; self.cap = cap; self.onMoment = onMoment; self.onDirty = onDirty; self.onClose = onClose
        self.choices = (choices ?? BlocageUntilChoice.all(habits: HabitsCenter.current.habits, routines: RoutinesCenter.current.routines)) + BlocageUntilChoice.measured
        initial = rule
        _draft = State(initialValue: rule)
        _openFold = State(initialValue: fold)
        _refusal = State(initialValue: refusal)
    }

    /// A new rule: every day from 4 h, the stop level chosen in Réglages, one pass a week that is not carried over.
    static func fresh(lists: [UUID]) -> BlockUntilRule {
        var rule = BlockUntilRule(listIDs: lists, things: [])
        rule.passes = BlockPasses(id: rule.id); rule.lock = BlockDefaultLock.current()
        return rule
    }

    /// What is written. The passes chosen come back when « Verrouillé » is left.
    static func written(_ draft: BlockUntilRule) -> BlockUntilRule {
        var value = draft
        if value.lock == .locked { value.passes = nil }
        if value.lock != .password { value.passwordProfileID = nil }
        return value
    }

    /// The first limit offered: 18:00, or one hour after a later start.
    static func firstLimit(after start: Int) -> Int {
        let evening = 18 * 60
        if BlockUntilDay.offset(start) < BlockUntilDay.offset(evening) { return evening }
        return (min(1_439, BlockUntilDay.offset(start) + 60) + BlockUntilDay.turn) % 1_440
    }

    private var saved: Bool { blocking.untilRule(draft.id) != nil }
    /// Written by a newer build: this one could only damage it.
    private var isForeign: Bool {
        initial.things.count > Self.most || initial.things.contains {
            if case .other = $0.kind { return true }
            return $0.kind.isMeasured && !$0.isKnownMeasure
        }
    }

    var body: some View {
        if creatingList {
            BlocageListForm(controller: blocking, listID: nil, now: now, maxHeight: cap, title: "Nouvelle liste", onMore: nil) { made in
                creatingList = false
                if let made, blocking.lists.first(where: { $0.id == made })?.mode == .block { toggle(list: made, on: true) }
            }
        } else {
            sheet
        }
    }

    private var sheet: some View {
        // Read once by drawing: the engine reads the habits and the counters for each of them.
        let closing = blocking.isUntilClosing(draft.id), readsOnly = closing || isForeign, saved = self.saved
        let problem = readsOnly ? nil : unreadableFields.isEmpty ? blocking.untilRefusal(Self.written(draft)) : Self.hourText
        return VStack(spacing: 0) {
            BlocageSheetHeader(title: readsOnly ? "Règle" : saved ? "Modifier la règle" : "Nouvelle règle", onClose: onClose)
                .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 16)
            GoalongSheetScroll(cap: cap) {
                VStack(alignment: .leading, spacing: 16) {
                    if readsOnly { readPart(closing: closing) } else { formPart(problem: problem) }
                }
                .padding(.horizontal, 24).padding(.bottom, 20).frame(maxWidth: .infinity, alignment: .leading)
            }
            if let refusal {
                BlocageHelp(refusal, error: true).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 24).padding(.vertical, 10).background(HomeTheme.errorGround)
                    .accessibilityIdentifier("block-rule-refusal")
            }
            HomeLine()
            footer(readsOnly: readsOnly, closing: closing, saved: saved, problem: problem)
        }
        .onChange(of: draft) { value in onDirty(value != initial || reason != nil) }
        .onChange(of: reason) { value in onDirty(draft != initial || value != nil) }
        // The figures of a measure just chosen are read once, for the line « Bloqué dès… ».
        .onChange(of: draft.things) { blocking.untilPrepare?($0) }
        .onAppearWhenShown { blocking.untilPrepare?(draft.things) }
        .onDisappear { blocking.untilPrepare?([]) }
        .alert("Supprimer cette règle ?", isPresented: $confirmingDelete) {
            Button("Supprimer", role: .destructive) { finish(blocking.deleteUntilRule(draft.id)) }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("Les listes restent, et tes autres règles aussi.")
        }
    }

    // MARK: Read only

    @ViewBuilder private func readPart(closing: Bool) -> some View {
        Text(blocking.untilSentence(initial)).homeText(14, .medium, HomeTheme.ink).fixedSize(horizontal: false, vertical: true)
        BlocageFoldFrame {
            if !reasonText.isEmpty {
                BlocageFoldRow(title: "Pourquoi", value: reasonText, id: "reason")
                HomeLine()
            }
            BlocageFoldRow(title: BlocagePassWords.name(day: true), value: BlocagePassWords.title(initial.livePasses), id: "passes")
            HomeLine()
            BlocageFoldRow(title: "Pour l’arrêter", value: BlocageWords.level(initial.lock, passwordName: passwordName(initial)),
                           locked: initial.lock == .locked, id: "stop")
        }
        BlocageHelp(closing ? BlockingController.untilReadOnly : Self.foreignText).accessibilityIdentifier("block-rule-protected")
    }

    // MARK: The sentence

    @ViewBuilder private func formPart(problem: String?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            BlockingFlow(spacing: 8) {
                Text("Bloquer").homeText(14, HomeTheme.muted).frame(height: 33)
                listMenu
                kindMenu
                if draft.things.isEmpty { thingMenu(nil) }
            }
            if draft.things.count > 1 { needRow }
            ForEach(Array(draft.things.indices), id: \.self) { thingRow($0) }
            if !draft.things.isEmpty, draft.things.count < Self.most { addMenu }
            hoursRow
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(HomeTheme.well))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(HomeTheme.border, lineWidth: 1))
        .accessibilityElement(children: .contain).accessibilityIdentifier("block-rule-sentence")
        if problem == nil {
            BlocageHelp(blocking.untilEffectLine(Self.written(draft)) ?? Self.farText).accessibilityIdentifier("block-rule-until-effect")
        }
        if let clash = blocking.untilClash(Self.written(draft)) { BlocageHelp(clash).accessibilityIdentifier("block-rule-until-clash") }
        folds
        if showsConsent { BlocageHelp(GuardConsent.text).accessibilityIdentifier("block-rule-guard-consent") }
    }

    private var listMenu: some View {
        let offered = blocking.lists.filter { $0.mode == .block || draft.listIDs.contains($0.id) }
        let names = offered.filter { draft.listIDs.contains($0.id) }.map(\.name)
        return BlocageMenu(title: names.isEmpty ? "Choisir une liste" : BlockRule.joined(names), label: "Listes", placeholder: names.isEmpty) {
            ForEach(offered) { list in
                Toggle(list.name, isOn: Binding(get: { draft.listIDs.contains(list.id) }, set: { toggle(list: list.id, on: $0) }))
            }
            if !offered.isEmpty { Divider() }
            Button("+ Nouvelle liste…") { creatingList = true }
        }
        .accessibilityIdentifier("block-rule-lists")
    }

    private func toggle(list id: UUID, on: Bool) {
        draft.listIDs.removeAll { $0 == id }
        if on { draft.listIDs.append(id) }
    }

    @ViewBuilder private var kindMenu: some View {
        if let onMoment {
            BlocageMenu(title: Self.kindTitle, label: "Moment") {
                Button("à heures fixes") { onMoment(.schedule, Set(draft.listIDs)) }
                Button("tout le temps") { onMoment(.always, Set(draft.listIDs)) }
                Button(Self.kindTitle) {}
            }
            .accessibilityIdentifier("block-rule-when")
        } else {
            Text(Self.kindTitle).homeText(14, HomeTheme.muted).frame(height: 33)
        }
    }

    // MARK: The things to do

    /// The ids of the first line stay those of a rule with one thing.
    private static func suffix(_ index: Int?) -> String { (index ?? 0) == 0 ? "" : "-\((index ?? 0) + 1)" }

    private var needRow: some View {
        HStack(spacing: 6) {
            BlocageChip(title: "Tout", selected: draft.need == .all) { draft.need = .all }
                .accessibilityHint("Ouvre quand tout est fait").accessibilityIdentifier("block-rule-until-all")
            BlocageChip(title: "Une au choix", selected: draft.need == .any) { draft.need = .any }
                .accessibilityHint("Ouvre dès que l’une est faite").accessibilityIdentifier("block-rule-until-any")
        }
    }

    /// One line: what, how much, today or this week, and × when there are several.
    @ViewBuilder private func thingRow(_ index: Int) -> some View {
        if draft.things.indices.contains(index) {
            let thing = draft.things[index]
            HStack(alignment: .top, spacing: 6) {
                BlockingFlow(spacing: 6) {
                    thingMenu(index)
                    if !(thing.per == .day && thing.amounts.count == 1) { amountMenu(index, thing) }
                    HStack(spacing: 6) {
                        BlocageChip(title: "Aujourd’hui", selected: thing.per == .day) { period(.day, at: index) }
                            .accessibilityIdentifier("block-rule-until-day" + Self.suffix(index))
                        BlocageChip(title: "Cette semaine", selected: thing.per == .week) { period(.week, at: index) }
                            .accessibilityIdentifier("block-rule-until-week" + Self.suffix(index))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if draft.things.count > 1 {
                    Button { remove(index) } label: {
                        Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(HomeTheme.muted)
                            .frame(width: 31, height: 31).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityLabel("Retirer \(title(thing) ?? "cette chose")")
                    .accessibilityIdentifier("block-rule-until-remove" + Self.suffix(index))
                }
            }
            .accessibilityElement(children: .contain)
        }
    }

    private func title(_ thing: BlockUntilThing) -> String? { choices.first { $0.names(thing) }?.title }
    private func remove(_ index: Int) {
        guard draft.things.count > 1, draft.things.indices.contains(index) else { return }
        draft.things.remove(at: index)
        if draft.things.count < 2 { draft.need = .all }
    }

    /// Nil: nothing chosen yet.
    private func thingMenu(_ index: Int?) -> some View {
        let thing = index.flatMap { draft.things.indices.contains($0) ? draft.things[$0] : nil }, chosen = thing.flatMap { title($0) }
        return BlocageMenu(title: chosen ?? (thing == nil ? "Choisir une chose" : "Introuvable"), label: (index ?? 0) == 0 ? "Chose à faire" : "Chose à faire \((index ?? 0) + 1)",
                           placeholder: chosen == nil) {
            choiceItems(chosen: thing) { choice in
                if let index, draft.things.indices.contains(index) {
                    let old = draft.things[index]
                    if !choice.names(old) { draft.things[index] = choice.thing(old.per == .week ? .week : .day) }
                } else {
                    draft.things = [choice.thing()]
                }
            }
        }
        .accessibilityIdentifier("block-rule-until-thing" + Self.suffix(index))
    }

    private var addMenu: some View {
        BlocageMenu(title: "+ Ajouter", label: "Ajouter une chose à faire", placeholder: true) {
            choiceItems(chosen: nil) { choice in if draft.things.count < Self.most { draft.things.append(choice.thing()) } }
        }
        .accessibilityIdentifier("block-rule-until-add")
    }

    /// Every thing not taken by another line.
    @ViewBuilder private func choiceItems(chosen: BlockUntilThing?, pick: @escaping (BlocageUntilChoice) -> Void) -> some View {
        let taken = draft.things.filter { $0 != chosen }
        let free = choices.filter { choice in !taken.contains { choice.names($0) } }
        choiceSection("Habitudes", free.filter { $0.kind == .habit }, chosen, pick)
        choiceSection("Routines", free.filter { $0.kind == .routine }, chosen, pick)
        choiceSection("Mesuré par Goalong", free.filter(\.kind.isMeasured), chosen, pick)
        if openHabits != nil { Button("+ Nouvelle habitude…", action: leaveForHabits) }
    }

    @ViewBuilder private func choiceSection(_ title: String, _ items: [BlocageUntilChoice], _ chosen: BlockUntilThing?,
                                            _ pick: @escaping (BlocageUntilChoice) -> Void) -> some View {
        if !items.isEmpty {
            Section(title) {
                ForEach(items) { choice in Toggle(choice.title, isOn: Binding(get: { choice.names(chosen) }, set: { _ in pick(choice) })) }
            }
        }
    }

    private func leaveForHabits() { onClose(); openHabits?() }

    private func amountMenu(_ index: Int, _ thing: BlockUntilThing) -> some View {
        BlocageMenu(title: Self.amountText(thing, thing.amount), label: thing.countsMinutes ? "Durée" : thing.per == .week ? "Nombre de fois cette semaine" : "Nombre") {
            ForEach(Self.amounts(thing), id: \.self) { value in
                Button(Self.amountText(thing, value)) { if draft.things.indices.contains(index) { draft.things[index].amount = value } }
            }
        }
        .accessibilityIdentifier("block-rule-until-amount" + Self.suffix(index))
    }

    static func amountText(_ thing: BlockUntilThing, _ value: Int) -> String {
        if thing.countsMinutes { return BlockUntilThing.length(value) }
        return thing.kind == .focus ? FrenchCount.count(value, "séance", "séances") : "\(value) fois"
    }
    /// What the menu offers, and the amount already written when it is another one.
    static func amounts(_ thing: BlockUntilThing) -> [Int] {
        let offered: [Int]
        if thing.countsMinutes {
            offered = thing.per == .day ? [15, 25, 30, 45, 60, 90, 120, 180, 240, 300, 360, 420, 480] : [60, 120, 180, 300, 450, 600, 900, 1_200, 1_500, 1_800, 2_100, 2_400]
        } else {
            offered = Array(1...(thing.kind == .focus ? (thing.per == .day ? 8 : 20) : 7))
        }
        return offered.contains(thing.amount) ? offered : (offered + [thing.amount]).sorted()
    }

    private func period(_ per: BlockUntilThing.Per, at index: Int) {
        guard draft.things.indices.contains(index), draft.things[index].per != per else { return }
        let old = draft.things[index]
        draft.things[index] = BlocageUntilChoice(kind: old.kind, thingID: old.id, title: "").thing(per)
    }

    private var hoursRow: some View {
        BlockingFlow(spacing: 10) {
            BlocageDayChips(days: $draft.weekdays)
            HStack(spacing: 8) {
                Text("dès").homeText(13, HomeTheme.muted)
                hour("Début", minute: $draft.startMinute)
            }
            HStack(spacing: 8) {
                Text("au plus tard").homeText(13, HomeTheme.muted)
                BlocageMenu(title: draft.limitMinute == nil ? "jamais" : "à", label: "Au plus tard") {
                    Button("jamais") { draft.limitMinute = nil; unreadableFields.remove("Heure limite") }
                    Button("à une heure…") { if draft.limitMinute == nil { draft.limitMinute = Self.firstLimit(after: draft.startMinute) } }
                }
                .accessibilityIdentifier("block-rule-until-limit")
                if let limit = draft.limitMinute {
                    hour("Heure limite", minute: Binding(get: { draft.limitMinute ?? limit }, set: { draft.limitMinute = $0 % 1_440 }))
                }
            }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("block-rule-hours")
    }

    private func hour(_ title: String, minute: Binding<Int>) -> some View {
        BlocageHourField(title: title, minute: minute) { valid in
            if valid { unreadableFields.remove(title) } else { unreadableFields.insert(title) }
        }
    }

    // MARK: Rows that open

    private func toggle(_ fold: Fold) -> () -> Void { { openFold = openFold == fold ? nil : fold } }

    private var folds: some View {
        BlocageFoldFrame {
            if draft.listIDs.count <= 1 { reasonRow; HomeLine() }
            BlocagePassesRow(passes: draft.passes, counter: draft.id, day: true, locked: draft.lock == .locked, open: openFold == .passes,
                             toggle: toggle(.passes), set: { draft.passes = $0 })
            HomeLine()
            stopRow
        }
    }

    /// « Pourquoi » is the reason of the list, as for « à heures fixes »: read again before the rule is stopped.
    private var writtenReason: String? { draft.listIDs.count == 1 ? blocking.lists.first { $0.id == draft.listIDs[0] }?.reason : nil }
    private var reasonText: String { reason ?? writtenReason ?? "" }

    private var reasonRow: some View {
        BlocageFoldRow(title: "Pourquoi", value: reasonText.isEmpty ? "Ajouter une raison" : reasonText, open: openFold == .reason,
                       toggle: toggle(.reason), id: "reason") {
            BlocageField(label: "Pourquoi", placeholder: "Une phrase avec tes mots",
                         text: Binding(get: { reasonText }, set: { reason = String($0.prefix(140)) }))
                .accessibilityIdentifier("block-rule-reason")
            BlocageHelp("Tu la reliras si tu veux arrêter ou changer la règle.")
        }
    }

    private var stopRow: some View {
        BlocageFoldRow(title: "Pour l’arrêter", value: BlocageWords.level(draft.lock, passwordName: passwordName(draft)), locked: draft.lock == .locked,
                       open: openFold == .stop, toggle: toggle(.stop), id: "stop") {
            HStack(spacing: 6) {
                ForEach(BlockLock.ordered, id: \.self) { lock in
                    BlocageChip(title: BlocageWords.level(lock), selected: draft.lock == lock, locked: lock == .locked, fill: true) { draft.lock = lock }
                        .accessibilityIdentifier("block-rule-stop-\(lock.rawValue)")
                }
            }
            if draft.lock == .password { BlocagePasswordChoice(blocking: blocking, selection: $draft.passwordProfileID) }
            BlocageHelp(BlockRuleEditor.stopHelp(draft.lock, pauses: false)).accessibilityIdentifier("block-rule-stop-help")
        }
    }

    private func passwordName(_ rule: BlockUntilRule) -> String? {
        rule.passwordProfileID.flatMap { id in blocking.passwordProfiles.first { $0.id == id }?.name }
    }

    // MARK: Footer

    private var showsConsent: Bool {
        RedScreenRangeEditor.showsConsent(lock: draft.lock, needed: BlockingRuntime.shared.guardNeedsConsent)
    }

    private func footer(readsOnly: Bool, closing: Bool, saved: Bool, problem: String?) -> some View {
        VStack(alignment: .trailing, spacing: 10) {
            if saved { problemText(problem) }
            HStack(spacing: 10) {
                if saved, !closing {
                    Button("Supprimer") { confirmingDelete = true }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("block-rule-delete")
                }
                Spacer(minLength: 0)
                if readsOnly {
                    Button("Fermer", action: onClose).buttonStyle(HomeMainButtonStyle()).keyboardShortcut(.defaultAction).accessibilityIdentifier("block-rule-close")
                } else {
                    if !saved { problemText(problem) }
                    Button("Annuler", action: onClose).buttonStyle(HomeSecondaryButtonStyle(tall: true)).keyboardShortcut(.cancelAction)
                        .accessibilityIdentifier("block-rule-cancel")
                    Button("Enregistrer la règle", action: save).buttonStyle(HomeMainButtonStyle()).keyboardShortcut(.defaultAction)
                        .disabled(problem != nil).accessibilityIdentifier("block-rule-save")
                }
            }
        }
        .padding(.horizontal, 24).padding(.top, 14).padding(.bottom, 18)
    }

    @ViewBuilder private func problemText(_ problem: String?) -> some View {
        if let problem {
            Text(problem).homeText(12, HomeTheme.muted).fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.trailing)
                .accessibilityIdentifier("block-rule-hint")
        }
    }

    private func save() {
        let consent = showsConsent
        if draft.listIDs.count == 1, let reason, reason != writtenReason ?? "", case .refused(let why) = blocking.setReason(reason, for: draft.listIDs[0]) {
            refusal = why; return
        }
        let answer = blocking.saveUntilRule(Self.written(draft))
        // The consent is recorded only where its text was shown.
        if answer == nil, consent { BlockingRuntime.shared.recordGuardConsent() }
        finish(answer)
    }

    private func finish(_ answer: String?) { if let answer { refusal = answer } else { onClose() } }
}

/// The same form as a sheet of its own, for a saved rule.
@MainActor struct BlocageUntilSheet: View {
    let blocking: BlockingController
    let rule: BlockUntilRule
    let now: Date
    var maxHeight: CGFloat?
    let onClose: () -> Void
    @State private var dirty = false

    var body: some View {
        BlocageUntilForm(blocking: blocking, rule: rule, now: now,
                         cap: maxHeight ?? min(680, (NSScreen.main?.visibleFrame.height ?? 900) * 0.75), onDirty: { dirty = $0 }, onClose: onClose)
            .frame(width: BlockRuleEditor.sheetWidth).background(HomeTheme.card).foregroundStyle(HomeTheme.body)
            .goalongDismissOnOutsideClick(isDirty: { dirty }, onCancel: onClose)
    }
}
#endif
