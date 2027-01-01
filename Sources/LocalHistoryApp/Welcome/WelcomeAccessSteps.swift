#if os(macOS)
import SwiftUI

/// What macOS has to allow, one screen each, and the summary.
extension WelcomeView {
    // MARK: Calendar

    @ViewBuilder var calendarStep: some View {
        let facts = flow.facts
        WelcomeAccessRow(title: "Ton calendrier", detail: calendarDetail, isDone: facts.hasCalendar, doneTitle: "Connecté") {
            if flow.isAskingCalendar { Text("J’attends ta réponse…").homeText(13, HomeTheme.muted) } else {
                Button(facts.calendar == .permissionDenied ? "Ouvrir le réglage" : "Connecter") { flow.allowCalendar() }
                    .buttonStyle(HomeMainButtonStyle()).disabled(facts.calendar == nil).accessibilityIdentifier("welcome-calendar")
            }
        }
        if facts.hasCalendar, let events = facts.events {
            VStack(alignment: .leading, spacing: 8) {
                Text(events.isEmpty ? "Rien de prévu aujourd’hui." : "Aujourd’hui").homeText(13, .medium, HomeTheme.ink)
                ForEach(events.prefix(3)) { event in
                    HStack(spacing: 10) {
                        Text(event.allDay ? "Journée" : GoalongUIFormat.time(event.start)).homeText(13, HomeTheme.muted).monospacedDigit().frame(width: 56, alignment: .leading)
                        Text(event.title).homeText(13, HomeTheme.ink).lineLimit(1)
                    }
                }
                if events.count > 3 { Text("et \(events.count - 3) de plus").homeText(13, HomeTheme.muted) }
            }
            .padding(.top, 18)
        }
    }
    private var calendarDetail: String {
        switch flow.facts.calendar {
        case .ready where flow.facts.hasCalendar: return "Je lis les calendriers de ce Mac."
        case .permissionDenied: return "macOS a refusé l’accès. Dans le réglage, choisis « Accès complet » pour \(PermissionSetupCopy.macOSListName())."
        case .unsupported, .failed: return "macOS n’a pas pu répondre. Réessaie dans un moment."
        default: return "Ceux de l’app Calendrier. macOS va te demander ton accord."
        }
    }

    // MARK: Recording

    @ViewBuilder var windowStep: some View {
        let facts = flow.facts, status = facts.access[.localComputerHistory], isOn = facts.on.contains(.localComputerHistory)
        WelcomeAccessRow(title: status == .inputMonitoring ? "Surveillance de l’entrée" : "Accessibilité", detail: accessDetail(status, .localComputerHistory),
                         isDone: status == .ready && isOn, doneTitle: "Autorisé") {
            accessButton(.localComputerHistory, status)
        }
        if isOn, status == .ready { proof.padding(.top, 20) }
        VStack(alignment: .leading, spacing: 10) {
            Text(recorded).homeText(13, HomeTheme.muted).lineSpacing(3)
            Text("Jamais : les touches que tu tapes, tes mots de passe, une image de ton écran.").homeText(13, HomeTheme.muted).lineSpacing(3)
            Button("Choisir ce que j’enregistre") { showsChoices = true }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("welcome-choices")
        }
        .fixedSize(horizontal: false, vertical: true).padding(.top, 20)
    }
    /// The true list: what is chosen now, or what turning it on would choose.
    private var recorded: String {
        let names = flow.facts.recorded
        return "J’enregistre sur ce Mac : l’app devant toi" + (names.isEmpty ? "." : ", " + names.joined(separator: ", ") + ".")
    }

    private func accessDetail(_ status: SourceAccessStatus?, _ capability: GoalongCapability) -> String {
        if flow.facts.late.contains(capability) { return "macOS ne répond pas. Rouvre Goalong : tu reviendras ici." }
        let app = PermissionSetupCopy.macOSListName()
        switch status {
        case nil: return "Je vérifie l’accès…"
        case .ready: return flow.facts.on.contains(capability) ? "macOS a donné l’accès." : "macOS a donné l’accès. Il reste à commencer."
        case .accessibility: return "Dans le réglage, allume \(app). Je le vois tout seul, et l’enregistrement commence."
        case .inputMonitoring: return "Un deuxième réglage, pour compter les clics et les frappes. Allume \(app), l’enregistrement commence ensuite."
        case .fullDiskAccess: return "Il faut « Accès complet au disque ». Allume \(app). Si macOS demande de rouvrir, accepte : tu reviendras ici."
        case .screenTimeSetup: return "Allume d’abord Temps d’écran dans les réglages du Mac."
        case .unavailable(let message): return message
        }
    }
    @ViewBuilder private func accessButton(_ capability: GoalongCapability, _ status: SourceAccessStatus?) -> some View {
        if flow.facts.late.contains(capability) {
            Button("Rouvrir Goalong") { flow.restart() }.buttonStyle(HomeMainButtonStyle())
        } else if status == .ready {
            Button(capability == .localComputerHistory ? "Commencer" : "Ajouter") { flow.allow(capability) }.buttonStyle(HomeMainButtonStyle()).accessibilityIdentifier("welcome-allow-\(capability.rawValue)")
        } else if case .unavailable = status {
            Button("Réessayer") { flow.refresh() }.buttonStyle(HomeSecondaryButtonStyle(tall: true))
        } else {
            Button("Ouvrir le réglage") { flow.allow(capability) }.buttonStyle(HomeMainButtonStyle()).disabled(status == nil).accessibilityIdentifier("welcome-allow-\(capability.rawValue)")
        }
    }

    /// What really arrived, with its hour. Clicking here is enough to see it change.
    private var proof: some View {
        let facts = flow.facts
        return VStack(alignment: .leading, spacing: 10) {
            if facts.isPaused {
                HStack(spacing: 12) {
                    Text("Tout l’enregistrement est en pause.").homeText(13, HomeTheme.ink)
                    Button("Reprendre") { flow.resume() }.buttonStyle(HomeSecondaryButtonStyle())
                }
            } else {
                sign(facts.proof.window.map { "Fenêtre vue à \(GoalongUIFormat.time($0))" } ?? "J’attends une première fenêtre. Change d’app, puis reviens.", facts.proof.window != nil)
                sign(facts.proof.input.map { "Clic ou frappe reçus à \(GoalongUIFormat.time($0))" } ?? "J’attends un premier clic. Clique n’importe où.", facts.proof.input != nil)
                if facts.proof == WelcomeProof() {
                    HStack(spacing: 12) {
                        Text("Rien n’arrive ? macOS demande parfois de rouvrir l’app.").homeText(13, HomeTheme.muted)
                        Button("Rouvrir Goalong") { flow.restart() }.buttonStyle(HomeLinkButtonStyle())
                    }
                }
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).homeCard()
        .accessibilityElement(children: .contain).accessibilityIdentifier("welcome-proof")
    }
    private func sign(_ text: String, _ isDone: Bool) -> some View {
        HStack(spacing: 10) { HomeTick(done: isDone); Text(text).homeText(13, isDone ? HomeTheme.ink : HomeTheme.muted).monospacedDigit() }
            .accessibilityElement(children: .combine)
    }

    // MARK: What the Mac already has

    @ViewBuilder var diskStep: some View {
        let facts = flow.facts
        VStack(alignment: .leading, spacing: 0) {
            source(.appleScreenTime, "Temps d’écran", "Le temps par app que macOS compte déjà, ici et sur tes autres appareils Apple.")
            HomeLine()
            source(.aiConversations, "Tes échanges avec l’IA", "Ceux que tes outils IA gardent sur ce Mac.")
        }
        if facts.access[.appleScreenTime] == .fullDiskAccess || facts.access[.aiConversations] == .fullDiskAccess {
            Text("Si rien ne change après le réglage, rouvre Goalong : tu reviendras à cet écran.").homeText(13, HomeTheme.muted).padding(.top, 16)
            Button("Rouvrir Goalong") { flow.restart() }.buttonStyle(HomeLinkButtonStyle()).padding(.top, 4)
        }
    }
    private func source(_ capability: GoalongCapability, _ title: String, _ detail: String) -> some View {
        let status = flow.facts.access[capability], isOn = flow.facts.on.contains(capability)
        return WelcomeAccessRow(title: title, detail: isOn && status == .ready ? detail : "\(detail) \(accessDetail(status, capability))",
                                isDone: isOn && status == .ready, doneTitle: "Ajouté") { accessButton(capability, status) }
    }

    // MARK: Start

    var startStep: some View {
        VStack(alignment: .leading, spacing: 0) {
            toggle("Ouvrir Goalong avec le Mac", loginDetail, id: "welcome-login", isLocked: login.isChanging || login.heldByBlocking,
                   isOn: Binding { login.isRegistered } set: { _ = login.setUserPreference($0, surface: .onboarding) })
            if login.requiresApproval {
                Button("Ouvrir le réglage") { login.openLoginItemsSettings() }.buttonStyle(HomeSecondaryButtonStyle()).padding(.bottom, 14)
            }
            if GoalongNewInterface.current {
                HomeLine()
                question(.morning, "Un mot le matin", "Goalong te demande comment tu te sens, \(CheckinKind.morning.moment.prefix(1).lowercased() + CheckinKind.morning.moment.dropFirst()).")
                HomeLine()
                question(.evening, "Un mot le soir", "Un bilan de la journée, \(CheckinKind.evening.moment.prefix(1).lowercased() + CheckinKind.evening.moment.dropFirst()).")
            }
        }
    }
    private var loginDetail: String {
        if let message = login.message { return message }
        if login.requiresApproval { return "macOS attend ton accord. Allume \(PermissionSetupCopy.macOSListName()) dans \(LoginItemsPanel.path)." }
        return "Il reste dans la barre des menus, sans ouvrir de fenêtre."
    }
    private func question(_ kind: CheckinKind, _ title: String, _ detail: String) -> some View {
        toggle(title, detail, id: "welcome-\(kind.rawValue)", isLocked: false,
               isOn: Binding { !checkin.book.paused.contains(kind) } set: { checkin.pause(kind, !$0) })
    }
    private func toggle(_ title: String, _ detail: String, id: String, isLocked: Bool, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 20) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).homeText(15, .medium, HomeTheme.ink)
                Text(detail).homeText(13, HomeTheme.muted).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            SettingsSwitch(title, isOn: isOn, id: id).disabled(isLocked)
        }
        .padding(.vertical, 15)
    }

    // MARK: Summary

    var readyStep: some View {
        let rows = rows
        return VStack(alignment: .leading, spacing: 0) {
            HomeLine()
            // What is missing first: it is the only thing left to do.
            ForEach(rows.filter { !$0.isDone } + rows.filter(\.isDone)) { row in
                Button { flow.open(row.step) } label: {
                    HStack(spacing: 14) {
                        HomeTick(done: row.isDone)
                        Text(row.title).homeText(14, .medium, HomeTheme.ink).lineLimit(1).layoutPriority(1)
                        Spacer(minLength: 12)
                        Text(row.detail).homeText(13, HomeTheme.muted).monospacedDigit().lineLimit(1).truncationMode(.tail)
                        Text(row.isDone ? "Revoir" : "Compléter").homeText(13, .medium, row.isDone ? HomeTheme.muted : HomeTheme.ink)
                        HomeIcon(path: HomeIcons.chevron, size: 12, stroke: 2).foregroundStyle(HomeTheme.faint)
                    }
                    .frame(height: 46)
                }
                .buttonStyle(HomeRowButtonStyle(spread: 10))
                .accessibilityLabel("\(row.title) : \(row.detail)").accessibilityHint(row.isDone ? "Revoir" : "Compléter")
                .accessibilityIdentifier("welcome-ready-\(row.step.rawValue)")
                HomeLine()
            }
            HStack(spacing: 12) {
                Text(flow.isGuest ? "Tes réponses restent sur ce Mac tant que tu ne les partages pas." : "Tout se change plus tard dans Réglages, avec « Revoir le démarrage ».").homeText(13, HomeTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if !flow.isGuest {
                    Button("Partager mes réponses") { WelcomePeople.current.sheet = .init() }.buttonStyle(HomeSecondaryButtonStyle()).accessibilityIdentifier("welcome-share")
                }
            }
            .padding(.top, 16)
        }
    }
}

/// One access: what it is, what to do, and its state.
struct WelcomeAccessRow<Action: View>: View {
    let title: String
    let detail: String
    let isDone: Bool
    let doneTitle: String
    @ViewBuilder let action: Action
    var body: some View {
        HStack(alignment: .center, spacing: 24) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).homeText(15, .medium, HomeTheme.ink)
                Text(detail).homeText(13, HomeTheme.muted).lineSpacing(3)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if isDone {
                HStack(spacing: 8) { HomeTick(done: true); Text(doneTitle).homeText(13, HomeTheme.muted) }.accessibilityElement(children: .combine)
            } else { action }
        }
        .padding(.vertical, 14)
    }
}
#endif
