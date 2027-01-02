#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// Under the day, two closed lines: « Micro ou caméra » and « Mac allumé, sans clavier ni souris ». They are said apart from the totals,
/// which they never change. The whole line opens.
struct JournalDayExtras: View {
    let day: JournalDay
    let isToday: Bool
    let now: Date
    /// The recording is paused or cut right now.
    let isStoppedNow: Bool
    let localEnabled: Bool
    let columns: JournalColumns
    @StateObject private var model = JournalDayExtrasModel()
    @State private var callsAreOpen = false
    @State private var quietIsOpen = false
    @State private var showsAll = false
    @Environment(\.goalongReduceMotion) private var reduceMotion

    #if DEBUG
    /// Test gallery only: what a click would have opened.
    struct Gallery { var calls = false, quiet = false }
    static var gallery: Gallery?
    #endif

    private struct Request: Equatable { let day: JournalDay, isStoppedNow: Bool, localEnabled: Bool }
    /// A long day stays short until asked.
    static let shownMoments = 8

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            line(JournalExtrasText.calls, value: JournalExtrasText.value(model.calls), isOpen: callsAreOpen, id: "journal-calls") { callsAreOpen.toggle() }
            if callsAreOpen, let calls = model.calls { callsDetail(calls) }
            HomeLine()
            line(JournalExtrasText.quiet, value: JournalExtrasText.value(model.quiet, isReading: model.isReadingQuiet), isOpen: quietIsOpen, id: "journal-quiet") {
                quietIsOpen.toggle()
                if quietIsOpen { model.readQuiet(day, now: now) }
            }
            if quietIsOpen { quietDetail }
        }
        .padding(.horizontal, 24).padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading).homeCard()
        .accessibilityElement(children: .contain).accessibilityIdentifier("journal-extras")
        .onAppearWhenShown { openGallery() }
        .taskWhenShown(id: Request(day: day, isStoppedNow: isStoppedNow, localEnabled: localEnabled)) {
            model.readQuiet(day, now: now, every: quietIsOpen ? JournalDayExtrasModel.openPause : JournalDayExtrasModel.closedPause)
            await model.readCalls(day, isToday: isToday, isStoppedNow: isStoppedNow, localEnabled: localEnabled)
        }
        .onDisappear { model.leaveQuiet() }
    }

    private func openGallery() {
        #if DEBUG
        guard let gallery = Self.gallery else { return }
        callsAreOpen = gallery.calls
        if gallery.quiet { quietIsOpen = true; model.readQuiet(day, now: now) }
        #endif
    }

    private func line(_ title: String, value: String, isOpen: Bool, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 0) {
                HomeIcon(path: HomeIcons.chevron, size: 14, stroke: 2).foregroundStyle(isOpen ? HomeTheme.ink : HomeTheme.soft)
                    .rotationEffect(.degrees(isOpen ? 90 : 0)).animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: isOpen)
                    .frame(width: columns.arrow, height: 20, alignment: .leading).accessibilityHidden(true)
                Text(title).homeText(13, .medium, HomeTheme.active).lineLimit(1)
                Spacer(minLength: 12)
                Text(value).homeText(12, HomeTheme.muted).monospacedDigit().lineLimit(1)
            }
            .padding(.vertical, 14).contentShape(Rectangle())
        }
        .buttonStyle(HomeRowButtonStyle(spread: 10))
        .accessibilityLabel(value.isEmpty ? title : "\(title), \(value)").accessibilityValue(isOpen ? "Ouvert" : "Fermé")
        .accessibilityHint(isOpen ? "Cacher le détail" : "Voir le détail").accessibilityIdentifier(id)
    }

    // MARK: Micro ou caméra

    private func callsDetail(_ calls: JournalCalls) -> some View {
        let shown = showsAll ? calls.moments : Array(calls.moments.prefix(Self.shownMoments))
        return VStack(alignment: .leading, spacing: 0) {
            if let absence = calls.absence { note(JournalExtrasText.sentence(absence)) }
            ForEach(shown) { moment in row(moment) }
            if shown.count < calls.moments.count {
                Button(JournalExtrasText.more(calls.moments.count - shown.count)) { showsAll = true }
                    .buttonStyle(HomeLinkButtonStyle()).padding(.vertical, 6).accessibilityIdentifier("journal-calls-more")
            }
            if calls.isPartial, calls.absence != .unreadable { note(JournalExtrasText.partial) }
            else if calls.absence == nil || calls.absence == .nothing, JournalExtrasText.wasStopped(day.blocks) { note(JournalExtrasText.stopped) }
        }
        .padding(.leading, columns.arrow).padding(.bottom, 10)
    }

    private func row(_ moment: JournalCalls.Moment) -> some View {
        HStack(spacing: 0) {
            Text(JournalText.range(moment.start, moment.end)).homeText(12, HomeTheme.soft)
                .lineLimit(1).minimumScaleFactor(0.8).frame(width: columns.hour, alignment: .leading)
            HStack(spacing: 8) {
                if moment.application != nil || moment.bundleIdentifier != nil {
                    JournalPlaceIcon(application: moment.application, bundleIdentifier: moment.bundleIdentifier, host: nil)
                }
                Text(JournalExtrasText.name(moment)).homeText(13, HomeTheme.active).lineLimit(1).layoutPriority(1)
                Text(JournalExtrasText.device(moment)).homeText(12, HomeTheme.muted).lineLimit(1)
            }
            Spacer(minLength: 12)
            Text(DashboardFormatters.duration(seconds: moment.seconds)).homeText(12, HomeTheme.ink).lineLimit(1)
        }
        .monospacedDigit().frame(minHeight: 32).accessibilityElement(children: .combine)
    }

    // MARK: Mac allumé, sans clavier ni souris

    private var quietDetail: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let quiet = model.quiet {
                note(JournalExtrasText.sentence(quiet))
                if case let .time(time) = quiet {
                    if let places = JournalExtrasText.places(time) { note(places) }
                    if time.unmeasuredSeconds >= 60 { note(JournalExtrasText.older) }
                    else if JournalExtrasText.wasStopped(day.blocks) { note(JournalExtrasText.stopped) }
                }
                if quiet == .unreadable {
                    Button("Réessayer") { model.readQuiet(day, now: now, force: true) }
                        .buttonStyle(HomeLinkButtonStyle()).disabled(model.isReadingQuiet).padding(.vertical, 6).accessibilityIdentifier("journal-quiet-retry")
                }
            } else { note("Lecture de la journée…") }
        }
        .padding(.leading, columns.arrow).padding(.bottom, 10)
    }

    private func note(_ text: String) -> some View {
        Text(text).homeText(12, HomeTheme.muted).lineSpacing(3).fixedSize(horizontal: false, vertical: true).padding(.vertical, 4)
    }
}
#endif
