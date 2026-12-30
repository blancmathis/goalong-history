#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// « Questions du matin », « Questions du soir », and the ones the person wrote: one question at a time, over the window.
struct CheckinPage: View {
    private let title: String
    /// False: nothing was saved.
    private let keep: @MainActor (CheckinRun) -> Bool
    private let day: @MainActor () -> HabitDay
    let onHome: () -> Void
    let onJournal: (Date) -> Void
    @State private var run: CheckinRun
    @State private var whyIsOpen = false
    @State private var refused = false
    @State private var saved = false
    @Environment(\.goalongReduceMotion) private var reduceMotion

    init(kind: CheckinKind, center: CheckinCenter? = nil, run: CheckinRun? = nil, onHome: @escaping () -> Void, onJournal: @escaping (Date) -> Void) {
        let center = center ?? .current
        title = kind.title; keep = { center.finish($0) }; day = { center.day(kind) }
        self.onHome = onHome; self.onJournal = onJournal
        _run = State(initialValue: run ?? CheckinRun(kind))
    }
    init(set: QuestionSet, center: QuestionSetCenter? = nil, run: CheckinRun? = nil, onHome: @escaping () -> Void, onJournal: @escaping (Date) -> Void) {
        let center = center ?? .current
        title = set.name; keep = { center.finish($0) }; day = { center.day(set) }
        self.onHome = onHome; self.onJournal = onJournal
        _run = State(initialValue: run ?? center.run(set))
    }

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
        .background { Button("Retour à l’accueil", action: onHome).keyboardShortcut(.cancelAction).opacity(0).allowsHitTesting(false).accessibilityHidden(true) }
        .accessibilityElement(children: .contain).accessibilityIdentifier("checkin")
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text(title).homeText(13, .semibold, HomeTheme.ink).lineLimit(1).accessibilityAddTraits(.isHeader)
            if !run.isOver, run.questions.count > 1 { Text("\(run.index + 1) sur \(run.questions.count)").homeText(13, HomeTheme.soft).monospacedDigit() }
            Spacer(minLength: 0)
            if !run.isOver { Button("Retour à l’accueil", action: onHome).buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("checkin-home") }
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

    @ViewBuilder private var asking: some View {
        let question = run.question
        if run.questions.count > 1 {
            HStack(spacing: 5) {
                ForEach(run.questions.indices, id: \.self) { index in
                    RoundedRectangle(cornerRadius: 3, style: .continuous).fill(index <= run.index ? question.tone : HomeTheme.track).frame(height: 5)
                }
            }
            .padding(.bottom, 30).accessibilityHidden(true)
        }
        Text(question.title).homeText(27, .semibold, tracking: -0.3, HomeTheme.strong).fixedSize(horizontal: false, vertical: true)
            .padding(.bottom, 24).accessibilityAddTraits(.isHeader)
        CheckinAnswerView(run: $run, onSubmit: next)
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
        HomeLine().padding(.top, 30)
        HStack(spacing: 14) {
            if run.index > 0 { Button("Retour") { whyIsOpen = false; run.back() }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("checkin-back") }
            Spacer(minLength: 0)
            Button("Passer") { step { $0.skip() } }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("checkin-skip")
            Button(run.isLast ? "Terminer" : "Suivant", action: next).buttonStyle(HomeMainButtonStyle())
                .disabled(!run.canGoOn).keyboardShortcut(.defaultAction).accessibilityIdentifier("checkin-next")
        }
        .padding(.top, 20)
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
        }
        run = value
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
            Spacer(minLength: 0)
            if !run.answers.isEmpty {
                Button("Journal du jour →") { onJournal((run.day ?? day()).start()) }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("checkin-journal")
            }
            Button("Retour à l’accueil", action: onHome).buttonStyle(HomeMainButtonStyle()).keyboardShortcut(.defaultAction).accessibilityIdentifier("checkin-end")
        }
        .padding(.top, 20)
    }
}

/// The five bars, or the line to write.
struct CheckinAnswerView: View {
    @Binding var run: CheckinRun
    var placeholder = "Écris une réponse courte…"
    /// After a choice on the scale; nil, the button goes on.
    var onChoose: (() -> Void)?
    let onSubmit: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        switch run.question.form {
        case .scale(let low, let high): CheckinScale(run: $run, low: low, high: high, onChoose: onChoose)
        case .own(let question): OwnAnswerView(run: $run, question: question, onSubmit: onSubmit)
        case .text:
            BlocageField(label: run.question.title, placeholder: placeholder, text: text, size: 17, weight: .medium, height: 44, radius: 8)
                .focused($focused).onSubmit(onSubmit).id(run.question.id).onAppearWhenShown { focused = true }
                .accessibilityIdentifier("checkin-text")
        }
    }

    private var text: Binding<String> {
        Binding { if case .text(let value)? = run.answer { return value }; return "" } set: { run.give(.text(String($0.prefix(CheckinAnswer.limit)))) }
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
        let known = record.kind.questions.compactMap { question in
            record.answers[question.id].map { answer -> (Bool, String) in
                if case .scale = answer { return (true, "\(question.name) \(answer.words)") }
                return (false, "\(question.name) : \(answer.words)")
            }
        }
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
