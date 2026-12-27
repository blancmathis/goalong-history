#if os(macOS)
import Foundation

/// The lists of one rule with several limits (T-portage F2): « 1 h par jour » and « fermé de 06:00 à 18:00 » are two
/// ordinary lists that carry the same `group`. The engine never reads it: each list blocks by itself, as before.
/// Only the editors do. Lists of a rule that block the same things keep the same content: a change goes to all of them.
/// Lists that do not (« Soir et nuit »: a few apps until 23:00, then almost none) are the steps of the rule, never mixed. Pure.
enum BlockListGroup {
    /// The other lists of the same rule that `next` changes too, with their new content. Their hours, limit, stop and
    /// pauses stay. Another step of the rule, or a list an
    /// older version changed alone, does not block the same things: it is left as it is.
    static func carried(_ next: BlockList, lists: [BlockList]) -> [BlockList] {
        guard let current = lists.first(where: { $0.id == next.id }), let group = current.group, next.group == group,
              !sameContent(current, next) else { return [] }
        let target = BlocageThings.Target(current)
        return lists.compactMap { member in
            guard member.id != next.id, member.group == group, BlocageThings.Target(member) == target else { return nil }
            var value = member
            value.mode = next.mode; value.apps = next.apps
            // A site another line already covers stays written: taking it out would read as a weakening.
            let sites = Set(next.sites.map { BlockingRules.normalize($0.pattern) ?? $0.pattern })
            value.sites = next.sites + member.sites.filter { site in
                !sites.contains(site.pattern) && sites.contains { BlockingRules.matches(BlockSiteRule(pattern: $0), url: site.pattern) }
            }
            if member.keywords != nil || next.keywords != nil { value.keywords = next.keywords }
            if member.exceptions != nil || next.exceptions != nil { value.exceptions = next.exceptions }
            if member.name.hasPrefix(current.name) { value.name = next.name + member.name.dropFirst(current.name.count) }
            return value == member ? nil : value
        }
    }

    /// `values`, then the lists they carry. A list given with its own new content keeps it.
    static func completed(_ values: [BlockList], lists: [BlockList]) -> [BlockList] {
        var result = values
        for value in values {
            for other in carried(value, lists: lists) {
                guard let index = result.firstIndex(where: { $0.id == other.id }) else { result.append(other); continue }
                guard let before = lists.first(where: { $0.id == other.id }), sameContent(before, result[index]) else { continue }
                result[index].name = result[index].name == before.name ? other.name : result[index].name
                result[index].mode = other.mode; result[index].sites = other.sites; result[index].apps = other.apps
                result[index].keywords = other.keywords; result[index].exceptions = other.exceptions
            }
        }
        return result
    }

    /// T-portage G1: a list that two of `values` would change in different ways (`completed` would keep one of them).
    static func ambiguous(_ values: [BlockList], lists: [BlockList]) -> UUID? {
        var seen: [UUID: BlockList] = [:]
        for value in values {
            for other in carried(value, lists: lists) {
                if let given = values.first(where: { $0.id == other.id }), let before = lists.first(where: { $0.id == other.id }),
                   !sameContent(before, given) { continue }
                if let earlier = seen[other.id], !sameContent(earlier, other) { return other.id }
                seen[other.id] = other
            }
        }
        return nil
    }

    private static func sameContent(_ a: BlockList, _ b: BlockList) -> Bool {
        a.name == b.name && a.mode == b.mode && a.sites == b.sites && a.apps == b.apps && a.keywords == b.keywords && a.exceptions == b.exceptions
    }
}
#endif
