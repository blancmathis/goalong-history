#if os(macOS)
    import Ambiance
    import SwiftUI

    /// The menu bar panel (T-050 B2c, S5): what runs now with its stop or pause, then launch in one click, then the
    /// day's figure. Ambiance folds to one line. See docs/MENUBAR-PANEL-20261011.md.
    /// Hosted by MenuBarPanelPresenter, which owns the popover, its height and its motion.
    struct MenuBarPanelView: View {
        @ObservedObject var model: MenuBarPanelModel
        /// Reports the content's natural height (its final one, at once) so the popover can follow it
        /// with the same curve as the content animations (see MenuBarPanelPresenter).
        var onHeightChange: (CGFloat) -> Void = { _ in }

        static let width: CGFloat = 340
        /// The tallest the panel may be (the screen's visible height, less a margin). Nil = natural height, as before.
        /// Past it, only the middle scrolls: the header and the footer stay in place and reachable.
        var maxHeight: CGFloat? = nil
        @State private var topHeight: CGFloat = 0
        @State private var middleHeight: CGFloat = 0
        @State private var footerHeight: CGFloat = 0

        var body: some View {
            VStack(spacing: 0) {
                VStack(spacing: 0) {
                    GoalongDevBanner()
                    PanelHeader(model: model)
                    PanelDivider()
                }
                .measured { topHeight = $0 }
                if let review = model.review {
                    // A session stopped here asks its question here, then the panel comes back. The swap is not
                    // animated: the presenter moves the window edge on LHTheme.settle, the content stays pinned.
                    FocusReviewPanelView(intent: review.intent, seconds: review.seconds, facts: review.facts,
                                         initialNote: review.note, inline: true,
                                         onAnswer: { outcome, note in model.answerReview(outcome, note: note) },
                                         onClose: model.closeReview)
                        .id(review.sessionID)
                } else {
                    if let cap = middleCap, middleHeight > cap {
                        ScrollView(.vertical, showsIndicators: true) { middle.measured { middleHeight = $0 } }
                            .frame(height: cap)
                            .accessibilityIdentifier("menubar-scroll")
                    } else {
                        middle.measured { middleHeight = $0 }
                    }
                    PanelFooter(model: model).measured { footerHeight = $0 }
                }
            }
            .frame(width: Self.width)
            .fixedSize(horizontal: false, vertical: true)
            .background(GeometryReader { Color.clear.preference(key: PanelHeightKey.self, value: $0.size.height) })
            .onPreferenceChange(PanelHeightKey.self) { onHeightChange($0) }
            // While the popover grows or shrinks, the content stays pinned to the top edge.
            .frame(maxHeight: .infinity, alignment: .top)
            .background(LHTheme.pageBackground)
            .clipped()
            .goalongControls()
        }
    }

    extension MenuBarPanelView {
        /// Room left for the middle: the maximum, less the header and the footer, which never scroll.
        fileprivate var middleCap: CGFloat? { maxHeight.map { max(120, $0 - topHeight - footerHeight) } }

        /// The sections between the header and the footer: what grows with rules, sessions and sounds.
        @ViewBuilder fileprivate var middle: some View {
            VStack(spacing: 0) {
                NowSection(model: model)
                LaunchSection(model: model, store: model.prepared)
                DayInboxSection(model: model)
                if let plan = model.dayPlanSummary {
                    DayPlanRow(summary: plan, action: model.openDayPlan,
                               endOfDayLine: model.dayPlanEvening ? DayPlanDigest.endOfDayLine(workSeconds: model.workKnown ? model.workSeconds : nil) : nil,
                               onRecap: model.openRecap)
                    PanelDivider()
                }
                TodaySection(model: model)
                PanelDivider()
                AmbianceSection(model: model)
                if model.hasRedScreen {
                    PanelDivider()
                    RedScreenSection(model: model)
                }
            }
        }
    }

    private struct MeasuredHeightKey: PreferenceKey {
        static var defaultValue: CGFloat = 0
        static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
    }

    extension View {
        /// Reports this view's own height (macOS 13 has no onGeometryChange).
        fileprivate func measured(_ update: @escaping (CGFloat) -> Void) -> some View {
            background(GeometryReader { Color.clear.preference(key: MeasuredHeightKey.self, value: $0.size.height) })
                .onPreferenceChange(MeasuredHeightKey.self) { update($0) }
        }
    }

    private struct PanelHeightKey: PreferenceKey {
        static var defaultValue: CGFloat = 0
        static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
    }

    // MARK: - Shared pieces

    private struct PanelDivider: View {
        var body: some View { Rectangle().fill(LHTheme.separator).frame(height: 1) }
    }

    private struct PanelSection<Trailing: View, Content: View>: View {
        let title: String
        @ViewBuilder var trailing: Trailing
        @ViewBuilder var content: Content

        var body: some View {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(LHTheme.secondaryText)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    trailing
                }
                content
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    extension PanelSection where Trailing == EmptyView {
        init(title: String, @ViewBuilder content: () -> Content) {
            self.init(title: title, trailing: { EmptyView() }, content: content)
        }
    }

    /// Square 28 pt icon button: raised by default, quiet in the footer.
    private struct PanelIconButton: View {
        let symbol: String
        let label: String
        var quiet = false
        var prominent = false
        /// Turns the symbol (the chevron points up when its section is open). A turn is a cheap transform; swapping
        /// the symbol inside an animation plays the system symbol transition, which held the main thread 20 to 40 ms
        /// a frame for the whole 240 ms and made the sounds open in jumps.
        var rotation: Angle = .zero
        let action: () -> Void
        @State private var hovered = false
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            Button(action: action) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .rotationEffect(rotation)
                    .frame(width: 28, height: 28)
                    .foregroundStyle(prominent ? LHTheme.onAccent : (quiet ? LHTheme.secondaryText : LHTheme.text))
                    .background(
                        RoundedRectangle(cornerRadius: LHTheme.controlRadius, style: .continuous)
                            .fill(prominent ? (hovered ? LHTheme.actionHover : LHTheme.actionBackground)
                                : quiet ? (hovered ? LHTheme.hoverBackground : .clear)
                                : (hovered ? LHTheme.hoverBackground : LHTheme.elevatedBackground))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: LHTheme.controlRadius, style: .continuous)
                            .strokeBorder(quiet || prominent ? .clear : LHTheme.separator)
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovered = $0 }
            .animation(reduceMotion ? nil : LHTheme.hover, value: hovered)
            .help(label)
            .accessibilityLabel(label)
        }
    }

    private func durationText(_ seconds: TimeInterval) -> String {
        GoalongAnalyticsFormatting.duration(seconds)
    }

    private func clockText(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }

    // MARK: - Header (tracking)

    private struct PanelHeader: View {
        @ObservedObject var model: MenuBarPanelModel

        private var paused: Bool { if case .paused = model.tracking { return true }; return false }
        private var dotColor: Color {
            switch model.tracking {
            case .active: return LHTheme.success
            case .paused: return LHTheme.warning
            case .attention: return LHTheme.danger
            }
        }

        var body: some View {
            // UI-12A: top-aligned, so the logo stays on the « Goalong » line when a repair message grows.
            HStack(alignment: .top, spacing: 10) {
                Image(nsImage: GoalongBrandAssets.menuBarImage)
                    .renderingMode(.template).resizable().scaledToFit()
                    .frame(width: 18, height: 18).foregroundStyle(LHTheme.text)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(ProductIdentity.displayName).font(.system(size: 13, weight: .semibold))
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Circle().fill(dotColor).frame(width: 6, height: 6)
                        VStack(alignment: .leading, spacing: 1) {
                            VStack(alignment: .leading, spacing: 1) {
                                if let title = model.attentionTitle {
                                    Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(LHTheme.text)
                                        .lineLimit(1).truncationMode(.tail)
                                }
                                Text(model.trackingDetail).font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                                    .lineLimit(model.attentionTitle == nil ? 1 : 3).truncationMode(.tail)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .accessibilityElement(children: .combine)
                            if let fix = model.attentionFix {
                                // A missing permission stops recording and blocking: the repair is the panel's one lime
                                // action, and « Commencer » steps down to secondary.
                                Group {
                                    if fix == .permissions {
                                        Button(fix.label) { model.perform(fix) }.buttonStyle(LHPrimaryButtonStyle())
                                    } else {
                                        Button(fix.label) { model.perform(fix) }.buttonStyle(LHSecondaryButtonStyle())
                                    }
                                }
                                .controlSize(.small)
                                // 8 pt under the message: the repair reads as its own step, apart from the pause button.
                                .padding(.top, 7)
                                .accessibilityIdentifier("menubar-attention-fix")
                            }
                        }
                    }
                    .help(model.attentionTitle.map { "\($0) : \(model.trackingDetail)" } ?? model.trackingDetail)
                }
                // 16 pt at least: « Réparer… » never touches the pause button.
                Spacer(minLength: 16)
                PanelIconButton(
                    symbol: model.consentOff || model.globalPaused ? "gearshape.fill" : (paused ? "play.fill" : "pause.fill"),
                    label: model.headerActionLabel,
                    prominent: paused,
                    action: model.togglePause
                )
                .padding(.top, 2)
            }
            .padding(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 12))
        }
    }

    // MARK: - Today

    private struct TodaySection: View {
        @ObservedObject var model: MenuBarPanelModel

        var body: some View {
            PanelSection(title: "Aujourd’hui") {
                Button("Voir la journée", action: model.openDay).buttonStyle(LHQuietButtonStyle()).font(.system(size: 12, weight: .medium))
            } content: {
                if model.globalPaused {
                    Label("Lecture en pause", systemImage: "pause.circle")
                        .font(.system(size: 13)).foregroundStyle(LHTheme.secondaryText)
                } else if model.dayUnavailable {
                    DayUnavailableNote(recording: { if case .active = model.tracking { return true }; return false }(),
                                       retry: model.retryDay)
                } else if model.workKnown || (model.unclassifiedSeconds ?? 0) > 0 {
                    let seconds = model.workKnown ? model.workSeconds : model.unclassifiedSeconds ?? 0
                    let category = model.workKnown ? "de travail" : "à classer"
                    let caption = model.otherSeconds > 0
                        ? "\(category), \(durationText(model.otherSeconds)) hors travail" : category
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        // A running session owns the large figure: the day total steps down (UI-14, écran 7).
                        WorkFigure(seconds: seconds, compact: model.focusRun != nil)
                        Text(caption).font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Aujourd’hui, \(durationText(seconds)) \(caption)")
                    MiniDayThread(segments: model.segments, now: model.nowFraction)
                        .padding(.top, 4)
                } else {
                    Text(model.unclassifiedSeconds == nil ? "Lecture de la journée…" : "Aucune activité mesurée aujourd’hui")
                        .font(.system(size: 13)).foregroundStyle(LHTheme.secondaryText)
                }
            }
        }
    }

    /// The day could not be read: said in words, with the way to try again. The thread is hidden (an empty one would
    /// read as « no activity »). Stays until a read succeeds.
    private struct DayUnavailableNote: View {
        let recording: Bool
        let retry: () -> Void
        var body: some View {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle").font(.system(size: 13)).foregroundStyle(LHTheme.warning)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Journée indisponible").font(.system(size: 13, weight: .medium))
                    Text(recording ? "Goalong n’a pas pu lire aujourd’hui. L’enregistrement continue."
                         : "Goalong n’a pas pu lire aujourd’hui.")
                        .font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText).fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 8)
                Button("Réessayer", action: retry).buttonStyle(LHQuietButtonStyle()).font(.system(size: 12, weight: .medium))
                    .accessibilityIdentifier("menubar-day-retry")
            }
        }
    }

    /// « 3 h 12 »: hours large, minutes one step down, like the app's period figure.
    private struct WorkFigure: View {
        let seconds: TimeInterval
        var compact = false
        private var large: Font { .system(size: compact ? 20 : 28, weight: .bold) }
        private var small: Font { .system(size: compact ? 13 : 17, weight: .semibold) }
        var body: some View {
            // Rounded like the Activity page, so both show the same figure for the same day.
            let minutes = Int((seconds / 60).rounded())
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                if seconds > 0 && seconds < 60 {
                    Text("< 1").font(large).tracking(-0.6)
                    Text("min").font(small).tracking(-0.2)
                } else if minutes >= 60 {
                    Text("\(minutes / 60) h").font(large).tracking(-0.6)
                    Text(String(format: "%02d", minutes % 60)).font(small).tracking(-0.2)
                } else {
                    Text("\(minutes)").font(large).tracking(-0.6)
                    Text("min").font(small).tracking(-0.2)
                }
            }
            .goalongNumericTransition()
            .fixedSize()
        }
    }

    /// The day as one line, 0 h to 24 h, thickened where there was activity. Drawn once on open.
    private struct MiniDayThread: View {
        let segments: [MenuBarPanelModel.DaySegment]
        let now: Double
        @State private var drawn: CGFloat = 0
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.goalongReduceMotion) private var localReduceMotion

        private func color(_ kind: MenuBarPanelModel.DaySegment.Kind) -> Color {
            switch kind {
            case .work: return LHTheme.workData
            case .other: return LHTheme.otherData
            case .unclassified: return LHTheme.unclassifiedData
            }
        }

        var body: some View {
            VStack(spacing: 4) {
                GeometryReader { proxy in
                    let w = proxy.size.width
                    ZStack(alignment: .leading) {
                        Rectangle().fill(LHTheme.separator).frame(height: 1)
                        // One drawing surface even when the day has thousands of segments.
                        Canvas { context, size in
                            for segment in segments {
                                let width = min(size.width, max(3, (segment.end - segment.start) * size.width))
                                let rect = CGRect(x: min(size.width - width, segment.start * size.width),
                                                  y: 0, width: width, height: size.height)
                                context.fill(Path(roundedRect: rect, cornerRadius: LHTheme.markRadius, style: .continuous),
                                             with: .color(color(segment.kind)))
                            }
                        }
                        .frame(height: 8)
                        RoundedRectangle(cornerRadius: 1).fill(LHTheme.text)
                            .frame(width: 2, height: 14).offset(x: min(w - 2, now * w))
                    }
                    .frame(width: w, height: 14)
                    .mask(alignment: .leading) { Rectangle().frame(width: w * drawn) }
                }
                .frame(height: 14)
                HStack {
                    ForEach(["0 h", "6 h", "12 h", "18 h", "24 h"], id: \.self) { label in
                        Text(label)
                        if label != "24 h" { Spacer(minLength: 0) }
                    }
                }
                .font(.system(size: 12).monospacedDigit()).foregroundStyle(LHTheme.secondaryText)
                .accessibilityHidden(true)
            }
            .onAppearWhenShown {
                guard drawn == 0 else { return }
                if reduceMotion || localReduceMotion { drawn = 1 } else { withAnimation(LHTheme.draw) { drawn = 1 } }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Fil de la journée. \(activityRange)")
        }

        private var activityRange: String {
            guard let first = segments.first, let last = segments.last else { return "Aucune activité mesurée" }
            let start = GoalongUIFormat.time(minuteOfDay: Int((first.start * 1440).rounded(.down)))
            let end = GoalongUIFormat.time(minuteOfDay: Int((last.end * 1440).rounded(.up)))
            return "Première activité à \(start), dernière activité à \(end)"
        }
    }

    // MARK: - En ce moment (S5: the active state and its stop come first)

    /// The running session and the rules that block now: the page « Blocages »'s own objects (point 13). Absent while
    /// nothing runs.
    private struct NowSection: View {
        @ObservedObject var model: MenuBarPanelModel
        @Environment(\.goalongReduceMotion) private var reduceMotion

        var body: some View {
            if model.focusRun != nil || !model.live.isEmpty {
                PanelSection(title: "En ce moment") {
                    VStack(alignment: .leading, spacing: 10) {
                        if let run = model.focusRun {
                            FocusRunning(run: run, model: model)
                                .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .trailing)))
                        }
                        VStack(spacing: 0) {
                            ForEach(Array(model.live.enumerated()), id: \.element.id) { index, item in
                                if index > 0 { Rectangle().fill(LHTheme.separator).frame(height: 1).padding(.leading, 24) }
                                LiveRow(item: item, model: model)
                            }
                        }
                    }
                    .animation(reduceMotion ? nil : LHTheme.settle, value: model.focusRun == nil)
                }
                PanelDivider()
            }
        }
    }

    /// One rule or block that runs now. Its stop follows the page: « Libre » stops here, a proof is asked in the page,
    /// « Verrouillé » shows no stop (P3, P4).
    private struct LiveRow: View {
        let item: MenuBarPanelModel.LiveItem
        @ObservedObject var model: MenuBarPanelModel

        var body: some View {
            HStack(spacing: 10) {
                Image(systemName: item.jevWatch == nil ? item.lock.symbol : "eye")
                    .font(.system(size: 12)).foregroundStyle(LHTheme.text)
                    .frame(width: 14)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title).font(.system(size: 13, weight: .medium)).lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    if let watch = item.jevWatch {
                        Text(watch).font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText).lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Text(item.detail).font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    if let pauses = item.pauses {
                        Text(pauses).font(.system(size: 12).monospacedDigit()).foregroundStyle(LHTheme.secondaryText).lineLimit(1)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(item.title). \(item.detail). Sécurité : \(item.lock.title)\(item.pauses.map { ". \($0)" } ?? "")")
                Spacer(minLength: 8)
                if let minutes = item.pauseMinutes {
                    Button("Pause") { model.takeLivePause(item.id) }
                        .buttonStyle(LHQuietButtonStyle()).font(.system(size: 12, weight: .medium))
                        .help(item.pauseListName.map { "Pause de \(minutes) min : \($0) seulement" } ?? "Pause de \(minutes) min")
                        .accessibilityLabel(item.pauseListName.map { "Pause de \(minutes) min : \($0) seulement, pas les autres listes de « \(item.title) »" }
                            ?? "Pause de \(minutes) min : \(item.title)")
                        .accessibilityIdentifier("menubar-live-pause")
                }
                if item.extendable {
                    Button("+ 15 min") { model.extendLive(item.id) }
                        .buttonStyle(LHQuietButtonStyle()).font(.system(size: 12, weight: .medium))
                        .help("Prolonger cette séance de 15 minutes")
                        .accessibilityIdentifier("menubar-live-extend")
                }
                if item.stop != .none {
                    Button(item.stopTitle) { model.stopLive(item.id) }
                        .buttonStyle(LHQuietButtonStyle()).font(.system(size: 12, weight: .medium))
                        .fixedSize()
                        .help(item.stopHelp)
                        .accessibilityLabel("\(item.stopTitle) : \(item.title)")
                        .accessibilityHint(item.stopHelp)
                        .accessibilityIdentifier("menubar-live-stop")
                }
            }
            .padding(.vertical, 6)
            .frame(minHeight: 44)
            .help(item.stop == .none ? item.stopHelp : "")
        }
    }

    // MARK: - Lancer (S5: launch in one click)

    private struct LaunchSection: View {
        @ObservedObject var model: MenuBarPanelModel
        @ObservedObject var store: PreparedSessionStore
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        private var hasPrepared: Bool { store.document.last != nil || !store.document.sessions.isEmpty }

        var body: some View {
            if model.focusRun == nil || hasPrepared {
                PanelSection(title: "Lancer", trailing: {
                    if hasPrepared && store.document.shortcut != .none {
                        Text(store.document.shortcut.title).font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                            .accessibilityLabel("Raccourci de Relancer")
                    }
                }, content: {
                    VStack(alignment: .leading, spacing: 10) {
                        if model.focusRun == nil {
                            if !model.concentrationEnabled {
                                InactiveRow(text: "Séances libres ou Pomodoro, avec blocage.",
                                            action: "Activer dans Réglages", perform: model.openModulesSettings)
                                    .transition(.opacity)
                            } else {
                                FocusSetup(model: model)
                                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .leading)))
                            }
                        }
                        if hasPrepared { prepared }
                    }
                    .animation(reduceMotion ? nil : LHTheme.settle, value: model.focusRun == nil)
                })
                PanelDivider()
            }
        }

        /// « Relancer la dernière séance » and the prepared sessions (T-050 B2 point 4), same objects as the page.
        private var prepared: some View {
            VStack(alignment: .leading, spacing: 4) {
                if let last = store.document.last {
                    Button { model.launchPrepared(last) } label: {
                        Label("Relancer la dernière séance", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(LHSecondaryButtonStyle())
                    .accessibilityIdentifier("menubar-relaunch")
                }
                ForEach(store.document.sessions.prefix(4)) { session in
                    HStack(spacing: 10) {
                        Text(session.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                        Spacer(minLength: 8)
                        Button("Lancer") { model.launchPrepared(session) }
                            .buttonStyle(LHQuietButtonStyle()).font(.system(size: 12, weight: .medium))
                            .accessibilityLabel("Lancer \(session.name)")
                    }
                    .frame(minHeight: 28)
                }
            }
        }
    }

    private struct FocusSetup: View {
        @ObservedObject var model: MenuBarPanelModel
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        private var startLabel: some View {
            Label(model.dayAction?.isRoutine == true && model.dayAction?.active == true ? "C’est fait" : "Commencer",
                  systemImage: model.dayAction?.isRoutine == true && model.dayAction?.active == true ? "checkmark" : "play.fill")
                .frame(maxWidth: .infinity)
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 10) {
                if let action = model.dayAction {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(action.time.map { "À suivre · " + $0 } ?? "À suivre")
                                .font(.system(size: 11)).foregroundStyle(LHTheme.secondaryText)
                            Spacer(minLength: 8)
                            Button("Journée", action: model.openDayPlan).buttonStyle(LHQuietButtonStyle())
                                .font(.system(size: 11))
                        }
                        Text(action.title).font(.system(size: 14, weight: .semibold)).lineLimit(2)
                        if let next = FocusDayUI.clean(action.nextAction) {
                            Text(next).font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText).lineLimit(2)
                        }
                    }.padding(.bottom, 3).accessibilityIdentifier("menubar-planned-action")
                }
                if model.dayAction?.isRoutine != true {
                    // Same order and labels as the Concentration page.
                    GoalongSegmentedControl("Type de séance", selection: $model.focusKind,
                                            options: [.free, .pomodoro], fills: true) {
                        $0 == .pomodoro ? "Pomodoro" : "Libre"
                    }
                    if model.focusKind == .pomodoro {
                        GoalongSegmentedControl("Durée", selection: $model.focusMinutes,
                                                options: model.focusMinuteChoices, fills: true) {
                            BlockingFormat.duration(minutes: $0)
                        }
                    }
                }
                Group {
                    if model.attentionFix == .permissions {
                        Button(action: model.startFocus) { startLabel }.buttonStyle(LHSecondaryButtonStyle())
                            .keyboardShortcut(.defaultAction)
                    } else {
                        Button(action: model.startFocus) { startLabel }.buttonStyle(LHPrimaryButtonStyle())
                            .keyboardShortcut(.defaultAction)
                    }
                }
                .disabled(model.dayAction?.isRoutine != true && model.focusStartBlocked)
                if model.dayAction?.isRoutine != true, let reason = model.focusBlockedReason {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(reason).font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                        if let fix = model.focusBlockedFix {
                            Spacer(minLength: 8)
                            Button(fix.label) { model.perform(fix) }
                                .buttonStyle(LHQuietButtonStyle()).font(.system(size: 12, weight: .medium))
                                .accessibilityIdentifier("menubar-focus-fix")
                        }
                    }
                }
            }
            .animation(reduceMotion ? nil : LHTheme.settle, value: model.focusKind)
        }
    }

    private struct FocusRunning: View {
        let run: MenuBarPanelModel.FocusRun
        @ObservedObject var model: MenuBarPanelModel
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        private var meta: String {
            // Decision 15: the big clock says what it counts.
            var parts: [String] = [run.isPaused ? "En pause" : run.remaining != nil ? "Temps restant" : "Temps écoulé"]
            if let cycle = run.cycle, let cycles = run.cycles { parts.append("cycle \(cycle) sur \(cycles)") }
            if let next = run.nextBreak, !run.isPaused { parts.append("repos dans \(GoalongUIFormat.timerLength(next.timeIntervalSince(GoalongToday.now)))") }
            return parts.joined(separator: ", ")
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                if let intent = FocusDayUI.clean(run.intent) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(intent).font(.system(size: 14, weight: .semibold)).lineLimit(2)
                        if let action = FocusDayUI.clean(run.nextAction) {
                            Text(action).font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText).lineLimit(2)
                        }
                    }.accessibilityIdentifier("menubar-running-action")
                }
                HStack(alignment: .center, spacing: 12) {
                    Text(clockText(run.remaining ?? run.elapsed))
                        .font(.system(size: 34, weight: .bold).monospacedDigit()).tracking(-1)
                        .goalongNumericTransition()
                        .opacity(run.isPaused ? 0.55 : 1)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(run.phaseTitle).font(.system(size: 13, weight: .semibold))
                        if !meta.isEmpty {
                            Text(meta).font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText).lineLimit(2)
                        }
                    }
                }
                .accessibilityElement(children: .combine)
                if let progress = run.progress {
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Rectangle().fill(LHTheme.separator).frame(height: 1)
                            // Ink, not lime: lime stays rare in the panel (DESIGN.md).
                            Capsule().fill(LHTheme.text)
                                .frame(width: max(4, proxy.size.width * min(1, max(0, progress))), height: 4)
                        }
                        .frame(maxHeight: .infinity)
                    }
                    .frame(height: 4)
                    .animation(reduceMotion ? nil : .linear(duration: 1), value: progress)
                    .accessibilityHidden(true)
                }
                HStack(spacing: 8) {
                    if let cycle = run.cycle, let cycles = run.cycles {
                        HStack(spacing: 4) {
                            ForEach(1...max(1, cycles), id: \.self) { index in
                                Capsule().fill(index <= cycle ? LHTheme.text : LHTheme.separator).frame(width: 14, height: 4)
                            }
                        }
                        .accessibilityHidden(true)
                    }
                    Spacer(minLength: 8)
                    if let line = run.lockedLine {
                        Label(line, systemImage: "lock.fill")
                            .font(.system(size: 12, weight: .medium)).foregroundStyle(LHTheme.secondaryText)
                            .accessibilityIdentifier("menubar-focus-locked")
                    } else {
                        Button("Arrêter la séance", action: model.stopFocus)
                            .buttonStyle(LHSecondaryButtonStyle()).controlSize(.small)
                    }
                }
            }
        }
    }

    private struct DayInboxSection: View {
        @ObservedObject var model: MenuBarPanelModel
        private var count: Int { model.waitingProcessCount + model.reviewProcessCount }

        var body: some View {
            if count > 0 {
                Button(action: model.openDayPlan) {
                    HStack(spacing: 10) {
                        Image(systemName: "bubble.left.and.bubble.right").foregroundStyle(LHTheme.secondaryText)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("En parallèle").font(.system(size: 13, weight: .medium))
                            Text(summary).font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                        }
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right").font(.system(size: 11)).foregroundStyle(LHTheme.secondaryText)
                    }.padding(.horizontal, 16).padding(.vertical, 12).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityIdentifier("menubar-process-inbox")
                PanelDivider()
            }
        }

        private var summary: String {
            var parts: [String] = []
            if model.waitingProcessCount > 0 {
                parts.append(model.waitingProcessCount == 1 ? "1 question" : "\(model.waitingProcessCount) questions")
            }
            if model.reviewProcessCount > 0 { parts.append("\(model.reviewProcessCount) à relire") }
            return parts.joined(separator: " · ")
        }
    }

    // MARK: - Ambiance

    private struct AmbianceSection: View {
        @ObservedObject var model: MenuBarPanelModel
        private var expanded: Bool { model.ambianceExpanded }
        @State private var tab: MenuBarPanelModel.AmbianceTab = .focus
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        /// The raised pill slides between tabs and between tiles, 240 ms (DESIGN §10, UI-14 M1).
        @Namespace private var tabPill
        @Namespace private var tilePill

        private func kind(of tab: MenuBarPanelModel.AmbianceTab) -> AmbianceSource.Kind {
            switch tab { case .focus: return .focus; case .relax: return .relax; case .texture: return .texture; case .ownFile: return .ownFile }
        }

        private func tabTitle(_ tab: MenuBarPanelModel.AmbianceTab) -> String {
            kind(of: tab).displayName
        }

        private func kindTitle(_ kind: AmbianceSource.Kind) -> String {
            kind.displayName
        }

        private var tabs: [MenuBarPanelModel.AmbianceTab] {
            MenuBarPanelModel.AmbianceTab.allCases.filter { t in model.ambianceSources.contains { $0.kind == kind(of: t) } }
        }

        var body: some View {
            if !model.ambianceEnabled {
                PanelSection(title: "Ambiance") {
                    InactiveRow(text: "Musique générative pour travailler ou se reposer.",
                                action: "Activer dans Réglages", perform: model.enableAmbiance)
                }
            } else {
                // S5: one line, play and name. The volume and the sounds open on the chevron.
                VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 10) {
                    player
                    if let error = model.ambianceError {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(error.replacingOccurrences(of: " Réessayez.", with: "")).font(.system(size: 12))
                                .foregroundStyle(LHTheme.danger).fixedSize(horizontal: false, vertical: true)
                            if let current = model.ambianceCurrent {
                                Spacer(minLength: 8)
                                Button("Réessayer") { model.play(current) }.buttonStyle(LHQuietButtonStyle())
                                    .font(.system(size: 12, weight: .medium))
                            }
                        }
                    }
                }
                    if model.ambianceSoundsBuilt {
                        // Built before the reveal (see MenuBarPanelModel.toggleAmbianceExpanded); closed = zero height,
                        // clipped, invisible, out of reach. The top gap lives inside, so a closed section adds nothing.
                        VStack(alignment: .leading, spacing: 10) {
                            volume
                            grid
                        }
                        .padding(.top, 10)
                        .frame(height: expanded ? nil : 0, alignment: .top)
                        .clipped()
                        .opacity(expanded ? 1 : 0)
                        .allowsHitTesting(expanded)
                        .accessibilityHidden(!expanded)
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
                .animation(reduceMotion ? nil : LHTheme.settle, value: expanded)
                .onHover { if $0 { model.prepareAmbianceSounds() } }
                .onAppearWhenShown { if let current = model.ambianceCurrent { tab = tabFor(current.kind) } }
            }
        }

        private func tabFor(_ kind: AmbianceSource.Kind) -> MenuBarPanelModel.AmbianceTab {
            switch kind { case .focus: return .focus; case .relax: return .relax; case .texture: return .texture; case .ownFile: return .ownFile }
        }

        private func toggleExpanded() {
            model.toggleAmbianceExpanded(animated: !reduceMotion)
        }

        private var player: some View {
            HStack(spacing: 10) {
                // No sound chosen yet: the button opens the sounds, never a dead control (P4).
                Button(action: model.ambianceCurrent == nil ? toggleExpanded : model.togglePlay) {
                    Image(systemName: model.ambiancePlaying ? "stop.fill" : "play.fill")
                        .font(.system(size: 12, weight: .bold))
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(LHTheme.elevatedBackground))
                        .overlay(Circle().strokeBorder(LHTheme.separator))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(model.ambianceLoading)
                .help(playLabel)
                .accessibilityLabel(playLabel)
                VStack(alignment: .leading, spacing: 1) {
                    Text(model.ambianceCurrent?.title ?? "Ambiance")
                        .font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text(subtitle).font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText).lineLimit(1)
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 4)
                if model.ambiancePlaying {
                    PanelIconButton(symbol: "forward.fill", label: "Son suivant", quiet: true, action: model.playNext)
                }
                // One symbol, turned: never swap a symbol inside the opening animation (see PanelIconButton.rotation).
                PanelIconButton(symbol: "chevron.down", label: expanded ? "Masquer les sons" : "Choisir un son", quiet: true,
                                rotation: .degrees(expanded ? 180 : 0), action: toggleExpanded)
                    .accessibilityIdentifier("menubar-ambiance-expand")
            }
        }

        private var playLabel: String {
            if model.ambianceCurrent == nil { return "Choisir un son" }
            return model.ambiancePlaying ? "Arrêter l’Ambiance" : "Lire l’Ambiance"
        }

        private var subtitle: String {
            guard let current = model.ambianceCurrent else { return "Ambiance, aucun son choisi" }
            if model.ambianceLoading { return "Chargement du son…" }  // R-73 (R9A-24)
            return model.ambiancePlaying ? "\(kindTitle(current.kind)), en cours" : "Ambiance, dernier son écouté"
        }

        private var volume: some View {
            HStack(spacing: 8) {
                Image(systemName: "speaker.fill").font(.system(size: 10)).accessibilityHidden(true)
                Slider(value: $model.ambianceVolume, in: 0...1)
                    .controlSize(.small)
                    .tint(LHTheme.secondaryText)
                    .accessibilityLabel("Volume de l’Ambiance")
                Image(systemName: "speaker.wave.2.fill").font(.system(size: 10)).accessibilityHidden(true)
            }
            .foregroundStyle(LHTheme.secondaryText)
        }

        private var grid: some View {
            VStack(alignment: .leading, spacing: 8) {
                // UI-12A: the raised pill of GoalongSegmentedControl, kept here so long names may shrink.
                HStack(spacing: 2) {
                    ForEach(tabs, id: \.self) { t in
                        Button { withAnimation(reduceMotion ? nil : LHTheme.settle) { tab = t } } label: {
                            Text(tabTitle(t)).font(.system(size: 12, weight: tab == t ? .semibold : .medium))
                                .lineLimit(1).minimumScaleFactor(0.8)
                                .foregroundStyle(tab == t ? LHTheme.text : LHTheme.secondaryText)
                                .padding(.horizontal, 6).padding(.vertical, 3)
                                .frame(maxWidth: .infinity)
                                .background {
                                    if tab == t {
                                        GoalongSurface(corner: LHTheme.controlRadius - 2, fill: LHTheme.segmentSelected, highlighted: true)
                                            .matchedGeometryEffect(id: "tab", in: tabPill)
                                    }
                                }
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(tab == t ? .isSelected : [])
                    }
                }
                .padding(2)
                .background(LHTheme.insetBackground, in: RoundedRectangle(cornerRadius: LHTheme.controlRadius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: LHTheme.controlRadius, style: .continuous).strokeBorder(LHTheme.controlBorder))
                let sources = model.ambianceSources.filter { $0.kind == kind(of: tab) }
                if sources.isEmpty {
                    Text("Aucun son ici pour l’instant.").font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                } else {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                        ForEach(sources) { source in
                            SoundTile(source: source, selected: source.id == model.ambianceCurrent?.id && model.ambiancePlaying,
                                      pill: tilePill) {
                                model.play(source)
                            }
                        }
                    }
                    .animation(reduceMotion ? nil : LHTheme.settle,
                               value: model.ambiancePlaying ? model.ambianceCurrent?.id : nil)
                }
            }
        }
    }

    private struct SoundTile: View {
        let source: AmbianceSource
        let selected: Bool
        let pill: Namespace.ID
        let action: () -> Void
        @State private var hovered = false
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            Button(action: action) {
                HStack(spacing: 4) {
                    Text(source.title).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 0)
                    if !source.isAvailable {
                        Image(systemName: "arrow.down.circle").font(.system(size: 10)).accessibilityHidden(true)
                    }
                }
                .font(.system(size: 12, weight: selected ? .semibold : .medium))
                .foregroundStyle(source.isAvailable ? LHTheme.text : LHTheme.secondaryText)
                .padding(.horizontal, 8).padding(.vertical, 7)
                // UI-12A: the piece playing wears the raised pill of the panel's other selections, not a black ring.
                .background {
                    RoundedRectangle(cornerRadius: LHTheme.controlRadius, style: .continuous)
                        .fill(hovered && !selected ? LHTheme.hoverBackground : LHTheme.insetBackground)
                    if selected {
                        GoalongSurface(corner: LHTheme.controlRadius, fill: LHTheme.segmentSelected, highlighted: true)
                            .matchedGeometryEffect(id: "tile", in: pill)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!source.isAvailable)
            .onHover { hovered = $0 }
            .animation(reduceMotion ? nil : LHTheme.hover, value: hovered)
            .help(source.isAvailable ? source.title : "\(source.title) : à télécharger dans Ambiance")
            .accessibilityLabel(source.isAvailable ? source.title : "\(source.title), à télécharger dans Ambiance")
            .accessibilityAddTraits(selected ? .isSelected : [])
        }
    }

    // MARK: - Écran rouge

    /// No module to enable: the switch turns red on, the slider changes it live.
    private struct RedScreenSection: View {
        @ObservedObject var model: MenuBarPanelModel

        var body: some View {
            PanelSection(title: "Écran rouge") {
                Toggle("Écran rouge", isOn: Binding(get: { model.redScreen.on }, set: { model.setRedScreen($0) }))
                    .toggleStyle(GoalongSwitchStyle(layout: .switchOnly))
                    .controlSize(.small)
                    .help(model.redScreen.on ? "Rétablir les couleurs (⌃⌥⌘R)" : "Passer l’écran au rouge")
                    .accessibilityIdentifier("menubar-red-screen")
            } content: {
                HStack(spacing: 8) {
                    Image(systemName: "sun.min").font(.system(size: 10)).accessibilityHidden(true)
                    Slider(value: Binding(get: { model.redScreen.intensity }, set: { model.setRedScreenIntensity($0) }), in: 0...1)
                        .controlSize(.small)
                        .tint(LHTheme.secondaryText)
                        .accessibilityLabel("Intensité de l’écran rouge")
                        .accessibilityValue(GoalongUIFormat.percent(model.redScreen.intensity * 100))
                        .accessibilityIdentifier("menubar-red-screen-intensity")
                    Text(GoalongUIFormat.percent(model.redScreen.intensity * 100))
                        .font(.system(size: 12).monospacedDigit())
                        .lineLimit(1)
                        .frame(minWidth: 36, alignment: .trailing)
                        .fixedSize(horizontal: true, vertical: false)
                        .accessibilityHidden(true)
                }
                .foregroundStyle(LHTheme.secondaryText)
                // T-050 point 10: the filter's comfort brightness, next to the intensity.
                HStack(spacing: 8) {
                    Image(systemName: "circle.lefthalf.filled").font(.system(size: 10)).accessibilityHidden(true)
                    Slider(value: Binding(get: { model.redScreen.filterBrightness }, set: { model.setRedScreenFilterBrightness($0) }),
                           in: RedScreenState.filterBrightnessRange)
                        .controlSize(.small)
                        .tint(LHTheme.secondaryText)
                        .accessibilityLabel("Luminosité du filtre")
                        .accessibilityValue(GoalongUIFormat.percent(model.redScreen.filterBrightness * 100))
                        .accessibilityIdentifier("menubar-red-screen-brightness")
                    Text(GoalongUIFormat.percent(model.redScreen.filterBrightness * 100))
                        .font(.system(size: 12).monospacedDigit())
                        .lineLimit(1)
                        .frame(minWidth: 36, alignment: .trailing)
                        .fixedSize(horizontal: true, vertical: false)
                        .accessibilityHidden(true)
                }
                .foregroundStyle(LHTheme.secondaryText)
                .help("Luminosité du filtre")
                if let notice = model.redScreen.notice {
                    Text(notice).font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 6) {
                    if model.redScreen.isProtected {
                        Text("Plage protégée en cours")
                            .font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                    }
                    Spacer(minLength: 0)
                    // T-050 point 13: the ranges are rules of the page « Blocages ».
                    Button("Règles…") { model.openRedScreenSettings() }
                        .buttonStyle(.link).font(.system(size: 12))
                        .help("Ouvrir Garde-fous › Règles")
                        .accessibilityIdentifier("menubar-red-screen-ranges")
                }
            }
        }
    }

    private struct InactiveRow: View {
        let text: String
        let action: String
        let perform: () -> Void

        var body: some View {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(text).font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button(action, action: perform).buttonStyle(LHQuietButtonStyle()).font(.system(size: 12, weight: .medium))
            }
        }
    }

    // MARK: - Footer

    private struct PanelFooter: View {
        @ObservedObject var model: MenuBarPanelModel
        @State private var hovered = false

        var body: some View {
            HStack(spacing: 4) {
                Button(action: model.openApp) {
                    HStack(spacing: 6) {
                        Text("Ouvrir \(ProductIdentity.displayName)").font(.system(size: 13, weight: .medium))
                        Text("⌘O").font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 8).frame(height: 28)
                    .background(RoundedRectangle(cornerRadius: LHTheme.controlRadius, style: .continuous)
                        .fill(hovered ? LHTheme.hoverBackground : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut("o", modifiers: .command)
                .onHover { hovered = $0 }
                PanelIconButton(symbol: "gearshape", label: "Réglages", quiet: true, action: model.openSettings)
                PanelIconButton(symbol: "ellipsis", label: "Plus d’options", quiet: true, action: model.showClassicMenu)
            }
            .padding(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
            .overlay(alignment: .top) { Rectangle().fill(LHTheme.separator).frame(height: 1) }
        }
    }
#endif

// R-70 (déc. 11): « Commencer » stays greyed while a prerequisite is missing, and the panel keeps one call to action.
extension MenuBarPanelModel {
    /// A missing macOS permission stops recording: a session could not observe anything, so it cannot start.
    var focusStartBlocked: Bool { !focusAvailable || attentionFix == .permissions }

    var focusBlockedReason: String? {
        if !focusAvailable { return focusUnavailableReason }
        return attentionFix == .permissions ? "Accès à rétablir avant de commencer." : nil
    }

    /// The header already offers the repair (permission) or the recording settings (gear): no second button below.
    var focusBlockedFix: PanelFix? {
        guard !focusAvailable else { return nil }
        if consentOff && focusUnavailableFix == .recording { return nil }
        return focusUnavailableFix
    }
}
