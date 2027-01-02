#if os(macOS)
import AppKit
import Foundation

struct BlockingObservation: Equatable {
    var bundleIdentifier: String
    var pid: Int32
    var windowFrame: CGRect?
    /// Where the page starts in that window, when it was read.
    var pageInset: BlockingPageInset? = nil
    var isBrowser: Bool
    /// Host and path (explicit port for loopback), or a browser internal-page identifier.
    /// Never query, fragment or credentials.
    var url: String?
    var privateWindow: Bool
    var at: Date
    var regular = true
    var sessionAvailable = true
    var idleSeconds: Double = 0
    var windowIdentity: Int = 0
    var windowBoundary: AXReadBoundary? = nil
    var addressFieldMarkers: [String]? = nil
    var isInternalPage = false
    var isForeground = true
    var isActivation = false
    /// Only configured, folded keywords, never the tab/window title itself.
    var titleKeywordMatches: Set<String> = []
    /// T-060 L4: keys of the configured window-title conditions the focused window matched, never the title.
    /// Nil = not read (no condition for this app) or unreadable.
    var windowTitleMatches: Set<String>? = nil
    /// `url` cut once for all the lists that look at it (T-portage R16). Lives and dies with the observation.
    let cutAddress = ObservedAddress()
}

/// The address of one observation, normalized and cut the first time a list asks: each sample is compared to every list
/// five or six times. Nothing is shared between observations: a visited address is never kept past its own.
final class ObservedAddress: Equatable, @unchecked Sendable {
    struct Cut { let raw: String, url: String?, address: BlockingRules.SiteAddress? }
    private let lock = NSLock()
    private var kept: Cut?
    private var folded: String?

    /// Checked against `raw`: a copy of the observation whose address was changed reads its own.
    func cut(_ raw: String) -> Cut {
        lock.lock(); defer { lock.unlock() }
        if let kept, kept.raw.utf8.elementsEqual(raw.utf8) { return kept }
        let url = BlockingRules.normalize(raw), made = Cut(raw: raw, url: url, address: url.flatMap(BlockingRules.SiteAddress.init))
        kept = made; folded = nil
        return made
    }
    /// The text the keywords are looked for in.
    func foldedText(_ raw: String) -> String {
        let text = cut(raw).url ?? raw
        lock.lock(); defer { lock.unlock() }
        guard let kept, kept.raw.utf8.elementsEqual(raw.utf8) else { return BlockingRules.foldKeyword(text) }
        if let folded { return folded }
        let made = BlockingRules.foldKeyword(text); folded = made
        return made
    }
    /// Derived from `url`: two equal observations stay equal, read or not.
    static func == (_: ObservedAddress, _: ObservedAddress) -> Bool { true }
}

struct BlockingMatchExplanation: Equatable {
    enum Reason: Equatable {
        case exempt, appRule, internalPage, exception(String), keyword(String, Source)
        case siteRule(String), unlistedSite, unlistedApp, unreadableURL, noMatch
        /// T-060 L4: a window-title condition of this app (its configured pattern), none of them, or no readable title.
        case windowTitle(String), unlistedWindowTitle, unreadableTitle
    }
    enum Source: Equatable { case url, title }
    var blocked: Bool
    var reason: Reason
    var message: String {
        switch reason {
        case .exempt: return "Cette application est toujours autorisée."
        case .appRule: return "Cette application figure dans la liste."
        case .internalPage: return "Les pages internes du navigateur sont autorisées."
        case .exception(let rule): return "Exception de cette liste : \(rule)."
        case .keyword(let keyword, let source): return "Mot-clé « \(keyword) » dans \(source == .url ? "l’adresse" : "le titre de l’onglet")."
        case .siteRule(let rule): return "Règle de site de cette liste : \(rule)."
        case .unlistedSite: return "Ce site ne figure pas parmi les sites autorisés."
        case .unlistedApp: return "Cette application ne figure pas parmi les applications autorisées."
        case .unreadableURL: return "L’adresse n’est pas lisible ; la protection du navigateur est évaluée séparément."
        case .noMatch: return "Aucune règle de cette liste ne bloque cette cible."
        case .windowTitle(let pattern): return "Le titre de la fenêtre répond à la condition « \(pattern) » de cette app."
        case .unlistedWindowTitle: return "Le titre de la fenêtre ne répond à aucune condition de cette app."
        case .unreadableTitle: return "Le titre de la fenêtre n’est pas lisible."
        }
    }
}

enum BlockingRules {
    static let neverBlocked: Set<String> = [
        "ai.goalong.localhistory", "ai.goalong.localhistory.dev", "com.apple.finder", "com.apple.dock", "com.apple.loginwindow",
        "com.apple.systemuiserver", "com.apple.controlcenter", "com.apple.notificationcenterui",
        "com.apple.Spotlight", "com.apple.SecurityAgent", "com.apple.coreautha", "com.apple.ScreenSaver.Engine",
    ]
    private static let neverBlockedLowercased = Set(neverBlocked.map { $0.lowercased() })
    /// Bundle IDs are case-insensitive (Launch Services): an imported list or a JEV target with another case
    /// must never block Goalong, Goalong Dev or the system apps above.
    static func isNeverBlocked(_ bundleIdentifier: String?) -> Bool {
        guard let bundleIdentifier else { return false }
        return neverBlockedLowercased.contains(bundleIdentifier.lowercased()) || ProductIdentity.isGoalong(bundleIdentifier)
    }
    /// Browsers the blocker knows even when it cannot read their address, so it fails closed on them.
    /// Apps that only show web content (Electron apps, Mail) are not browsers: app rules apply.
    static let otherBrowsers: Set<String> = [
        "company.thebrowser.Browser", "org.mozilla.firefox", "org.mozilla.firefoxdeveloperedition",
        "org.mozilla.nightly", "io.gitlab.librewolf-community", "one.ablaze.floorp", "net.waterfox.waterfox",
        "org.torproject.torbrowser", "net.mullvad.mullvadbrowser", "com.operasoftware.Opera",
        "com.operasoftware.OperaGX", "com.vivaldi.Vivaldi", "com.kagi.kagimacOS", "com.duckduckgo.macos.browser",
        "com.sigmaos.sigmaos.macos", "ru.yandex.desktop.yandex-browser", "org.chromium.Thorium",
    ]
    static func isKnownBrowser(_ bundleIdentifier: String?, configured: [String]) -> Bool {
        guard let id = bundleIdentifier, !id.isEmpty else { return false }
        return configured.contains(id) || otherBrowsers.contains(id)
    }

    static func exempt(_ target: BlockingObservation) -> Bool {
        !target.regular || isNeverBlocked(target.bundleIdentifier)
            || target.pid == ProcessInfo.processInfo.processIdentifier
    }

    static func normalize(_ input: String) -> String? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !value.isEmpty, !value.contains(where: { $0.isWhitespace || $0 == "\\" }) else { return nil }
        let full = value.contains("://") ? value : "https://" + value
        guard let url = URL(string: full), ["http", "https"].contains(url.scheme),
              var host = url.host?.lowercased() else { return nil }
        if host.hasSuffix(".") { host.removeLast() }
        // Local services are scoped to an explicit port. They are ordinary list entries, never
        // globally exempt; aliases and other ports do not inherit an allowed service's access.
        let loopbackHost: String?
        switch host {
        case "localhost", "127.0.0.1": loopbackHost = host
        case "::1", "[::1]": loopbackHost = "[::1]"
        default: loopbackHost = nil
        }
        if let loopbackHost {
            guard let port = url.port, (1...65535).contains(port) else { return nil }
            return loopbackHost + ":" + String(port) + normalizedPath(url)
        }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        guard host.contains("."), !host.contains(":"), !host.hasPrefix("["),
              !host.allSatisfy({ $0.isNumber || $0 == "." }), host.count <= 253,
              host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy({ label in
                  !label.isEmpty && label.count <= 63 && label.first != "-" && label.last != "-"
                    && label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
              }) else { return nil }
        return host + normalizedPath(url)
    }

    private static func normalizedPath(_ url: URL) -> String {
        var path = url.path.lowercased()
        while path.hasSuffix("/") { path.removeLast() }
        return path
    }

    /// The blocking form of an address that was read: normalized host and path (with an explicit
    /// port for loopback services), or, for an unsupported address, its scheme and host only.
    /// An unsupported address is read, not unreadable: no site rule matches it, so a block list
    /// leaves it alone and allowOnly blocks the tab. Credentials, query and fragment never survive.
    /// T-060 revue F2: the one form of a browser address that `enforce` sees (the AX reader, the tab lane) and that
    /// `goalong blocking evaluate --url` uses. An internal page keeps its lowercased path, without query or fragment.
    static func observedAddress(_ raw: String) -> (url: String, isInternalPage: Bool) {
        let lower = raw.lowercased()
        let internalPage = isInternalAddress(lower)
        return (internalPage ? observedAddress(raw, internalPage: true) : blockingAddress(raw), internalPage)
    }
    static func observedAddress(_ raw: String, internalPage: Bool) -> String {
        internalPage ? raw.lowercased().components(separatedBy: "?")[0].components(separatedBy: "#")[0] : blockingAddress(raw)
    }
    static func isInternalAddress(_ lower: String) -> Bool {
        lower.hasPrefix("about:") || lower.hasPrefix("favorites:") || lower.hasPrefix("chrome://newtab") || lower.hasPrefix("edge://newtab")
    }

    static func blockingAddress(_ raw: String) -> String {
        if let normalized = normalize(raw) { return normalized }
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let parts = URLComponents(string: value.contains("://") ? value : "http://" + value)
        guard let scheme = parts?.scheme, !scheme.isEmpty else { return "unknown:" }
        guard let host = parts?.host, !host.isEmpty else { return scheme + ":" }
        return scheme + "://" + host + (parts?.port.map { ":\($0)" } ?? "")
    }

    static func matches(_ rule: BlockSiteRule, url: String) -> Bool {
        guard let address = SiteAddress(url) else { return false }
        return matches(rule, address: address)
    }
    static func matches(_ rule: BlockSiteRule, address: SiteAddress) -> Bool {
        SiteAddress.of(pattern: rule.pattern)?.covers(address) ?? false
    }

    /// A normalized address cut into authority and path: what `matches` compares.
    struct SiteAddress {
        /// What `normalize` gave.
        let normalized: String
        let authority: String
        let path: String?
        /// Loopback authorities contain a port.
        let exact: Bool

        init?(_ raw: String) {
            guard let normalized = BlockingRules.normalize(raw) else { return nil }
            self.normalized = normalized
            let parts = normalized.split(separator: "/", maxSplits: 1).map(String.init)
            authority = parts[0]
            path = parts.count == 2 ? parts[1] : nil
            exact = parts[0].contains(":")
        }

        /// The patterns of the rules, parsed once each (T-portage V1): the engine and the pages read them all the time.
        /// Only patterns: a visited address is never kept here.
        static let patterns = BoundedMemo<String, SiteAddress?>(limit: 16_384)
        static func of(pattern: String) -> SiteAddress? { patterns.value(for: pattern) { SiteAddress(pattern) } }

        /// Whether a rule for this address holds for `other`.
        func covers(_ other: SiteAddress) -> Bool {
            // Only domain rules include subdomains. Loopback authorities contain a port and match
            // exactly, so allowing one local service never allows a different host or port.
            guard other.authority == authority || (!exact && !other.exact && other.authority.hasSuffix("." + authority)) else { return false }
            guard let path else { return true }
            guard let candidate = other.path else { return false }
            return candidate == path || candidate.hasPrefix(path + "/")
        }
    }

    static func normalizeKeyword(_ input: String) -> String? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().precomposedStringWithCanonicalMapping
        return (2...40).contains(value.count) ? value : nil
    }

    static func foldKeyword(_ input: String) -> String {
        input.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased().precomposedStringWithCanonicalMapping
    }

    static func matchesKeyword(_ keyword: String, text: String) -> Bool { matchesKeyword(keyword, folded: foldKeyword(text)) }

    /// The configured keywords, made into expressions once each (T-portage R16). Only keywords: never an address nor a title.
    static let keywordExpressions = BoundedMemo<String, NSRegularExpression?>(limit: 1_024)
    private static func keywordExpression(_ keyword: String) -> NSRegularExpression? {
        let words = foldKeyword(keyword).split(whereSeparator: { $0.isWhitespace })
        guard !words.isEmpty else { return nil }
        let sequence = words.map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: "[^\\p{L}\\p{N}]+")
        return try? NSRegularExpression(pattern: "(?<![\\p{L}\\p{N}])" + sequence + "(?![\\p{L}\\p{N}])")
    }
    /// `target`: the text already through `foldKeyword`.
    static func matchesKeyword(_ keyword: String, folded target: String) -> Bool {
        guard let expression = keywordExpressions.value(for: keyword, { keywordExpression(keyword) }) else { return false }
        return expression.firstMatch(in: target, range: NSRange(target.startIndex..., in: target)) != nil
    }

    static func matchingTitleKeywords(_ keywords: [String], readTitle: () -> String?) -> Set<String> {
        guard !keywords.isEmpty, let title = readTitle() else { return [] }
        let folded = foldKeyword(title)
        return Set(keywords.filter { matchesKeyword($0, folded: folded) }.map(foldKeyword))
    }

    // MARK: Window-title conditions (T-060 L4)

    static let windowTitlePatternLimit = 256
    static let windowTitleReadLimit = 1024

    static func validWindowTitle(_ filter: BlockWindowTitleFilter) -> Bool {
        guard filter.pattern.count <= windowTitlePatternLimit,
              !filter.pattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !filter.pattern.contains(where: \.isNewline) else { return false }
        return filter.match != .regex || titleExpression(filter.pattern) != nil
    }

    /// Time a regular expression may take on one title (T-060 revue F3): the main thread polls it.
    static let windowTitleRegexBudgetNanoseconds: UInt64 = 5_000_000

    /// The title is used for this call only, cut to 1024 characters, and never kept. False on a timeout.
    static func matches(_ filter: BlockWindowTitleFilter, title: String) -> Bool { boundedMatch(filter, title: title) == true }

    /// Nil = the regular expression ran out of time: the title counts as unreadable (allow-only blocks after its
    /// 3 s, a block list does not block).
    static func boundedMatch(_ filter: BlockWindowTitleFilter, title: String) -> Bool? {
        let text = String(title.prefix(windowTitleReadLimit))
        switch filter.match {
        case .prefix: return foldKeyword(text).hasPrefix(foldKeyword(filter.pattern))
        case .contains: return foldKeyword(text).contains(foldKeyword(filter.pattern))
        case .regex:
            guard let expression = titleExpression(filter.pattern) else { return false }
            let deadline = DispatchTime.now().uptimeNanoseconds &+ windowTitleRegexBudgetNanoseconds
            var found = false, timedOut = false
            expression.enumerateMatches(in: text, options: [.reportProgress], range: NSRange(text.startIndex..., in: text)) { result, _, stop in
                if result != nil { found = true; stop.pointee = true }
                else if DispatchTime.now().uptimeNanoseconds > deadline { timedOut = true; stop.pointee = true }
            }
            return found ? true : timedOut ? nil : false
        }
    }

    /// The conditions configured for `bundleIdentifier` in `lists` (active lists only, given by the controller).
    static func windowTitleFilters(_ lists: [BlockList]) -> [String: [BlockWindowTitleFilter]] {
        var result: [String: Set<BlockWindowTitleFilter>] = [:]
        for list in lists { for app in list.apps { if let filter = app.windowTitle { result[app.bundleIdentifier, default: []].insert(filter) } } }
        return result.mapValues { $0.sorted { $0.key < $1.key } }
    }

    /// Keys of the conditions the title matches; nil when the title is unreadable.
    static func matchingWindowTitleKeys(_ filters: [BlockWindowTitleFilter], readTitle: () -> String?) -> Set<String>? {
        guard !filters.isEmpty else { return nil }
        guard let title = readTitle() else { return nil }
        var keys = Set<String>(), timedOut = false
        for filter in filters {
            switch boundedMatch(filter, title: title) {
            case true?: keys.insert(filter.key)
            case false?: break
            case nil: timedOut = true
            }
        }
        // A condition out of time is unknown: with no clean match the title is unreadable. A clean match still
        // counts (the timed-out condition then reads as « no match », never weaker than unreadable).
        return timedOut && keys.isEmpty ? nil : keys
    }

    /// True when every title `narrow` accepts is accepted by `broad` too (nil = the whole app).
    static func titleFilter(_ broad: BlockWindowTitleFilter?, covers narrow: BlockWindowTitleFilter?) -> Bool {
        guard let broad else { return true }
        guard let narrow else { return false }
        if broad == narrow { return true }
        let wide = foldKeyword(broad.pattern), tight = foldKeyword(narrow.pattern)
        switch (broad.match, narrow.match) {
        case (.contains, .contains), (.contains, .prefix): return tight.contains(wide)
        case (.prefix, .prefix): return tight.hasPrefix(wide)
        default: return false
        }
    }

    /// Every rule of `narrow` is covered by a rule of `broad` for the same app (« stricter only » checks).
    static func appRules(_ broad: [BlockAppRule], cover narrow: [BlockAppRule]) -> Bool {
        narrow.allSatisfy { rule in
            broad.contains { $0.bundleIdentifier == rule.bundleIdentifier && titleFilter($0.windowTitle, covers: rule.windowTitle) }
        }
    }

    enum AppRuleMatch: Equatable { case none, whole, title(String), unmatched, unreadable
        var matched: Bool { switch self { case .whole, .title: return true; default: return false } }
    }

    static func appRuleMatch(_ target: BlockingObservation, list: BlockList, title: String? = nil) -> AppRuleMatch {
        let rules = list.apps.filter { $0.bundleIdentifier == target.bundleIdentifier }
        guard !rules.isEmpty else { return .none }
        if rules.contains(where: { $0.windowTitle == nil }) { return .whole }
        let filters = rules.compactMap(\.windowTitle)
        if let title {
            let results = filters.map { ($0, boundedMatch($0, title: title)) }
            if let hit = results.first(where: { $0.1 == true }) { return .title(hit.0.pattern) }
            return results.contains { $0.1 == nil } ? .unreadable : .unmatched
        }
        guard let keys = target.windowTitleMatches else { return .unreadable }
        return filters.first { keys.contains($0.key) }.map { .title($0.pattern) } ?? .unmatched
    }

    private final class TitleExpressions: @unchecked Sendable {
        let lock = NSLock()
        var values: [String: NSRegularExpression?] = [:]
    }
    private static let titleExpressions = TitleExpressions()
    /// Compiled once per pattern; an invalid or too long pattern is nil.
    static func titleExpression(_ pattern: String) -> NSRegularExpression? {
        guard pattern.count <= windowTitlePatternLimit else { return nil }
        let cache = titleExpressions
        cache.lock.lock(); defer { cache.lock.unlock() }
        if let known = cache.values[pattern] { return known }
        if cache.values.count >= 128 { cache.values.removeAll() }
        let compiled = try? NSRegularExpression(pattern: pattern)
        cache.values[pattern] = compiled
        return compiled
    }

    static func hasSites(_ list: BlockList) -> Bool { list.mode == .allowOnly || !list.sites.isEmpty || !(list.keywords ?? []).isEmpty }
    static func wouldBlock(_ target: BlockingObservation, list: BlockList) -> Bool {
        explain(target, list: list).blocked
    }

    /// Pure, per-list explanation; title is consumed only for this call and never returned.
    static func explain(_ target: BlockingObservation, list: BlockList, title: String? = nil) -> BlockingMatchExplanation {
        guard !exempt(target) else { return .init(blocked: false, reason: .exempt) }
        let appRule = appRuleMatch(target, list: list, title: target.isBrowser ? nil : title)
        let appMatch = appRule.matched
        if target.isBrowser {
            if list.mode == .block && appMatch {
                if case .title(let pattern) = appRule { return .init(blocked: true, reason: .windowTitle(pattern)) }
                return .init(blocked: true, reason: .appRule)
            }
            if target.isInternalPage { return .init(blocked: false, reason: .internalPage) }
            let rawURL = target.url
            let address = rawURL.flatMap { target.cutAddress.cut($0).address } // read once for all the rules of all the lists
            if list.mode == .block, let address,
               let rule = list.exceptions?.first(where: { matches($0, address: address) }) {
                return .init(blocked: false, reason: .exception(rule.pattern))
            }
            for keyword in list.keywords ?? [] {
                if let rawURL, matchesKeyword(keyword, folded: target.cutAddress.foldedText(rawURL)) { return .init(blocked: true, reason: .keyword(keyword, .url)) }
                if (!target.titleKeywordMatches.isEmpty && target.titleKeywordMatches.contains(foldKeyword(keyword))) || title.map({ matchesKeyword(keyword, text: $0) }) == true {
                    return .init(blocked: true, reason: .keyword(keyword, .title))
                }
            }
            guard rawURL != nil else { return .init(blocked: false, reason: .unreadableURL) }
            // Unsupported addresses match no rule: allowOnly still blocks them.
            if let address, let rule = list.sites.first(where: { matches($0, address: address) }) {
                return .init(blocked: list.mode == .block, reason: .siteRule(rule.pattern))
            }
            return .init(blocked: list.mode == .allowOnly, reason: list.mode == .allowOnly ? .unlistedSite : .noMatch)
        }
        switch appRule {
        case .whole: return .init(blocked: list.mode == .block, reason: .appRule)
        case .title(let pattern): return .init(blocked: list.mode == .block, reason: .windowTitle(pattern))
        case .none: return .init(blocked: list.mode == .allowOnly, reason: list.mode == .allowOnly ? .unlistedApp : .noMatch)
        case .unmatched: return .init(blocked: list.mode == .allowOnly, reason: list.mode == .allowOnly ? .unlistedWindowTitle : .noMatch)
        // Unreadable title: allowOnly fails closed (after the same 3 s grace as an unreadable address, in
        // `enforce`); a block list leaves the app alone.
        case .unreadable: return .init(blocked: list.mode == .allowOnly, reason: .unreadableTitle)
        }
    }

    static func explain(url: String?, title: String? = nil, list: BlockList) -> BlockingMatchExplanation {
        var target = BlockingObservation(bundleIdentifier: "", pid: -1, windowFrame: nil, isBrowser: true,
                                         url: url, privateWindow: false, at: .distantPast)
        target.isInternalPage = isInternalAddress(url?.lowercased() ?? "")
        return explain(target, list: list, title: title)
    }

    static func validate(_ document: BlockingDocument) -> Bool {
        guard document.version == 1, Set(document.lists.map(\.id)).count == document.lists.count,
              Set(document.sessions.map(\.id)).count == document.sessions.count else { return false }
        let rangeIDs = document.lists.flatMap { $0.program.ranges.map(\.id) }
        guard Set(rangeIDs).count == rangeIDs.count, Set(rangeIDs).isDisjoint(with: Set(document.sessions.map(\.id))) else { return false }
        for list in document.lists {
            guard !list.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  // The parsed patterns of `explain`: a save every 15 s does not normalize every site again (218 ms).
                  list.sites.allSatisfy({ SiteAddress.of(pattern: $0.pattern) != nil }),
                  (list.exceptions ?? []).allSatisfy({ SiteAddress.of(pattern: $0.pattern)?.normalized == $0.pattern }),
                  (list.keywords ?? []).count <= 50,
                  (list.keywords ?? []).allSatisfy({ keyword in normalizeKeyword(keyword).map { $0.utf8.elementsEqual(keyword.utf8) } ?? false }),
                  Set((list.keywords ?? []).map(foldKeyword)).count == (list.keywords ?? []).count,
                  list.reason.map({ normalizeReason($0) == $0 }) ?? true,
                  list.triggers.map({ validTriggers($0, list: list) }) ?? true,
                  list.earn.map({ $0.valid && list.quotaMinutesPerDay != nil }) ?? true,
                  list.softLimit.map({ $0.valid && list.quotaMinutesPerDay != nil }) ?? true,
                  list.apps.allSatisfy({ !$0.bundleIdentifier.isEmpty && ($0.windowTitle.map(validWindowTitle) ?? true) }),
                  (3...60).contains(list.delaySeconds), (1...60).contains(list.allowanceMinutes),
                  list.quotaMinutesPerDay.map({ (1...720).contains($0) }) ?? true,
                  list.breaks.map({ (1...12).contains($0.count) && (1...30).contains($0.minutes) }) ?? true,
                  list.program.ranges.allSatisfy({ !$0.weekdays.isEmpty && $0.weekdays.isSubset(of: Set(1...7))
                    && (0...1440).contains($0.startMinute) && (0...1440).contains($0.endMinute) }) else { return false }
        }
        let ids = Set(document.lists.map(\.id))
        guard document.sessions.allSatisfy({ session in
            if case .commitment(let id) = session.origin, (session.lock != .locked || session.id != id) { return false }
            if case .trigger(let id) = session.origin, (session.lock != .free || session.listIDs != [id]) { return false }
            if case .focus = session.origin { return false } // App Intents gate: no Focus support yet.
            if case .routine = session.origin { return false } // Computed from the routine, never written: an older build cannot read it.
            if case .until = session.origin { return false } // The same: computed from `untilRules`.
            return session.start < session.end && !session.listIDs.isEmpty && Set(session.listIDs).isSubset(of: ids)
        }),
            document.usage?.quotaSecondsUsed.values.allSatisfy({ $0.isFinite && $0 >= 0 }) ?? true,
            document.usage?.breaksTaken.values.allSatisfy({ $0 >= 0 }) ?? true,
            [document.usage?.slowDownShown, document.usage?.renounced, document.usage?.continued].allSatisfy({ $0?.values.allSatisfy { $0 >= 0 } ?? true }),
            document.usage.map(validPlusUsage) ?? true,
            document.usageHistory?.values.allSatisfy(validPlusUsage) ?? true,
            document.usageHistory.map({ $0.count <= 366 }) ?? true else { return false }
        // T-060 L2: profiles have unique ids and valid names. A reference to a missing profile is not refused here
        // (an unreadable profile is dropped at decoding; its rules count as « Verrouillé »): edits refuse new ones.
        let profiles = document.passwordProfiles ?? []
        guard profiles.count <= BlockPasswordProfile.maximumCount, Set(profiles.map(\.id)).count == profiles.count,
              profiles.allSatisfy({ BlockPasswordProfile.normalizedName($0.name) == $0.name }) else { return false }
        if let freeze = document.freeze { return freeze.end > freeze.start }
        return true
    }
}

enum BlockingSchedule {
    struct Window { var rangeID: UUID; var start: Date; var end: Date }
    /// `endPolicy`: a range ending in the repeated hour of a fall-back night ends at its first
    /// occurrence (blocking) or its last (the red screen keeps the old Braise schedules, T-048 B2).
    static func windows(of program: BlockProgram, at now: Date, calendar: Calendar = .current,
                        endPolicy: Calendar.RepeatedTimePolicy = .first) -> [Window] {
        guard !program.ranges.isEmpty else { return [] }
        let today = calendar.startOfDay(for: now)
        let key = Key(ranges: program.ranges.map { .init(id: $0.id, weekdays: $0.weekdays, start: $0.startMinute, end: $0.endMinute) },
                      today: today, calendar: calendar.identifier, zone: calendar.timeZone.identifier, endPolicy: endPolicy)
        return known.value(for: key) { compute(program, today: today, calendar: calendar, endPolicy: endPolicy) }
    }

    /// Everything the windows depend on. The hour is not in it: the same day gives the same ten days of windows.
    private struct Key: Hashable {
        struct Range: Hashable { var id: UUID; var weekdays: Set<Int>; var start: Int; var end: Int }
        var ranges: [Range]
        var today: Date
        var calendar: Calendar.Identifier
        var zone: String
        var endPolicy: Calendar.RepeatedTimePolicy
    }
    /// T-portage V1: about 50 calendar searches per range, asked by each refresh of the engine, each second by the timer
    /// capsule and by each line of the page « Blocage ». Computed once per program and per day. `computed`: tests.
    private static let known = BoundedMemo<Key, [Window]>(limit: 512)
    static var computed: Int { known.computed }

    private static func compute(_ program: BlockProgram, today: Date, calendar: Calendar, endPolicy: Calendar.RepeatedTimePolicy) -> [Window] {
        var result: [Window] = []
        for offset in -1...8 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: today) else { continue }
            for range in program.ranges where range.weekdays.contains(isoWeekday(day, calendar: calendar)) {
                guard let start = minute(range.startMinute, on: day, calendar: calendar),
                      let endDay = calendar.date(byAdding: .day, value: range.crossesMidnight ? 1 : 0, to: day),
                      let end = minute(range.endMinute, on: endDay, calendar: calendar, repeated: endPolicy), end > start else { continue }
                result.append(Window(rangeID: range.id, start: start, end: end))
            }
        }
        return result.sorted { $0.start < $1.start }
    }
    private static func minute(_ value: Int, on day: Date, calendar: Calendar,
                               repeated: Calendar.RepeatedTimePolicy = .first) -> Date? {
        if value == 1440 { return calendar.date(byAdding: .day, value: 1, to: day) }
        // Civil time, not 24-hour arithmetic: missing times advance; repeated times use first occurrence.
        return calendar.date(bySettingHour: value / 60, minute: value % 60, second: 0, of: day,
                             matchingPolicy: .nextTime, repeatedTimePolicy: repeated, direction: .forward)
    }
    static func currentWindow(of program: BlockProgram, at now: Date, calendar: Calendar = .current) -> Window? {
        var merged: [Window] = []
        for window in windows(of: program, at: now, calendar: calendar) {
            if let last = merged.last, window.start <= last.end {
                merged[merged.count - 1].end = max(last.end, window.end)
            } else { merged.append(window) }
        }
        return merged.first { $0.start <= now && now < $0.end }
    }
    static func nextStart(of program: BlockProgram, after now: Date, calendar: Calendar = .current) -> Date? {
        windows(of: program, at: now, calendar: calendar).first { $0.start > now }?.start
    }
    static func isoWeekday(_ date: Date, calendar: Calendar = .current) -> Int {
        let weekday = calendar.component(.weekday, from: date)
        return weekday == 1 ? 7 : weekday - 1
    }
}
#endif
