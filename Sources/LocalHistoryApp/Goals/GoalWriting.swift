#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// Several goals at once: one a line, without the marks of a list.
enum GoalList {
    /// Shown and added at once; the lines after them wait in the field.
    static let most = 50
    private static let marks = "^(?:[-–—*+]\\s+|[•·◦▪‣●○☐☑✅✔→]\\s*|\\[[ xX]?\\]\\s*|\\d{1,3}[.)]\\s+)+"

    static func lines(_ text: String) -> [String] {
        text.components(separatedBy: .newlines).map {
            $0.replacingOccurrences(of: "\t", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: marks, with: "", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
        }.filter { !$0.isEmpty }
    }
    static func isSeveral(_ text: String) -> Bool { text.rangeOfCharacter(from: .newlines) != nil }
}

extension GoalText {
    /// How many letters over the limit; zero, it fits.
    static func over(_ text: String, _ limit: Int = Goal.nameLimit) -> Int { max(0, text.trimmingCharacters(in: .whitespacesAndNewlines).count - limit) }
    /// Nothing is ever cut: it says how much to take out.
    static func tooLong(_ over: Int) -> String { "Trop long de \(FrenchCount.count(over, "lettre", "lettres")). Raccourcis un peu." }
}

/// « Je veux … »: the sentence on as many lines as it needs. Return adds, and the cursor stays for the next one.
private struct GoalSentenceField: View {
    @Binding var text: String
    let button: String
    let takesFocus: Bool
    let onSubmit: () -> Void
    let onClose: () -> Void
    @FocusState private var focused: Bool

    private var isReady: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && GoalText.over(text) == 0 }

    var body: some View {
        HStack(spacing: 10) {
            Text("Je veux").homeText(17, .medium, tracking: -0.2, HomeTheme.ink).fixedSize().accessibilityHidden(true)
            TextField("", text: $text, axis: .vertical).lineLimit(1...4)
                .textFieldStyle(.plain).homeText(17, tracking: -0.2, HomeTheme.ink).focused($focused)
                .overlay(alignment: .leading) {
                    if text.isEmpty {
                        Text("écris un objectif avec tes mots…").homeText(17, tracking: -0.2, HomeTheme.faint).lineLimit(1).allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                .onSubmit(submit).onExitCommand(perform: onClose)
                .accessibilityLabel("Je veux…").accessibilityIdentifier("goals-add-field")
            Button(button, action: submit).buttonStyle(HomeMainButtonStyle()).disabled(!isReady).accessibilityIdentifier("goals-add-submit")
        }
        .takesKeyboardWhenShown($focused, if: takesFocus)
    }
    private func submit() {
        if isReady { onSubmit() }
        DispatchQueue.main.async { focused = true; FieldCursor.toTheEnd() }
    }
}

/// The first day: three resolutions of a year. A click writes one in the field, and it is added like any other. Beside words
/// already written, they are only noise.
struct GoalExamples: View {
    @ObservedObject var drafts: GoalDrafts
    static let all = ["lire 12 livres d’ici décembre", "courir 10 km d’ici juin", "mettre 3 000 € de côté d’ici décembre"]
    static func shows(_ text: String) -> Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || all.contains(text) }

    var body: some View {
        if Self.shows(drafts.text(.new(under: nil))) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Par exemple").homeText(12, .medium, HomeTheme.soft)
                BlockingFlow(spacing: 8) {
                    ForEach(Self.all, id: \.self) { example in
                        Button(example) { drafts.set(example, for: .new(under: nil)) }.buttonStyle(HomeSecondaryButtonStyle())
                            .accessibilityHint("Écrit cet objectif dans le champ").accessibilityIdentifier("goals-example")
                    }
                }
            }
            .accessibilityElement(children: .contain).accessibilityIdentifier("goals-examples")
        }
    }
}

/// The field « Je veux … » and, as soon as a sentence is read, what Goalong understands of it. A list pasted in it
/// becomes one goal a line, each shown before any is added.
struct GoalAdd: View {
    @ObservedObject var center: GoalsCenter
    @ObservedObject private var drafts: GoalDrafts
    /// Set on the page of a goal: the new one goes under it.
    private let parent: UUID?
    private let takesFocus: Bool
    /// « moins de YouTube » opens a maximum instead of a goal. Nil: every sentence is a goal.
    private let onLess: ((LessDraft) -> Void)?
    private let onOpen: ((UUID) -> Void)?
    private let onAdded: () -> Void
    private let onClose: () -> Void
    @State private var apps: [BlockAppRule] = []
    /// « Garder comme objectif »: this sentence stays a goal.
    @State private var isGoal = false
    @State private var kind: Goal.Kind?
    @State private var side: GoalSide = .time
    @State private var chosen: UUID?
    /// « Fin 2027 »: for every sentence without a date, until it is clicked again.
    @State private var endsWithYear = false
    /// By line of the list.
    @State private var sides: [Int: GoalSide] = [:]
    /// What the last « Ajouter » did, until the next letter.
    @State private var said: String?
    @State private var added: UUID?

    init(center: GoalsCenter, parent: UUID? = nil, takesFocus: Bool = false, onLess: ((LessDraft) -> Void)? = nil, onOpen: ((UUID) -> Void)? = nil,
         onAdded: @escaping () -> Void = {}, onClose: @escaping () -> Void) {
        self.center = center; self.parent = parent; self.takesFocus = takesFocus; self.onLess = onLess; self.onOpen = onOpen
        self.onAdded = onAdded; self.onClose = onClose
        _drafts = ObservedObject(wrappedValue: center.drafts)
    }

    private var place: GoalDrafts.Place { .new(under: parent) }
    private var today: HabitDay { center.rules.today }
    private var sentence: Binding<String> {
        Binding { drafts.text(place) } set: { next in
            let now = drafts.text(place)
            if !GoalList.isSeveral(next) { drafts.set(next, for: place) }
            // A Return that reached the text is still a Return.
            else if next == now + "\n" { submit() }
            else { sides = [:]; drafts.set(GoalList.lines(next).joined(separator: "\n"), for: place) }
        }
    }
    /// The sentence as it will be added: with the date of « Fin 2027 » when it says none.
    private func phrase(_ text: String, kind: Goal.Kind? = nil) -> GoalPhrase {
        var phrase = GoalPhrase.read(text, today: today)
        if let kind { phrase.kind = kind }
        if endsWithYear, phrase.kind == .finish, phrase.due == nil { phrase.due = GoalPhrase.yearEnd(today) }
        return phrase
    }
    private func lacksDate(_ text: String, kind: Goal.Kind? = nil) -> Bool {
        let phrase = GoalPhrase.read(text, today: today)
        return (kind ?? phrase.kind) == .finish && phrase.due == nil
    }
    private var yearChip: some View {
        BlocageChip(title: "Fin \(GoalPhrase.yearEnd(today).text("yyyy"))", selected: endsWithYear) { endsWithYear.toggle() }
            .accessibilityHint("Donne cette date aux objectifs sans date").accessibilityIdentifier("goal-year-end")
    }

    /// The app or the site of a sentence « moins de … »; nil, the sentence is a goal.
    private var less: LessDraft? {
        guard onLess != nil, !isGoal, let found = LessPhrase.read(drafts.text(place)), case .thing(let thing)? = LessPhrase.find(found.name, apps: apps) else { return nil }
        return LessDraft(thing: thing, minutes: found.minutes)
    }

    var body: some View {
        let text = drafts.text(place)
        VStack(alignment: .leading, spacing: 14) {
            if GoalList.isSeveral(text) { list(text) } else { single(text) }
        }
        .onChange(of: text) { text in
            if text.isEmpty { isGoal = false } else { said = nil; added = nil }
        }
        .taskWhenShown(id: LessPhrase.read(text) != nil) {
            // The apps of this Mac are read once, and only for a sentence « moins de … ».
            if onLess != nil, apps.isEmpty, LessPhrase.read(drafts.text(place)) != nil { apps = await BlockingController.installedApps() }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("goal-add")
    }

    // MARK: One goal

    @ViewBuilder private func single(_ text: String) -> some View {
        let isRead = !text.trimmingCharacters(in: .whitespaces).isEmpty, over = GoalText.over(text), less = less
        GoalSentenceField(text: sentence, button: less == nil ? "Ajouter" : "Continuer", takesFocus: takesFocus, onSubmit: submit, onClose: onClose)
        if over > 0 {
            Text(GoalText.tooLong(over) + " Le détail ira sur sa page.").homeText(13, HomeTheme.error).accessibilityIdentifier("goal-too-long")
        }
        if let less, let thing = less.thing {
            HomeLine()
            HStack(spacing: 10) {
                BlockingIconStack(items: [thing.item], size: 20)
                Text(less.minutes.map { "\(thing.name), au maximum \(LessText.minutes($0)) par jour" } ?? "\(thing.name), avec un maximum par jour")
                    .homeText(13, HomeTheme.body).lineLimit(1).truncationMode(.middle).accessibilityIdentifier("goal-less")
                Spacer(minLength: 0)
                Button("Garder comme objectif") { isGoal = true }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("goal-less-no")
            }.frame(minHeight: 31)
        } else if isRead {
            let phrase = phrase(text, kind: kind), lacks = lacksDate(text, kind: kind)
            HomeLine()
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) { type(phrase, lacks); Spacer(minLength: 14); serves() }
                VStack(alignment: .leading, spacing: 10) { HStack(spacing: 14) { type(phrase, lacks) }; HStack(spacing: 14) { serves() } }
            }
            if parent == nil, chosen == nil {
                Text("\(side.title) : \(side.effect.prefix(1).lowercased() + side.effect.dropFirst())").homeText(13, HomeTheme.muted)
                    .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("goal-side-effect")
            }
        } else if let said {
            HStack(spacing: 10) {
                HabitCircle(fraction: 1, done: true, tone: HomeTheme.ink, size: 16)
                Text(said).homeText(13, HomeTheme.body).lineLimit(1).truncationMode(.middle).accessibilityIdentifier("goal-added")
                if let onOpen, let added, center.book.goal(added)?.status == .active {
                    Button("Ouvrir") { onOpen(added) }.buttonStyle(HomeLinkButtonStyle()).accessibilityLabel("Ouvrir cet objectif").accessibilityIdentifier("goal-added-open")
                }
            }.frame(minHeight: 20)
        } else if parent == nil {
            Text("Entrée l’ajoute, puis écris le suivant. Tu peux aussi coller une liste.").homeText(13, HomeTheme.muted).accessibilityIdentifier("goal-add-hint")
        }
    }

    @ViewBuilder private func type(_ phrase: GoalPhrase, _ lacksDate: Bool) -> some View {
        GoalSegment(label: "Type d’objectif", values: Goal.Kind.allCases.map { ($0, $0.title) }, selected: phrase.kind, id: "goal-kind") { kind = $0 }
        if lacksDate { yearChip }
        if let summary = phrase.summary(today: today) {
            Text(summary).homeText(13, HomeTheme.muted).lineLimit(1).accessibilityIdentifier("goal-read")
        }
    }
    @ViewBuilder private func serves() -> some View {
        if parent == nil, chosen == nil {
            GoalSegment(label: "Compte comme", values: GoalSide.allCases.map { ($0, $0.title) }, selected: side, id: "goal-side") { side = $0 }
        }
        if parent == nil, !choices.isEmpty {
            HStack(spacing: 8) {
                Text("Utile pour").homeText(13, HomeTheme.muted).accessibilityHidden(true)
                BlocageMenu(title: center.book.goal(chosen)?.title ?? "Aucun autre objectif", label: "Utile pour") {
                    Button("Aucun autre objectif") { chosen = nil }
                    ForEach(choices) { goal in Button(goal.title) { chosen = goal.id } }
                }.frame(maxWidth: 260, alignment: .leading)
            }
        }
    }
    private var choices: [Goal] { center.book.goals.filter { $0.status == .active } }

    private func submit() {
        let text = drafts.text(place)
        if let less { drafts.set("", for: place); onLess?(less); onClose(); return }
        guard let id = center.add(text, phrase(text, kind: kind), side: side, under: parent ?? chosen), let goal = center.book.goal(id) else { return }
        drafts.set("", for: place)
        kind = nil; side = .time; chosen = nil
        said = "« \(goal.title) » est ajouté."; added = id
        onAdded()
    }

    // MARK: Several goals

    /// Said again under its line: this goal is there already.
    private func isKnown(_ line: String) -> Bool {
        let line = line.trimmingCharacters(in: .whitespacesAndNewlines)
        return choices.contains { $0.title.compare(line, options: .caseInsensitive) == .orderedSame }
    }
    private func side(at index: Int) -> GoalSide { sides[index] ?? .time }

    @ViewBuilder private func list(_ text: String) -> some View {
        let all = text.components(separatedBy: "\n"), rows = Array(all.prefix(GoalList.most))
        let kept = rows.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty && !isKnown($0) }
        let isBlocked = kept.isEmpty || kept.contains { GoalText.over($0) > 0 }
        HStack(spacing: 12) {
            Text(FrenchCount.count(kept.count, "objectif à ajouter", "objectifs à ajouter")).homeText(17, .medium, tracking: -0.2, HomeTheme.ink)
                .accessibilityAddTraits(.isHeader).accessibilityIdentifier("goal-list-count")
            Spacer(minLength: 0)
            Button("Annuler") { sides = [:]; drafts.set("", for: place) }.buttonStyle(HomeSecondaryButtonStyle(tall: true)).accessibilityIdentifier("goal-list-cancel")
            Button("Tout ajouter", action: addList).buttonStyle(HomeMainButtonStyle()).disabled(isBlocked).accessibilityIdentifier("goal-list-add")
        }
        if kept.contains(where: { lacksDate($0) }) {
            HStack(spacing: 10) {
                Text("Pour ceux sans date").homeText(13, HomeTheme.muted)
                yearChip
            }
        }
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, line in
                HomeLine()
                listRow(index, line)
            }
        }
        if all.count > rows.count {
            Text("Encore \(FrenchCount.count(all.count - rows.count, "ligne", "lignes")) : elles viendront juste après.").homeText(13, HomeTheme.muted)
        }
    }

    private func listRow(_ index: Int, _ line: String) -> some View {
        let over = GoalText.over(line)
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                TextField("", text: row(index), axis: .vertical).lineLimit(1...3).textFieldStyle(.plain).homeText(14, .medium, HomeTheme.ink)
                    .accessibilityLabel("Objectif \(index + 1)").accessibilityIdentifier("goal-list-row-\(index)")
                Text(over > 0 ? GoalText.tooLong(over) : note(line)).homeText(12, over > 0 ? HomeTheme.error : HomeTheme.muted).lineLimit(1)
                    .accessibilityIdentifier("goal-list-note-\(index)")
            }.frame(maxWidth: .infinity, alignment: .leading)
            if parent == nil {
                BlocageMenu(title: side(at: index).title, label: "Compte comme") {
                    ForEach(GoalSide.allCases, id: \.self) { value in Button(value.title) { sides[index] = value } }
                }.fixedSize()
            }
            Button { remove(index) } label: { HomeIcon(path: HomeIcons.close, size: 12, stroke: 2) }
                .buttonStyle(HomeIconButtonStyle()).help("Retirer de la liste").accessibilityLabel("Retirer l’objectif \(index + 1)").accessibilityIdentifier("goal-list-remove-\(index)")
        }.padding(.vertical, 9)
    }
    /// « 12 livres d’ici le 31 déc. », « En continu · 3 fois par semaine », « Pas encore de date ».
    private func note(_ line: String) -> String {
        if line.trimmingCharacters(in: .whitespaces).isEmpty { return "Ligne vide" }
        if isKnown(line) { return "Tu as déjà cet objectif." }
        let phrase = phrase(line)
        var parts = [phrase.kind == .ongoing ? "En continu" : nil, phrase.summary(today: today)].compactMap { $0 }
        if phrase.kind == .finish, phrase.due == nil { parts.append("Pas encore de date") }
        return parts.joined(separator: " · ")
    }
    private func row(_ index: Int) -> Binding<String> {
        Binding {
            let all = drafts.text(place).components(separatedBy: "\n")
            return all.indices.contains(index) ? all[index] : ""
        } set: { next in
            var all = drafts.text(place).components(separatedBy: "\n")
            guard all.indices.contains(index), all[index] != next else { return }
            all[index] = GoalList.isSeveral(next) ? GoalList.lines(next).joined(separator: "\n") : next
            drafts.set(all.joined(separator: "\n"), for: place)
        }
    }
    private func remove(_ index: Int) {
        var all = drafts.text(place).components(separatedBy: "\n")
        guard all.indices.contains(index) else { return }
        all.remove(at: index)
        var next: [Int: GoalSide] = [:]
        for (key, value) in sides where key != index { next[key > index ? key - 1 : key] = value }
        sides = next
        drafts.set(all.joined(separator: "\n"), for: place)
    }
    private func addList() {
        let all = drafts.text(place).components(separatedBy: "\n"), rows = Array(all.prefix(GoalList.most))
        var entries: [GoalsCenter.Entry] = []
        for (index, line) in rows.enumerated() where !line.trimmingCharacters(in: .whitespaces).isEmpty && !isKnown(line) {
            entries.append(GoalsCenter.Entry(title: line, phrase: phrase(line), side: side(at: index)))
        }
        let count = entries.count
        guard center.add(entries, under: parent) else { return }
        sides = [:]
        drafts.set(all.dropFirst(rows.count).joined(separator: "\n"), for: place)
        said = FrenchCount.count(count, "objectif ajouté.", "objectifs ajoutés."); added = nil
        onAdded()
    }
}

/// One sentence of a goal, written where it is read: « Fini quand … », « Pourquoi … ». Saved when the cursor leaves it.
struct GoalWords: View {
    let lead: String
    let placeholder: String
    /// As it is saved.
    let value: String
    let isActive: Bool
    let id: String
    let place: GoalDrafts.Place
    let drafts: GoalDrafts
    /// False: nothing was saved, and the text stays.
    let onSave: (String) -> Bool
    @State private var text: String
    /// What the person started from: a text they did not touch never writes over a newer one, from the phone.
    @State private var base: String
    @FocusState private var focused: Bool

    init(lead: String, placeholder: String, value: String, isActive: Bool, id: String, place: GoalDrafts.Place, drafts: GoalDrafts, onSave: @escaping (String) -> Bool) {
        self.lead = lead; self.placeholder = placeholder; self.value = value; self.isActive = isActive; self.id = id
        self.place = place; self.drafts = drafts; self.onSave = onSave
        let begun = drafts.text(place)
        _text = State(initialValue: begun.isEmpty ? value : begun); _base = State(initialValue: value)
    }

    var body: some View {
        let over = GoalText.over(text, Goal.sentenceLimit)
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(lead).homeText(14, HomeTheme.muted).fixedSize().accessibilityHidden(true)
            if isActive {
                VStack(alignment: .leading, spacing: 3) {
                    TextField("", text: $text, axis: .vertical).lineLimit(1...5).textFieldStyle(.plain).homeText(14, HomeTheme.body).focused($focused)
                        .overlay(alignment: .leading) {
                            if text.isEmpty { Text(placeholder).homeText(14, HomeTheme.faint).lineLimit(1).allowsHitTesting(false).accessibilityHidden(true) }
                        }
                        .onSubmit { save(); focused = false }
                        .accessibilityLabel("\(lead)…").accessibilityIdentifier(id)
                    if over > 0 { Text(GoalText.tooLong(over)).homeText(12, HomeTheme.error).accessibilityIdentifier("\(id)-too-long") }
                }
            } else {
                Text(value.isEmpty ? "–" : value).homeText(14, HomeTheme.body).fixedSize(horizontal: false, vertical: true).accessibilityLabel("\(lead) \(value)")
            }
        }
        .onChange(of: text) { next in
            if GoalList.isSeveral(next) { text = next.components(separatedBy: .newlines).filter { !$0.isEmpty }.joined(separator: " ") }
            else { drafts.set(next == base ? "" : next, for: place) }
        }
        .onChange(of: value) { next in
            if text == base { text = next }
            base = next
        }
        .onChange(of: focused) { if !$0 { save() } }
        .onDisappear(perform: save)
    }
    private func save() {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isActive, words != base, GoalText.over(words, Goal.sentenceLimit) == 0, onSave(words) else { return }
        base = words; text = words
        drafts.set("", for: place)
    }
}
#endif
