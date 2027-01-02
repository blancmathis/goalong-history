#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// « Proposer une semaine », in the sheet of the programme: what to spread, then the week it gives, to accept or refuse.
struct ProgramProposalPanel: View {
    @Binding var proposal: ProgramProposal?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let value = proposal {
                if let plan = value.plan { preview(plan) } else { ask(value) }
            }
        }
        .accessibilityElement(children: .contain).accessibilityLabel("Semaine proposée").accessibilityIdentifier("program-proposal")
    }

    // MARK: What to spread

    @ViewBuilder private func ask(_ value: ProgramProposal) -> some View {
        RoutineLabelled(title: "Séances à répartir") {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(value.sessions.enumerated()), id: \.element.id) { index, session in line(session, index + 1) }
                if value.sessions.isEmpty { examples }
                Button("+ Ajouter une séance") { proposal?.sessions.append(.init("")) }.buttonStyle(HomeLinkButtonStyle())
                    .disabled(value.sessions.count >= ProgramProposal.limit).accessibilityIdentifier("program-proposal-more")
            }
        }
        RoutineLabelled(title: "Jours possibles") {
            BlockingFlow(spacing: 6) {
                ForEach(1...7, id: \.self) { day in
                    let on = value.days.contains(day)
                    BlocageChip(title: HabitDay.short[day - 1], selected: on) { proposal?.days = on ? value.days.filter { $0 != day } : (value.days + [day]).sorted() }
                        .accessibilityLabel(HabitDay(number: 3 + day).text("EEEE"))
                }
            }
        }
        RoutineLabelled(title: "Jours de repos, au moins") {
            HStack(spacing: 6) {
                ForEach(Array(ProgramProposal.rests), id: \.self) { count in
                    BlocageChip(title: "\(count)", selected: value.rest == count) { proposal?.rest = count }
                        .accessibilityLabel(FrenchCount.count(count, "jour de repos", "jours de repos"))
                }
            }
        }
    }
    private var examples: some View {
        BlockingFlow(spacing: 6) {
            ForEach(ProgramProposal.examples, id: \.name) { example in
                BlocageChip(title: example.name, selected: false) { proposal?.sessions = example.sessions.map { .init($0) } }
            }
        }
        .accessibilityElement(children: .contain).accessibilityLabel("Exemples")
    }
    private func line(_ session: ProgramProposal.Session, _ place: Int) -> some View {
        HStack(spacing: 8) {
            BlocageField(label: "Séance \(place)", placeholder: "Une séance", text: text(session)).accessibilityIdentifier("program-proposal-\(place)")
            BlocageChip(title: "Exigeante", selected: session.isHard) { change(session) { $0.hard = !session.isHard } }
                .help("Deux séances exigeantes ne se suivent pas").accessibilityLabel("Séance \(place) exigeante")
            Button { proposal?.sessions.removeAll { $0.id == session.id } } label: { HomeIcon(path: HomeIcons.close, size: 12, stroke: 2) }
                .buttonStyle(HomeIconButtonStyle()).help("Retirer").accessibilityLabel("Retirer la séance \(place)")
        }
    }
    private func text(_ session: ProgramProposal.Session) -> Binding<String> {
        Binding(get: { proposal?.sessions.first { $0.id == session.id }?.text ?? session.text },
                set: { new in change(session) { $0.text = new } })
    }
    private func change(_ session: ProgramProposal.Session, _ edit: (inout ProgramProposal.Session) -> Void) {
        guard var value = proposal, let index = value.sessions.firstIndex(where: { $0.id == session.id }) else { return }
        edit(&value.sessions[index])
        proposal = value
    }

    // MARK: The week it gives

    @ViewBuilder private func preview(_ plan: ProgramProposal.Plan) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(0..<7, id: \.self) { index in
                let session = plan.week[index]
                HStack(spacing: 0) {
                    Text(HabitDay.short[index]).homeText(13, HomeTheme.soft).frame(width: 52, alignment: .leading)
                    Text(session.isEmpty ? "Repos" : session).homeText(13, session.isEmpty ? HomeTheme.faint : HomeTheme.ink).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 0)
                }
                .frame(height: 34).accessibilityElement(children: .ignore)
                .accessibilityLabel("\(HabitDay(number: 4 + index).text("EEEE")) : \(session.isEmpty ? "repos" : session)")
                HomeLine()
            }
        }
        VStack(alignment: .leading, spacing: 4) {
            ForEach(ProgramProposal.reasons(plan), id: \.self) { BlocageHelp($0) }
        }
        .accessibilityElement(children: .contain).accessibilityLabel("Pourquoi cette semaine")
    }
}

/// At the foot of the sheet while a week is proposed, never under the fold: see it, then accept or refuse.
struct ProgramProposalFooter: View {
    @Binding var week: [String]
    @Binding var proposal: ProgramProposal?
    /// « Voir la semaine » was clicked with something missing: the sheet says what.
    @Binding var tried: Bool

    var body: some View {
        HStack(spacing: 8) {
            if let plan = proposal?.plan {
                Button("Modifier") { proposal?.plan = nil }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("program-proposal-change")
                Spacer(minLength: 0)
                Button("Refuser") { close() }.buttonStyle(HomeSecondaryButtonStyle(tall: true)).accessibilityIdentifier("program-proposal-refuse")
                Button("Accepter cette semaine") { week = plan.week; close() }.buttonStyle(HomeMainButtonStyle()).keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("program-proposal-accept")
            } else {
                Spacer(minLength: 0)
                Button("Revenir à la semaine") { close() }.buttonStyle(HomeSecondaryButtonStyle(tall: true)).accessibilityIdentifier("program-proposal-back")
                Button("Voir la semaine") { tried = true; proposal?.plan = proposal?.spread() }.buttonStyle(HomeMainButtonStyle()).keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("program-proposal-see")
            }
        }
    }
    private func close() { proposal = nil; tried = false }
}
#endif
