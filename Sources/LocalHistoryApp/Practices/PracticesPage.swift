#if os(macOS)
import LocalHistoryQueryCLI
import SwiftUI

/// « Bonnes pratiques » (T-portage C5): 44 practices with their proof and their study. The page needs no data.
@MainActor struct PracticesPage: View {
    enum Tab: Hashable {
        case forYou, topic(Practice.Topic)
        var title: String {
            switch self {
            case .forYou: return "Pour toi"
            case .topic(let topic): return topic.title
            }
        }
        static let all: [Tab] = [.forYou] + Practice.Topic.allCases.map(Tab.topic)
    }

    /// The gallery only: the tab the page starts on.
    static var start = Tab.forYou

    let select: (DashboardSection) -> Void
    var links: PracticesLinks
    @ObservedObject var store: PracticeStore
    @State private var tab = PracticesPage.start
    @State private var opened: Practice?
    @State private var steps: Int?

    init(select: @escaping (DashboardSection) -> Void, links: PracticesLinks? = nil, store: PracticeStore? = nil) {
        (self.select, self.links) = (select, links ?? .shared)
        _store = ObservedObject(wrappedValue: store ?? .shared)
    }

    private func status(_ practice: Practice) -> PracticeStatus { store.status(practice, links: links, steps: steps) }

    var body: some View {
        GeometryReader { area in
            ScrollView { content(width: area.size.width) }
        }
        .background(HomeTheme.canvas)
        .accessibilityIdentifier("practices-page")
        .onAppearWhenShown {
            store.reload()
            follow(store.request)
        }
        .onChange(of: store.request) { follow($0) }
        .taskWhenShown {
            let root = AppPaths.applicationSupportDirectory, now = GoalongToday.now
            let value = await Task.detached(priority: .utility) { PracticeSteps.average(root: root, now: now) }.value
            if value != steps { steps = value }
        }
        .sheet(item: $opened) { practice in
            PracticeSheet(practice: practice, steps: steps, links: links, store: store, select: select) { opened = nil }.goalongControls()
        }
    }

    private func follow(_ id: String?) {
        guard let id else { return }
        if let practice = Practice.find(id) { tab = .topic(practice.topic); opened = practice }
        DispatchQueue.main.async { store.request = nil }
    }

    private func content(width: CGFloat) -> some View {
        // Three cards only beside the full menu: a window of 900 has 836 points here, and one column.
        let columns = width <= 836 ? 1 : 3, layout = HomeLayout(width: width)
        return VStack(alignment: .leading, spacing: 20) {
            Text(GoalongPageName.of(.practices)).homeText(26, .medium, tracking: -0.6, HomeTheme.ink)
                .frame(height: HomeLayout.titleHeight).accessibilityAddTraits(.isHeader)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 20) { PracticeTabs(tab: $tab); Spacer(minLength: 0); PracticeKey() }
                VStack(alignment: .leading, spacing: 12) { PracticeTabs(tab: $tab); PracticeKey() }
            }
            if let notice = store.notice {
                BlocageNoticeCard(notice: .init(id: "practices-notice", text: notice, onClose: { store.notice = nil }))
            }
            switch tab {
            case .forYou:
                cards(columns: columns)
                list("Déjà dans tes journées", PracticeOrder.started(status: status))
            case .topic(let topic):
                list(nil, PracticeOrder.topic(topic, weak: false, status: status))
                list("Populaire, mais pas prouvé", PracticeOrder.topic(topic, weak: true, status: status))
            }
        }
        .frame(width: max(0, min(HomeLayout.column, width - 2 * layout.margin)), alignment: .leading)
        .padding(.top, layout.top).padding(.bottom, 56).frame(maxWidth: .infinity)
    }

    @ViewBuilder private func cards(columns: Int) -> some View {
        let shown = PracticeOrder.cards(measured: steps == nil ? [] : ["steps"], status: status)
        let cards = ForEach(shown) { practice in
            PracticeCard(practice: practice, text: practice.id == "steps" && steps != nil ? PracticeSteps.sentence(steps ?? 0) : practice.change) { opened = practice }
        }
        if columns == 1 { VStack(spacing: 14) { cards } } else {
            HStack(alignment: .top, spacing: 14) { cards }.fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private func list(_ title: String?, _ practices: [Practice]) -> some View {
        if !practices.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                if let title {
                    Text(title).homeText(14, .semibold, HomeTheme.ink).padding(.top, 18).padding(.bottom, 8).accessibilityAddTraits(.isHeader)
                }
                ForEach(Array(practices.enumerated()), id: \.element.id) { index, practice in
                    if index > 0 { Rectangle().fill(HomeTheme.subtle).frame(height: 1).accessibilityHidden(true) }
                    PracticeRow(practice: practice, status: status(practice)) { opened = practice }
                }
            }
            .padding(.horizontal, 25).padding(.vertical, 5).homeCard(shadow: true)
        }
    }
}

/// « Pour toi », then the six topics.
private struct PracticeTabs: View {
    @Binding var tab: PracticesPage.Tab
    @Environment(\.goalongReduceMotion) private var reduceMotion
    @Namespace private var space

    var body: some View {
        HStack(spacing: 2) {
            ForEach(PracticesPage.Tab.all, id: \.self) { value in
                let selected = value == tab
                Button {
                    withAnimation(reduceMotion ? nil : .timingCurve(0.32, 0.72, 0, 1, duration: 0.32)) { tab = value }
                } label: {
                    Text(value.title).homeText(12, .medium, selected ? HomeTheme.ink : HomeTheme.muted).lineLimit(1).fixedSize()
                        .padding(.horizontal, 11).frame(height: 25)
                        .background {
                            if selected {
                                RoundedRectangle(cornerRadius: 5, style: .continuous).fill(HomeTheme.thumb).shadow(color: HomeTheme.shadow, radius: 1, y: 1)
                                    .matchedGeometryEffect(id: "thumb", in: space)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("practices-tab-\(value.title)")
            }
        }
        .padding(3).background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(HomeTheme.sidebar))
        .accessibilityElement(children: .contain).accessibilityLabel("Sujet")
    }
}

/// What the dots mean.
private struct PracticeKey: View {
    var body: some View {
        HStack(spacing: 20) {
            ForEach([3, 2, 1], id: \.self) { level in
                HStack(spacing: 7) {
                    PracticeProof(level: level, gap: 7)
                    Text(Practice.levels[level] ?? "").homeText(12, HomeTheme.muted).lineLimit(1).fixedSize()
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Three dots, full up to the level.
struct PracticeProof: View {
    let level: Int
    var gap: CGFloat = 3
    var body: some View {
        HStack(spacing: gap) {
            ForEach(1...3, id: \.self) { index in Circle().fill(index <= level ? HomeTheme.health : HomeTheme.proofOff).frame(width: 7, height: 7) }
        }
        .accessibilityHidden(true)
    }

    /// People who do it are better off; nothing says it is the cause. Said on the practice itself.
    static let observed = "Observé, cause pas sûre"
    static func spoken(_ practice: Practice) -> String {
        practice.weak ? "pas prouvé" : "\((Practice.levels[practice.proof] ?? "").lowercased()), \(practice.proof) sur 3" + (practice.observed ? ", \(observed.lowercased())" : "")
    }
}

private struct PracticeCard: View {
    let practice: Practice
    let text: String
    let open: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 10) {
                Text(practice.title).homeText(16, .semibold, tracking: -0.3, HomeTheme.ink).lineSpacing(1.5)
                Text(text).homeText(13, HomeTheme.soft).lineSpacing(3.5)
                Spacer(minLength: 0)
                if practice.observed, !practice.weak { Text(PracticeProof.observed).homeText(12, HomeTheme.muted).lineLimit(1).padding(.bottom, -6) }
                HStack {
                    Text(practice.topic.title).homeText(12, HomeTheme.muted)
                    Spacer(minLength: 8)
                    PracticeProof(level: practice.proof)
                }
            }
            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: false)
            .padding(.top, 21).padding(.horizontal, 21).padding(.bottom, 19)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .homeCard(shadow: true)
            .overlay { if hovered { RoundedRectangle(cornerRadius: HomeTheme.cardRadius, style: .continuous).strokeBorder(HomeTheme.lineStrong, lineWidth: 1) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovered = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(practice.title). \(text) \(practice.topic.title), \(PracticeProof.spoken(practice)).")
        .accessibilityAddTraits(.isButton).accessibilityHint("Ouvre la fiche").accessibilityAction(.default, open)
        .accessibilityIdentifier("practice-card-\(practice.id)")
    }
}

/// The whole row opens the sheet.
private struct PracticeRow: View {
    let practice: Practice
    let status: PracticeStatus
    let open: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: open) {
            HStack(spacing: 18) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(practice.title).homeText(14, .medium, HomeTheme.ink).underline(hovered)
                    Text(practice.observed && !practice.weak ? "\(practice.gain) · \(PracticeProof.observed)" : practice.gain).homeText(12, HomeTheme.muted)
                }
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                if let words = status.words { PracticeStateLabel(words: words, ticked: status.isStarted) }
                if !practice.weak { PracticeProof(level: practice.proof).frame(width: 29, alignment: .trailing) }
            }
            .padding(.vertical, 9).frame(minHeight: 61).contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovered = $0 }.opacity(status == .refused ? 0.6 : 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([practice.title, practice.gain, status.words, PracticeProof.spoken(practice)].compactMap { $0 }.joined(separator: ". "))
        .accessibilityAddTraits(.isButton).accessibilityHint("Ouvre la fiche").accessibilityAction(.default, open)
        .accessibilityIdentifier("practice-row-\(practice.id)")
    }
}

/// « ✓ Dans tes habitudes ».
struct PracticeStateLabel: View {
    let words: String
    let ticked: Bool
    var size: CGFloat = 12
    var color: Color = HomeTheme.soft
    var body: some View {
        HStack(spacing: 4) {
            if ticked { HomeIcon(path: HomeIcons.check, size: size, stroke: 2).foregroundStyle(color) }
            Text(words).homeText(size, color).lineLimit(1).fixedSize()
        }
    }
}
#endif
