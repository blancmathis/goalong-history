#if os(macOS)
import LocalHistoryCore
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

/// One « Moins de » of Objectifs, with its day.
struct HomeLess: Identifiable, Equatable {
    let limit: LessLimit
    let day: LessRules.Day
    var id: UUID { limit.id }
    /// « – »: a day Goalong did not see is not a zero.
    var usedText: String { day.isKnown ? LessText.minutes(day.minutes) : "–" }
    var limitText: String { LessText.minutes(day.maximum) }
    var fraction: Double { day.isKnown ? day.fraction : 0 }
    var spoken: String { "\(limit.thing.name) : \(day.isKnown ? "\(usedText) sur \(limitText)" : "pas de mesure, \(limitText) au plus") aujourd’hui" }
}

/// « Réduire »: used / allowed today, for the lists that have a daily time, then for each « Moins de ».
struct HomeLimitsCard: View {
    let values: [HomeLimit]
    var less: [HomeLess] = []
    let columns: Int
    /// Inside the card « Objectifs »: no ground of its own.
    var bare = false
    let onOpen: () -> Void
    var onLess: () -> Void = {}

    var body: some View {
        if bare { content } else { content.padding(.horizontal, 24).padding(.vertical, 20).homeCard() }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 6) {
                Text("Réduire").homeText(14, .semibold, tracking: -0.1, HomeTheme.ink)
                Text("Aujourd’hui").homeText(14, HomeTheme.muted)
            }.accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: min(columns, max(1, values.count + less.count))), spacing: 10) {
                ForEach(values) { value in
                    tile(value.list.name, value.usedText, value.limitText, value.fraction, isOver: value.isOver,
                         spoken: "\(value.list.name) : \(value.usedText) sur \(value.limitText) aujourd’hui", onOpen) { HomeListIcon(list: value.list) }
                }
                ForEach(less) { value in
                    tile(value.limit.thing.name, value.usedText, value.limitText, value.fraction, isOver: value.day.mark == .over, spoken: value.spoken, onLess) {
                        BlockingIconStack(items: [value.limit.thing.item], size: 20)
                    }.accessibilityIdentifier("home-less-\(value.limit.thing.key)")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain).accessibilityIdentifier("home-limits")
    }

    private func tile(_ name: String, _ used: String, _ limit: String, _ fraction: Double, isOver: Bool, spoken: String, _ action: @escaping () -> Void,
                      @ViewBuilder icon: () -> some View) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    icon()
                    Text(name).homeText(13, HomeTheme.active).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 8)
                    HStack(spacing: 0) {
                        Text(used).homeText(13, .medium, HomeTheme.ink)
                        Text(" / " + limit).homeText(12, HomeTheme.muted)
                    }.monospacedDigit().fixedSize()
                }.frame(height: 20)
                HomeBar(fraction: fraction, color: isOver ? HomeTheme.muted : HomeTheme.rest, height: 4)
            }
            .padding(.horizontal, 13).padding(.vertical, 11)
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(HomeTheme.border, lineWidth: 1))
        }
        .buttonStyle(HomeRowButtonStyle()).accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton)
        .accessibilityAction { action() }.accessibilityLabel(spoken)
    }
}

/// The seven longest apps and sites of the period. Always there: it is the way to Activité.
struct HomeActivityCard: View {
    let period: HomePeriod
    let usage: [HomeSummary.Usage]
    /// In the place of the rows when there is none.
    let message: String
    let onOpen: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 12) {
                Text(period.activityTitle).homeText(14, .semibold, tracking: -0.1, HomeTheme.ink).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button(action: onOpen) {
                    HStack(spacing: 5) { Text("Toute l’activité"); HomeIcon(path: HomeIcons.arrow, size: 11, stroke: 2.2) }
                }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("home-all-activity")
            }.frame(height: 20)
            if usage.isEmpty {
                Text(message).homeText(13, HomeTheme.soft)
            } else {
                VStack(spacing: 13) { ForEach(usage) { row($0) } }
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
                    Text(item.displayName).homeText(13, item.dominantClass == .other ? HomeTheme.muted : HomeTheme.active).truncationMode(.tail)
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

/// Where Otto stands on Accueil: a page that opens keeps his place while it reads, if he had something to say last time.
@MainActor enum HomeOttoPlace {
    /// His line: two lines of text and its margins.
    static let height: CGFloat = 62
    private static let key = "goalong.home.ottoWasThere"
    #if DEBUG
    /// Tests only: what the last opening left.
    static var fixed: Bool?
    #endif
    static var wasThere: Bool {
        #if DEBUG
        if let fixed { return fixed }
        #endif
        return GoalongTestEnvironment.isXCTest ? true : GoalongDefaults.standard.object(forKey: key) as? Bool ?? true
    }
    static func keep(_ value: Bool) {
        guard !GoalongTestEnvironment.isXCTest, GoalongDefaults.standard.object(forKey: key) as? Bool != value else { return }
        GoalongDefaults.standard.set(value, forKey: key)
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
        "C’est " + GoalongUIFormat.number(Int((seconds / max(1, total) * 100).rounded())) + " % de ton temps mesuré. Travail ou pas ?"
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
