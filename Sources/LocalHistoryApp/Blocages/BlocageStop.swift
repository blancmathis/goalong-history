#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// What « Arrêter… » stops (T-portage F2): the blocks in progress over one thing or one rule, with one window for all.
/// The engine keeps every proof: each block still asks its own text or its own password, with the same tries and waits.
/// « Verrouillé » never gets here: it has no stop.
struct BlocageStop: Equatable, Identifiable {
    struct Hold: Equatable, Identifiable {
        /// The block in progress.
        var id: UUID
        /// The rule it comes from: one text to retype for each rule.
        var rule: String
        var lock: BlockLock
        var profile: UUID?
        var listIDs: [UUID]
        /// « Fermé 06:00–18:00 », « 1 h par jour, encore 42 min ».
        var words: String
    }

    enum Choice: Equatable { case stop, minutes(Int) }

    var name: String
    var holds: [Hold]
    /// « YouTube s’ouvre jusqu’à demain, 06:00. »
    var opens: String
    /// Why the member blocks it, in their own words.
    var reason: String?
    /// The engine lets the password open « 5 min » or « 15 min » (the same choice as on the block screen).
    var minutes = false
    /// « Tout arrêter… »: the blocks of every rule at once.
    var isAll = false

    var id: String { holds.map(\.id.uuidString).joined(separator: "+") }
    /// 2026-12-31: « désactiver cette fois-ci, les prochaines fois elles se réactivent ».
    var title: String { isAll ? "Tout désactiver cette fois ?" : "Désactiver \(name) cette fois ?" }
    /// Nothing is asked: the click stops at once.
    var isFree: Bool { holds.allSatisfy { $0.lock == .free } }
    var asksPassword: Bool { holds.contains { $0.lock == .password } }
    var asksText: Bool { holds.contains { $0.lock == .typing } }
    /// The passwords asked, each once (nil = the general one), in the order of the blocks.
    var profiles: [UUID?] {
        holds.filter { $0.lock == .password }.reduce(into: []) { if !$0.contains($1.profile) { $0.append($1.profile) } }
    }
}

// MARK: - What holds now

extension BlocageStop {
    /// The program blocks of a rule: all of them. Nil = nothing to stop here (nothing runs, or one is « Verrouillé »).
    @MainActor static func of(_ rule: BlockRule, blocking: BlockingController?, now: Date, calendar: Calendar = .current) -> BlocageStop? {
        guard let blocking else { return nil }
        let ids = Set(BlockRuleSwitchAction.blockIDs(rule, blocking: blocking))
        return make(blocking.activeBlocks.filter { ids.contains($0.id) }, listIDs: rule.lists.map(\.id), names: rule.lists.map(\.name),
                    blocking: blocking, now: now, calendar: calendar)
    }

    /// One block started by hand or by an app.
    @MainActor static func of(_ block: BlockingActiveBlock, blocking: BlockingController, now: Date, calendar: Calendar = .current) -> BlocageStop? {
        if case .commitment = block.origin { return nil }
        return make([block], listIDs: block.listIDs, names: block.listIDs.compactMap { blocking.list($0)?.name },
                    blocking: blocking, now: now, calendar: calendar)
    }

    /// Everything the member can stop with one gesture: the « Mot de passe » and free blocks in progress (D70). « Strict »,
    /// « Verrouillé » and a commitment stay, and the window names them. Nil under two blocks: their row has its button.
    @MainActor static func all(_ blocking: BlockingController?, now: Date) -> BlocageStop? {
        guard let blocking else { return nil }
        let at = blocking.trusted(now), live = blocking.activeBlocks.filter { $0.end > at }
        func stops(_ block: BlockingActiveBlock) -> Bool {
            if case .commitment = block.origin { return false }
            return block.lock == .free || block.lock == .password
        }
        func names(_ blocks: [BlockingActiveBlock]) -> [String] {
            blocks.flatMap(\.listIDs).reduce(into: [UUID]()) { if !$0.contains($1) { $0.append($1) } }.compactMap { blocking.list($0)?.name }
        }
        let held = live.filter(stops), kept = names(live.filter { !stops($0) && closes($0, lists: blocking.lists) })
        guard held.count > 1 else { return nil }
        var value = BlocageStop(name: "tout", holds: held.map { block in
            var one = hold(block, lists: blocking.lists, wall: blocking.wallFrame)
            let name = BlockRule.joined(names([block]))
            if !name.isEmpty { one.words = "\(name) : \(one.words.prefix(1).lowercased())\(one.words.dropFirst())" }
            return one
        }, opens: kept.isEmpty ? "Tout s’ouvre. Chaque règle reprend à sa prochaine heure."
            : "Tout s’ouvre, sauf \(BlockRule.joined(kept)). Chaque règle reprend à sa prochaine heure.")
        value.isAll = true
        value.minutes = value.profiles.count == 1 && held.allSatisfy { $0.lock == .password && $0.listIDs.allSatisfy(blocking.offersCodeRelease) }
        return value
    }

    /// A limit with time left does not close its list.
    static func closes(_ block: BlockingActiveBlock, lists: [BlockList]) -> Bool {
        block.listIDs.contains { id in
            guard lists.first(where: { $0.id == id })?.quotaMinutesPerDay != nil else { return true }
            return (block.quotaSecondsLeft[id] ?? 1) <= 0
        }
    }

    @MainActor static func make(_ blocks: [BlockingActiveBlock], listIDs: [UUID], names: [String], blocking: BlockingController,
                                        now: Date, calendar: Calendar) -> BlocageStop? {
        let at = blocking.trusted(now), held = blocks.filter { $0.end > at }
        guard !held.isEmpty, held.allSatisfy({ $0.lock != .locked }) else { return nil }
        let lists = listIDs.compactMap(blocking.list), stopped = Set(held.map(\.id))
        var value = BlocageStop(name: names.isEmpty ? "cette liste" : BlockRule.joined(names),
                                holds: held.map { hold($0, lists: blocking.lists, wall: blocking.wallFrame) }, opens: "")
        let others = blocking.activeBlocks.filter { block in
            !stopped.contains(block.id) && block.end > at && !Set(block.listIDs).isDisjoint(with: listIDs) && closes(block, lists: blocking.lists)
        }
        value.opens = opens(lists, name: value.name, many: names.count > 1, stopped: held,
                            keptUntil: others.map(\.end).max().map(blocking.wallFrame),
                            planned: blocking.scheduledBlocks.filter { !Set($0.listIDs).isDisjoint(with: listIDs) }.map { blocking.wallFrame($0.start) },
                            left: limitLeft(lists, blocks: blocking.activeBlocks.filter { !stopped.contains($0.id) && $0.end > at }),
                            now: now, calendar: calendar)
        let reasons = lists.compactMap { $0.reason.flatMap(BlockingRules.normalizeReason) }
        value.reason = Set(reasons).count == 1 ? reasons.first : nil
        value.minutes = !value.asksText && !value.holds.contains { $0.lock == .free } && value.profiles.count == 1
            && value.holds.allSatisfy { $0.listIDs.allSatisfy(blocking.offersCodeRelease) }
        return value
    }

    private static func limitLeft(_ lists: [BlockList], blocks: [BlockingActiveBlock]) -> TimeInterval? {
        let ids = Set(lists.filter { $0.quotaMinutesPerDay != nil }.map(\.id))
        return blocks.flatMap { block in block.quotaSecondsLeft.filter { ids.contains($0.key) }.values }.min()
    }

    private static func hold(_ block: BlockingActiveBlock, lists: [BlockList], wall: (Date) -> Date) -> Hold {
        var value = Hold(id: block.id, rule: block.id.uuidString, lock: block.lock, profile: block.passwordProfileID, listIDs: block.listIDs, words: "")
        let until = BlockingFormat.isOpenEnded(block.end) ? "" : " jusqu’à \(BlocageWords.end(wall(block.end)))"
        if case .routine = block.origin {
            value.words = "Par ta routine\(until)"
            return value
        }
        if case .until = block.origin {
            value.words = "Tant que ce n’est pas fait\(until)"
            return value
        }
        guard case .program(let id) = block.origin, let list = lists.first(where: { $0.program.ranges.contains { $0.id == id } }),
              let range = list.program.ranges.first(where: { $0.id == id }) else {
            value.words = "Lancé à la main\(until)"
            return value
        }
        value.rule = BlockRule.Key(range).text
        if let quota = list.quotaMinutesPerDay {
            let left = block.quotaSecondsLeft[list.id]
            value.words = "\(BlockingFormat.duration(minutes: quota)) par jour" + (left.map { $0 > 0 ? ", encore \(BlockingFormat.remaining($0))" : ", limite atteinte" } ?? "")
        } else {
            let key = BlockRule.Key(range), verb = list.mode == .allowOnly ? "Le reste fermé" : list.effectiveAction == .slowDown ? "Ralenti" : "Fermé"
            value.words = key.isAlways ? "\(verb) tout le temps" : "\(verb) \(BlocageWords.hour(range.startMinute))–\(BlocageWords.hour(range.endMinute))"
        }
        return value
    }

    /// When the lists close again once `stopped` is over: the next start of a range without a limit, read as the engine
    /// reads it. A limit that is lifted comes back with its next range. Pure.
    static func opens(_ lists: [BlockList], name: String, many: Bool, stopped: [BlockingActiveBlock], keptUntil: Date?, planned: [Date] = [],
                      left: TimeInterval?, now: Date, calendar: Calendar) -> String {
        let only = lists.allSatisfy { $0.mode == .allowOnly } && !lists.isEmpty
        let subject = only ? "Le reste" : name.prefix(1).uppercased() + name.dropFirst()
        if let end = keptUntil {
            let until = BlockingFormat.isOpenEnded(end) ? "" : " \(self.until(end, now: now, calendar: calendar))"
            return "\(subject) \(many && !only ? "restent fermés" : "reste fermé")\(until) : autre chose \(many && !only ? "les" : "le") bloque encore."
        }
        func next(_ limited: Bool) -> Date? {
            lists.filter { ($0.quotaMinutesPerDay != nil) == limited }
                .compactMap { BlockingSchedule.nextStart(of: $0.program, after: now, calendar: calendar) }.min()
        }
        let closed = (planned.filter { $0 > now } + [next(false)].compactMap { $0 }).min()
        let slow = lists.allSatisfy { $0.effectiveAction == .slowDown } && !lists.isEmpty
        var text = "\(subject) \(many && !only ? "s’ouvrent" : "s’ouvre")\(slow ? " sans attendre" : "")"
        if let closed { text += " \(until(closed, now: now, calendar: calendar))" }
        if let left { text += left > 0 ? ", avec \(BlockingFormat.remaining(left)) aujourd’hui" : "" }
        let limits = Set(lists.filter { $0.quotaMinutesPerDay != nil }.map(\.id))
        if stopped.contains(where: { !limits.isDisjoint(with: $0.listIDs) }), let back = next(true), closed.map({ back < $0 }) ?? true {
            text += ". La limite reprend \(moment(back, now: now, calendar: calendar))"
        }
        return text + "."
    }

    /// « jusqu’à 18:00 », « jusqu’à demain, 06:00 », « jusqu’à minuit ».
    static func until(_ date: Date, now: Date, calendar: Calendar) -> String {
        comma(BlockingFormat.until(date, now: now, calendar: calendar))
    }
    private static func moment(_ date: Date, now: Date, calendar: Calendar) -> String {
        calendar.startOfDay(for: date) == date && calendar.isDate(date.addingTimeInterval(-1), inSameDayAs: now)
            ? "à minuit" : comma(BlockingFormat.moment(date, now: now, calendar: calendar))
    }
    /// « demain à 06:00 » reads « demain, 06:00 ».
    private static func comma(_ text: String) -> String {
        guard let place = text.range(of: " à ", options: .backwards), !text[..<place.lowerBound].hasSuffix("jusqu’") else { return text }
        return text.replacingCharacters(in: place, with: ", ")
    }
}

// MARK: - The stop

extension BlocageStop {
    /// The text to retype: the engine's own for the first block of each rule, as the rows did.
    @MainActor func challenge(_ blocking: BlockingController) -> String {
        var rules: [String] = [], text = ""
        for hold in holds where hold.lock == .typing && !rules.contains(hold.rule) {
            rules.append(hold.rule); text += blocking.typingChallenge(for: hold.id)
        }
        return text
    }

    /// Nil = done; otherwise the words of the refusal. Nothing stops before every proof is good.
    @MainActor func submit(_ choice: Choice = .stop, typed: String = "", passwords: [UUID?: String] = [:], blocking: BlockingController) -> String? {
        let live = holds.filter { hold in blocking.activeBlocks.contains { $0.id == hold.id } }
        guard !live.isEmpty else { return nil }
        if asksText, typed != challenge(blocking) { return "Le texte ne correspond pas." }
        for profile in profiles where (passwords[profile] ?? "").isEmpty { return BlockingController.emptyPasswordText }
        if case .minutes(let count) = choice {
            guard minutes, let password = profiles.first.flatMap({ passwords[$0] }) else { return "Ce choix n’est pas possible ici." }
            for id in Set(live.flatMap(\.listIDs)) {
                if let refusal = BlockRuleSwitchAction.passwordWords(blocking.releaseWithPassword(password, listID: id, .minutes(count))) { return refusal }
            }
            return nil
        }
        // Several passwords: all are checked before the first block stops.
        if profiles.count > 1 {
            for profile in profiles {
                if let refusal = BlockRuleSwitchAction.passwordWords(blocking.verifyProfilePassword(passwords[profile] ?? "", profile: profile)) { return refusal }
            }
        }
        for hold in live where hold.lock == .password {
            if let refusal = BlockRuleSwitchAction.passwordWords(blocking.stopWithPassword(hold.id, password: passwords[hold.profile] ?? "")) { return refusal }
        }
        for hold in live where hold.lock == .typing { blocking.stop(hold.id, typed: blocking.typingChallenge(for: hold.id)) }
        for hold in live where hold.lock == .free { blocking.stop(hold.id) }
        return blocking.activeBlocks.contains { block in live.contains { $0.id == block.id } } ? blocking.error ?? "L’arrêt n’a pas pu être enregistré." + BlockingController.unsavedAdvice : nil
    }
}

// MARK: - The button and the window

/// The words of the button, drawn once more hidden in the row to keep its place.
struct BlocageStopLabel: View {
    let stop: BlocageStop

    var body: some View {
        HStack(spacing: 6) {
            if stop.asksPassword { Image(systemName: "lock.open").font(.system(size: 11, weight: .medium)).accessibilityHidden(true) }
            Text(stop.isFree ? "Désactiver" : "Désactiver…")
        }
    }
}

struct BlocageStopButton: View {
    let stop: BlocageStop
    let id: String
    let action: () -> Void

    var body: some View {
        Button(action: action) { BlocageStopLabel(stop: stop) }
            .buttonStyle(HomeSecondaryButtonStyle())
            .help(stop.asksPassword ? "Demande le mot de passe" : stop.asksText ? "Demande un texte à recopier" : "Tout de suite, cette fois seulement")
            .accessibilityLabel("Désactiver \(stop.name) cette fois")
            .accessibilityHint(stop.asksPassword ? "Demande le mot de passe" : stop.asksText ? "Demande un texte à recopier" : "")
            .accessibilityIdentifier(id)
    }
}

/// One window: what stops, until when, and the proofs asked. The first field has the keyboard.
@MainActor struct BlocageStopSheet: View {
    let stop: BlocageStop
    @ObservedObject var blocking: BlockingController
    /// Nil = closed without a stop; true = something was opened.
    let onClose: (Bool) -> Void
    /// Renders only.
    var capsLock: Bool?
    var initialRefusal: String?
    @State private var text = ""
    @State private var typed = ""
    @State private var passwords: [UUID?: String] = [:]
    @State private var refusal: String?
    @State private var busy = false
    /// « Jusqu’à la fin » first, as before.
    @State private var choice = BlocageStop.Choice.stop
    @FocusState private var focused: Field?

    enum Field: Hashable { case text, password(UUID?) }
    static let width: CGFloat = 460
    static let linesShown = 8

    private var ready: Bool {
        !busy && (!stop.asksText || StrictRetype.isDone(typed, of: text)) && stop.profiles.allSatisfy { !(passwords[$0] ?? "").isEmpty }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            BlocageSheetHeader(title: stop.title) { close(false) }.padding(.bottom, 14)
            VStack(alignment: .leading, spacing: 5) {
                Text(opens).homeText(14, .medium, HomeTheme.ink).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("blocage-stop-opens")
                ForEach(stop.holds.prefix(Self.linesShown)) { hold in BlocageHelp(hold.words) }
                if stop.holds.count > Self.linesShown { BlocageHelp("Et \(stop.holds.count - Self.linesShown) de plus") }
                if let reason = stop.reason { BlocageHelp("Ta raison : \(reason)").accessibilityIdentifier("blocage-stop-reason") }
            }
            .padding(.bottom, 18)
            if stop.minutes { lasting.padding(.bottom, 18) }
            if stop.asksText {
                StrictRetypeField(text: text, words: "Recopie ce texte pour arrêter. Le collage est refusé.", typed: $typed, focus: $focused, field: Field.text)
                    .padding(.bottom, 16)
            }
            ForEach(stop.profiles, id: \.self) { profile in
                field(profile).padding(.bottom, 12)
            }
            if stop.asksPassword { CapsLockNotice(fixed: capsLock) }
            if let words = refusal ?? initialRefusal {
                BlocageHelp(words, error: true).padding(.bottom, 12).accessibilityIdentifier("blocking-password-prompt-message")
                if stop.asksPassword { BlocageHelp(BlockingPasswordHelp.forgotten).padding(.bottom, 12) }
            }
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                Button("Annuler") { close(false) }.buttonStyle(HomeSecondaryButtonStyle(tall: true)).keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("blocage-stop-cancel")
                Button("Désactiver") { send(choice) }.buttonStyle(HomeMainButtonStyle()).keyboardShortcut(.defaultAction).disabled(!ready)
                    .accessibilityIdentifier("blocking-password-prompt-submit")
            }
            .padding(.top, 6)
        }
        .padding(24).frame(width: Self.width).background(HomeTheme.card).foregroundStyle(HomeTheme.body)
        .onAppearWhenShown {
            if text.isEmpty, stop.asksText { text = stop.challenge(blocking) }
            // Asked during the first layout, the focus is dropped: one turn later (D5).
            DispatchQueue.main.async { focused = stop.asksText ? .text : stop.profiles.first.map(Field.password) }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("blocage-stop-sheet")
    }

    private var opens: String {
        if case .minutes(let count) = choice { return "Ouvert pendant \(count) min, puis le blocage reprend." }
        return stop.opens
    }

    /// For how long, before the proof: the button at the bottom does what is chosen here.
    private var lasting: some View {
        HStack(spacing: 6) {
            Text("Pendant").homeText(12, .medium, HomeTheme.muted).padding(.trailing, 4)
            ForEach(BlockingController.codeReleaseMinutes, id: \.self) { count in
                BlocageChip(title: "\(count) min", selected: choice == .minutes(count)) { choice = .minutes(count) }
                    .accessibilityLabel("Pendant \(count) minutes").accessibilityIdentifier("blocage-stop-minutes-\(count)")
            }
            BlocageChip(title: "Jusqu’à la fin", selected: choice == .stop) { choice = .stop }.accessibilityIdentifier("blocage-stop-minutes-end")
        }
        .disabled(busy).accessibilityElement(children: .contain).accessibilityLabel("Pendant combien de temps")
    }

    private func field(_ profile: UUID?) -> some View {
        let name = profile.flatMap(blocking.passwordProfileName).map { "Mot de passe « \($0) »" } ?? "Mot de passe de blocage"
        return VStack(alignment: .leading, spacing: 6) {
            Text(name).homeText(12, .medium, HomeTheme.muted).accessibilityHidden(true)
            SecureField("", text: Binding(get: { passwords[profile] ?? "" }, set: { passwords[profile] = $0 }))
                .withoutSavedPasswords()
                .textFieldStyle(.plain).homeText(14, HomeTheme.ink).focused($focused, equals: .password(profile))
                .padding(.horizontal, 12).frame(height: 36)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(HomeTheme.card))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(focused == .password(profile) ? HomeTheme.lineStrong : HomeTheme.border, lineWidth: 1))
                .accessibilityLabel(name).accessibilityIdentifier("blocking-password-prompt-field")
        }
    }

    // MARK: Send

    private func send(_ choice: BlocageStop.Choice) {
        guard ready else { return }
        let given = passwords
        passwords = [:]; busy = true
        Task { @MainActor in
            let words: String?
            if let first = stop.profiles.first {
                words = await blocking.withPreparedPassword(given[first] ?? "", profile: first) { stop.submit(choice, typed: typed, passwords: given, blocking: blocking) }
            } else {
                words = stop.submit(choice, typed: typed, blocking: blocking)
            }
            busy = false
            guard let words else { onClose(true); return }
            refusal = words; focused = stop.profiles.first.map(Field.password) ?? .text
        }
    }

    private func close(_ done: Bool) {
        passwords = [:]
        // The refusal was said here: the page behind does not say it again.
        if refusal != nil { blocking.error = nil }
        onClose(done)
    }
}
#endif
