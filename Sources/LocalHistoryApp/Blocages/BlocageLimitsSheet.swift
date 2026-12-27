#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// « Nouvelle règle » and the limits of one blocked thing (T-portage F2, step 3): what, then as many limits as wanted,
/// then how to stop it. What this window does not show (slow down, allow only, several lists, red screen) keeps its own.
@MainActor struct BlocageLimitsSheet: View {
    enum Fold: Hashable { case pauses, stop }

    @ObservedObject var blocking: BlockingController
    /// Nil = a new rule.
    let thing: BlocageThing?
    let now: Date
    var usage: () async -> [GoalongActivityUsageItem] = { [] }
    var maxHeight: CGFloat?
    let onOther: () -> Void
    let onList: (UUID) -> Void
    let onClose: () -> Void

    @State private var chosen: UUID?
    @State private var draft: BlocageLimits
    /// The limits when the thing was chosen: only what changed is written.
    @State private var initial: BlocageLimits
    @State private var openFold: Fold?
    @State private var otherQuota = false
    @State private var unreadable: Set<String> = []
    @State private var refusal: String?
    @State private var creatingList = false
    @State private var confirmingDelete = false
    @State private var settingPassword = false

    init(blocking: BlockingController, thing: BlocageThing?, now: Date, usage: @escaping () async -> [GoalongActivityUsageItem] = { [] },
         maxHeight: CGFloat? = nil, draft: BlocageLimits? = nil, chosen: UUID? = nil, openFold: Fold? = nil,
         onOther: @escaping () -> Void = {}, onList: @escaping (UUID) -> Void = { _ in }, onClose: @escaping () -> Void) {
        self.blocking = blocking; self.thing = thing; self.now = now; self.usage = usage; self.maxHeight = maxHeight
        self.onOther = onOther; self.onList = onList; self.onClose = onClose
        let first = thing?.lists.first?.id ?? chosen
        let limits = first.flatMap { BlocageLimits(Self.lists(of: $0, in: blocking.lists)) } ?? BlocageLimits()
        _chosen = State(initialValue: first); _initial = State(initialValue: limits)
        _draft = State(initialValue: draft ?? limits); _openFold = State(initialValue: openFold)
    }

    /// Every list that blocks the same thing, those without hours included.
    static func lists(of id: UUID, in lists: [BlockList]) -> [BlockList] {
        guard let list = lists.first(where: { $0.id == id }) else { return [] }
        guard let target = BlocageThings.Target(list) else { return [list] }
        return [list] + lists.filter { $0.id != id && BlocageThings.Target($0) == target }
    }

    private var lists: [BlockList] { chosen.map { Self.lists(of: $0, in: blocking.lists) } ?? [] }
    private var name: String { BlocageThings.name(lists.map(\.name)) }

    /// What can be chosen: each thing once, with the limits this window can show.
    private var choices: [(id: UUID, name: String)] {
        var seen: Set<UUID> = [], result: [(id: UUID, name: String)] = []
        for list in blocking.lists where !seen.contains(list.id) {
            let same = Self.lists(of: list.id, in: blocking.lists)
            seen.formUnion(same.map(\.id))
            if BlocageLimits(same) != nil { result.append((list.id, BlocageThings.name(same.map(\.name)))) }
        }
        return result
    }

    var body: some View {
        if creatingList {
            BlocageListForm(controller: blocking, listID: nil, now: now, usage: usage, maxHeight: maxHeight, title: "Nouvelle liste", onMore: nil) { made in
                creatingList = false
                if let made { choose(made) }
            }
        } else { form }
    }

    private var form: some View {
        VStack(spacing: 0) {
            BlocageSheetHeader(title: thing == nil ? "Nouvelle règle" : "Modifier la règle", onClose: onClose)
                .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 16)
            GoalongSheetScroll(cap: maxHeight ?? 560) {
                VStack(alignment: .leading, spacing: 18) {
                    what
                    if chosen != nil { limits; options }
                    if thing == nil {
                        Button("Ralentir, autoriser seulement ou choisir plusieurs listes…", action: onOther)
                            .buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("blocage-limits-other")
                    }
                }
                .padding(.horizontal, 24).padding(.bottom, 20).frame(maxWidth: .infinity, alignment: .leading)
            }
            if let refusal {
                BlocageHelp(refusal, error: true).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 24).padding(.vertical, 10).background(HomeTheme.errorGround).accessibilityIdentifier("blocage-limits-refusal")
            }
            HomeLine()
            footer
        }
        .frame(width: BlockRuleEditor.sheetWidth).background(HomeTheme.card).foregroundStyle(HomeTheme.body)
        .goalongDismissOnOutsideClick(isDirty: { draft != initial }, onCancel: onClose)
        .sheet(isPresented: $settingPassword) {
            BlockingPasswordSheet(controller: blocking, purpose: .create) { settingPassword = false }.goalongControls()
        }
        .alert("Supprimer la règle ?", isPresented: $confirmingDelete) {
            Button("Supprimer", role: .destructive) { save(BlocageLimits.none(like: draft)) }
            Button("Annuler", role: .cancel) {}
        } message: { Text("« \(name) » n’aura plus de limite. La liste reste.") }
        .accessibilityElement(children: .contain).accessibilityIdentifier("blocage-limits-sheet")
    }

    // MARK: What

    private var what: some View {
        VStack(alignment: .leading, spacing: 8) {
            title("Quoi")
            HStack(spacing: 12) {
                if thing == nil {
                    BlocageMenu(title: chosen == nil ? "Choisir une liste" : name, label: "Quoi", placeholder: chosen == nil) {
                        ForEach(choices, id: \.id) { choice in Button(choice.name) { choose(choice.id) } }
                        if !choices.isEmpty { Divider() }
                        Button("+ Nouvelle liste…") { creatingList = true }
                    }
                    .accessibilityIdentifier("blocage-limits-what")
                } else {
                    Text(name).homeText(17, .medium, HomeTheme.ink).accessibilityIdentifier("blocage-limits-name")
                }
                Spacer(minLength: 0)
                if thing != nil, let chosen {
                    Button("Modifier la liste…") { onList(chosen) }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("blocage-limits-list")
                }
            }
            if thing == nil, chosen != nil, !initial.isEmpty {
                BlocageHelp("Tu as déjà des limites pour « \(name) ». Tu les changes ici.").accessibilityIdentifier("blocage-limits-known")
            }
        }
    }

    private func title(_ text: String) -> some View { Text(text).homeText(12, .medium, HomeTheme.muted).accessibilityAddTraits(.isHeader) }

    private func choose(_ id: UUID) {
        chosen = id; refusal = nil; unreadable = []; otherQuota = false
        let limits = BlocageLimits(Self.lists(of: id, in: blocking.lists)) ?? BlocageLimits()
        initial = limits; draft = limits
    }

    // MARK: Limits

    private var limits: some View {
        VStack(alignment: .leading, spacing: 8) {
            title("Limites")
            if !draft.isEmpty {
                BlocageFoldFrame {
                    if let quota = draft.quota { quotaRow(quota) }
                    ForEach(Array(draft.hours.enumerated()), id: \.element.id) { index, hours in
                        if index > 0 || draft.quota != nil { HomeLine() }
                        hoursRow(hours, index: index)
                    }
                }
            }
            BlockingFlow(spacing: 14) {
                if draft.quota == nil {
                    add("+ Temps par jour", id: "quota") { draft.quota = lists.first { $0.quotaMinutesPerDay != nil }?.quotaMinutesPerDay ?? 60 }
                }
                add("+ Heures fermées", id: "hours") {
                    draft.hours.append(.init(weekdays: draft.hours.last(where: { !$0.isAlways })?.weekdays ?? Set(1...7)))
                }
                if !draft.hours.contains(where: \.isAlways) { add("+ Fermé tout le temps", id: "always") { draft.hours.append(.always()) } }
            }
        }
    }

    private func add(_ title: String, id: String, perform: @escaping () -> Void) -> some View {
        Button(title) { perform(); refusal = nil }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("blocage-limits-add-\(id)")
    }

    private func remove(_ label: String, id: String, perform: @escaping () -> Void) -> some View {
        Button { perform(); refusal = nil } label: { HomeIcon(path: HomeIcons.close, size: 13, stroke: 2) }
            .buttonStyle(HomeIconButtonStyle()).help("Retirer").accessibilityLabel("Retirer \(label)").accessibilityIdentifier("blocage-limits-remove-\(id)")
    }

    private func quotaRow(_ quota: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("Au plus").homeText(13, HomeTheme.body)
                BlocageMenu(title: BlockingFormat.duration(minutes: quota), label: "Temps par jour") {
                    ForEach([15, 30, 45, 60, 90, 120, 180], id: \.self) { minutes in
                        Button(BlockingFormat.duration(minutes: minutes)) { draft.quota = minutes; otherQuota = false }
                    }
                    Button("Autre…") { otherQuota = true }
                }
                .accessibilityIdentifier("blocage-limits-quota")
                Text("par jour").homeText(13, HomeTheme.body)
                Spacer(minLength: 0)
                remove("le temps par jour", id: "quota") { draft.quota = nil; otherQuota = false }
            }
            if otherQuota {
                Stepper(value: Binding(get: { draft.quota ?? 60 }, set: { draft.quota = $0 }), in: 1...720, step: quota < 10 ? 1 : 5) {
                    Text("\(BlockingFormat.duration(minutes: quota)) par jour").homeText(13, HomeTheme.ink).monospacedDigit()
                }
                .fixedSize().accessibilityIdentifier("blocage-limits-quota-other")
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
    }

    private func hoursRow(_ hours: BlocageLimits.Hours, index: Int) -> some View {
        let value = Binding(get: { draft.hours.first { $0.id == hours.id } ?? hours },
                            set: { next in if let at = draft.hours.firstIndex(where: { $0.id == hours.id }) { draft.hours[at] = next } })
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if hours.isAlways {
                    Text("Fermé tout le temps").homeText(13, HomeTheme.body).frame(height: 28)
                } else {
                    Text("Fermé de").homeText(13, HomeTheme.body)
                    hour("Début", hours: hours, minute: value.start)
                    Text("à").homeText(13, HomeTheme.body)
                    hour("Fin", hours: hours, minute: Binding(get: { value.wrappedValue.end }, set: { value.wrappedValue.end = $0 == 0 ? 1_440 : $0 }))
                    if hours.end < hours.start { BlocageHelp("le lendemain") }
                }
                Spacer(minLength: 0)
                remove("ces heures", id: "hours-\(index)") {
                    draft.hours.removeAll { $0.id == hours.id }
                    unreadable = unreadable.filter { !$0.hasPrefix(hours.id.uuidString) }
                }
            }
            if !hours.isAlways { days(value) }
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .accessibilityElement(children: .contain).accessibilityIdentifier("blocage-limits-hours-\(index)")
    }

    private func hour(_ title: String, hours: BlocageLimits.Hours, minute: Binding<Int>) -> some View {
        BlocageHourField(title: title, minute: minute) { valid in
            let key = "\(hours.id.uuidString)|\(title)"
            if valid { unreadable.remove(key) } else { unreadable.insert(key) }
        }
    }

    private func days(_ hours: Binding<BlocageLimits.Hours>) -> some View {
        HStack(spacing: 0) {
            ForEach(1...7, id: \.self) { day in
                let on = hours.wrappedValue.weekdays.contains(day)
                Button { if on { hours.wrappedValue.weekdays.remove(day) } else { hours.wrappedValue.weekdays.insert(day) } } label: {
                    Text(["L", "M", "M", "J", "V", "S", "D"][day - 1]).homeText(12, .medium, on ? HomeTheme.onInk : HomeTheme.muted)
                        .frame(width: 28, height: 27)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(on ? HomeTheme.ink : .clear)).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel(BlockingFormat.weekdayShort[day - 1]).accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    // MARK: Pauses and stop

    private func toggle(_ fold: Fold) -> () -> Void { { openFold = openFold == fold ? nil : fold } }

    private var options: some View {
        BlocageFoldFrame {
            BlocageFoldRow(title: "Pauses", value: draft.mixedPauses ? "Selon la limite" : BlockRuleEditor.pauseTitle(draft.pause),
                           open: openFold == .pauses, toggle: toggle(.pauses), id: "limits-pauses") { pauses }
            HomeLine()
            BlocageFoldRow(title: "Pour l’arrêter", value: stopTitle, locked: draft.stop?.lock == .locked, open: openFold == .stop,
                           toggle: toggle(.stop), id: "limits-stop") { stop }
        }
    }

    private var pauses: some View {
        let counts = [2, 4], quick = counts.first { BlocageLimits.samePause(draft.pause, BlockRuleEditor.quickPause($0, from: draft.pause)) }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                BlocageChip(title: "Aucune", selected: !draft.mixedPauses && draft.pause == nil, fill: true) { setPause(nil) }
                ForEach(counts, id: \.self) { count in
                    BlocageChip(title: "\(count) × 5 min", selected: !draft.mixedPauses && draft.pause != nil && quick == count, fill: true) {
                        setPause(BlockRuleEditor.quickPause(count, from: draft.pause ?? initial.pause))
                    }
                }
                if let own = initial.pause, !counts.contains(where: { BlocageLimits.samePause(own, BlockRuleEditor.quickPause($0, from: own)) }) {
                    BlocageChip(title: BlockRuleEditor.pauseTitle(own), selected: BlocageLimits.sameBudget(draft.pause, own), fill: true) {
                        var value = own; value.stopsTimer = (draft.pause ?? own).stopsTimer; setPause(value)
                    }
                }
            }
            BlocageHelp("Les limites de la règle partagent les mêmes pauses.")
            if let pause = draft.pause {
                PauseTimerChoice(selected: pause.timerStops, chips: true) { stops in
                    var value = pause; value.timerStops = stops; setPause(value)
                }
            }
        }
    }

    private func setPause(_ pause: PausePolicy?) { draft.pause = pause; draft.mixedPauses = false }

    private var stopTitle: String {
        guard let stop = draft.stop else { return "Selon la limite" }
        return BlocageWords.level(stop.lock, passwordName: stop.profile.flatMap(blocking.passwordProfileName))
    }

    private var stop: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                ForEach(BlockLock.ordered, id: \.self) { lock in
                    let allowed = lock != .locked || draft.canLock
                    BlocageChip(title: BlocageWords.level(lock), selected: draft.stop?.lock == lock, locked: lock == .locked, fill: true) {
                        draft.stop = .init(lock, profile: draft.stop?.profile ?? initial.stop?.profile)
                    }
                    .disabled(!allowed).opacity(allowed ? 1 : 0.4).accessibilityIdentifier("blocage-limits-stop-\(lock.rawValue)")
                }
            }
            if draft.stop?.lock == .password { passwords }
            if let stop = draft.stop { BlocageHelp(BlockRuleEditor.stopHelp(stop.lock, pauses: draft.pause != nil)) }
            else { BlocageHelp("Chaque limite garde sa façon de s’arrêter. Choisis-en une pour toutes.") }
            if !draft.canLock { BlocageHelp(BlocageLimits.lockedText) }
        }
    }

    private var passwords: some View {
        BlockingFlow(spacing: 6) {
            if blocking.hasPassword {
                BlocageChip(title: "Mot de passe de blocage", selected: draft.stop?.profile == nil, height: 27) { draft.stop = .init(.password) }
            }
            ForEach(blocking.passwordProfiles) { summary in
                BlocageChip(title: summary.defined ? summary.name : "\(summary.name) (illisible)", selected: draft.stop?.profile == summary.id, height: 27) {
                    draft.stop = .init(.password, profile: summary.id)
                }
            }
            if !blocking.hasPassword, blocking.passwordProfiles.isEmpty {
                BlocageChip(title: "+ Choisir un mot de passe", selected: false, height: 27) { settingPassword = true }
                    .accessibilityIdentifier("blocking-password-set")
            }
        }
    }

    // MARK: Footer

    private var problem: String? {
        if chosen == nil { return "Choisis une liste." }
        if !unreadable.isEmpty { return "Écris l’heure comme 09:00." }
        if draft.stop == nil, draft.hours.count + (draft.quota == nil ? 0 : 1) > initial.hours.count + (initial.quota == nil ? 0 : 1) {
            return "Choisis comment l’arrêter."
        }
        return draft.problem(hasPassword: blocking.hasPassword)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if thing != nil {
                Button("Supprimer") { confirmingDelete = true }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("blocage-limits-delete")
            }
            Spacer(minLength: 0)
            if let problem {
                Text(problem).homeText(12, HomeTheme.muted).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("blocage-limits-hint")
            }
            Button("Annuler", action: onClose).buttonStyle(HomeSecondaryButtonStyle(tall: true)).keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("blocage-limits-cancel")
            Button("Enregistrer la règle") { save(draft) }.buttonStyle(HomeMainButtonStyle()).keyboardShortcut(.defaultAction)
                .disabled(problem != nil).opacity(problem == nil ? 1 : 0.4).accessibilityIdentifier("blocage-limits-save")
        }
        .padding(.horizontal, 24).padding(.top, 14).padding(.bottom, 18)
    }

    /// One write for every list. The engine judges it: a weakening asks its stop or is refused, and nothing is written.
    private func save(_ next: BlocageLimits) {
        let writes = BlocageLimits.writes(next, lists: lists, from: initial)
        refusal = writes.isEmpty ? nil : BlockRulePlan.apply(.init(lists: writes), blocking: blocking, braise: nil, now: now)
        if refusal == nil { onClose() }
    }
}

extension BlocageLimits {
    /// No limit left; the level and the pauses of what stays are not touched.
    static func none(like value: BlocageLimits) -> BlocageLimits {
        var next = value; next.quota = nil; next.hours = []
        return next
    }
}

/// « YouTube a 2 listes avec les mêmes sites. [Réunir] »
@MainActor struct BlocageJoinLine: View {
    let thing: BlocageThing
    let index: Int
    let onJoin: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Text("« \(thing.name) » a \(FrenchCount.count(thing.lists.count, "liste", "listes")) pour les mêmes sites et apps.").homeText(12, HomeTheme.muted)
            Button("Réunir", action: onJoin).buttonStyle(HomeLinkButtonStyle())
                .help("Une seule règle, avec les mêmes limites. Rien ne change dans ce qui est bloqué.")
                .accessibilityLabel("Réunir \(thing.name)").accessibilityIdentifier("blocage-join-\(index)")
        }
    }
}
#endif
