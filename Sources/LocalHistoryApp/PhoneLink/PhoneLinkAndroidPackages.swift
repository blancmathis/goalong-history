#if os(macOS)
import Foundation

/// T-c1 G: the Android packages that stand for a list's Mac apps and sites (`androidPackages` of
/// GET /v1/block-lists). The phone's app adds up their foreground time: its part of the list's shared quota.
/// Same table and same rule as `goalong-phone-sync` (MAC_APPS, SITE_APPS, `site_apps`, `convert`), copied on
/// 2026-12-09: a change there must come here too.
enum PhoneLinkAndroidPackages {
    /// Mac app → Android packages. Absent: nothing on the phone.
    static let macApps: [String: [String]] = [
        "com.openai.codex": ["com.openai.chatgpt"],
        "com.apple.Music": ["com.apple.android.music"],
        "com.apple.podcasts": ["com.google.android.apps.youtube.music"],
    ]

    private static let youtube = "com.google.android.youtube"
    private static let x = "com.twitter.android"
    /// Site pattern → Android packages blocked with the site. Key = the exact pattern, or a host alone.
    /// An absent pattern is a site only (linkedin.com/feed: the app stays, for its messages).
    /// "<package>#shorts" = one tab of the app only.
    static let siteApps: [String: [String]] = [
        "youtube.com": [youtube], "youtu.be": [youtube], "m.youtube.com": [youtube],
        "youtube.com/shorts": [youtube + "#shorts"],
        "instagram.com": ["com.instagram.android"],
        "reddit.com": ["com.reddit.frontpage"],
        "twitch.tv": ["tv.twitch.android.app"],
        "x.com/home": [x], "x.com/explore": [x], "x.com/notifications": [x], "x.com/search": [x],
        "twitter.com/home": [x], "twitter.com/explore": [x], "twitter.com/notifications": [x], "twitter.com/search": [x],
        "tiktok.com": ["com.zhiliaoapp.musically", "com.ss.android.ugc.trill"],
        "snapchat.com": ["com.snapchat.android"],
        "netflix.com": ["com.netflix.mediaclient"],
        "disneyplus.com": ["com.disney.disneyplus"],
        "primevideo.com": ["com.amazon.avod.thirdpartyclient"],
        "canalplus.com": ["com.canal.android.canal"],
        "dailymotion.com": ["com.dailymotion.dailymotion"],
        "facebook.com": ["com.facebook.katana", "com.facebook.lite"],
        "threads.net": ["com.instagram.barcelona"], "threads.com": ["com.instagram.barcelona"],
        "bsky.app": ["xyz.blueskyweb.app"],
        "9gag.com": ["com.ninegag.android.app"],
        "chess.com": ["com.chess"],
        "lichess.org": ["org.lichess.mobileV2", "org.lichess.mobileapp"],
    ]

    /// The packages of one site pattern. A host alone also takes its domain's entry (www.instagram.com).
    static func siteApps(_ pattern: String) -> [String] {
        let trimmed = pattern.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if let exact = siteApps[trimmed] { return exact }
        guard !trimmed.contains("/") else { return [] }
        // Longest host first: the same answer at every run when two entries could match.
        for host in siteApps.keys.sorted(by: { ($0.count, $0) > ($1.count, $1) })
        where !host.contains("/") && (trimmed == host || trimmed.hasSuffix("." + host)) {
            return siteApps[host] ?? []
        }
        return []
    }

    /// A list's packages, sorted, each once. A blocked site also stands for its app; in « autoriser seulement » an
    /// allowed site allows the site only, so only the apps count. A one-tab entry ("#shorts") is left out:
    /// Android's usage data knows the app, not the tab.
    static func packages(_ list: BlockList) -> [String] {
        var result = Set(list.apps.flatMap { macApps[$0.bundleIdentifier] ?? [] })
        if list.mode == .block { result.formUnion(list.sites.flatMap { siteApps($0.pattern) }) }
        return result.filter { !$0.contains("#") }.sorted()
    }

    /// Lot R (`androidParts`): the one-tab entries of a blocking list (« Shorts seul »: `youtube.com/shorts`), as
    /// package and part. A package the list already blocks whole is not repeated. Sorted, each once.
    static func parts(_ list: BlockList) -> [(package: String, part: String)] {
        guard list.mode == .block else { return [] }
        let whole = Set(packages(list))
        var seen = Set<String>(), result: [(package: String, part: String)] = []
        for entry in list.sites.flatMap({ siteApps($0.pattern) }).sorted() {
            let pieces = entry.split(separator: "#", maxSplits: 1).map(String.init)
            guard pieces.count == 2, !pieces[1].isEmpty, !whole.contains(pieces[0]), seen.insert(entry).inserted else { continue }
            result.append((package: pieces[0], part: pieces[1]))
        }
        return result
    }
}
#endif
