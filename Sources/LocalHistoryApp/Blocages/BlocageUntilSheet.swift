#if os(macOS)
import SwiftUI

/// A thing a rule « tant que… » can wait for: a habit done by a click, or a routine.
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
    enum Fold: Hashable { case passes, stop }
    static let kindTitle = "tant que je n’ai pas fait…"
    static let foreignText = "Cette règle vient d’une version plus récente de Goalong. Tu peux seulement la supprimer."
    static let hourText = "Écris l’heure comme 09:00."
    static let nothingText = "Il te faut une habitude à cocher ou une routine."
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
        self.choices = choices ?? BlocageUntilChoice.all(habits: HabitsCenter.current.habits, routines: RoutinesCenter.current.routines)
        initial = rule
        _draft = State(initialValue: rule)
        _openFold = State(initialValue: fold)
        _refusal = State(initialValue: refusal)
    }

    /// A new rule: every day from 4 h, « Libre », one pass a week that is not carried over.
    static func fresh(lists: [UUID]) -> BlockUntilRule {
        var rule = BlockUntilRule(listIDs: lists, things: [])
        rule.passes = BlockPasses(id: rule.id)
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
    private var isForeign: Bool { initial.things.count > 1 }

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
        .onChange(of: draft) { value in onDirty(value != initial) }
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
            BlocageFoldRow(title: "Passages", value: BlocagePassWords.title(initial.livePasses), id: "passes")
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
                thingMenu
            }
            if choices.isEmpty { nothingToDo }
            periodRow
            hoursRow
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(HomeTheme.well))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(HomeTheme.border, lineWidth: 1))
        .accessibilityElement(children: .contain).accessibilityIdentifier("block-rule-sentence")
        if problem == nil {
            BlocageHelp(blocking.untilEffectLine(Self.written(draft)) ?? Self.farText).accessibilityIdentifier("block-rule-until-effect")
        }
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

    // MARK: The thing to do

    private var thing: BlockUntilThing? { draft.things.first }

    private var thingMenu: some View {
        let chosen = choices.first { $0.names(thing) }
        let habits = choices.filter { $0.kind == .habit }, routines = choices.filter { $0.kind == .routine }
        return BlocageMenu(title: chosen?.title ?? (thing == nil ? "Choisir une chose" : "Introuvable"), label: "Chose à faire", placeholder: chosen == nil) {
            if !habits.isEmpty { Section("Habitudes") { ForEach(habits) { choiceToggle($0) } } }
            if !routines.isEmpty { Section("Routines") { ForEach(routines) { choiceToggle($0) } } }
            if openHabits != nil { Button("+ Nouvelle habitude…", action: leaveForHabits) }
        }
        .accessibilityIdentifier("block-rule-until-thing")
    }

    private func choiceToggle(_ choice: BlocageUntilChoice) -> some View {
        Toggle(choice.title, isOn: Binding(get: { choice.names(thing) }, set: { _ in
            draft.things = [BlockUntilThing(kind: choice.kind, id: choice.thingID, amount: thing?.amount ?? 1, per: thing?.per ?? .day)]
        }))
    }

    private var nothingToDo: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            BlocageHelp(Self.nothingText)
            if openHabits != nil {
                Button("Créer une habitude →", action: leaveForHabits).buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("block-rule-until-create")
            }
        }
    }

    private func leaveForHabits() { onClose(); openHabits?() }

    @ViewBuilder private var periodRow: some View {
        if let thing {
            HStack(spacing: 6) {
                BlocageChip(title: "Aujourd’hui", selected: thing.per == .day) { period(.day, 1) }.accessibilityIdentifier("block-rule-until-day")
                BlocageChip(title: "Cette semaine", selected: thing.per == .week) { if thing.per != .week { period(.week, 3) } }
                    .accessibilityIdentifier("block-rule-until-week")
                if thing.per == .week {
                    BlocageMenu(title: "\(thing.amount) fois", label: "Nombre de fois cette semaine") {
                        ForEach(1...7, id: \.self) { count in Button("\(count) fois") { period(.week, count) } }
                    }
                    .accessibilityIdentifier("block-rule-until-amount")
                }
            }
        }
    }

    private func period(_ per: BlockUntilThing.Per, _ amount: Int) {
        guard !draft.things.isEmpty else { return }
        draft.things[0].per = per; draft.things[0].amount = amount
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
            BlocagePassesRow(passes: draft.passes, counter: draft.id, day: true, locked: draft.lock == .locked, open: openFold == .passes,
                             toggle: toggle(.passes), set: { draft.passes = $0 })
            HomeLine()
            stopRow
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
                        .disabled(problem != nil).opacity(problem == nil ? 1 : 0.4).accessibilityIdentifier("block-rule-save")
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
        let consent = showsConsent, answer = blocking.saveUntilRule(Self.written(draft))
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
