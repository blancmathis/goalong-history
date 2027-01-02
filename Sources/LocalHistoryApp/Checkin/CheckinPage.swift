#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// « Questions du matin », « Questions du soir », and the ones the person wrote: one question at a time, over the window.
struct CheckinPage: View {
    private let title: String
    /// False: nothing was saved.
    private let keep: @MainActor (CheckinRun) -> Bool
    private let day: @MainActor () -> HabitDay
    /// Back to the page behind, whichever it is.
    private let onClose: () -> Void
    let onHome: () -> Void
    let onJournal: (Date) -> Void
    @State private var run: CheckinRun
    /// The page is freed once left: the answers begun wait with the model, for the same day and the same questions.
    private let drafts: TypedDrafts
    private let draftKey: String
    private let start: CheckinRun
    /// The question came with its answer: « Suivant » is there from the start, and stays while a click changes it.
    @State private var wasAnswered: Bool
    @State private var whyIsOpen = false
    @State private var refused = false
    @State private var saved = false
    @ObservedObject private var notes = QuickNotes.current
    @Environment(\.goalongReduceMotion) private var reduceMotion

    init(kind: CheckinKind, center: CheckinCenter? = nil, run: CheckinRun? = nil, onClose: (() -> Void)? = nil, onHome: @escaping () -> Void, onJournal: @escaping (Date) -> Void) {
        let center = center ?? .current
        self.onClose = onClose ?? onHome
        title = kind.title; keep = { center.finish($0) }; day = { center.day(kind) }
        self.onHome = onHome; self.onJournal = onJournal
        start = run ?? center.run(kind)
        drafts = .of(center); draftKey = "\(kind)-\(center.day(kind))"
        let shown = run ?? drafts.value(draftKey, from: start) ?? start
        _run = State(initialValue: shown); _wasAnswered = State(initialValue: Self.isAnswered(shown))
    }
    init(set: QuestionSet, center: QuestionSetCenter? = nil, run: CheckinRun? = nil, onClose: (() -> Void)? = nil, onHome: @escaping () -> Void, onJournal: @escaping (Date) -> Void) {
        let center = center ?? .current
        self.onClose = onClose ?? onHome
        title = set.name; keep = { center.finish($0) }; day = { center.day(set) }
        self.onHome = onHome; self.onJournal = onJournal
        start = run ?? center.run(set)
        drafts = .of(center); draftKey = "\(set.id)-\(center.day(set))"
        let shown = run ?? drafts.value(draftKey, from: start) ?? start
        _run = State(initialValue: shown); _wasAnswered = State(initialValue: Self.isAnswered(shown))
    }
    private static func isAnswered(_ run: CheckinRun) -> Bool { !run.isOver && run.canGoOn }

    var body: some View {
        GeometryReader { area in
            ScrollView {
                VStack(spacing: 14) {
                    header
                    card
                }
                .frame(maxWidth: 560).padding(24)
                .frame(maxWidth: .infinity, minHeight: area.size.height)
            }
        }
        .background(HomeTheme.canvas)
        .background { Button("Fermer", action: onClose).keyboardShortcut(.cancelAction).opacity(0).allowsHitTesting(false).accessibilityHidden(true) }
        .accessibilityElement(children: .contain).accessibilityIdentifier("checkin")
        .onChange(of: run) { next in if next.isOver { drafts.forget(draftKey) } else { drafts.keep(next, from: start, as: draftKey) } }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text(title).homeText(13, .semibold, HomeTheme.ink).lineLimit(1).accessibilityAddTraits(.isHeader)
            if !run.isOver, run.questions.count > 1 { Text("\(run.index + 1) sur \(run.questions.count)").homeText(13, HomeTheme.soft).monospacedDigit() }
            Spacer(minLength: 0)
            if !run.isOver { Button("Fermer", action: onClose).buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("checkin-home") }
        }
        .padding(.horizontal, 2)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            if run.isOver { ending } else { asking }
        }
        .padding(36).frame(maxWidth: .infinity, alignment: .leading).homeCard(shadow: true)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: run.index)
    }

    /// The room of every question, laid out and never seen: the card keeps the height of the tallest one, so nothing jumps
    /// from one question to the next.
    private var room: some View {
        ZStack(alignment: .topLeading) {
            ForEach(run.questions) { question in
                VStack(alignment: .leading, spacing: 0) {
                    heading(question)
                    Color.clear.frame(height: CheckinRoom.height(question, in: run, notes: notes.waiting.count))
                    if question.why != nil { Color.clear.frame(height: CheckinRoom.why) }
                }
            }
        }
        .hidden().allowsHitTesting(false).accessibilityHidden(true)
    }
    private func heading(_ question: CheckinQuestion) -> some View {
        Text(question.title).homeText(27, .semibold, tracking: -0.3, HomeTheme.strong).fixedSize(horizontal: false, vertical: true).padding(.bottom, 24)
    }

    @ViewBuilder private var asking: some View {
        if run.questions.count > 1 {
            HStack(spacing: 5) {
                ForEach(run.questions.indices, id: \.self) { index in
                    RoundedRectangle(cornerRadius: 3, style: .continuous).fill(index <= run.index ? run.question.tone : HomeTheme.track).frame(height: 5)
                }
            }
            .padding(.bottom, 30).accessibilityHidden(true)
        }
        ZStack(alignment: .topLeading) {
            room
            VStack(alignment: .leading, spacing: 0) { asked(run.question) }
        }
        HomeLine().padding(.top, 30)
        HStack(spacing: 14) {
            if run.index > 0 { Button("Retour") { whyIsOpen = false; run.back(); wasAnswered = Self.isAnswered(run) }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("checkin-back") }
            Spacer(minLength: 0)
            Button("Passer") { step { $0.skip() } }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("checkin-skip")
            // A click answers and goes on; the button is for what is written, and for an answer seen again.
            if run.isWritten || wasAnswered || refused {
                Button(run.isLast ? "Terminer" : "Suivant", action: next).buttonStyle(HomeMainButtonStyle())
                    .disabled(!run.canGoOn).keyboardShortcut(.defaultAction).accessibilityIdentifier("checkin-next")
            }
        }
        .frame(minHeight: 34).padding(.top, 20)
    }
    @ViewBuilder private func asked(_ question: CheckinQuestion) -> some View {
        heading(question).accessibilityAddTraits(.isHeader)
        CheckinAnswerView(run: $run, onChoose: choose, onSubmit: next)
        if let why = question.why {
            Button { whyIsOpen.toggle() } label: {
                HStack(spacing: 6) {
                    Text("Pourquoi je demande").homeText(13, HomeTheme.soft)
                    HomeIcon(path: HomeIcons.chevron, size: 11, stroke: 2).foregroundStyle(HomeTheme.soft).rotationEffect(.degrees(whyIsOpen ? -90 : 90))
                }.frame(height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.plain).padding(.top, 18).accessibilityValue(whyIsOpen ? "Ouvert" : "Fermé").accessibilityIdentifier("checkin-why")
            if whyIsOpen { Text(why).homeText(13, HomeTheme.soft).lineSpacing(3).fixedSize(horizontal: false, vertical: true).padding(.top, 4) }
        }
        if refused { BlocageHelp("Goalong n’a pas pu enregistrer tes réponses. Réessaie.", error: true).padding(.top, 14) }
    }

    /// The time to see one's answer, then the next question; the last one ends.
    private func choose() {
        let index = run.index
        DispatchQueue.main.asyncAfter(deadline: .now() + CheckinAnswerView.pause) {
            if run.index == index, !run.isOver { next() }
        }
    }
    private func next() { if run.canGoOn { step { $0.next() } } }
    /// Written once, at the end; refused, the last question stays with its answer.
    private func step(_ edit: (inout CheckinRun) -> Void) {
        var value = run
        edit(&value)
        whyIsOpen = false
        if value.isOver {
            refused = !keep(value)
            guard !refused else { return }
            saved = !value.answers.isEmpty
            if value.kind == .evening, let first = value.text(CheckinQuestion.first) { notes.choose(first, for: day() + 1) }
        }
        run = value; wasAnswered = Self.isAnswered(value)
    }

    static func ending(_ run: CheckinRun) -> String {
        if run.answers.isEmpty { return "Tout passé. Rien n’est enregistré." }
        if run.set != nil { return "C’est noté. Tes réponses sont dans le Journal." }
        if run.kind == .evening, let first = run.text(CheckinQuestion.first) { return "Fini pour aujourd’hui. « \(first) » vient en premier demain." }
        return run.kind == .evening ? "Fini pour aujourd’hui. Tes réponses sont dans le Journal." : "C’est noté. Bonne journée."
    }

    @ViewBuilder private var ending: some View {
        HomeOtto(width: 52).foregroundStyle(HomeTheme.ink).frame(height: 32)
        Text(Self.ending(run)).homeText(27, .semibold, tracking: -0.3, HomeTheme.strong).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            .padding(.top, 24).accessibilityAddTraits(.isHeader)
        HomeLine().padding(.top, 30)
        HStack(spacing: 14) {
            if run.kind == .evening, !notes.waiting.isEmpty {
                Button(CheckinTonight.sort(notes.waiting.count)) { notes.sheetIsOpen = true; onHome() }.buttonStyle(HomeLinkButtonStyle())
                    .accessibilityIdentifier("checkin-sort-notes")
            }
            Spacer(minLength: 0)
            if !run.answers.isEmpty {
                Button("Journal du jour →") { onJournal((run.day ?? day()).start()) }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("checkin-journal")
            }
            Button("Fermer", action: onClose).buttonStyle(HomeMainButtonStyle()).keyboardShortcut(.defaultAction).accessibilityIdentifier("checkin-end")
        }
        .padding(.top, 20)
    }
}

/// A text that grows with its lines: all of what is written can be read. Return goes on, ⌥Return makes a new line.
struct CheckinField: View {
    let label: String
    var placeholder = "Écris ta réponse…"
    @Binding var text: String

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        TextField("", text: $text, axis: .vertical).textFieldStyle(.plain).homeText(17, .medium, HomeTheme.ink).lineLimit(1...8)
            .overlay(alignment: .topLeading) {
                if text.isEmpty { Text(placeholder).homeText(17, .medium, HomeTheme.faint).lineLimit(1).allowsHitTesting(false).accessibilityHidden(true) }
            }
            .padding(.horizontal, 12).padding(.vertical, 10).frame(minHeight: CheckinRoom.field)
            .background(shape.fill(HomeTheme.card)).overlay(shape.strokeBorder(HomeTheme.border, lineWidth: 1))
            .accessibilityLabel(label)
    }
}

/// Under a field: what is left near the limit, what is too much past it.
struct CheckinLengthLine: View {
    let text: String
    let limit: Int
    var body: some View { if let words = CheckinLength.words(text, limit) { BlocageHelp(words, error: CheckinLength.isOver(text, limit)).monospacedDigit().padding(.top, 6) } }
}

/// The bars, the choices, or the lines to write: the same in a routine and over the window.
struct CheckinAnswerView: View {
    /// Between a click and the next question.
    static let pause = 0.22
    @Binding var run: CheckinRun
    /// After a click that is the whole answer.
    var onChoose: (() -> Void)?
    let onSubmit: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        switch run.question.form {
        case .scale(let low, let high): CheckinScale(run: $run, low: low, high: high, onChoose: onChoose)
        case .own(let question): OwnAnswerView(run: $run, question: question, onChoose: onChoose, onSubmit: onSubmit)
        case .text:
            VStack(alignment: .leading, spacing: 0) {
                CheckinField(label: run.question.title, text: text)
                    .focused($focused).onSubmit(onSubmit).takesKeyboardWhenShown($focused, atEnd: true).id(run.question.id)
                    .accessibilityIdentifier("checkin-text")
                CheckinLengthLine(text: text.wrappedValue, limit: run.question.longest)
                if CheckinTonight.isShown(run.question, in: run) { CheckinTonight(run: $run) }
            }
        }
    }

    private var text: Binding<String> {
        Binding { if case .text(let value)? = run.answer { return value }; return "" } set: { run.give(.text($0)) }
    }
}

/// How high an answer is, before it is shown.
enum CheckinRoom {
    static let field: CGFloat = 44
    /// « Pourquoi je demande », folded.
    static let why: CGFloat = 42

    @MainActor static func height(_ question: CheckinQuestion, in run: CheckinRun, notes: Int) -> CGFloat {
        switch question.form {
        case .scale: return scale(numbers: false)
        case .text: return field + (CheckinTonight.isShown(question, in: run) ? CheckinTonight.height(notes) : 0)
        case .own(let own):
            switch own.kind {
            case .scale: return scale(numbers: own.numbers == true)
            case .choice, .multi, .yesno:
                let other = own.kind == .choice && own.other == true, count = own.choices.count + (other ? 1 : 0), columns = OwnAnswerView.columns(count)
                let rows = CGFloat((count + columns - 1) / columns)
                return max(0, rows * 54 + (rows - 1) * 10) + (other ? field + 14 : 0)
            case .long: return 110
            case .text, .number, .duration, .time: return field
            }
        }
    }
    private static func scale(numbers: Bool) -> CGFloat { (numbers ? 54 : 104) + 26 }
}

/// Under « Par quoi vas-tu commencer demain ? »: what the person kept for tonight. A click answers with it.
struct CheckinTonight: View {
    @Binding var run: CheckinRun
    @ObservedObject private var notes = QuickNotes.current
    static let limit = 3
    private static let row: CGFloat = 32, gap: CGFloat = 6, line: CGFloat = 16, top: CGFloat = 16

    init(run: Binding<CheckinRun>) { _run = run }

    static func isShown(_ question: CheckinQuestion, in run: CheckinRun) -> Bool { run.kind == .evening && question.id == CheckinQuestion.first }
    static func height(_ count: Int) -> CGFloat {
        guard count > 0 else { return 0 }
        return top + line + CGFloat(min(count, limit)) * (gap + row) + (count > limit ? gap + line : 0)
    }
    static func sort(_ count: Int) -> String { count > 1 ? "Trier tes \(GoalongUIFormat.number(count)) notes de ce soir →" : "Trier ta note de ce soir →" }
    static func more(_ count: Int) -> String { "et \(FrenchCount.count(count - limit, "autre", "autres")), à trier juste après" }

    var body: some View {
        let waiting = notes.waiting
        if !waiting.isEmpty {
            VStack(alignment: .leading, spacing: Self.gap) {
                Text("Noté pour ce soir").homeText(12, .medium, HomeTheme.soft).frame(height: Self.line)
                ForEach(waiting.prefix(Self.limit)) { note in row(note) }
                if waiting.count > Self.limit { Text(Self.more(waiting.count)).homeText(12, HomeTheme.muted).frame(height: Self.line) }
            }
            .padding(.top, Self.top).accessibilityElement(children: .contain).accessibilityIdentifier("checkin-tonight")
        }
    }
    private func row(_ note: QuickNote) -> some View {
        let on = run.answer == .text(note.text), shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        return Button { run.give(.text(note.text)) } label: {
            Text(note.text).homeText(13, HomeTheme.body).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12)
                .frame(height: Self.row).background(shape.fill(HomeTheme.sidebar))
                .overlay(shape.strokeBorder(on ? HomeTheme.ink : .clear, lineWidth: 1)).contentShape(shape)
        }
        .buttonStyle(.plain).help("Commencer par ça demain").accessibilityLabel("Répondre : \(note.text)").accessibilityAddTraits(on ? .isSelected : [])
    }
}

extension QuickNotes {
    /// The first thing of tomorrow came from a note of tonight: the note is sorted, with the place this thing has in the plan of that day.
    /// Without a place, it comes back that day.
    func choose(_ text: String, for day: HabitDay, controller: ConcentrationController? = nil) {
        guard let note = waiting.first(where: { $0.text.compare(text, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }) else { return }
        let slots = (try? (controller ?? ConcentrationRuntime.shared.controller)?.plan(on: day.key))?.agenda?.slots ?? []
        let slot = slots.first { $0.title.compare(text, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
        put(note.id, .tomorrow, day: day.key, minute: slot?.startMinute, slotID: slot?.id)
    }
}

/// The bars, or the numbers, from 1 to 5 or to 10.
struct CheckinScale: View {
    @Binding var run: CheckinRun
    var count = 5
    var numbers = false
    let low: String
    let high: String
    var onChoose: (() -> Void)?

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: count > 5 ? 6 : 10) { ForEach(1...count, id: \.self, content: tile) }
            HStack { Text(low); Spacer(minLength: 0); Text(high) }.homeText(12, HomeTheme.soft).accessibilityHidden(true)
        }
        .accessibilityElement(children: .contain).accessibilityLabel(run.question.title)
    }

    private func tile(_ value: Int) -> some View {
        let on = run.answer == .scale(value), tone = run.question.tone, shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return Button { run.give(.scale(value)); onChoose?() } label: {
            VStack(spacing: 13) {
                if !numbers {
                    VStack(spacing: 0) { Spacer(minLength: 0); tone.frame(height: 42 * CGFloat(value) / CGFloat(count)) }
                        .frame(width: 14, height: 42).background(HomeTheme.track).clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                }
                Text("\(value)").homeText(16, .semibold, HomeTheme.ink).monospacedDigit()
            }
            .frame(maxWidth: .infinity).frame(height: numbers ? 54 : 104)
            .background(shape.fill(on ? tone.opacity(0.15) : HomeTheme.card))
            .overlay(shape.strokeBorder(on ? HomeTheme.ink : HomeTheme.border, lineWidth: on ? 1.5 : 1)).contentShape(shape)
        }
        .buttonStyle(.plain).keyboardShortcut(KeyEquivalent(Character("\(value % 10)")), modifiers: [])
        .accessibilityLabel("\(value) sur \(count)\(value == 1 ? ", \(low)" : value == count ? ", \(high)" : "")")
        .accessibilityAddTraits(on ? .isSelected : []).accessibilityIdentifier("checkin-scale-\(value)")
    }
}

/// In the Journal: what was answered that day. Without an answer and without a line, nothing is drawn.
struct CheckinDayCard: View {
    let day: HabitDay
    @ObservedObject var center: CheckinCenter
    @ObservedObject var routines: RoutinesCenter
    @ObservedObject var sets = QuestionSetCenter.current

    static func hasContent(_ day: HabitDay, _ center: CheckinCenter, _ routines: RoutinesCenter) -> Bool {
        !center.records(on: day).isEmpty || !QuestionSetCenter.current.records(on: day).isEmpty || !center.lines(on: day).isEmpty || routines.routines.contains { routines.book.run($0.id, day) != nil }
    }
    private struct Line: Identifiable { let id: String; let title: String; let hour: String?; let text: String }

    private var lines: [Line] {
        var values = center.records(on: day).map { record in
            Line(id: record.kind.rawValue, title: record.kind.title, hour: GoalongUIFormat.time(minuteOfDay: record.minute), text: Self.words(record))
        }
        for routine in routines.rules.ordered {
            guard let run = routines.book.run(routine.id, day) else { continue }
            values.append(Line(id: routine.id.uuidString, title: RoutineText.title(routine), hour: GoalongUIFormat.time(minuteOfDay: run.minute),
                               text: ["\(run.done) sur \(run.total) \(FrenchCountWords.done(run.done))", RoutineText.skipped(run.steps)].compactMap { $0 }.joined(separator: " · ")))
        }
        for record in sets.records(on: day) {
            values.append(Line(id: "\(record.set)-\(record.session?.uuidString ?? "")", title: record.name, hour: GoalongUIFormat.time(minuteOfDay: record.minute), text: record.words))
        }
        let kept = center.lines(on: day)
        if !kept.isEmpty { values.append(Line(id: "lines", title: "Dans ta tête", hour: nil, text: kept.joined(separator: "\n"))) }
        return values
    }
    /// « Repos 3/5 · Énergie 4/5 · Ce qui a avancé : la page ».
    static func words(_ record: CheckinRecord) -> String {
        var known = record.kind.questions.compactMap { question in
            record.full(question.id).map { answer -> (Bool, String) in
                if case .scale = answer { return (true, "\(question.name) \(answer.words)") }
                return (false, "\(question.name) : \(answer.words)")
            }
        }
        // The questions of the person, with the words they had that day; without them (a former version wrote the file), the answer alone.
        let usual = Set(record.kind.questions.map(\.id)), added = (record.entries ?? []).filter { record.entry($0.id.uuidString) != nil }
        known += added.map { (false, $0.line) }
        known += record.answers.filter { id, _ in !usual.contains(id) && record.entry(id) == nil }.sorted { $0.key < $1.key }.map { (false, "Une de tes questions : \($0.value.words)") }
        return ([known.filter(\.0).map(\.1).joined(separator: " · ")] + known.filter { !$0.0 }.map(\.1)).filter { !$0.isEmpty }.joined(separator: "\n")
    }

    var body: some View {
        let lines = lines
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text("Bilans").homeText(14, .semibold, tracking: -0.1, HomeTheme.ink).frame(height: 20).padding(.bottom, 8).accessibilityAddTraits(.isHeader)
                ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                    if index > 0 { HomeLine() }
                    HStack(alignment: .firstTextBaseline, spacing: 16) {
                        HStack(spacing: 8) {
                            Text(line.title).homeText(13, .medium, HomeTheme.active)
                            if let hour = line.hour { Text(hour).homeText(12, HomeTheme.muted).monospacedDigit() }
                        }.frame(width: 200, alignment: .leading)
                        Text(line.text).homeText(13, HomeTheme.body).lineSpacing(4).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 12).accessibilityElement(children: .combine)
                }
            }
            .padding(.horizontal, 24).padding(.top, 18).padding(.bottom, 8).frame(maxWidth: .infinity, alignment: .leading).homeCard()
            .accessibilityElement(children: .contain).accessibilityIdentifier("journal-checkins")
        }
    }
}
#endif
