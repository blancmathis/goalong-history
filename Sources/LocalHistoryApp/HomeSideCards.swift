#if os(macOS)
import SwiftUI

/// Right of the time card: today's and this week's commitments. Never drawn without one.
struct HomeCommitmentsCard: View {
    let values: [HomeCommitment]
    /// Under the time card: the whole width, side by side.
    var spread = false
    let onOpen: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Engagements").homeText(14, .semibold, tracking: -0.1, HomeTheme.ink).accessibilityAddTraits(.isHeader).padding(.bottom, 4)
            (spread ? AnyLayout(HStackLayout(alignment: .top, spacing: 40)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 6))) {
                ForEach(values) { row($0) }
            }
            if !spread { Spacer(minLength: 0) }
        }
        .padding(.top, 18).padding(.horizontal, spread ? 24 : 20).padding(.bottom, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).homeCard()
        .accessibilityElement(children: .contain).accessibilityIdentifier("home-commitments")
    }

    private func row(_ value: HomeCommitment) -> some View {
        Button(action: onOpen) {
            HStack(alignment: .top, spacing: 10) {
                ring(value).padding(.top, 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(value.title).homeText(13, .medium, HomeTheme.active).lineLimit(2).multilineTextAlignment(.leading)
                    Text(value.period).homeText(12, HomeTheme.muted)
                    HomeBar(fraction: value.fraction).padding(.vertical, 5)
                    Text(value.progress).homeText(12, HomeTheme.soft).monospacedDigit()
                }
                Spacer(minLength: 0)
            }.padding(.vertical, 7)
        }
        .buttonStyle(HomeRowButtonStyle(spread: 8)).accessibilityElement(children: .combine)
    }

    @ViewBuilder private func ring(_ value: HomeCommitment) -> some View {
        if value.isDone { HomeTick(done: true).scaleEffect(0.8).frame(width: 16, height: 16) } else {
            ZStack {
                Circle().strokeBorder(HomeTheme.track, lineWidth: 2.5)
                Circle().inset(by: 1.25).trim(from: 0, to: value.fraction)
                    .stroke(HomeTheme.lime, style: StrokeStyle(lineWidth: 2.5, lineCap: .round)).rotationEffect(.degrees(-90))
            }.frame(width: 16, height: 16).accessibilityHidden(true)
        }
    }
}

/// « Réduire »: used / allowed today, for the lists that have a daily time.
struct HomeLimitsCard: View {
    let values: [HomeLimit]
    let columns: Int
    let onOpen: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 6) {
                Text("Réduire").homeText(14, .semibold, tracking: -0.1, HomeTheme.ink)
                Text("Aujourd’hui").homeText(14, HomeTheme.muted)
            }.accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: min(columns, max(1, values.count))), spacing: 10) {
                ForEach(values) { tile($0) }
            }
        }
        .padding(.horizontal, 24).padding(.top, 20).padding(.bottom, 20)
        .frame(maxWidth: .infinity, alignment: .leading).homeCard()
        .accessibilityElement(children: .contain).accessibilityIdentifier("home-limits")
    }

    /// One icon says which list it is; the page « Garde-fous » has them all.
    private static func sample(_ list: BlockList) -> BlockList {
        var value = list
        value.apps = Array(list.apps.prefix(1)); value.sites = list.apps.isEmpty ? Array(list.sites.prefix(1)) : []
        return value
    }

    private func tile(_ value: HomeLimit) -> some View {
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    BlockingIconCluster(lists: [Self.sample(value.list)], size: 20, limit: 1)
                    Text(value.list.name).homeText(13, HomeTheme.active).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 8)
                    HStack(spacing: 0) {
                        Text(value.usedText).homeText(13, .medium, HomeTheme.ink)
                        Text(" / " + value.limitText).homeText(12, HomeTheme.muted)
                    }.monospacedDigit().fixedSize()
                }.frame(height: 20)
                HomeBar(fraction: value.fraction, color: value.isOver ? HomeTheme.muted : HomeTheme.rest, height: 4)
            }
            .padding(.horizontal, 13).padding(.vertical, 11)
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(HomeTheme.border, lineWidth: 1))
        }
        .buttonStyle(HomeRowButtonStyle()).accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton)
        .accessibilityLabel("\(value.list.name) : \(value.usedText) sur \(value.limitText) aujourd’hui")
    }
}

/// The seven longest apps and sites of the period.
struct HomeActivityCard: View {
    let summary: HomeSummary
    let onOpen: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 12) {
                Text(summary.period.activityTitle).homeText(14, .semibold, tracking: -0.1, HomeTheme.ink).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button(action: onOpen) {
                    HStack(spacing: 5) { Text("Toute l’activité"); HomeIcon(path: HomeIcons.arrow, size: 11, stroke: 2.2) }
                }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("home-all-activity")
            }.frame(height: 20)
            if summary.usage.isEmpty {
                Text("Rien pour l’instant. Ça se remplit tout seul pendant que vous travaillez.").homeText(13, HomeTheme.soft)
            } else {
                VStack(spacing: 13) { ForEach(summary.usage) { row($0) } }
            }
        }
        .padding(.horizontal, 24).padding(.vertical, 22)
        .frame(maxWidth: .infinity, alignment: .leading).homeCard()
        .accessibilityElement(children: .contain).accessibilityIdentifier("home-activity")
    }

    private func row(_ value: HomeSummary.Usage) -> some View {
        let item = value.item, source = item.isWebsite ? "Site web" : "Mac"
        return HStack(spacing: 12) {
            HStack(spacing: 10) {
                GoalongActivityUsageIcon(item: item, size: 28)
                VStack(alignment: .leading, spacing: 0) {
                    Text(item.displayName).homeText(13, HomeTheme.active).truncationMode(.tail)
                    Text(source).homeText(12, HomeTheme.muted)
                }.lineLimit(1)
            }.frame(width: 148, alignment: .leading)
            HomeBar(fraction: value.share * 0.78, color: Self.color(item), height: 6)
            Text(GoalongAnalyticsFormatting.duration(item.seconds)).homeText(12, HomeTheme.soft).monospacedDigit().lineLimit(1)
                .frame(width: 84, alignment: .trailing)
        }
        .frame(height: 31).accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.displayName), \(source) : \(GoalongAnalyticsFormatting.duration(item.seconds)), \(item.classLabel)")
        .help(item.classLabel)
    }

    /// The class that covers most of it: lime for work, greys for the rest.
    static func color(_ item: GoalongActivityUsageItem) -> Color {
        switch item.dominantClass {
        case .work: return HomeTheme.lime
        case .other: return HomeTheme.rest
        default: return HomeTheme.unclassified
        }
    }
}

/// Otto speaks only when there is one real thing to decide.
struct HomeOttoLine: View {
    let seconds: TimeInterval
    let total: TimeInterval
    let period: HomePeriod
    /// False while the questions are being read: the click would not know where to go.
    let isReady: Bool
    let onClassify: () -> Void
    private var share: String {
        "C’est " + GoalongUIFormat.number(Int((seconds / max(1, total) * 100).rounded())) + " % de votre temps mesuré. Travail ou pas ?"
    }

    var body: some View {
        HStack(alignment: .center, spacing: 20) {
            HomeOtto(width: 62).foregroundStyle(HomeTheme.ink)
            VStack(alignment: .leading, spacing: 3) {
                Text("Il reste \(GoalongAnalyticsFormatting.duration(seconds)) à classer \(period.phrase).")
                    .homeText(16.5, .medium, tracking: -0.2, HomeTheme.strong)
                Text(share).homeText(14, HomeTheme.body)
            }.fixedSize(horizontal: false, vertical: true).accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            Button("Classer", action: onClassify).buttonStyle(HomeSecondaryButtonStyle(tall: true)).disabled(!isReady)
                .accessibilityIdentifier("home-classify")
        }
        .padding(.top, 12).padding(.bottom, 10)
        .accessibilityElement(children: .contain).accessibilityIdentifier("home-otto")
    }
}
#endif
