#if os(macOS)
import SwiftUI

/// The seven days of a programme in its sheet. A week pasted into one of them fills them all.
struct ProgramWeekFields: View {
    @Binding var week: [String]
    @Binding var proposal: ProgramProposal?
    let today: HabitDay

    var body: some View {
        if proposal == nil { fields } else { ProgramProposalPanel(week: $week, proposal: $proposal) }
    }
    private var fields: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(0..<7, id: \.self) { index in
                line(index)
                HomeLine()
            }
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                BlocageHelp("Colle une semaine complète sur n’importe quel jour.")
                Spacer(minLength: 0)
                Button("Proposer une semaine") { proposal = ProgramProposal(week: week) }.buttonStyle(HomeLinkButtonStyle()).fixedSize()
                    .accessibilityIdentifier("program-propose")
            }.padding(.top, 10)
        }
        .accessibilityElement(children: .contain).accessibilityLabel("La semaine")
    }

    private func line(_ index: Int) -> some View {
        let isToday = today.weekday == index + 1, name = HabitDay(number: 4 + index).text("EEEE")
        return HStack(spacing: 0) {
            Text(HabitDay.short[index]).homeText(13, isToday ? .bold : .regular, isToday ? HomeTheme.ink : HomeTheme.soft).frame(width: 52, alignment: .leading).accessibilityHidden(true)
            PageLinesField(text: text(index), label: "Séance du \(name)", id: "program-day-\(index + 1)") { week = Self.typed($0, at: index, in: week) }
                .overlay(alignment: .leading) {
                    if week[index].isEmpty { Text("Repos").homeText(13, HomeTheme.faint).allowsHitTesting(false).accessibilityHidden(true) }
                }
        }.frame(height: 34)
    }
    private func text(_ index: Int) -> Binding<String> {
        Binding(get: { week[index] }, set: { week = Self.typed($0, at: index, in: week) })
    }
    /// What the field of one day holds after typing or pasting.
    static func typed(_ text: String, at index: Int, in week: [String]) -> [String] {
        if text != week[index], let whole = HabitProgram.pasted(text, over: week) { return whole }
        var next = week
        next[index] = String(text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).joined(separator: " ").prefix(HabitProgram.limit))
        return next
    }
}

/// « Tu as raté … hier. Samedi est libre. » under the programme.
struct MissedSessionRow: View {
    let missed: HabitRules.Missed
    @ObservedObject var center: HabitsCenter

    var body: some View {
        HStack(spacing: 12) {
            HomeOtto(width: 28).foregroundStyle(HomeTheme.ink)
            Text(HabitText.missed(missed)).homeText(13, HomeTheme.body).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button("Déplacer à \(HabitDay.short[missed.to.weekday - 1])") { center.postpone(missed) }.buttonStyle(HomeSecondaryButtonStyle())
                .accessibilityLabel("Déplacer à \(missed.to.text("EEEE"))").accessibilityIdentifier("habit-session-move")
            Button { center.refuseAdvice(missed.habit.id) } label: { HomeIcon(path: HomeIcons.close, size: 12, stroke: 2) }
                .buttonStyle(HomeIconButtonStyle()).help("Pas maintenant").accessibilityLabel("Pas maintenant")
                .accessibilityIdentifier("habit-session-refuse")
        }
        .padding(.leading, 38).padding(.bottom, 14).accessibilityElement(children: .contain)
    }
}
#endif
