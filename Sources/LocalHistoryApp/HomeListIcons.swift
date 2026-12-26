#if os(macOS)
import SwiftUI

/// What a list holds, in pictures: each logo once (youtube.com and youtu.be are one), real pictures before letters.
enum HomeListIcons {
    static func items(_ lists: [BlockList]) -> [BlockingItem] {
        var seen = Set<String>()
        let all = BlockingIconCluster.items(for: lists).filter { item in
            guard case .site(let host) = item else { return true }
            return seen.insert(SiteLogos.name(for: host) ?? SharingSubjectKey.normalizedHost(host)).inserted
        }
        return all.filter(hasPicture) + all.filter { !hasPicture($0) }
    }
    static func hasPicture(_ item: BlockingItem) -> Bool {
        switch item {
        case .site(let host): return SiteLogos.name(for: host) != nil
        case .app(let app): return AppIconView.icon(bundleIdentifier: app.bundleIdentifier) != nil
        case .symbol: return false
        }
    }
}

/// The lists that block now: three pictures, then how many more.
struct HomeListStack: View {
    let lists: [BlockList]
    var body: some View {
        let items = HomeListIcons.items(lists)
        if items.isEmpty { BlockingIconCluster(lists: lists, size: 16, limit: 3, overflowFont: 11) } else {
            BlockingIconStack(items: Array(items.prefix(3)), size: 16, overflow: max(0, items.count - 3), overflowFont: 11)
        }
    }
}

/// One list, one square: its picture, or its first four in a folder like on a phone.
struct HomeListIcon: View {
    let list: BlockList
    var size: CGFloat = 20

    var body: some View {
        let items = HomeListIcons.items([list]), pictures = items.filter(HomeListIcons.hasPicture)
        if pictures.count > 1 { folder(Array(pictures.prefix(4))) } else if let first = items.first {
            BlockingIconStack(items: [first], size: size)
        } else { BlockingIconCluster(lists: [list], size: size, limit: 1) }
    }

    private func folder(_ items: [BlockingItem]) -> some View {
        let mini = size * 0.4, gap = size * 0.06
        return VStack(alignment: .leading, spacing: gap) {
            ForEach([0, 2], id: \.self) { start in
                HStack(spacing: gap) {
                    ForEach(start..<start + 2, id: \.self) { index in
                        if index < items.count { picture(items[index], mini) } else { Color.clear.frame(width: mini, height: mini) }
                    }
                }
            }
        }
        .frame(width: size, height: size)
        .background(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous).fill(HomeTheme.chip))
        .overlay(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous).strokeBorder(HomeTheme.ink.opacity(0.11), lineWidth: 1))
        .accessibilityHidden(true)
    }
    @ViewBuilder private func picture(_ item: BlockingItem, _ side: CGFloat) -> some View {
        switch item {
        case .site(let host): if let logo = SiteLogos.image(for: host) { SiteLogoTile(image: logo, size: side) }
        case .app(let app): AppIconView(bundleIdentifier: app.bundleIdentifier, appName: app.name, size: side)
        case .symbol: EmptyView()
        }
    }
}
#endif
