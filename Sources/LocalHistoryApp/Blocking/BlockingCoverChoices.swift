#if os(macOS)
import LocalHistoryCore
import SwiftUI

// The screen of a blocked app or site shows what is left to do, how far it is, and one action. Every other way waits under
// « Autres choix »: the same ways, with the same conditions, as when they were all buttons.

/// The one action the screen shows first.
enum BlockScreenMain: Hashable {
    /// The routine that blocks the list by itself.
    case routine(UUID)
    /// A routine that a rule « tant que » asks for.
    case untilRoutine(UUID)
    /// « Masquer », for an app.
    case hide
    case act(BlockScreenAct)

    /// A routine to finish leads. Then an app is hidden; a site, which nothing hides, shows what moves the rule on: what
    /// Goalong can read comes first. « C’est fait » is beside the thing itself (`BlockingUntilSteps`). Nil: nothing to do but wait.
    static func of(_ screen: BlockScreenOffer, app: Bool) -> Self? {
        if let routine = screen.routine { return .routine(routine.id) }
        if let until = screen.until, !until.isMarked, let id = until.routineID { return .untilRoutine(id) }
        if app { return .hide }
        guard let until = screen.until else { return nil }
        let ways = BlockScreenWay.all(until).map(\.main), left = until.steps.filter { !$0.isDone }
        if let id = left.compactMap(\.routineID).first { return .untilRoutine(id) }
        let read: [Self] = [.act(.resume(until.ruleID)), .act(.check(until.ruleID))]
        return read.first { ways.contains($0) } ?? ways.first
    }

    /// Return does it. « C’est fait » is wanted: no key does it.
    var takesReturn: Bool { if case .act = self { return false } else { return true } }
}

/// One way that a rule « tant que » gives on the screen.
struct BlockScreenWay: Hashable, Identifiable {
    var main: BlockScreenMain
    var title: String
    var note: String?
    var id: String

    /// Every way of the rule, in the order of its things, except « C’est fait » for one thing: it is in the list above.
    static func all(_ offer: BlockUntilOffer) -> [Self] {
        var ways: [Self] = []
        func add(_ main: BlockScreenMain, _ title: String, note: String? = nil, _ id: String) {
            // Two paused measures: the recording goes on once for both.
            if !ways.contains(where: { $0.main == main }) { ways.append(.init(main: main, title: title, note: note, id: "blocking-cover-" + id)) }
        }
        if !offer.isMarked, let id = offer.routineID { add(.untilRoutine(id), BlockingUntilWords.routine(offer), "until-routine") }
        for (index, step) in offer.steps.enumerated() {
            if step.canResume { add(.act(.resume(offer.ruleID)), BlockingUntilWords.resumeRecording, "until-resume-\(index)") }
            if let id = step.routineID { add(.untilRoutine(id), BlockingUntilWords.routine(begun: step.hasBegun), note: step.title, "until-routine-\(index)") }
        }
        if offer.canCheck { add(.act(.check(offer.ruleID)), BlockingUntilWords.check, "until-check") }
        if !offer.isMarked, offer.steps.isEmpty, offer.canDeclare { add(.act(.declare(offer.ruleID)), BlockingUntilWords.done, "done") }
        return ways
    }
    /// Those that wait under « Autres choix ».
    static func others(_ screen: BlockScreenOffer, app: Bool) -> [Self] {
        let main = BlockScreenMain.of(screen, app: app)
        return screen.until.map(all)?.filter { $0.main != main } ?? []
    }
    /// The main action, when the rule « tant que » gives it.
    static func main(_ screen: BlockScreenOffer, app: Bool) -> Self? {
        let main = BlockScreenMain.of(screen, app: app)
        return screen.until.map(all)?.first { $0.main == main }
    }

    func run(_ onAct: (BlockScreenAct) -> Void, _ onRoutine: (UUID) -> Void) {
        switch main {
        case .act(let act): onAct(act)
        case .routine(let id), .untilRoutine(let id): onRoutine(id)
        case .hide: break
        }
    }
}

/// The main action of a rule « tant que ».
struct BlockingCoverWayButton: View {
    let way: BlockScreenWay
    var isDefault = false
    let onAct: (BlockScreenAct) -> Void
    let onRoutine: (UUID) -> Void

    var body: some View {
        Button(way.title) { way.run(onAct, onRoutine) }.buttonStyle(BlockingCoverButtonStyle(main: true))
            .keyboardShortcut(isDefault && way.main.takesReturn ? .defaultAction : nil)
            .accessibilityIdentifier(way.id)
    }
}

/// « Autres choix »: one calm line; a click shows the other ways under it, one row each. Closed, they are not built.
struct BlockingCoverOthers<Content: View>: View {
    @Binding var isOpen: Bool
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 8) {
            Button { isOpen.toggle() } label: {
                HStack(spacing: 6) {
                    Text(BlockingUntilWords.others)
                    HomeIcon(path: HomeIcons.chevron, size: 12, stroke: 2).rotationEffect(.degrees(isOpen ? -90 : 90)).accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(BlockingCoverLinkStyle())
            .accessibilityLabel(BlockingUntilWords.others).accessibilityValue(isOpen ? "Ouvert" : "Fermé")
            .accessibilityIdentifier("blocking-cover-others")
            if isOpen {
                let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
                VStack(spacing: 0) { content() }
                    .background(HomeTheme.card).clipShape(shape).overlay(shape.strokeBorder(HomeTheme.border, lineWidth: 1))
                    .accessibilityElement(children: .contain)
            }
        }
        .frame(maxWidth: 440)
    }
}

/// One other way: the whole row is the button.
struct BlockingCoverChoice: View {
    let title: String
    var note: String?
    let id: String
    let act: () -> Void

    var body: some View {
        Button(action: act) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).lineLimit(2)
                if let note { Text(note).homeText(12, HomeTheme.muted).monospacedDigit() }
            }
            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
        }
        .buttonStyle(RowStyle()).accessibilityIdentifier(id)
    }

    private struct RowStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }
        private struct Face: View {
            let configuration: ButtonStyleConfiguration
            @Environment(\.isEnabled) private var isEnabled
            @State private var hovered = false
            var body: some View {
                configuration.label.homeText(13, .medium, isEnabled ? HomeTheme.ink : HomeTheme.faint)
                    .padding(.horizontal, 16).padding(.vertical, 9).frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                    .background(isEnabled && (hovered || configuration.isPressed) ? HomeTheme.hover : .clear)
                    .overlay(alignment: .top) { HomeLine() }
                    .contentShape(Rectangle()).onHover { hovered = $0 }
            }
        }
    }
}

/// A row that is not a button: a question, a field, or why a way is closed.
struct BlockingCoverChoiceBox<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View {
        content().padding(.horizontal, 16).padding(.vertical, 12).frame(maxWidth: .infinity).overlay(alignment: .top) { HomeLine() }
    }
}

/// Where the column ends, from the top of what is seen.
private struct BlockingCoverBottom: PreferenceKey {
    static let space = "blocking-cover-scroll"
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// The page fades at the bottom while there is more to read. It takes no click.
private struct BlockingCoverMore: View {
    var body: some View {
        LinearGradient(colors: [HomeTheme.canvas.opacity(0), HomeTheme.canvas], startPoint: .top, endPoint: .bottom).frame(height: 88)
            .overlay(alignment: .bottom) {
                HomeIcon(path: HomeIcons.chevron, size: 16, stroke: 2).rotationEffect(.degrees(90)).foregroundStyle(HomeTheme.muted).padding(.bottom, 12)
            }
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// The column stays in the middle; opened in a small window, it scrolls, so that no way is out of reach.
struct BlockingCoverScroll<Content: View>: View {
    @ViewBuilder let content: () -> Content
    /// Something is hidden under the bottom edge.
    @State private var hasMore = false
    /// The scaled preview of the page « Blocage » is disabled: it is drawn as it is.
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        if isEnabled {
            GeometryReader { space in
                if #available(macOS 13.3, *) { scroll(space.size).scrollBounceBehavior(.basedOnSize) } else { scroll(space.size) }
            }
        } else { content() }
    }
    private func scroll(_ size: CGSize) -> some View {
        ScrollView(.vertical) {
            content().frame(maxWidth: .infinity, minHeight: size.height)
                .background(GeometryReader { inner in
                    Color.clear.preference(key: BlockingCoverBottom.self, value: inner.frame(in: .named(BlockingCoverBottom.space)).maxY)
                })
        }
        .coordinateSpace(name: BlockingCoverBottom.space)
        .onPreferenceChange(BlockingCoverBottom.self) { bottom in let more = bottom > size.height + 12; if more != hasMore { hasMore = more } }
        .overlay(alignment: .bottom) { if hasMore { BlockingCoverMore() } }
    }
}
#endif
