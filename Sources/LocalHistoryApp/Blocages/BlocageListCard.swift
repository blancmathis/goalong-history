#if os(macOS)
import AppKit
import LocalHistoryCore
import SwiftUI

/// An app or a site of a list: its logo and its name on a grey ground.
struct BlocageItemPill: View {
    let item: BlockingItem
    var onRemove: (() -> Void)?

    static func name(_ item: BlockingItem) -> String {
        switch item {
        case .site(let host): return GoalongActivityPresentation.displayName(host)
        case .app(let app): return app.name
        case .symbol: return ""
        }
    }

    /// The width it takes, without a layout pass: the card counts what fits in two rows.
    static func width(_ item: BlockingItem) -> CGFloat {
        let text = (name(item) as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12, weight: .medium)]).width
        return 9 + 16 + 6 + ceil(text) + 9
    }

    var body: some View {
        HStack(spacing: 6) {
            BlockingIconStack(items: [item], size: 16)
            Text(Self.name(item)).homeText(12, .medium, HomeTheme.ink).lineLimit(1).truncationMode(.middle)
            if let onRemove {
                Button(action: onRemove) { HomeIcon(path: HomeIcons.close, size: 11, stroke: 2).foregroundStyle(HomeTheme.muted).frame(width: 16, height: 24).contentShape(Rectangle()) }
                    .buttonStyle(.plain).accessibilityLabel("Retirer \(Self.name(item))")
            }
        }
        .padding(.leading, 9).padding(.trailing, onRemove == nil ? 9 : 5).frame(height: 24)
        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(HomeTheme.chip))
        .accessibilityElement(children: onRemove == nil ? .combine : .contain)
    }
}

/// A list: its name, what it holds (two rows at most), then the rules that use it.
struct BlocageListCard: View {
    let list: BlockList
    /// The rules that use the list.
    let uses: Int
    let locked: Bool
    let width: CGFloat

    static let padding: CGFloat = 20
    static let gap: CGFloat = 6

    static func items(_ list: BlockList) -> [BlockingItem] { list.sites.map { .site($0.pattern) } + list.apps.map { .app($0) } }

    /// How many pills fit in two rows of `width`, keeping the place of « +N » when some are left out.
    static func fitting(_ widths: [CGFloat], in width: CGFloat, rows: Int = 2, more: CGFloat = 40) -> Int {
        func fits(_ count: Int) -> Bool {
            var row = 1, x: CGFloat = 0
            for value in widths.prefix(count) + (count < widths.count ? [more] : []) {
                let next = x == 0 ? value : x + gap + value
                if next > width, x > 0 { row += 1; x = value } else { x = next }
                if row > rows { return false }
            }
            return true
        }
        return (0...widths.count).reversed().first(where: fits) ?? 0
    }

    static func footer(_ list: BlockList, uses: Int) -> String {
        var parts: [String] = []
        if list.mode == .allowOnly { parts.append("Reste ouvert") }
        if let quota = list.quotaMinutesPerDay { parts.append("\(BlockingFormat.duration(minutes: quota)) par jour") }
        let use = uses == 0 ? "Pas encore utilisée" : "Utilisée par \(FrenchCount.count(uses, "règle", "règles"))"
        parts.append(parts.isEmpty ? use : use.prefix(1).lowercased() + use.dropFirst())
        return parts.joined(separator: " · ")
    }

    var body: some View {
        let items = Self.items(list)
        let shown = Self.fitting(items.map(BlocageItemPill.width), in: width - 2 * Self.padding)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Text(list.name).homeText(15, .semibold, HomeTheme.ink).lineLimit(1)
                if locked {
                    Image(systemName: "lock").font(.system(size: 11, weight: .semibold)).foregroundStyle(HomeTheme.muted).accessibilityLabel("Verrouillée")
                }
            }
            if items.isEmpty {
                Text(emptyText).homeText(12, HomeTheme.muted).frame(height: 24, alignment: .leading)
            } else {
                BlockingFlow(spacing: Self.gap) {
                    ForEach(Array(items.prefix(shown).enumerated()), id: \.offset) { _, item in BlocageItemPill(item: item) }
                    if shown < items.count {
                        Text("+\(items.count - shown)").homeText(12, .medium, HomeTheme.muted).monospacedDigit().padding(.horizontal, 9).frame(height: 24)
                            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(HomeTheme.chip))
                    }
                }
            }
            Text(Self.footer(list, uses: uses)).homeText(12, HomeTheme.muted).lineLimit(1).frame(maxHeight: .infinity, alignment: .bottom)
        }
        .padding(.vertical, 18).padding(.horizontal, Self.padding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var emptyText: String {
        if let words = list.keywords?.count, words > 0 { return FrenchCount.count(words, "mot-clé", "mots-clés") }
        return list.mode == .allowOnly ? "Rien : tout le reste est masqué" : "Vide pour l’instant"
    }
}
#endif
