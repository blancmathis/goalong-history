#if os(macOS)
import SwiftUI

/// The sheet of one practice: what to do, what it changes, how sure it is, the study, then one action.
@MainActor struct PracticeSheet: View {
    @State var practice: Practice
    let steps: Int?
    let links: PracticesLinks
    @ObservedObject var store: PracticeStore
    let select: (DashboardSection) -> Void
    let onClose: () -> Void
    @State private var studyRefused = false

    private var status: PracticeStatus { store.status(practice, links: links, steps: steps) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                Text(practice.title).homeText(17, .semibold, tracking: -0.3, HomeTheme.ink).fixedSize(horizontal: false, vertical: true)
                    .frame(minHeight: 26).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button(action: onClose) { HomeIcon(path: HomeIcons.close, size: 14, stroke: 2) }
                    .buttonStyle(HomeIconButtonStyle()).keyboardShortcut(.cancelAction).help("Fermer").accessibilityLabel("Fermer")
                    .accessibilityIdentifier("practice-close")
            }
            .padding(.bottom, 16)
            VStack(alignment: .leading, spacing: 14) {
                line("À faire", practice.todo, under: practice.note)
                line("Ce que ça change", practice.change)
                if practice.id == "steps", let steps { line("Toi", PracticeSteps.sentence(steps)) }
                line("Fiabilité", practice.level, under: practice.limit, proof: practice.weak ? nil : practice.proof)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Étude").homeText(12, HomeTheme.muted)
                    Button("\(practice.study) ↗", action: openStudy).buttonStyle(HomeLinkButtonStyle())
                        .help("Ouvre l’étude sur PubMed, dans ton navigateur").accessibilityLabel("Étude : \(practice.study)")
                        .accessibilityHint("Ouvre PubMed dans ton navigateur").accessibilityIdentifier("practice-study")
                    if studyRefused { Text("L’étude n’a pas pu s’ouvrir.").homeText(12, HomeTheme.error) }
                }
            }
            if let notice = store.notice { Text(notice).homeText(12, HomeTheme.error).padding(.top, 14).fixedSize(horizontal: false, vertical: true) }
            HomeLine().padding(.horizontal, -22).padding(.top, 14)
            HStack(spacing: 8) { foot }.frame(height: 34).padding(.top, 14)
        }
        .padding(.horizontal, 22).padding(.top, 22).padding(.bottom, 18)
        .frame(width: 520).fixedSize(horizontal: false, vertical: true).background(HomeTheme.card)
        .goalongDismissOnOutsideClick(onCancel: onClose)
        .accessibilityIdentifier("practice-sheet")
    }

    private func line(_ name: String, _ text: String, under: String? = nil, proof: Int? = nil) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(name).homeText(12, HomeTheme.muted)
            HStack(spacing: 7) {
                if let proof { PracticeProof(level: proof) }
                Text(text).homeText(14, HomeTheme.ink).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
            }
            if let under { Text(under).homeText(12, HomeTheme.soft).lineSpacing(3).fixedSize(horizontal: false, vertical: true) }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var foot: some View {
        switch status {
        case .refused:
            PracticeStateLabel(words: "Pas pour moi", ticked: false, size: 13)
            Spacer(minLength: 8)
            Button("Réautoriser") { store.allow(practice) }.buttonStyle(HomeSecondaryButtonStyle(tall: true)).accessibilityIdentifier("practice-allow")
        case .trying:
            PracticeStateLabel(words: "Dans tes habitudes", ticked: true, size: 13, color: HomeTheme.ink)
            if links.removeHabit != nil {
                Button("Retirer") { store.stopTrying(practice, links: links) }.buttonStyle(HomeLinkButtonStyle()).padding(.leading, 8)
                    .accessibilityIdentifier("practice-remove")
            }
            Spacer(minLength: 8)
            if case .habit(let name, _) = practice.action, let show = links.showHabit {
                Button("Voir →") { leave { show(name) } }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("practice-show")
            }
        case .doing:
            PracticeStateLabel(words: "Tu le fais déjà", ticked: true, size: 13, color: HomeTheme.ink)
            Spacer(minLength: 8)
        case .none:
            // What is not proven is not proposed: there is nothing to refuse.
            if !practice.weak {
                Button("Pas pour moi") { store.refuse(practice); if store.notice == nil { onClose() } }
                    .buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("practice-refuse")
            }
            Spacer(minLength: 8)
            action
        }
    }

    @ViewBuilder private var action: some View {
        switch practice.action {
        case .habit:
            if links.createHabit != nil {
                Button("L’essayer deux semaines") { store.startTrying(practice, links: links, now: GoalongToday.now) }
                    .buttonStyle(HomeMainButtonStyle()).accessibilityIdentifier("practice-try")
            }
        case .page(let page):
            if let target = PracticeTarget.of(page, links: links, select: select) {
                Button(target.label) { leave(target.open) }.buttonStyle(HomeMainButtonStyle()).accessibilityIdentifier("practice-open")
            }
        case .practice(let id):
            if let other = Practice.find(id) {
                Button("Voir ce qui marche mieux") { practice = other }.buttonStyle(HomeMainButtonStyle()).accessibilityIdentifier("practice-better")
            }
        }
    }

    /// To another page: the sheet goes first.
    private func leave(_ action: @escaping () -> Void) {
        onClose()
        DispatchQueue.main.async(execute: action)
    }

    /// The one way out to the network: this click, this address, nothing else in it.
    private func openStudy() {
        guard let url = practice.studyURL else { return }
        studyRefused = !GoalongWorkspaceOpenPolicy.open(url, purpose: .documentation)
    }
}
#endif
