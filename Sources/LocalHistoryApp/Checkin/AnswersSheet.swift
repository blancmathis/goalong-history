#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// Every answer given, the last day first: the questions of the morning and of the evening, and the person's own.
enum PastAnswers {
    struct Line: Equatable, Identifiable {
        /// The question, the same every day.
        let id: String
        let name: String
        let text: String
    }
    /// Questions answered together.
    struct Entry: Equatable, Identifiable {
        let id: String
        let day: HabitDay
        let minute: Int
        /// « Questions du soir ».
        let title: String
        var lines: [Line]
    }
    struct Theme: Equatable, Identifiable {
        var id: String { title }
        let title: String
        var questions: [Line]
    }

    static func all(_ checkin: [CheckinRecord], _ own: [QuestionRecord]) -> [Entry] {
        var values = checkin.map { record -> Entry in
            // The questions of Goalong, then the person's own with the words they had that day.
            let own = (record.entries ?? []).filter { record.entry($0.id.uuidString) != nil }.map { (id: $0.id.uuidString, name: $0.question) }
            let known = record.kind.questions.map { (id: $0.id, name: $0.name) } + own
            // A question taken away since keeps its answers.
            let gone = record.answers.keys.filter { key in !known.contains { $0.id == key } }.sorted().map { (id: $0, name: "Question retirée") }
            let lines = (known + gone).compactMap { question in
                (record.entry(question.id)?.text ?? record.full(question.id)?.words).map { Line(id: "\(record.kind.rawValue)/\(question.id)", name: question.name, text: $0) }
            }
            return Entry(id: "\(record.day.key)/\(record.kind.rawValue)", day: record.day, minute: record.minute, title: record.kind.title, lines: lines)
        }
        for (index, record) in own.enumerated() {
            values.append(Entry(id: "\(record.day.key)/\(record.set.uuidString)/\(index)", day: record.day, minute: record.minute, title: record.name,
                                lines: record.entries.map { Line(id: $0.id.uuidString, name: $0.question, text: $0.text) }))
        }
        // The evening answered after midnight stays the last of its day.
        func order(_ entry: Entry) -> Int { entry.minute < CheckinRules.night ? entry.minute + 1_440 : entry.minute }
        return values.filter { !$0.lines.isEmpty }.sorted { ($0.day, order($0)) > ($1.day, order($1)) }
    }
    /// What can be chosen in the filter, with the last words of each question.
    static func themes(_ entries: [Entry]) -> [Theme] {
        var themes: [Theme] = [], seen = Set<String>()
        for entry in entries {
            let fresh = entry.lines.filter { seen.insert($0.id).inserted }
            guard !fresh.isEmpty else { continue }
            if let index = themes.firstIndex(where: { $0.title == entry.title }) { themes[index].questions += fresh } else {
                themes.append(Theme(title: entry.title, questions: fresh))
            }
        }
        return themes
    }
    static func only(_ question: String?, _ entries: [Entry]) -> [Entry] {
        guard let question else { return entries }
        return entries.compactMap { entry in
            var entry = entry
            entry.lines.removeAll { $0.id != question }
            return entry.lines.isEmpty ? nil : entry
        }
    }
    /// « Aujourd’hui », « Hier », « Lundi 28 décembre ».
    static func name(_ day: HabitDay, today: HabitDay) -> String {
        if day == today { return "Aujourd’hui" }
        if day == today - 1 { return "Hier" }
        let number = day.text("d") == "1" ? "1er" : day.text("d"), sameYear = day.key.prefix(4) == today.key.prefix(4)
        let words = "\(day.text("EEEE")) \(number) \(day.text(sameYear ? "MMMM" : "MMMM yyyy"))"
        return words.prefix(1).uppercased() + words.dropFirst()
    }
}

/// « Réponses → », in Habitudes.
struct AnswersSheet: View {
    @ObservedObject var checkin: CheckinCenter
    @ObservedObject var sets: QuestionSetCenter
    let today: HabitDay
    let onClose: () -> Void
    @State private var question: String?
    @State private var count = Self.step
    static let step = 30

    var body: some View {
        let all = PastAnswers.all(checkin.book.records, sets.book.records), found = PastAnswers.only(question, all), shown = Array(found.prefix(count))
        VStack(alignment: .leading, spacing: 0) {
            BlocageSheetHeader(title: "Tes réponses", onClose: onClose)
            if all.isEmpty {
                Text("Tes réponses s’affichent ici, la plus récente en haut.").homeText(13, HomeTheme.soft)
                    .fixedSize(horizontal: false, vertical: true).padding(.vertical, 18).accessibilityIdentifier("answers-empty")
            } else {
                filter(PastAnswers.themes(all)).padding(.top, 10).padding(.bottom, 14)
                HomeLine()
                GoalongSheetScroll(cap: 460) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(shown.enumerated()), id: \.element.id) { index, entry in
                            let isNewDay = index == 0 || shown[index - 1].day != entry.day
                            if isNewDay, index > 0 { HomeLine() }
                            if isNewDay {
                                Text(PastAnswers.name(entry.day, today: today)).homeText(13, .semibold, HomeTheme.ink)
                                    .padding(.top, 14).accessibilityAddTraits(.isHeader)
                            }
                            row(entry)
                        }
                        if found.count > shown.count {
                            Button("Voir plus") { count += Self.step }.buttonStyle(HomeLinkButtonStyle())
                                .frame(maxWidth: .infinity).padding(.vertical, 8).accessibilityIdentifier("answers-more")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 12)
        .frame(width: 560, alignment: .leading).background(HomeTheme.card)
        .accessibilityElement(children: .contain).accessibilityIdentifier("answers-sheet")
    }

    private func filter(_ themes: [PastAnswers.Theme]) -> some View {
        let chosen = themes.flatMap(\.questions).first { $0.id == question }
        return BlocageMenu(title: chosen?.name ?? "Toutes les questions", label: "Question") {
            Button("Toutes les questions") { choose(nil) }
            ForEach(themes) { theme in
                Section(theme.title) { ForEach(theme.questions) { value in Button(value.name) { choose(value.id) } } }
            }
        }
        .accessibilityIdentifier("answers-filter")
    }
    private func choose(_ value: String?) { question = value; count = Self.step }

    private func row(_ entry: PastAnswers.Entry) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("\(entry.title) · \(GoalongUIFormat.time(minuteOfDay: entry.minute))").homeText(12, HomeTheme.muted).monospacedDigit()
            ForEach(entry.lines) { line in
                // One question chosen: its name is above already.
                if question != nil { Text(line.text).homeText(13, HomeTheme.ink).fixedSize(horizontal: false, vertical: true) } else {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(line.name).homeText(13, HomeTheme.muted).fixedSize(horizontal: false, vertical: true).frame(width: 170, alignment: .leading)
                        Text(line.text).homeText(13, HomeTheme.ink).fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .textSelection(.enabled)
        .padding(.vertical, 10)
    }
}
#endif
