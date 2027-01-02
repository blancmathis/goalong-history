#if os(macOS)
import SwiftUI
import Foundation
import AppKit
import UniformTypeIdentifiers

/// One vocabulary and one binding for onboarding, settings and the applied summary.
enum RecordingSignal: String, CaseIterable, Identifiable {
    case clicks, scrolling, typing, shortcuts, windowTitles, interfaceLabels, browserURLs
    var id: String { rawValue }
    var title: String {
        switch self {
        case .clicks: return "Clics"
        case .scrolling: return "Défilement"
        case .typing: return GoalongNewInterface.current ? "Activité au clavier" : "Activité de frappe"
        case .shortcuts: return "Raccourcis"
        case .windowTitles: return "Titres des fenêtres"
        case .interfaceLabels: return "Libellés des boutons"
        case .browserURLs: return "Adresses des pages"
        }
    }
    var detail: String {
        switch self {
        case .clicks: return "Position et cible du clic. Les libellés dépendent des options choisies."
        case .scrolling: return "Direction et nombre de défilements. Aucune capture d’écran."
        case .typing: return "Nombre et durée des frappes. Aucun caractère ni touche précise."
        case .shortcuts: return "Utilisation de raccourcis, sans les combinaisons exactes."
        case .windowTitles: return "Peut révéler des noms de documents et des informations personnelles."
        case .interfaceLabels: return "Peut contenir des informations personnelles affichées dans les boutons et champs."
        case .browserURLs: return "Peut révéler les pages visitées, même lorsque les paramètres sont masqués."
        }
    }
    var keyPath: WritableKeyPath<DashboardSettingsDraft, Bool> {
        switch self {
        case .clicks: return \.captureClicks
        case .scrolling: return \.captureScroll
        case .typing: return \.captureKeyboardActivity
        case .shortcuts: return \.captureShortcuts
        case .windowTitles: return \.captureWindowTitles
        case .interfaceLabels: return \.captureElementLabels
        case .browserURLs: return \.captureURLs
        }
    }
}

struct RecordingChoicesView: View {
    @Binding var draft: DashboardSettingsDraft
    /// Settings use one column so every switch sits on the shared right edge (UI-48).
    var columns = 2
    /// Locks the switches only, so each « En savoir plus » stays usable (R281-7). nil: locked when the view is disabled.
    var locked: Bool? = nil
    /// Signals that have their switch on the page already: one switch, one place.
    var elsewhere: Set<RecordingSignal> = []
    @Environment(\.isEnabled) private var environmentEnabled
    private var isEnabled: Bool { !(locked ?? !environmentEnabled) }
    @ObservedObject private var consents = GoalongCapabilityConsentStore.shared
    /// Why the switches are locked. « Appels » is named only when it stays on (UI-12C, screens 24/44).
    static func lockedReason(localRecordingOn: Bool, callsOn: Bool) -> String {
        guard !localRecordingOn else { return "Ces choix restent verrouillés tant que le fichier de réglages est illisible." }
        let reason = tu("Activez l’enregistrement de ce Mac pour modifier ces choix.")
        return callsOn ? reason + " « Appels » est une source à part : il reste allumé." : reason
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !isEnabled {
                // The shared warning banner (DESIGN §9), not loose fine print (UI-14, 24/44).
                GoalongBanner(symbol: "lock", title: "Choix verrouillés",
                              detail: Self.lockedReason(localRecordingOn: consents.isEnabled(.localComputerHistory),
                                                        callsOn: draft.captureCallPresence),
                              tone: .warning)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("recording-choices-locked-reason")
            }
            HStack {
                Text("Applications et durées").font(.system(size: 13, weight: .medium))
                Spacer()
                Text("Toujours enregistré").font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
            }
            Rectangle().fill(LHTheme.separator).frame(height: 1)
            signalGroup("Interactions", choices: choices([.clicks, .scrolling, .typing, .shortcuts]) + [calls])
            Rectangle().fill(LHTheme.separator).frame(height: 1)
            signalGroup("Titres et adresses", choices: choices([.windowTitles, .interfaceLabels, .browserURLs]))
            if (!draft.excludedDomainsText.isEmpty || !draft.includedDomainsText.isEmpty) && !draft.captureURLs {
                Label(tu("Les filtres web peuvent bloquer le navigateur. Vérifiez Apps et sites."), systemImage: "info.circle")
                    .font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
            }
        }
    }
    private struct Choice: Identifiable {
        let id: String, title: String, detail: String
        let isOn: Binding<Bool>
    }
    private func choices(_ signals: [RecordingSignal]) -> [Choice] {
        signals.filter { !elsewhere.contains($0) }.map { signal in
            Choice(id: signal.rawValue, title: signal.title, detail: signal.detail,
                   isOn: Binding(get: { draft[keyPath: signal.keyPath] }, set: { draft[keyPath: signal.keyPath] = $0 }))
        }
    }
    /// A separate source, outside the recording profile and its count.
    private var calls: Choice {
        Choice(id: "calls", title: "Appels",
               detail: "L’heure et l’app qui utilise le micro ou la caméra. Ni son, ni image, et jamais ajouté au temps actif.",
               isOn: $draft.captureCallPresence)
    }
    private func signalGroup(_ title: String, choices: [Choice]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(LHTheme.secondaryText)
            Grid(horizontalSpacing: 32, verticalSpacing: 0) {
                ForEach(0..<((choices.count + columns - 1) / columns), id: \.self) { row in
                    GridRow {
                        ForEach(Array(choices[(row * columns)..<min(row * columns + columns, choices.count)])) { choice in
                            HStack(spacing: 8) {
                                Text(choice.title).font(.system(size: 13))
                                GoalongHelpButton(text: choice.detail)
                                Spacer(minLength: 8)
                                if !isEnabled && choice.id == "calls" && choice.isOn.wrappedValue {
                                    // Says on the row why this locked switch alone is on (UI-14, 24/44).
                                    Text("Réglé à part, dans Appels").font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                                }
                                Toggle(choice.title, isOn: choice.isOn)
                                    .labelsHidden().toggleStyle(.goalongSwitchOnly).disabled(!isEnabled)
                                    .accessibilityIdentifier("recording-\(choice.id)")
                            }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        }
                    }
                }
            }
        }
    }
}

enum PrivacyScopeInput {
    static func domains(_ text: String) throws -> [String] {
        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard lines.count <= 512 else { throw invalid("512 domaines au maximum par liste.") }
        var output: [String] = []
        for line in lines {
            let raw = line.hasPrefix("*.") ? String(line.dropFirst(2)) : line
            let candidate = raw.contains("://") ? raw : "https://" + raw
            guard let url = URLComponents(string: candidate),
                  ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
                  url.user == nil, url.password == nil,
                  let host = url.url?.host?.lowercased(), !host.isEmpty, host.utf8.count <= 253,
                  !host.contains(where: { $0.isWhitespace }),
                  host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy({
                      !$0.isEmpty && $0.count <= 63 && !$0.hasPrefix("-") && !$0.hasSuffix("-")
                      && $0.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" }
                  }) else { throw invalid(tu("Indiquez un domaine ou une adresse de site par ligne, par exemple exemple.fr. Entrée invalide : \(line.prefix(100))")) }
            if !output.contains(host) { output.append(host) }
        }
        return output
    }
    static func invalid(_ message: String) -> NSError {
        NSError(domain: "GoalongPrivacyChoices", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}

extension DashboardSettingsDraft {
    func validatePrivacyRules() throws {
        _ = try PrivacyScopeInput.domains(excludedDomainsText)
        _ = try PrivacyScopeInput.domains(includedDomainsText)
        for text in [excludedApplicationsText, includedApplicationsText] {
            let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            guard lines.count <= 512, lines.allSatisfy({ $0.utf8.count <= 256 && !$0.contains(where: { $0.isWhitespace }) }) else {
                throw PrivacyScopeInput.invalid(tu("Indiquez un identifiant d’application par ligne, sans espace ; 512 au maximum."))
            }
        }
    }
    var recordingSummary: String {
        let enabled = RecordingSignal.allCases.filter { self[keyPath: $0.keyPath] }.map(\.title)
        return enabled.isEmpty ? "Activité des apps uniquement ; détails facultatifs désactivés." : "Activité des apps, avec : " + enabled.joined(separator: ", ").lowercased() + "."
    }
}
/// Native app selection avoids requiring people to discover bundle identifiers.
struct ApplicationScopePickerButton: View {
    @Binding var text: String
    @State private var error: String?
    init(text: Binding<String>, error: String? = nil) { _text = text; _error = State(initialValue: error) }
    var body: some View {
        Button("Choisir des applications…", action: chooseApplications)
            .buttonStyle(LHSecondaryButtonStyle())
            .help(tu("Choisissez des applications sans les ouvrir. Leurs identifiants sont ajoutés à cette liste, qui reste à enregistrer."))
            .alert("L’application n’a pas pu être ajoutée", isPresented: Binding(
                get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK", role: .cancel) { error = nil }
            } message: { Text(error ?? "") }
    }
    private func chooseApplications() {
        let panel = NSOpenPanel()
        panel.title = "Choisir des applications"
        panel.prompt = "Ajouter"
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.applicationBundle]
        let completion: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK else { return }
            let identifiers = panel.urls.compactMap { Bundle(url: $0)?.bundleIdentifier }
            guard identifiers.count == panel.urls.count else {
                error = "Une application choisie n’a pas d’identifiant. Aucune règle n’a été modifiée."
                return
            }
            var lines = text.components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            for identifier in identifiers where !lines.contains(identifier) { lines.append(identifier) }
            text = lines.joined(separator: "\n")
        }
        if let window = NSApplication.shared.keyWindow { panel.beginSheetModal(for: window, completionHandler: completion) }
        else { panel.begin(completionHandler: completion) }
    }
}
#endif
