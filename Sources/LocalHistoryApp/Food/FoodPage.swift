#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// « Repas » of the new interface (T-portage C6): a sentence in, the figures of the day out. Everything is read on this Mac.
@MainActor struct FoodPage: View {
    @StateObject private var journal = FoodJournal()
    @ObservedObject private var training = TrainingStore.shared

    var body: some View {
        FoodPageContent(journal: journal, drafts: .shared, planned: { training.workout(weekday: $0) }).onAppearWhenShown { training.reload() }
    }
}

/// Values in, so renders and tests can show every state.
@MainActor struct FoodPageContent: View {
    @ObservedObject var journal: FoodJournal
    var now: Date?
    /// The workout of a weekday, from « Entraînement ».
    let planned: (_ weekday: Int) -> Workout?
    @State private var text: String
    /// The meal being said another way.
    @State private var rewriting: UUID?
    @State private var open: Set<UUID>
    @State private var cup: Date?
    @State private var removed: FoodMeal?
    @State private var targetsOpen = false
    @FocusState private var typing: Bool
    @Environment(\.goalongReduceMotion) private var reduceMotion

    /// How long « Annuler » stays.
    static let undoSeconds = 6.0

    /// The page is freed once left: the sentence begun waits here.
    private let drafts: TypedDrafts

    init(journal: FoodJournal, drafts: TypedDrafts? = nil, now: Date? = nil, text: String = "", open: Set<UUID> = [], planned: @escaping (_ weekday: Int) -> Workout? = { _ in nil }) {
        (self.journal, self.now, self.planned) = (journal, now, planned)
        self.drafts = drafts ?? TypedDrafts()
        _text = State(initialValue: text); _open = State(initialValue: open)
    }

    var body: some View {
        GeometryReader { area in
            ScrollView { content(width: area.size.width) }
        }
        .keepsTyping($text, as: "food-text", in: drafts, from: "")
        .keepsTyping($rewriting, as: "food-rewriting", in: drafts, from: nil)
        .background(HomeTheme.canvas)
        .accessibilityIdentifier("food-page")
        .sheet(isPresented: $targetsOpen) { FoodTargetsSheet(journal: journal) { targetsOpen = false }.goalongControls() }
    }

    private func content(width page: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Repas").homeText(26, .medium, tracking: -0.6, HomeTheme.ink).accessibilityAddTraits(.isHeader).frame(height: 34)
            if let problem = journal.problem {
                BlocageNoticeCard(notice: .init(id: "food-problem", text: problem, onClose: { journal.problem = nil }))
            }
            field
            // The day turns at midnight, even with the page open.
            TimelineView(.periodic(from: GoalongToday.now, by: 30)) { context in
                let now = now ?? GoalongToday.timeline(context.date), day = FoodDay(journal.document, now: now)
                VStack(alignment: .leading, spacing: 28) {
                    if let advice = FoodAdvice(day, targets: journal.document.targets, now: now, planned: planned), advice.id != journal.document.closedAdvice {
                        strip(advice).padding(.bottom, -8)
                    }
                    dayCard(day, columns: ScreenPageContent.stacks(page) ? 2 : 4)
                    meals(day)
                }
            }
        }
        .frame(width: ScreenPageContent.contentWidth(page), alignment: .leading).padding(.top, HomeLayout(width: page).top).padding(.bottom, 56).frame(maxWidth: .infinity)
    }

    // MARK: The sentence

    private var ready: Bool { FoodJournal.clean(text) != nil }

    private var field: some View {
        HStack(spacing: 10) {
            TextField("", text: $text)
                // 14 pt, not the 15 of the mock-up: AppKit gives a 15 pt field another height than its line.
                .textFieldStyle(.plain).homeText(14, .medium, tracking: -0.2, HomeTheme.ink).focused($typing).onSubmit(send)
                .overlay(alignment: .leading) {
                    if text.isEmpty { Text("Tu as mangé quoi ?").homeText(14, HomeTheme.faint).lineLimit(1).allowsHitTesting(false).accessibilityHidden(true) }
                }
                .onChange(of: text) { value in
                    if value.count > FoodJournal.longest { text = String(value.prefix(FoodJournal.longest)) }
                    if value.isEmpty { rewriting = nil }
                }
                .accessibilityLabel("Tu as mangé quoi ?").accessibilityIdentifier("food-text")
            if rewriting != nil {
                Button("Annuler") { text = ""; rewriting = nil }.buttonStyle(HomeLinkButtonStyle()).keyboardShortcut(.cancelAction).accessibilityIdentifier("food-rewrite-cancel")
            }
            Button(rewriting == nil ? "Ajouter" : "Remplacer", action: send).buttonStyle(HomeMainButtonStyle())
                .disabled(!ready).accessibilityIdentifier("food-add")
        }
        .padding(.vertical, 12).padding(.leading, 24).padding(.trailing, 12).homeCard(shadow: true)
        .overlay {
            if typing { RoundedRectangle(cornerRadius: HomeTheme.cardRadius, style: .continuous).strokeBorder(HomeTheme.ink, lineWidth: 1).allowsHitTesting(false) }
        }
        .contentShape(Rectangle()).onTapGesture { typing = true; FieldCursor.toTheEnd() }
        .accessibilityElement(children: .contain)
    }

    private func send() {
        guard ready else { return }
        let done = rewriting.map { journal.rewrite($0, text) } ?? journal.add(text, at: now ?? GoalongToday.now)
        // Not written: the words stay in the field.
        if done { text = ""; rewriting = nil }
        typing = true
    }

    private func strip(_ advice: FoodAdvice) -> some View {
        HStack(spacing: 14) {
            Text(advice.text).homeText(13, HomeTheme.ink).lineSpacing(3).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("food-advice")
            Spacer(minLength: 0)
            Button { journal.close(advice) } label: { HomeIcon(path: HomeIcons.close, size: 12, stroke: 2) }
                .buttonStyle(HomeIconButtonStyle()).help("Ne plus afficher ce conseil").accessibilityLabel("Ne plus afficher ce conseil").accessibilityIdentifier("food-advice-close")
        }
        .padding(.vertical, 12).padding(.leading, 24).padding(.trailing, 16).homeCard()
        .accessibilityElement(children: .contain)
    }

    // MARK: The day

    private func dayCard(_ day: FoodDay, columns: Int) -> some View {
        let targets = journal.document.targets, total = day.total
        // Four zeros say nothing: the figures come with the first meal, or with a chosen figure to reach.
        let counts = !day.lines.isEmpty || !targets.isEmpty
        return VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Text("Aujourd’hui").homeText(14, .semibold, HomeTheme.ink).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if !day.lines.isEmpty { Text(day.unknownCount == 0 ? "Estimations" : "Estimations, sans " + FrenchCount.count(day.unknownCount, "aliment non compté", "aliments non comptés"))
                    .homeText(12, HomeTheme.muted).lineLimit(1).help(FoodTable.source).accessibilityIdentifier("food-estimates") }
                Button(targets.isEmpty ? "Fixer un repère…" : "Mes repères…") { targetsOpen = true }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("food-targets")
            }
            .frame(height: 17)
            if counts {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 28, alignment: .topLeading), count: columns), alignment: .leading, spacing: 28) {
                    FoodFigure(name: "Énergie", unit: "kcal", value: total.energy, target: targets.energy)
                    FoodFigure(name: "Protéines", unit: "g", value: total.protein, target: targets.protein)
                    FoodFigure(name: "Glucides", unit: "g", value: total.carbs, target: targets.carbs)
                    FoodFigure(name: "Fibres", unit: "g", value: total.fiber, target: targets.fiber)
                }
            }
            VStack(spacing: 14) { HomeLine(); coffee(day) }.padding(.top, counts ? 20 : 0)
        }
        .padding(.vertical, 22).padding(.horizontal, 24).homeCard(shadow: true)
        .accessibilityElement(children: .contain).accessibilityIdentifier("food-day")
    }

    private func coffee(_ day: FoodDay) -> some View {
        let count = Text("\(day.coffees.count)").fontWeight(.medium).foregroundColor(HomeTheme.ink)
        let last = day.coffees.last.map { " · dernier à \(GoalongUIFormat.time($0))" + (day.lateCoffee ? ". Il peut raccourcir ta nuit." : "") } ?? ""
        return HStack(spacing: 12) {
            (day.coffees.isEmpty ? Text("Pas encore de café") : Text("Café ") + count + Text(last)).homeText(13, HomeTheme.muted).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("food-coffee")
            Spacer(minLength: 0)
            Button(cup == nil ? "+ Café" : "Annuler") {
                if let last = cup {
                    if journal.removeCoffee(last) { cup = nil }
                } else if let added = journal.addCoffee(at: now ?? GoalongToday.now) {
                    cup = added
                    DispatchQueue.main.asyncAfter(deadline: .now() + Self.undoSeconds) { if cup == added { cup = nil } }
                }
            }
            .buttonStyle(HomeSecondaryButtonStyle()).accessibilityLabel(cup == nil ? "Ajouter un café" : "Annuler le dernier café").accessibilityIdentifier("food-coffee-add")
        }
    }

    // MARK: The meals

    private func meals(_ day: FoodDay) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Ce que tu as mangé").homeText(14, .semibold, HomeTheme.ink).accessibilityAddTraits(.isHeader)
            if day.lines.isEmpty {
                // The example goes in the field: nothing is written before « Ajouter ».
                HStack(spacing: 6) {
                    Text("Écris-le en haut avec tes mots, par exemple :").homeText(13, HomeTheme.muted).accessibilityIdentifier("food-none")
                    Button("« \(Self.example) »") { if text.isEmpty { text = Self.example }; typing = true }.buttonStyle(HomeLinkButtonStyle())
                        .help("Mettre cet exemple dans le champ").accessibilityLabel("Essayer l’exemple : \(Self.example)").accessibilityIdentifier("food-example")
                }
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(day.lines.enumerated()), id: \.element.id) { index, line in
                        if index > 0 { HomeLine() }
                        FoodMealRow(line: line, index: index, isOpen: open.contains(line.id), isRewriting: rewriting == line.id,
                                    onOpen: { toggle(line.id) }, onRewrite: { rewrite(line.meal) }, onRemove: { remove(line.meal) })
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: HomeTheme.cardRadius, style: .continuous)).homeCard(shadow: true)
            }
            if let removed {
                HStack(spacing: 6) {
                    Text("Retiré : \(removed.text).").homeText(12, HomeTheme.muted).lineLimit(1)
                    Button("Annuler") { if journal.putBack(removed) { self.removed = nil } }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("food-put-back")
                }
            }
        }
    }

    static let example = "2 œufs, pain, café"

    private func toggle(_ id: UUID) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { if open.contains(id) { open.remove(id) } else { open.insert(id) } }
    }
    private func rewrite(_ meal: FoodMeal) { rewriting = meal.id; text = meal.text; typing = true; FieldCursor.toTheEnd() }
    private func remove(_ meal: FoodMeal) {
        guard journal.remove(meal.id) else { return }
        if rewriting == meal.id { text = ""; rewriting = nil }
        removed = meal
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.undoSeconds) { if removed == meal { removed = nil } }
    }
}

/// One figure of the day. The bar and « / 130 g » are there when the person chose a figure.
private struct FoodFigure: View {
    let name: String
    let unit: String
    let value: Double
    let target: Int?

    private var shown: String { GoalongUIFormat.number(value.rounded()) }
    private var goal: String? { target.map { GoalongUIFormat.number(Double($0)) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(name).homeText(12, HomeTheme.muted).frame(height: 15)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(shown).homeText(20, .semibold, tracking: -0.5, HomeTheme.ink).monospacedDigit()
                Text((goal.map { "/ \($0) " } ?? "") + unit).homeText(12, HomeTheme.muted).monospacedDigit()
            }
            .lineLimit(1).minimumScaleFactor(0.8).frame(height: 24).padding(.top, 4)
            if let target {
                HomeBar(fraction: value / Double(target), color: HomeTheme.health, height: 6).padding(.top, 10)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore).accessibilityLabel(name)
        .accessibilityValue(goal.map { "\(shown) sur \($0) \(unit)" } ?? "\(shown) \(unit)").accessibilityIdentifier("food-\(name)")
    }
}

/// The hour, the words, what they count for. A click shows the weights that were used.
private struct FoodMealRow: View {
    let line: FoodDay.Line
    let index: Int
    let isOpen: Bool
    let isRewriting: Bool
    let onOpen: () -> Void
    let onRewrite: () -> Void
    let onRemove: () -> Void

    private var reading: FoodReading { line.reading }
    static func figures(_ values: FoodValues) -> String {
        "\(GoalongUIFormat.number(values.energy.rounded())) kcal · \(GoalongUIFormat.number(values.protein.rounded())) g de protéines"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                Text(GoalongUIFormat.time(line.meal.at)).homeText(12, HomeTheme.muted).monospacedDigit().frame(width: 48, alignment: .leading)
                VStack(alignment: .leading, spacing: 2) {
                    Text(line.meal.text).homeText(13, HomeTheme.ink).fixedSize(horizontal: false, vertical: true)
                    if !reading.unknown.isEmpty { unknown }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !reading.items.isEmpty {
                    Button(action: onOpen) { Text(Self.figures(reading.total)).homeText(12, HomeTheme.muted).monospacedDigit().lineLimit(1).fixedSize() }
                        .buttonStyle(.plain).accessibilityHint(isOpen ? "Cache les poids comptés" : "Montre les poids comptés").accessibilityIdentifier("food-meal-figures-\(index)")
                }
                Button(action: onRemove) { HomeIcon(path: HomeIcons.close, size: 11, stroke: 2) }
                    .buttonStyle(HomeIconButtonStyle()).help("Retirer").accessibilityLabel("Retirer \(line.meal.text)").accessibilityIdentifier("food-meal-remove-\(index)")
            }
            .padding(.vertical, 14).padding(.leading, 24).padding(.trailing, 16)
            .contentShape(Rectangle()).onTapGesture { if !reading.items.isEmpty { onOpen() } }
            if isOpen, !reading.items.isEmpty { details }
        }
        .background(isRewriting ? HomeTheme.well : .clear)
        .accessibilityElement(children: .contain).accessibilityIdentifier("food-meal-\(index)")
    }

    private var unknown: some View {
        HStack(spacing: 4) {
            Text("Non compté : \(reading.unknown.joined(separator: ", ")).").homeText(12, HomeTheme.muted).lineLimit(2)
            Button(action: onRewrite) { Text("Dis-le autrement").homeText(12, .medium, HomeTheme.body).fixedSize() }
                .buttonStyle(.plain).disabled(isRewriting).help("Un poids marche toujours pour un aliment connu : « 150 g de riz ».").accessibilityIdentifier("food-meal-rewrite-\(index)")
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(reading.items.enumerated()), id: \.offset) { _, item in
                HStack(spacing: 14) {
                    Text(item.food.name).homeText(12, HomeTheme.body)
                    Text(item.weight + (item.isUsual ? ", poids habituel" : "")).homeText(12, HomeTheme.muted)
                    Spacer(minLength: 0)
                    Text(Self.figures(item.values)).homeText(12, HomeTheme.muted)
                }
                .monospacedDigit().lineLimit(1).accessibilityElement(children: .combine)
            }
            Text("\(FoodTable.source). Les poids habituels sont choisis par Goalong : écris le tien pour compter plus juste, comme « 150 g de riz ».")
                .homeText(12, HomeTheme.faint).lineSpacing(3).fixedSize(horizontal: false, vertical: true).padding(.top, 2)
        }
        .padding(.leading, 86).padding(.trailing, 56).padding(.bottom, 16).accessibilityElement(children: .contain).accessibilityIdentifier("food-meal-details-\(index)")
    }
}
#endif
