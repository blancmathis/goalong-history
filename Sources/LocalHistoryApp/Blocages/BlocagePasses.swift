#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// The words and the choices of « Jours où je peux passer » (T-deblocage D1b): one row, for a rule « tant que… » and for a rule with
/// fixed hours.
enum BlocagePassWords {
    /// The three choices in one click: a count and its period, nothing carried over.
    static let quick: [(count: Int, per: BlockPasses.Per)] = [(1, .week), (2, .week), (1, .month)]
    static let lockedHelp = "Avec « Verrouillé », tu ne peux jamais passer."

    /// A pass lifts the day, or only the hours in progress.
    static func name(day: Bool) -> String { day ? "Jours où je peux passer" : "Fois où je peux passer" }
    static func per(_ per: BlockPasses.Per) -> String {
        switch per {
        case .week: return "par semaine"
        case .month: return "par mois"
        case .days(let n): return "tous les \(FrenchCount.count(n, "jour", "jours"))"
        }
    }

    /// « 1 par semaine », « 2 par mois, 4 gardés au plus ».
    static func title(_ passes: BlockPasses?) -> String {
        guard let passes else { return "Aucun" }
        guard passes.isValid else { return "Réglage inconnu" }
        let text = "\(passes.count) \(per(passes.per))"
        return passes.keep > passes.count ? text + ", \(passes.keep) gardés au plus" : text
    }

    static func help(day: Bool) -> String {
        day ? "Passer arrête la règle pour la journée, sans mot de passe." : "Passer arrête la règle jusqu’à la fin de ses heures, sans mot de passe."
    }

    /// The setting with this count and period. The counter stays the one of the rule: never full again.
    static func setting(_ count: Int, _ per: BlockPasses.Per, from old: BlockPasses?, counter: UUID) -> BlockPasses {
        var next = old.flatMap { $0.isValid ? $0 : nil } ?? BlockPasses(id: counter)
        // Nothing carried over stays so; else as many are kept, at least the new count.
        next.keep = next.keep == next.count ? count : max(next.keep, count)
        next.count = count; next.per = per
        return next
    }

    static func isQuick(_ passes: BlockPasses) -> Bool {
        passes.isValid && passes.keep == passes.count && quick.contains { $0.count == passes.count && $0.per == passes.per }
    }
}

/// « Jours où je peux passer »: how many times the rule may be lifted, chosen beforehand.
@MainActor struct BlocagePassesRow: View {
    let passes: BlockPasses?
    let counter: UUID
    /// True: a pass lifts the whole day. False: this range only.
    let day: Bool
    /// « Verrouillé »: the setting is kept, but no pass counts.
    var locked = false
    /// The rule blocks now: read-only, whatever its level.
    var readOnly = false
    var note: String?
    let open: Bool
    let toggle: () -> Void
    let set: (BlockPasses?) -> Void
    @State private var other = false

    var body: some View {
        BlocageFoldRow(title: BlocagePassWords.name(day: day), value: locked || passes == nil ? none : BlocagePassWords.title(passes), open: open, toggle: toggle, id: "passes") {
            if locked {
                BlocageHelp(BlocagePassWords.lockedHelp).accessibilityIdentifier("block-rule-passes-locked")
            } else {
                chips.disabled(readOnly).opacity(readOnly ? 0.4 : 1)
                if let passes, passes.isValid, showsOther { details(passes).disabled(readOnly).opacity(readOnly ? 0.4 : 1) }
                BlocageHelp(readOnly ? BlockingController.untilReadOnly : BlocagePassWords.help(day: day)).accessibilityIdentifier("block-rule-passes-help")
                if let note { BlocageHelp(note) }
            }
        }
    }

    private var none: String { day ? "Aucun" : "Aucune" }

    private var showsOther: Bool { other || passes.map { !BlocagePassWords.isQuick($0) } == true }

    private var chips: some View {
        BlockingFlow(spacing: 6) {
            BlocageChip(title: none, selected: passes == nil) { other = false; set(nil) }
                .accessibilityIdentifier("block-rule-passes-none")
            ForEach(BlocagePassWords.quick.indices, id: \.self) { index in
                let choice = BlocagePassWords.quick[index]
                let selected = !showsOther && passes?.count == choice.count && passes?.per == choice.per
                BlocageChip(title: "\(choice.count) \(BlocagePassWords.per(choice.per))", selected: selected) {
                    var next = BlocagePassWords.setting(choice.count, choice.per, from: passes, counter: counter)
                    next.keep = next.count
                    other = false; set(next)
                }
                .accessibilityIdentifier("block-rule-passes-\(index)")
            }
            BlocageChip(title: "Autre…", selected: passes != nil && showsOther) {
                other = true
                if passes?.isValid != true { set(BlocagePassWords.setting(1, .week, from: nil, counter: counter)) }
            }
            .accessibilityIdentifier("block-rule-passes-other")
        }
    }

    private func details(_ passes: BlockPasses) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Stepper(value: Binding(get: { passes.count }, set: { set(BlocagePassWords.setting($0, passes.per, from: passes, counter: counter)) }),
                        in: BlockPasses.countRange) {
                    Text(FrenchCount.count(passes.count, "fois", "fois")).homeText(13, HomeTheme.ink).monospacedDigit()
                }
                .fixedSize().accessibilityIdentifier("block-rule-passes-count")
                BlocageMenu(title: BlocagePassWords.per(passes.per), label: "Période") {
                    Button("par semaine") { change(passes, .week) }
                    Button("par mois") { change(passes, .month) }
                    Button("tous les X jours") { change(passes, .days(14)) }
                }
                .accessibilityIdentifier("block-rule-passes-per")
            }
            if case .days(let n) = passes.per {
                Stepper(value: Binding(get: { n }, set: { change(passes, .days($0)) }), in: BlockPasses.dayRange) {
                    Text("Tous les \(FrenchCount.count(n, "jour", "jours"))").homeText(13, HomeTheme.ink).monospacedDigit()
                }
                .fixedSize().accessibilityIdentifier("block-rule-passes-days")
            }
            Stepper(value: Binding(get: { passes.keep }, set: { var next = passes; next.keep = $0; set(next) }), in: passes.count...10) {
                Text("Gardés au plus : \(passes.keep)").homeText(13, HomeTheme.ink).monospacedDigit()
            }
            .fixedSize().accessibilityIdentifier("block-rule-passes-keep")
        }
    }

    private func change(_ passes: BlockPasses, _ per: BlockPasses.Per) {
        set(BlocagePassWords.setting(passes.count, per, from: passes, counter: counter))
    }
}

/// The days of a rule, Monday first.
struct BlocageDayChips: View {
    @Binding var days: Set<Int>

    var body: some View {
        HStack(spacing: 4) {
            ForEach(1...7, id: \.self) { day in
                let on = days.contains(day)
                Button { if on { days.remove(day) } else { days.insert(day) } } label: {
                    Text(["L", "M", "M", "J", "V", "S", "D"][day - 1]).homeText(12, .medium, on ? HomeTheme.onInk : HomeTheme.muted)
                        .frame(width: 28, height: 27)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(on ? HomeTheme.ink : .clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel(BlockingFormat.weekdayShort[day - 1])
                .accessibilityAddTraits(on ? .isSelected : []).accessibilityIdentifier("block-rule-day-\(day)")
            }
        }
    }
}

/// « Mot de passe »: which one, or a new one.
@MainActor struct BlocagePasswordChoice: View {
    @ObservedObject var blocking: BlockingController
    /// Nil: the blocking password.
    @Binding var selection: UUID?
    @State private var setting = false
    @State private var creating = false
    @State private var known: Set<UUID> = []

    var body: some View {
        chips
            .sheet(isPresented: $creating) {
                BlockingPasswordSheet(controller: blocking, purpose: .createProfile) {
                    creating = false
                    if let made = blocking.passwordProfiles.first(where: { !known.contains($0.id) }) { selection = made.id }
                }
                .goalongControls()
            }
            .sheet(isPresented: $setting) {
                BlockingPasswordSheet(controller: blocking, purpose: .create) { setting = false }.goalongControls()
            }
        if let problem { BlocageHelp(problem, error: true) }
    }

    private var chips: some View {
        BlockingFlow(spacing: 6) {
            if blocking.hasPassword {
                BlocageChip(title: "Mot de passe de blocage", selected: selection == nil, height: 27) { selection = nil }
            }
            ForEach(blocking.passwordProfiles) { summary in
                BlocageChip(title: summary.defined ? summary.name : "\(summary.name) (illisible)", selected: selection == summary.id,
                            height: 27) { selection = summary.id }
            }
            if blocking.hasPassword || !blocking.passwordProfiles.isEmpty {
                if blocking.passwordProfiles.count < BlockPasswordProfile.maximumCount {
                    BlocageChip(title: "+ Un autre mot de passe", selected: false, height: 27) {
                        known = Set(blocking.passwordProfiles.map(\.id)); creating = true
                    }
                    .accessibilityIdentifier("blocking-password-profile-new")
                }
            } else {
                BlocageChip(title: "+ Choisir un mot de passe", selected: false, height: 27) { setting = true }
                    .accessibilityIdentifier("blocking-password-set")
            }
        }
    }

    private var problem: String? {
        guard let selection else { return blocking.hasPassword ? nil : "Pas encore de mot de passe." }
        if !blocking.passwordProfiles.contains(where: { $0.id == selection }) { return "Ce mot de passe n’existe plus : choisis-en un autre." }
        return blocking.passwordAvailable(selection) ? nil : "Ce mot de passe n’est pas utilisable : la règle serait verrouillée."
    }
}
#endif
