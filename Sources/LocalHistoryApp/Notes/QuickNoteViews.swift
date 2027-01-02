#if os(macOS)
import SwiftUI

/// One line and « Garder »: Accueil, the sheet, the cover of an app.
struct QuickNoteField: View {
    @ObservedObject var notes: QuickNotes
    var placeholder = "Une ligne"
    var takesFocus = true
    let id: String
    var onKept: () -> Void = {}
    /// Escape, or a click elsewhere while the field is empty. Nil: the field stays.
    var onCancel: (() -> Void)?
    @State private var text = ""
    @FocusState private var focused: Bool

    private var ready: Bool { QuickNotes.clean(text) != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                TextField("", text: $text)
                    .textFieldStyle(.plain).homeText(13, HomeTheme.ink).focused($focused).onSubmit(keep)
                    .overlay(alignment: .leading) {
                        if text.isEmpty { Text(placeholder).homeText(13, HomeTheme.faint).lineLimit(1).allowsHitTesting(false).accessibilityHidden(true) }
                    }
                    .onChange(of: text) { if $0.count > QuickNotes.longest { text = String($0.prefix(QuickNotes.longest)) } }
                    .onExitCommand { onCancel?() }
                    .padding(.horizontal, 11).frame(height: 34)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(HomeTheme.card))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(focused ? HomeTheme.ink : HomeTheme.border, lineWidth: 1))
                    .accessibilityLabel("Note pour ce soir").accessibilityIdentifier("\(id)-field")
                Button("Garder", action: keep).buttonStyle(HomeSecondaryButtonStyle(tall: true)).disabled(!ready).opacity(ready ? 1 : 0.5)
                    .accessibilityIdentifier("\(id)-keep")
            }
            if let problem = notes.problem {
                Text(problem).homeText(12, HomeTheme.error).fixedSize(horizontal: false, vertical: true)
            }
        }
        .keepsTyping($text, as: id, in: .of(notes), from: "")
        .takesKeyboardWhenShown($focused, if: takesFocus)
        .onChange(of: focused) { value in
            // Left empty: the field goes. The click that took the keyboard has its effect first.
            guard !value, let onCancel, text.isEmpty else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { if !focused, text.isEmpty { onCancel() } }
        }
    }

    private func keep() {
        guard ready, notes.add(text) else { return }
        text = ""
        onKept()
    }
}

// MARK: - Accueil

/// « + Note pour ce soir », then the line, then « 2 notes pour ce soir ».
struct HomeNoteBar: View {
    #if DEBUG
    static var galleryIsOpen = false
    private static var startsOpen: Bool { galleryIsOpen }
    #else
    private static let startsOpen = false
    #endif
    @ObservedObject var notes: QuickNotes
    /// In its own card: it says where the note goes.
    var alone = false
    @State private var isOpen = HomeNoteBar.startsOpen

    var body: some View {
        if isOpen {
            QuickNoteField(notes: notes, placeholder: "Une seule ligne. Tu t’en occupes ce soir.", id: "home-note",
                           onKept: { isOpen = false }, onCancel: { isOpen = false })
        } else {
            HStack(spacing: 14) {
                Button { isOpen = true } label: {
                    HStack(spacing: 6) { HomeIcon(path: HomeIcons.plus, size: 11, stroke: 2.2); Text("Note pour ce soir") }
                }
                .buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("home-note")
                let count = notes.waiting.count
                if count > 0 {
                    Button(QuickNotes.count(count)) { notes.sheetIsOpen = true }
                        .buttonStyle(HomeLinkButtonStyle()).help("Pour ce soir").accessibilityIdentifier("home-note-list")
                } else if alone {
                    Text("Tu la retrouves ici ce soir.").homeText(12, HomeTheme.muted).lineLimit(1)
                }
            }
        }
    }
}

/// « Pour ce soir »: every line gets one answer. The row stays with « Annuler », so a wrong click costs nothing.
struct QuickNotesSheet: View {
    @ObservedObject var notes: QuickNotes
    let plan: ConcentrationController?
    let onClose: () -> Void
    /// The lines seen since the sheet opened: an answered one keeps its row.
    @State private var seen: [UUID] = []
    @State private var seenLater: [UUID] = []

    private var rows: [QuickNote] { shown(seen, notes.waiting) }
    private var laterRows: [QuickNote] { shown(seenLater, notes.later).filter { note in !rows.contains { $0.id == note.id } } }
    private func shown(_ ids: [UUID], _ now: [QuickNote]) -> [QuickNote] {
        let set = Set(ids).union(now.map(\.id))
        return notes.document.notes.filter { set.contains($0.id) }.sorted { $0.at < $1.at }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            BlocageSheetHeader(title: "Pour ce soir", onClose: onClose).padding(.horizontal, 24).padding(.top, 22)
            GoalongSheetScroll(cap: 420) {
                VStack(alignment: .leading, spacing: 0) {
                    if rows.isEmpty { Text("Rien n’attend.").homeText(13, HomeTheme.muted).padding(.vertical, 8) }
                    list(rows, later: false)
                    if !laterRows.isEmpty {
                        Text("Plus tard").homeText(12, .medium, HomeTheme.soft).padding(.top, 18).padding(.bottom, 2).accessibilityAddTraits(.isHeader)
                        list(laterRows, later: true)
                    }
                }
                .padding(.horizontal, 24).padding(.top, 10)
            }
            QuickNoteField(notes: notes, takesFocus: false, id: "notes-sheet").padding(.horizontal, 24).padding(.top, 12).padding(.bottom, 22)
        }
        .frame(width: 560).background(HomeTheme.card)
        .goalongDismissOnOutsideClick(onCancel: onClose)
        .onAppearWhenShown { remember() }
        .onChange(of: notes.document) { _ in remember() }
        .accessibilityElement(children: .contain).accessibilityIdentifier("notes-sheet")
    }

    private func remember() {
        seen += notes.waiting.map(\.id).filter { !seen.contains($0) }
        seenLater += notes.later.map(\.id).filter { !seenLater.contains($0) && !seen.contains($0) }
    }

    private func list(_ values: [QuickNote], later: Bool) -> some View {
        ForEach(Array(values.enumerated()), id: \.element.id) { index, note in
            if index > 0 { HomeLine() }
            row(note, later: later)
        }
    }

    private func row(_ note: QuickNote, later: Bool) -> some View {
        let waits = later ? note.place == .later : note.waits(on: FocusCalendar.dayKey(notes.now))
        return HStack(spacing: 14) {
            (Text(note.text).foregroundColor(waits ? HomeTheme.ink : HomeTheme.muted)
                + Text("  \(QuickNotes.hour(of: note, now: notes.now))").font(.system(size: 12)).foregroundColor(HomeTheme.muted))
                .font(.system(size: 13)).monospacedDigit().fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            HStack(spacing: 12) {
                if waits {
                    Button("Demain") { notes.sendToTomorrow(note.id, plan: plan) }.buttonStyle(HomeSecondaryButtonStyle())
                        .accessibilityLabel("Demain : \(note.text)")
                    if !later { Button("Plus tard") { notes.put(note.id, .later) }.accessibilityLabel("Plus tard : \(note.text)") }
                    Button("Abandonner") { notes.put(note.id, .dropped) }.accessibilityLabel("Abandonner : \(note.text)")
                } else {
                    Text(QuickNotes.state(of: note)).homeText(12, HomeTheme.soft).monospacedDigit()
                    Button("Annuler") { notes.putBack(note.id, plan: plan, to: later ? .later : nil) }.accessibilityLabel("Annuler : \(note.text)")
                }
            }
            .buttonStyle(HomeLinkButtonStyle()).fixedSize()
        }
        .padding(.vertical, 7).frame(minHeight: 48).accessibilityElement(children: .contain)
    }
}

// MARK: - Menu bar

/// « Note »: the cursor is already in it.
struct MenuBarNoteRoom: View {
    @ObservedObject var model: MenuBarPanelModel
    @ObservedObject var notes: QuickNotes
    @FocusState private var focused: Bool

    private var ready: Bool { QuickNotes.clean(notes.draft) != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            MenuBarRoomHead(title: "Note") { model.show(.main) }
            TextField("", text: $notes.draft, axis: .vertical)
                .textFieldStyle(.plain).homeText(23, .semibold, tracking: -0.3, HomeTheme.ink).lineLimit(3, reservesSpace: true)
                .focused($focused).onSubmit(keep)
                .overlay(alignment: .topLeading) {
                    if notes.draft.isEmpty {
                        Text("À quoi tu penses ?").homeText(23, .semibold, tracking: -0.3, HomeTheme.faint).allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                .onChange(of: notes.draft) { if $0.count > QuickNotes.longest { notes.draft = String($0.prefix(QuickNotes.longest)) } }
                .padding(.top, 24).accessibilityLabel("Note rapide").accessibilityIdentifier("menubar-note-field")
            Button("Garder pour ce soir", action: keep).buttonStyle(MenuBarBigButtonStyle()).keyboardShortcut(.defaultAction).disabled(!ready)
                .padding(.top, 32).accessibilityIdentifier("menubar-note-keep")
            if let problem = notes.problem {
                Text(problem).homeText(13, HomeTheme.error).fixedSize(horizontal: false, vertical: true).padding(.top, 12)
            }
            let kept = Array(notes.waiting.reversed())
            if !kept.isEmpty {
                MenuBarPart(title: "Pour ce soir")
                if kept.count > 4 { ScrollView { list(kept) }.frame(height: 204) } else { list(kept) }
            }
        }
        .padding(MenuBarNewPanel.margin)
        .takesKeyboardWhenShown($focused)
    }

    private func list(_ kept: [QuickNote]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(kept.enumerated()), id: \.element.id) { index, note in
                if index > 0 { MenuBarRule() }
                HStack(spacing: 14) {
                    Text(note.text).homeText(15, HomeTheme.ink).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Text(QuickNotes.hour(of: note, now: notes.now)).homeText(13, HomeTheme.soft).monospacedDigit().lineLimit(1).fixedSize()
                }
                .padding(.vertical, 7).frame(minHeight: 50).accessibilityElement(children: .combine)
            }
        }
    }

    private func keep() {
        guard ready, notes.add(notes.draft) else { return }
        notes.draft = ""; focused = true
    }
}

// MARK: - The screen of a blocked app or site

/// « Noter pour ce soir » → the line → « Gardé pour ce soir. Tu peux passer à autre chose. »
struct BlockingCoverNote: View {
    enum Step: Equatable { case closed, typing, kept }
    @ObservedObject var notes: QuickNotes
    @Binding var step: Step
    var onDone: (() -> Void)?

    static let open = "Noter pour ce soir"

    var body: some View {
        switch step {
        case .closed:
            Button(Self.open) { step = .typing }.buttonStyle(BlockingCoverLinkStyle()).accessibilityIdentifier("blocking-cover-note")
        case .typing:
            QuickNoteField(notes: notes, placeholder: "Tu voulais faire quoi ?", id: "blocking-note", onKept: { step = .kept; onDone?() },
                           onCancel: { step = .closed })
                .frame(maxWidth: 420)
        case .kept:
            Text("Gardé pour ce soir. Tu peux passer à autre chose.").homeText(13, HomeTheme.soft).frame(minHeight: 30)
                .accessibilityIdentifier("blocking-note-kept")
        }
    }
}

/// The small panel over a blocked site: its veil never takes the keyboard, this one does, for this line only.
struct BlockingNotePanelView: View {
    @ObservedObject var notes: QuickNotes
    let onClose: () -> Void
    @State private var step = BlockingCoverNote.Step.typing

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(BlockingCoverNote.open).homeText(16, .semibold, tracking: -0.3, HomeTheme.ink).accessibilityAddTraits(.isHeader)
            BlockingCoverNote(notes: notes, step: $step) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { onClose() }
            }
            if step == .typing {
                Button("Annuler", action: onClose).buttonStyle(HomeLinkButtonStyle()).keyboardShortcut(.cancelAction)
            }
        }
        .padding(24).frame(width: 460, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(HomeTheme.card))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(HomeTheme.border, lineWidth: 1))
        // Left empty, then a click elsewhere: the panel goes too.
        .onChange(of: step) { if $0 == .closed { onClose() } }
        .accessibilityElement(children: .contain).accessibilityIdentifier("blocking-note-panel")
    }
}
#endif
