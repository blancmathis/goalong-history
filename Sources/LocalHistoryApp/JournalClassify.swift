#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// The applications and the sites whose time nobody classified, the longest first. An answer is the « Toujours pour … »
/// of the Journal: it holds for every day, and one given to a single window stays stronger.
struct JournalClassify: Equatable {
    struct Place: Identifiable, Equatable {
        let id: String
        let scope: GoalongWorkSource
        let target: String
        /// As it was measured: the label of the rule.
        let name: String
        let application: String?
        let bundleIdentifier: String?
        let host: String?
        var seconds: TimeInterval
        var title: String { JournalText.name(application: application, host: host) }
    }
    let places: [Place]
    /// Windows no rule can name: a browser without its site, a time without its application.
    let rest: TimeInterval
    var total: TimeInterval { places.reduce(rest) { $0 + $1.seconds } }

    init(_ days: [GoalongTrendDay]) {
        let browsers = days.reduce(into: Set<String>()) { $0.formUnion($1.browsers) }
        var found: [String: Place] = [:], rest: TimeInterval = 0
        for use in days.flatMap(\.toClassify) {
            let seconds = use.parts.unclassified
            guard !use.name.isEmpty, use.isWebsite || !browsers.contains(use.id) else { rest += seconds; continue }
            let target = Self.target(use), id = Self.id(use)
            found[id, default: Place(id: id, scope: use.isWebsite ? .site : .application, target: target, name: use.name,
                                     application: use.isWebsite ? nil : use.name, bundleIdentifier: use.bundleIdentifier,
                                     host: use.isWebsite ? use.name : nil, seconds: 0)].seconds += seconds
        }
        places = found.values.sorted { $0.seconds == $1.seconds ? $0.id < $1.id : $0.seconds > $1.seconds }
        self.rest = rest
    }
    private static func target(_ use: GoalongTrendDay.Use) -> String {
        use.isWebsite ? GoalongWorkRule.siteTarget(use.name)
            : GoalongWorkRule.applicationTarget(application: use.name, bundleIdentifier: use.bundleIdentifier)
    }
    /// The place an application or a site of a list stands for.
    static func id(_ use: GoalongTrendDay.Use) -> String { (use.isWebsite ? "site:" : "app:") + target(use) }
    /// The place that was clicked comes first; unknown or nil changes nothing.
    func starting(with id: String?) -> JournalClassify {
        guard let id, let index = places.firstIndex(where: { $0.id == id }) else { return self }
        var places = places
        places.insert(places.remove(at: index), at: 0)
        return JournalClassify(places: places, rest: rest)
    }
    private init(places: [Place], rest: TimeInterval) { self.places = places; self.rest = rest }
    /// What was just answered leaves at once; the days are read again after.
    func without(_ answered: Set<String>) -> JournalClassify {
        JournalClassify(places: places.filter { !answered.contains($0.id) }, rest: rest)
    }
}

extension JournalClassify.Place {
    /// Writes the rule. Nil when it was refused (a rule in force counts on this answer); else how to take it back.
    @MainActor func answer(_ verdict: GoalongWorkVerdict, day: Date, store: GoalongWorkStore = .shared) -> GoalongWorkAnswering.Undo? {
        let written = GoalongWorkAgent.dayString(day), scope = scope, target = target, name = name
        let previous = store.rules.first { $0.scope == scope && $0.target == target }
        store.setRule(scope: scope, target: target, label: name, verdict: verdict, day: written)
        guard store.rules.contains(where: { $0.scope == scope && $0.target == target && $0.assignment.verdict == verdict }) else { return nil }
        return GoalongWorkAnswering.Undo {
            store.setRule(scope: scope, target: target, label: previous?.label ?? name, verdict: previous?.assignment.verdict,
                          task: previous?.assignment.task, day: previous?.day ?? written)
        }
    }
}

/// « Classer » and « Préciser »: one line by application or site, « Travail » or « Hors travail » on each.
struct JournalClassifySheet: View {
    let days: [GoalongTrendDay]
    /// The place clicked in a list: shown first.
    var first: String? = nil
    let onClose: () -> Void
    @ObservedObject private var work = GoalongWorkStore.shared
    @State private var answered: Set<String> = []
    @State private var last: (place: JournalClassify.Place, verdict: GoalongWorkVerdict, undo: GoalongWorkAnswering.Undo)?
    @State private var refused: String?
    @State private var showsAll = false
    static let limit = 12

    var body: some View {
        let left = JournalClassify(days).without(answered).starting(with: first)
        let shown = showsAll ? left.places : Array(left.places.prefix(Self.limit))
        VStack(alignment: .leading, spacing: 0) {
            BlocageSheetHeader(title: Self.title(left.total), onClose: onClose)
            Text("Travail ou pas ? Ta réponse vaut pour tous les jours.").homeText(13, HomeTheme.muted).padding(.top, 4).padding(.bottom, 12)
            if left.places.isEmpty { nothing(left) } else {
                HomeLine()
                GoalongSheetScroll(cap: 440) {
                    VStack(spacing: 0) {
                        ForEach(Array(shown.enumerated()), id: \.element.id) { index, place in
                            if index > 0 { HomeLine() }
                            row(place)
                        }
                        if left.places.count > shown.count {
                            Button("Tout voir (\(left.places.count))") { showsAll = true }.buttonStyle(HomeLinkButtonStyle())
                                .frame(maxWidth: .infinity).padding(.vertical, 8).accessibilityIdentifier("classify-more")
                        }
                        if left.rest >= 60 { Text(Self.rest(left.rest)).homeText(12, HomeTheme.muted).fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 10) }
                    }
                }
            }
            HomeLine()
            foot
        }
        .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 12)
        .frame(width: 560, alignment: .leading).background(HomeTheme.card)
        .accessibilityElement(children: .contain).accessibilityIdentifier("classify-sheet")
    }

    static func title(_ seconds: TimeInterval) -> String {
        seconds >= 60 ? "\(DashboardFormatters.duration(seconds: seconds)) à classer" : "Tout est classé"
    }
    static func rest(_ seconds: TimeInterval) -> String {
        "\(DashboardFormatters.duration(seconds: seconds)) sans site connu : ces fenêtres se classent une par une, dans le Journal du jour."
    }

    private func nothing(_ left: JournalClassify) -> some View {
        Text(left.rest >= 60 ? Self.rest(left.rest) : "Plus rien à décider sur cette période.").homeText(13, HomeTheme.soft)
            .fixedSize(horizontal: false, vertical: true).padding(.vertical, 18).accessibilityIdentifier("classify-empty")
    }

    private func row(_ place: JournalClassify.Place) -> some View {
        HStack(spacing: 10) {
            JournalPlaceIcon(application: place.application, bundleIdentifier: place.bundleIdentifier, host: place.host)
            Text(place.title).homeText(13, .medium, HomeTheme.ink).lineLimit(1).truncationMode(.middle).help(place.title)
            Spacer(minLength: 8)
            Text(DashboardFormatters.duration(seconds: place.seconds)).homeText(12, HomeTheme.muted).monospacedDigit().lineLimit(1).fixedSize()
            Button("Travail") { answer(place, .work) }.buttonStyle(HomeSecondaryButtonStyle())
                .accessibilityLabel("\(place.title) : travail").accessibilityIdentifier("classify-work")
            Button("Hors travail") { answer(place, .other) }.buttonStyle(HomeSecondaryButtonStyle())
                .accessibilityLabel("\(place.title) : hors travail").accessibilityIdentifier("classify-other")
        }
        .frame(height: 46).accessibilityElement(children: .contain)
    }

    /// The last answer, that one click takes back.
    private var foot: some View {
        HStack(spacing: 12) {
            if let refused { Text(refused).homeText(12, HomeTheme.ink).lineLimit(2).accessibilityIdentifier("classify-refused") }
            else if let last {
                Text("\(last.place.title) : \(last.verdict == .work ? "travail" : "hors travail")").homeText(12, HomeTheme.muted).lineLimit(1).truncationMode(.middle)
                Button("Annuler") { takeBack() }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("classify-undo")
            }
            Spacer(minLength: 0)
            Button("Terminé", action: onClose).buttonStyle(HomeMainButtonStyle()).accessibilityIdentifier("classify-done")
        }
        .padding(.top, 12)
    }

    private func answer(_ place: JournalClassify.Place, _ verdict: GoalongWorkVerdict) {
        guard let undo = place.answer(verdict, day: GoalongToday.now) else {
            refused = work.lastError ?? "Cette réponse n’a pas pu être gardée."
            return
        }
        refused = nil; last = (place, verdict, undo); answered.insert(place.id)
    }
    private func takeBack() {
        guard let value = last else { return }
        value.undo.run(); answered.remove(value.place.id); last = nil; refused = nil
    }
}
#endif
