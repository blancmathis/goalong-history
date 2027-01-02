#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// Why no session can start now, as the menu bar says it. Every page with a « Se concentrer » greys it and says this
/// under it. Nil: a session can start.
@MainActor struct FocusHold {
    enum Way: Equatable { case off, everything, paused, access }
    let way: Way
    /// Nil: the banner above the page resumes everything.
    var act: (() -> Void)?

    var text: String {
        switch way {
        case .off: return MenuBarPanelModel.recordToFocus
        case .everything, .paused: return MenuBarPanelModel.resumeToFocus
        case .access: return MenuBarPanelModel.accessToFocus
        }
    }
    var button: String {
        switch way {
        case .off: return MenuBarPanelModel.PanelFix.recording.label
        case .everything, .paused: return "Reprendre"
        case .access: return MenuBarPanelModel.PanelFix.permissions.label
        }
    }
    var spoken: String { way == .paused ? "Reprendre l’enregistrement" : button }

    /// The order of the menu bar. An access that macOS has not confirmed yet holds nothing.
    static func way(recordingChosen: Bool, everythingPaused: Bool, runtime: RuntimePresentation) -> Way? {
        if !recordingChosen { return .off }
        if everythingPaused { return .everything }
        if [.paused, .suppressed(.manualPause)].contains(runtime.state) { return .paused }
        return MenuBarPanelModel.lacksAccess(runtime.captureHealth?.state) ? .access : nil
    }
    static func now(_ model: DashboardViewModel, recordingChosen: Bool, everythingPaused: Bool, runtime: RuntimePresentation) -> FocusHold? {
        way(recordingChosen: recordingChosen, everythingPaused: everythingPaused, runtime: runtime).map { way in
            switch way {
            case .off: return FocusHold(way: way) { model.openRecordingSettings() }
            case .everything: return FocusHold(way: way)
            case .paused: return FocusHold(way: way) { model.resumeRecording() }
            case .access: return FocusHold(way: way) { model.openSettingsPane(.permissions) }
            }
        }
    }
    /// From a sheet: it closes before « Réglages » opens. Resuming leaves it where it is.
    func leaving(_ close: @escaping () -> Void) -> FocusHold {
        guard way == .off || way == .access, let act else { return self }
        return FocusHold(way: way) { close(); act() }
    }
}

/// The words under the grey button, and the one thing to do.
struct FocusHoldLine: View {
    let hold: FocusHold

    var body: some View {
        HStack(spacing: 10) {
            Text(tu(hold.text)).homeText(12, HomeTheme.soft).fixedSize(horizontal: false, vertical: true)
            if let act = hold.act {
                Button(hold.button, action: act).buttonStyle(HomeLinkButtonStyle())
                    .accessibilityLabel(hold.spoken).accessibilityIdentifier("focus-hold-act")
            }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("focus-hold")
    }
}

private struct FocusHoldKey: EnvironmentKey { static var defaultValue: FocusHold? { nil } }
extension EnvironmentValues {
    var focusHold: FocusHold? {
        get { self[FocusHoldKey.self] }
        set { self[FocusHoldKey.self] = newValue }
    }
}

extension View {
    /// Put last on a page: its sheets read it too.
    func focusHold(from model: DashboardViewModel) -> some View { modifier(FocusHoldReader(model: model, runtimeStore: model.runtimeStore)) }
}

private struct FocusHoldReader: ViewModifier {
    let model: DashboardViewModel
    @ObservedObject var runtimeStore: DashboardRuntimeState
    @ObservedObject private var consents = GoalongCapabilityConsentStore.shared
    @State private var everythingPaused = GoalongGlobalPause.known().blocksActivity

    init(model: DashboardViewModel, runtimeStore: DashboardRuntimeState) {
        self.model = model
        _runtimeStore = ObservedObject(wrappedValue: runtimeStore)
    }

    func body(content: Content) -> some View {
        content.environment(\.focusHold, .now(model, recordingChosen: consents.isEnabled(.localComputerHistory), everythingPaused: everythingPaused,
                                               runtime: runtimeStore.runtime))
            .onReceive(NotificationCenter.default.publisher(for: .goalongGlobalPauseDidChange).receive(on: DispatchQueue.main)) { _ in
                everythingPaused = GoalongGlobalPause.load().blocksActivity
            }
    }
}
#endif
