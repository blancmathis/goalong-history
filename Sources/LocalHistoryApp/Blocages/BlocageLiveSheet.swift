#if os(macOS)
import SwiftUI

/// The frame of a sheet of « Blocage »: 520 points, title and cross, then the content.
struct BlocageSheetHeader: View {
    let title: String
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Text(title).homeText(16, .semibold, tracking: -0.3, HomeTheme.ink).lineLimit(1).accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("block-rule-title")
            Spacer(minLength: 0)
            Button(action: onClose) { HomeIcon(path: HomeIcons.close, size: 14, stroke: 2) }
                .buttonStyle(HomeIconButtonStyle()).help("Fermer").accessibilityLabel("Fermer")
                .accessibilityIdentifier("blocage-sheet-close")
        }
        .frame(height: 26)
    }
}

/// « En cours »: everything that runs now, with its pauses, its attempts and its stop. The parts are the ones of the
/// engines (`BlocagesLive`): each keeps its own proof.
@MainActor struct BlocageLiveSheet: View {
    let blocking: BlockingController?
    let braise: BraiseController?
    let focus: ConcentrationController?
    var now: Date?
    var maxHeight: CGFloat?
    let onClose: () -> Void
    static let width: CGFloat = 640

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            BlocageSheetHeader(title: "En cours", onClose: onClose).padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 14)
            GoalongSheetScroll(cap: maxHeight ?? 620) {
                TimelineView(.periodic(from: Date(), by: 30)) { context in // wall: display tick
                    let date = now ?? GoalongToday.timeline(context.date)
                    ObservedOptional(object: focus) { focus in
                        ObservedOptional(object: braise) { braise in
                            ObservedOptional(object: blocking) { blocking in
                                BlocagesLive(blocking: blocking, braise: braise, focus: focus, now: date, liveClock: now == nil, showsError: true)
                            }
                        }
                    }
                }
                .padding(.horizontal, 24).padding(.bottom, 24)
            }
        }
        .font(.system(size: 13))
        .frame(width: Self.width).background(HomeTheme.card).foregroundStyle(HomeTheme.body)
        .goalongDismissOnOutsideClick(onCancel: onClose)
        .accessibilityElement(children: .contain).accessibilityIdentifier("blocage-live-sheet")
    }
}

/// The stop and pause sheets that the menu bar or a shortcut asks for while « En cours » is closed.
@MainActor struct BlocageListeners: View {
    let blocking: BlockingController?
    let braise: BraiseController?

    var body: some View {
        ZStack {
            if let braise { BraisePageContent(controller: braise, showsTitle: false, part: .listener) }
            if let blocking { Pauses(controller: blocking) }
        }
        .frame(width: 0, height: 0)
    }

    private struct Pauses: View {
        @ObservedObject var controller: BlockingController

        var body: some View {
            ZStack {
                Color.clear
                    .sheet(item: Binding(get: { controller.extraBreakRequest.flatMap(controller.list).map {
                        BlockingStopRequest(id: $0.id, what: controller.pausePasswordText(listID: $0.id))
                    } }, set: { if $0 == nil { controller.extraBreakRequest = nil } })) { request in
                        BlockingPasswordSheet(controller: controller, purpose: .extraBreak(request.id, what: request.what)) { controller.extraBreakRequest = nil }
                            .goalongControls()
                    }
                Color.clear
                    .sheet(item: Binding(get: { controller.pauseTypingRequest.flatMap(controller.list) },
                                         set: { if $0 == nil { controller.pauseTypingRequest = nil } })) { list in
                        BlockingTypingChallengeSheet(text: controller.pauseTypingChallenge(listID: list.id), purpose: .pause) { typed in
                            controller.takeBreak(listID: list.id, typed: typed)
                            controller.pauseTypingRequest = nil
                        } onCancel: { controller.pauseTypingRequest = nil }
                        .goalongControls()
                    }
            }
        }
    }
}

/// « Voir cet écran »: what a blocked site shows, drawn small and without any action.
struct BlocageScreenPreview: View {
    let rule: BlockRule?
    let lists: [BlockList]
    let now: Date
    let onClose: () -> Void

    /// The veil of the rule's first blocked site, or a site of any list. Nil = no list holds a site.
    static func presentation(rule: BlockRule?, lists: [BlockList], now: Date) -> BlockingVeilPresentation? {
        let ids = rule?.lists.map(\.id) ?? []
        let order = lists.filter { ids.contains($0.id) } + lists.filter { !ids.contains($0.id) }
        guard let list = order.first(where: { $0.mode == .block && !$0.sites.isEmpty }), let site = list.sites.first else { return nil }
        let end = rule?.runningEnd ?? now.addingTimeInterval(3_600)
        return BlockingVeilPresentation(reason: .site(site.pattern), listName: list.name, start: now, end: end, lock: rule?.lock ?? .free)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            BlocageSheetHeader(title: "L’écran d’un site bloqué", onClose: onClose)
            if let shown = Self.presentation(rule: rule, lists: lists, now: now) {
                BlockedSiteVeil(presentation: shown, now: now)
                    .frame(width: 1_000, height: 640)
                    .scaleEffect(0.672).frame(width: 672, height: 430)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(HomeTheme.border, lineWidth: 1))
                    .allowsHitTesting(false).disabled(true)
                    .accessibilityIdentifier("blocage-screen-preview")
            }
            Text("Un aperçu : ses boutons ne font rien ici.").homeText(12, HomeTheme.muted)
        }
        .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 20)
        .frame(width: 720).background(HomeTheme.card)
        .goalongDismissOnOutsideClick(onCancel: onClose)
    }
}
#endif
