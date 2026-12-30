#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// What the setting « Bloquer … tant que ce n’est pas fait » needs from the page « Blocage ».
struct RoutineBlockLinks {
    /// The lists already there; nil: Blocage is off.
    var lists: () -> [BlockList]?
    var openBlocage: () -> Void

    @MainActor static var current: RoutineBlockLinks {
        #if DEBUG
        if let gallery { return gallery }
        #endif
        return RoutineBlockLinks(lists: { BlockingRuntime.shared.controller?.lists }, openBlocage: { BlockingRuntime.shared.onOpen?() })
    }
    #if DEBUG
    @MainActor static var gallery: RoutineBlockLinks?
    #endif
}

/// The setting in the sheet of a routine: a switch, the lists, the limit, and when it acts.
@MainActor struct RoutineBlockSection: View {
    @Binding var draft: Routine
    @ObservedObject var center: RoutinesCenter
    @Binding var hourIsRight: Bool
    var links = RoutineBlockLinks.current
    let onClose: () -> Void
    /// Turned off then on again in the same sheet: the choice comes back.
    @State private var last: RoutineBlock?

    var body: some View {
        let lists = links.lists() ?? []
        VStack(alignment: .leading, spacing: 12) {
            if lists.isEmpty {
                HStack(spacing: 10) {
                    Text(links.lists() == nil ? "Blocage est éteint : une routine ne peut rien bloquer." : "Bloquer des apps tant que ce n’est pas fait : il te faut une liste.")
                        .homeText(13, HomeTheme.body).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button("Ouvrir Blocage →") { onClose(); links.openBlocage() }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("routine-block-open")
                }
            } else {
                HStack(spacing: 12) {
                    Text(Self.title(draft, lists: lists)).homeText(13, .medium, HomeTheme.active).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Toggle("Bloquer tant que ce n’est pas fait", isOn: isOn(lists)).labelsHidden().toggleStyle(.goalongSwitchOnly).fixedSize()
                        .accessibilityIdentifier("routine-block")
                }
                if let block = draft.block { choices(block, lists: lists) }
            }
        }
        .onChange(of: draft.order) { order in
            if let limit = draft.block?.limit { draft.block?.limit = RoutineBlock.clamped(limit, from: order) }
        }
    }

    @ViewBuilder private func choices(_ block: RoutineBlock, lists: [BlockList]) -> some View {
        BlockingFlow(spacing: 8) {
            ForEach(lists) { list in
                BlocageChip(title: list.name, selected: block.lists.contains(list.id)) {
                    draft.block?.lists = block.lists.contains(list.id) ? block.lists.filter { $0 != list.id } : block.lists + [list.id]
                }.accessibilityIdentifier("routine-block-list-\(list.name)")
            }
        }
        HStack(spacing: 10) {
            Text("Au plus tard à").homeText(13, HomeTheme.body).accessibilityHidden(true)
            BlocageHourField(title: "Au plus tard à", minute: limit) { hourIsRight = $0 }.accessibilityIdentifier("routine-block-limit")
        }
        if let line = Self.effectLine(draft, center: center) {
            Text(line).homeText(12, HomeTheme.muted).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("routine-block-effect")
        }
    }

    private func isOn(_ lists: [BlockList]) -> Binding<Bool> {
        Binding(get: { draft.block != nil }, set: { on in
            if on { draft.block = last ?? RoutineBlock(lists: lists.count == 1 ? [lists[0].id] : [], limit: Self.standard(draft)) }
            else { last = draft.block; draft.block = nil; hourIsRight = true }
        })
    }
    private var limit: Binding<Int> {
        Binding(get: { (draft.order + (draft.block?.limit ?? RoutineBlock.standard)) % 1_440 },
                set: { draft.block?.limit = RoutineBlock.limit(at: $0 % 1_440, from: draft.order) })
    }

    /// Two hours after; « J’ouvre mon Mac » has no hour of its own, so it gets the longest (11 h).
    static func standard(_ routine: Routine) -> Int {
        RoutineBlock.clamped(routine.start == .mac ? RoutineBlock.most : RoutineBlock.standard, from: routine.order)
    }
    static func title(_ draft: Routine, lists: [BlockList]) -> String {
        let names = lists.filter { draft.block?.lists.contains($0.id) == true }.map(\.name)
        return "Bloquer \(names.isEmpty ? "des apps et des sites" : BlockRule.joined(names)) tant que ce n’est pas fait"
    }
    static func effectLine(_ draft: Routine, center: RoutinesCenter) -> String? {
        guard let block = draft.block, !block.lists.isEmpty else { return nil }
        if draft.steps.isEmpty { return "Ajoute une étape : sans étape, rien n’est bloqué." }
        let now = center.now
        return RoutineBlocking.effect(of: draft, old: center.rules.routine(draft.id), book: center.book, now: now).flatMap { RoutineBlocking.line($0, now: now) }
    }
    static func problem(_ draft: Routine, hourIsRight: Bool) -> String? {
        guard let block = draft.block else { return nil }
        if block.lists.isEmpty { return "Choisis au moins une liste à bloquer." }
        let order = draft.order, limit = RoutineBlock.clamped(block.limit, from: order)
        guard hourIsRight, limit == block.limit else {
            return "Choisis une limite entre \(hour(order + RoutineBlock.shortest)) et \(hour(order + RoutineBlock.longest(from: order)))."
        }
        return nil
    }
    private static func hour(_ minute: Int) -> String { BlocageWords.hour(minute % 1_440) }
    /// The setting without the lists deleted since; none left: off. Blocage off: nothing is known, nothing moves.
    static func current(_ routine: Routine, lists: [BlockList]?) -> Routine {
        guard let lists, let block = routine.block else { return routine }
        var routine = routine
        routine.block?.lists = block.lists.filter { id in lists.contains { $0.id == id } }
        if routine.block?.lists.isEmpty == true { routine.block = nil }
        return routine
    }
}

// MARK: - The page « Blocage »

private struct OpenRoutineKey: EnvironmentKey { static let defaultValue: (UUID) -> Void = { _ in } }
extension EnvironmentValues {
    /// Shows a routine in Habitudes.
    var openRoutine: (UUID) -> Void {
        get { self[OpenRoutineKey.self] }
        set { self[OpenRoutineKey.self] = newValue }
    }
}

extension BlocageNow {
    /// The routines that use a list: the page shows them as rules, so the list counts them as rules.
    @MainActor static func routineUses(_ list: UUID, _ blocking: BlockingController?) -> Int { routineUses([list], blocking) }
    /// The lists of one rule are one card: a routine counts once.
    @MainActor static func routineUses(_ lists: Set<UUID>, _ blocking: BlockingController?) -> Int {
        (blocking?.routineStates ?? []).filter { !lists.isDisjoint(with: $0.listIDs) }.count
    }
    /// One line per routine that blocks, with its limit.
    @MainActor static func routines(_ blocking: BlockingController?, now: Date) -> [BlocageNow] {
        guard let blocking else { return [] }
        return blocking.routineStates.map { value in
            let state: String, runs: Bool
            let held = blocking.activeBlocks.first { $0.origin == .routine(value.id) }
            switch value.moment {
            case .running(let end):
                let paused = held?.breakEnds.values.filter { $0 > now }.max()
                state = paused.map { "En pause jusqu’à \(BlocageWords.end($0))" } ?? "au plus tard à \(BlocageWords.end(end))"
                runs = true
            case .stopped: state = "Arrêté pour aujourd’hui"; runs = false
            case .next(let start): state = "Commence \(BlockingFormat.moment(start, now: now))"; runs = false
            }
            let names = BlockRule.joined(value.listIDs.compactMap { blocking.list($0)?.name })
            return BlocageNow(id: "routine-\(value.id.uuidString)", sentence: "Bloquer \(names) tant que \(RoutineBlocking.unfinished(value.title))",
                              state: state, level: BlocageWords.level(.free), running: runs,
                              stop: runs ? held.flatMap { BlocageStop.of($0, blocking: blocking, now: now) } : nil, routine: value.id)
        }
    }
}

extension RoutineBlocking {
    /// « ta routine du matin n’est pas faite », « « Après le travail » n’est pas fait ».
    static func unfinished(_ title: String) -> String {
        title.hasPrefix("Routine ") ? "ta \(title.prefix(1).lowercased() + title.dropFirst()) n’est pas faite" : "« \(title) » n’est pas fait"
    }
}

// MARK: - The screen of a blocked app or site

/// « Continuer la routine », then its limit.
struct BlockingRoutineButton: View {
    let offer: BlockRoutineOffer
    let now: Date
    var isDefault = false
    let onRoutine: (UUID) -> Void
    var body: some View {
        VStack(spacing: 10) {
            Button(offer.button) { onRoutine(offer.id) }.buttonStyle(BlockingCoverButtonStyle(main: true))
                .keyboardShortcut(isDefault ? .defaultAction : nil).accessibilityIdentifier("blocking-cover-routine")
            Text(offer.latest(now: now)).homeText(12, HomeTheme.muted).monospacedDigit().accessibilityIdentifier("blocking-cover-routine-limit")
        }
    }
}
#endif
