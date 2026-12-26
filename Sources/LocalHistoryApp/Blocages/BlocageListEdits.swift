#if os(macOS)
import Foundation

/// What a rule does to its lists, as the new sheet shows it. In the engine the action, the limit, the wait and the
/// reason belong to the list: the sheet writes them there, and says how many other rules follow.
enum BlocageAction: Hashable, CaseIterable {
    case block, slowDown, limit, allowOnly

    var title: String {
        switch self {
        case .block: return "Bloquer"
        case .slowDown: return "Ralentir"
        case .limit: return "Limiter"
        case .allowOnly: return "Autoriser seulement"
        }
    }

    static func of(_ list: BlockList) -> BlocageAction {
        if list.mode == .allowOnly { return .allowOnly }
        if list.quotaMinutesPerDay != nil { return .limit }
        return list.effectiveAction == .slowDown ? .slowDown : .block
    }
}

/// The changes of the sheet to the lists of its rule. All nil = the lists stay as they are.
struct BlocageListEdits: Equatable {
    static let defaultQuota = 30
    static let defaultWait = 15
    static let quotas = [15, 30, 45, 60, 90]
    static let waits = [5, 15, 30, 60]

    var action: BlocageAction?
    var quota: Int?
    var wait: Int?
    /// Written only when the rule has one list. An empty text removes the reason.
    var reason: String?

    func quota(of list: BlockList?) -> Int { quota ?? list?.quotaMinutesPerDay ?? Self.defaultQuota }
    func wait(of list: BlockList?) -> Int {
        wait ?? (list?.effectiveAction == .slowDown ? list?.delaySeconds : nil) ?? Self.defaultWait
    }

    func applied(to list: BlockList, alone: Bool) -> BlockList {
        var next = list
        if alone, let reason {
            let text = reason.trimmingCharacters(in: .whitespacesAndNewlines)
            next.reason = text.isEmpty ? nil : text
        }
        guard list.mode == .block else { return next }
        switch action ?? BlocageAction.of(list) {
        case .block:
            guard action != nil else { break }
            if next.effectiveAction == .slowDown { next.action = nil }
            next.quotaMinutesPerDay = nil; next.earn = nil; next.softLimit = nil
        case .slowDown:
            guard action != nil || wait != nil else { break }
            next.action = .slowDown; next.slowDownSeconds = min(60, max(3, wait(of: list)))
            if action != nil { next.quotaMinutesPerDay = nil; next.earn = nil; next.softLimit = nil }
        case .limit:
            guard action != nil || quota != nil else { break }
            next.quotaMinutesPerDay = min(720, max(1, quota(of: list)))
            // From « Ralentir » to « Limiter »: once the time is used the list blocks.
            if action != nil, list.quotaMinutesPerDay == nil, next.effectiveAction == .slowDown { next.action = nil }
        case .allowOnly: break
        }
        return next
    }

    /// The lists this change touches, among the chosen ones.
    func changed(_ lists: [BlockList], selected: Set<UUID>) -> [BlockList] {
        lists.filter { selected.contains($0.id) }.filter { applied(to: $0, alone: selected.count == 1) != $0 }
    }

    /// Adds the list changes to the writes of the rule: one change, one check, one refusal (`BlockRulePlan.apply`).
    func merged(into writes: BlockRulePlan.Writes, lists: [BlockList], selected: Set<UUID>) -> BlockRulePlan.Writes {
        var result = writes
        for list in lists where selected.contains(list.id) {
            let base = result.lists.first { $0.id == list.id } ?? list
            let next = applied(to: base, alone: selected.count == 1)
            guard next != base else { continue }
            if let index = result.lists.firstIndex(where: { $0.id == list.id }) { result.lists[index] = next } else { result.lists.append(next) }
        }
        return result
    }
}
#endif
