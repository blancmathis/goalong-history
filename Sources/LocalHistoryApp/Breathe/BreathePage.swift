#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// « Respirer » of the new interface (T-portage C6): a guided breath, by hand or by a rule. Leaving the page
/// does not stop it: the run is the app's, and the page finds it again.
@MainActor struct BreathePage: View {
    @ObservedObject private var runtime = BreatheRuntime.shared

    var body: some View {
        BreathePageContent(store: runtime.store, focus: runtime.session, ruleRuns: runtime.running != nil, session: runtime.pageRun)
    }
}

/// Values in, so renders and tests can show every state.
@MainActor struct BreathePageContent: View {
    enum Sheet: Identifiable {
        case newRule, rule(BreatheRule)
        var id: String { if case .rule(let rule) = self { return rule.id.uuidString } else { return "new" } }
    }
    @ObservedObject var store: BreatheRuleStore
    var focus: FocusSession?
    /// A rule has its own run on screen: the one of the page stops.
    var ruleRuns = false
    var now: Date?
    @StateObject private var session: BreatheSession
    @State private var sheet: Sheet?
    @State private var deleting: BreatheRule?

    init(store: BreatheRuleStore, focus: FocusSession? = nil, ruleRuns: Bool = false, now: Date? = nil, session: BreatheSession? = nil) {
        (self.store, self.focus, self.ruleRuns, self.now) = (store, focus, ruleRuns, now)
        _session = StateObject(wrappedValue: session ?? BreatheSession())
    }

    var body: some View {
        GeometryReader { area in
            ScrollView { content(width: area.size.width) }
        }
        .background(HomeTheme.canvas)
        .accessibilityIdentifier("breathe-page")
        .onChange(of: ruleRuns) { if $0 { session.stop() } }
        .sheet(item: $sheet) { value in
            BreatheRuleSheet(rule: { if case .rule(let rule) = value { return rule } else { return nil } }(), store: store) { sheet = nil }.goalongControls()
        }
        .alert("Supprimer cette règle ?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { rule in
            Button("Supprimer", role: .destructive) { store.delete(rule.id) }
            Button("Annuler", role: .cancel) {}
        } message: { rule in Text(rule.phrase + ".") }
    }

    private func content(width page: CGFloat) -> some View {
        let width = ScreenPageContent.contentWidth(page)
        return VStack(alignment: .leading, spacing: 20) {
            Text("Respirer").homeText(26, .medium, tracking: -0.6, HomeTheme.ink).accessibilityAddTraits(.isHeader).frame(height: 34)
            if let problem = store.problem {
                BlocageNoticeCard(notice: .init(id: "breathe-problem", text: problem, onClose: { store.problem = nil }))
            }
            card
            // The states of the rules move with the day.
            TimelineView(.periodic(from: GoalongToday.now, by: 30)) { context in
                rules(now: now ?? GoalongToday.timeline(context.date))
            }
            .padding(.top, 8)
        }
        .frame(width: width, alignment: .leading).padding(.top, HomeLayout(width: page).top).padding(.bottom, 56).frame(maxWidth: .infinity)
    }

    // MARK: The run

    private var card: some View {
        VStack(spacing: 26) {
            BlockingFlowCentered(spacing: 14) {
                BreatheChoice(label: "Rythme", values: BreathePattern.allCases, title: \.title, id: "pattern",
                              selected: Binding(get: { session.plan.pattern }, set: { session.choose(pattern: $0) }))
                BreatheChoice(label: "Durée", values: BreathePlan.minuteChoices, title: { "\($0) min" }, id: "minutes",
                              selected: Binding(get: { session.plan.minutes }, set: { session.choose(minutes: $0) }))
            }
            // The place stays while the run is on: nothing jumps.
            .opacity(session.isRunning ? 0 : 1).disabled(session.isRunning).accessibilityHidden(session.isRunning)
            BreatheOrb(session: session)
            BreatheStatus(session: session).frame(minHeight: 20)
            button
        }
        .padding(.top, 34).padding(.horizontal, 24).padding(.bottom, 30).frame(maxWidth: .infinity).homeCard(shadow: true)
        .overlay(alignment: .topTrailing) { BreatheSoundButton().padding(14) }
        .accessibilityElement(children: .contain).accessibilityIdentifier("breathe-card")
    }

    @ViewBuilder private var button: some View {
        if session.isRunning {
            Button("Arrêter") { session.stop() }.buttonStyle(HomeSecondaryButtonStyle(tall: true)).keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("breathe-stop")
        } else {
            Button { session.start() } label: { Text(session.isDone ? "Recommencer" : "Démarrer").frame(minWidth: 92) }
                .buttonStyle(HomeMainButtonStyle()).disabled(ruleRuns).accessibilityIdentifier("breathe-start")
        }
    }

    // MARK: Rules

    private func rules(now: Date) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Text("Règles").homeText(14, .semibold, tracking: -0.1, HomeTheme.ink).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button("+ Nouvelle règle") { sheet = .newRule }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("breathe-new-rule")
            }
            .frame(height: 27)
            if store.rules.isEmpty {
                Text("Aucune règle pour l’instant. Tu démarres une séance avec le bouton.").homeText(13, HomeTheme.muted).accessibilityIdentifier("breathe-no-rule")
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(store.rules.enumerated()), id: \.element.id) { index, rule in
                        if index > 0 { HomeLine() }
                        Button { sheet = .rule(rule) } label: {
                            HStack(spacing: 18) {
                                Text(rule.phrase).homeText(13, HomeTheme.ink).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Text(rule.state(session: focus, now: now)).homeText(12, HomeTheme.muted).monospacedDigit().lineLimit(1).fixedSize()
                            }
                            .padding(.vertical, 14).padding(.horizontal, 24)
                        }
                        .buttonStyle(HomeRowButtonStyle(radius: 0)).accessibilityHint("Ouvre la règle")
                        .accessibilityIdentifier("breathe-rule-\(index)")
                        .contextMenu {
                            Button("Modifier…") { sheet = .rule(rule) }
                            Divider()
                            Button("Supprimer…", role: .destructive) { deleting = rule }
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: HomeTheme.cardRadius, style: .continuous)).homeCard(shadow: true)
            }
        }
    }
}

/// The sentence of the pattern, then what is left, then « C’est fait. ».
struct BreatheStatus: View {
    @ObservedObject var session: BreatheSession

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.25, paused: !session.isRunning)) { _ in
            Text(session.isRunning ? "Encore \(session.timeLeft)" : session.isDone ? "C’est fait." : session.plan.pattern.line)
                .homeText(13, HomeTheme.muted).monospacedDigit().multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityIdentifier("breathe-status")
    }
}

/// Two groups side by side, one under the other when they do not fit.
private struct BlockingFlowCentered<Content: View>: View {
    let spacing: CGFloat
    @ViewBuilder var content: () -> Content

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: spacing) { content() }
            VStack(spacing: 10) { content() }
        }
    }
}

/// A short choice with a sliding thumb, as in Journal and Accueil.
struct BreatheChoice<Value: Hashable>: View {
    let label: String
    let values: [Value]
    let title: (Value) -> String
    let id: String
    @Binding var selected: Value
    @Environment(\.goalongReduceMotion) private var reduceMotion
    @Namespace private var space

    var body: some View {
        HStack(spacing: 2) {
            ForEach(values, id: \.self) { value in
                let on = value == selected
                Button {
                    withAnimation(reduceMotion ? nil : .timingCurve(0.32, 0.72, 0, 1, duration: 0.32)) { selected = value }
                } label: {
                    Text(title(value)).homeText(12, .medium, on ? HomeTheme.ink : HomeTheme.muted).lineLimit(1).fixedSize()
                        .padding(.horizontal, 11).frame(height: 25)
                        .background {
                            if on {
                                RoundedRectangle(cornerRadius: 5, style: .continuous).fill(HomeTheme.thumb).shadow(color: HomeTheme.shadow, radius: 1, y: 1)
                                    .matchedGeometryEffect(id: "thumb", in: space)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityIdentifier("breathe-\(id)-\(values.firstIndex(of: value) ?? 0)")
            }
        }
        .padding(3).background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(HomeTheme.sidebar))
        .accessibilityElement(children: .contain).accessibilityLabel(label)
    }
}
#endif
