#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// What the table needs to name a time away: the names, the goals, and what is being typed.
struct JournalAwayRows {
    let book: JournalAwayBook
    let goals: GoalRules
    @Binding var drafts: [Date: JournalAwayDraft]
    let onOpen: (GoalongDayBlocks.Gap) -> Void
    let onSave: (GoalongDayBlocks.Gap) -> Void
    let onForget: (GoalongDayBlocks.Gap) -> Void
    let onCancel: (GoalongDayBlocks.Gap) -> Void

    /// A field that ends its editing after the row closed changes nothing.
    fileprivate func draft(_ start: Date) -> Binding<JournalAwayDraft> {
        Binding(get: { drafts[start] ?? JournalAwayDraft() }, set: { if drafts[start] != nil { drafts[start] = $0 } })
    }
}

/// « + Nommer le temps hors écran », then the name the person gave. The whole row opens its field.
struct JournalAwayRow: View {
    let gap: GoalongDayBlocks.Gap
    let rows: JournalAwayRows
    let columns: JournalColumns
    var focus: FocusState<String?>.Binding

    private var note: JournalAwayNote? { rows.book.note(gap) }
    private var hours: String { JournalText.range(gap.start, gap.end) }

    var body: some View {
        if rows.drafts[gap.start] != nil {
            JournalAwayEditor(gap: gap, rows: rows, draft: rows.draft(gap.start), isNamed: note != nil, columns: columns, focus: focus)
        } else {
            row(note)
        }
    }

    private func row(_ note: JournalAwayNote?) -> some View {
        let goal = rows.goals.book.goal(note?.goal), duration = DashboardFormatters.duration(seconds: gap.seconds)
        return Button { rows.onOpen(gap) } label: {
            HStack(spacing: 0) {
                Text(hours).homeText(12, HomeTheme.soft).lineLimit(1).minimumScaleFactor(0.8)
                    .frame(width: columns.hour - 8, alignment: .leading).padding(.leading, columns.arrow).padding(.trailing, 8)
                HStack(spacing: 8) {
                    if let note {
                        Text(note.text).homeText(13, .medium, HomeTheme.active).lineLimit(1).truncationMode(.tail)
                        Text(JournalAway.mine).homeText(12, HomeTheme.muted).lineLimit(1).fixedSize()
                    } else {
                        Text("+ \(JournalAway.ask)").homeText(13, .medium, HomeTheme.active).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(duration).homeText(12, HomeTheme.muted).frame(width: columns.duration, alignment: .trailing)
                HStack(spacing: 7) {
                    if let goal {
                        Circle().fill(rows.goals.side(goal).tone).frame(width: 8, height: 8)
                        Text(goal.title).homeText(12, HomeTheme.ink).lineLimit(1).truncationMode(.tail)
                    }
                }
                .padding(.leading, 12).frame(width: columns.counts, alignment: .trailing).padding(.trailing, columns.edge)
            }
            .monospacedDigit().frame(height: 54)
        }
        .buttonStyle(HomeRowButtonStyle(radius: 6, spread: 10)).focused(focus, equals: JournalAway.rowID(gap.start))
        .help(note.map { "\($0.text) : modifier" } ?? "Dire ce que tu faisais. Tes temps mesurés ne changent pas.")
        .accessibilityLabel(spoken(note, goal, duration))
        .accessibilityHint(note == nil ? "Ouvre un champ" : "Modifier")
        .accessibilityIdentifier("journal-away-row")
    }
    private func spoken(_ note: JournalAwayNote?, _ goal: Goal?, _ duration: String) -> String {
        var parts = [hours]
        if let note { parts += [note.text, JournalAway.mine] } else { parts.append(JournalAway.ask) }
        parts.append(duration)
        if let goal { parts.append("compte pour \(goal.title)") }
        return parts.joined(separator: ", ")
    }
}

/// The row while it is named: one field, a goal if one wants, « Enregistrer ». Return saves, Escape gives up.
private struct JournalAwayEditor: View {
    let gap: GoalongDayBlocks.Gap
    let rows: JournalAwayRows
    @Binding var draft: JournalAwayDraft
    let isNamed: Bool
    let columns: JournalColumns
    var focus: FocusState<String?>.Binding

    private var hours: String { JournalText.range(gap.start, gap.end) }
    private var fieldID: String { JournalAway.fieldID(gap.start) }
    private var isEmpty: Bool { JournalAway.clean(draft.text) == nil }
    private var isFocused: Bool { focus.wrappedValue == fieldID }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 0) {
                Text(hours).homeText(12, HomeTheme.ink).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                    .frame(width: columns.hour - 8, alignment: .leading).padding(.leading, columns.arrow).padding(.trailing, 8)
                    .accessibilityHidden(true)
                HStack(spacing: 10) {
                    field
                    JournalAwayGoalMenu(goals: rows.goals, goal: $draft.goal, width: columns.isNarrow ? 160 : 190)
                    Button("Enregistrer") { rows.onSave(gap) }.buttonStyle(HomeMainButtonStyle()).disabled(isEmpty)
                        .accessibilityIdentifier("journal-away-save")
                    if isNamed {
                        Button("Retirer") { rows.onForget(gap) }.buttonStyle(HomeLinkButtonStyle())
                            .help("Retirer ce nom").accessibilityIdentifier("journal-away-forget")
                    }
                    Button("Annuler") { rows.onCancel(gap) }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("journal-away-cancel")
                }
            }
            if draft.refused {
                Text(JournalAwayCenter.unsaved).homeText(12, HomeTheme.error).fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, columns.arrow + columns.hour).accessibilityIdentifier("journal-away-refused")
            }
        }
        .padding(.vertical, 13)
        .onExitCommand { rows.onCancel(gap) }
        .accessibilityElement(children: .contain).accessibilityLabel("Temps hors écran, \(hours)").accessibilityIdentifier("journal-away-editor")
    }

    private var field: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        return TextField("", text: $draft.text)
            .textFieldStyle(.plain).homeText(13, HomeTheme.ink).focused(focus, equals: fieldID)
            .overlay(alignment: .leading) {
                if draft.text.isEmpty {
                    Text("Tu faisais quoi ?").homeText(13, HomeTheme.faint).lineLimit(1).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .onChange(of: draft.text) { if $0.count > JournalAway.limit { draft.text = String($0.prefix(JournalAway.limit)) } }
            .onSubmit { if !isEmpty { rows.onSave(gap) } }
            .padding(.horizontal, 12).frame(minWidth: 120, maxWidth: .infinity).frame(height: 34)
            .background(shape.fill(HomeTheme.card))
            .overlay(shape.strokeBorder(isFocused ? HomeTheme.ink : HomeTheme.border, lineWidth: 1))
            .accessibilityLabel("Tu faisais quoi ?").accessibilityIdentifier("journal-away-field")
    }
}

/// « Compte pour » of a time away: the active goals, or none. Absent while there is no goal to choose.
private struct JournalAwayGoalMenu: View {
    let goals: GoalRules
    @Binding var goal: UUID?
    let width: CGFloat

    private var name: String { goals.book.goal(goal)?.title ?? "Aucun objectif" }

    var body: some View {
        if goal != nil || !goals.tops.isEmpty {
            Menu {
                choice("Aucun objectif", nil)
                ForEach(GoalSide.allCases, id: \.self) { side in
                    let choices = goals.choices(side)
                    if !choices.isEmpty { Section(side.title) { ForEach(choices) { choice($0.goal.title, $0.id) } } }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(name).homeText(13, goal == nil ? HomeTheme.muted : HomeTheme.ink).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 0)
                    HomeIcon(path: HomeIcons.chevron, size: 11, stroke: 2).rotationEffect(.degrees(90)).foregroundStyle(HomeTheme.muted)
                }
                .padding(.leading, 12).padding(.trailing, 9).frame(width: width, height: 34)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(HomeTheme.well))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(HomeTheme.border, lineWidth: 1))
                .contentShape(Rectangle())
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).frame(width: width)
            .help("Compte pour : \(name)")
            .accessibilityLabel("Compte pour").accessibilityValue(name).accessibilityIdentifier("journal-away-goal")
        }
    }
    private func choice(_ title: String, _ id: UUID?) -> some View {
        Toggle(title, isOn: Binding(get: { goal == id }, set: { _ in goal = id }))
    }
}
#endif
