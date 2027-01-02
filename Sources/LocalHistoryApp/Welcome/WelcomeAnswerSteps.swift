#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// The questions about the person.
extension WelcomeView {
    // MARK: Name

    var helloStep: some View {
        VStack(alignment: .leading, spacing: 10) {
            WelcomeField(label: "Ton prénom", placeholder: "Ton prénom", text: Binding { flow.answers.firstName } set: { flow.answers.firstName = String($0.prefix(MemberProfile.nameLimit)) }, size: 17)
                .focused($focus, equals: .name).frame(maxWidth: 380)
                .accessibilityIdentifier("welcome-name")
            Text("Tes réponses restent sur ce Mac. Tu peux tout passer, et tout changer plus tard.").homeText(13, HomeTheme.muted)
            if !flow.isGuest {
                Button("Mettre en place depuis un fichier") { WelcomePeople.current.pickSetup() }.buttonStyle(HomeLinkButtonStyle())
                    .help("Le fichier JSON de tes réponses, fait sur ce Mac ou sur un autre").accessibilityIdentifier("welcome-from-file")
            }
        }
        .onAppearWhenShown { ask(.name) }
    }
    /// Once the field is in the window: asked in the same turn, SwiftUI drops it.
    private func ask(_ field: WelcomeFocus) { DispatchQueue.main.async { focus = field } }

    // MARK: Goals

    var goalsStep: some View {
        let rows = flow.answers.goals, open = openGoal ?? rows.last?.id
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(rows) { row in
                if let index = rows.firstIndex(where: { $0.id == row.id }) {
                    goalRow(row, binding(row), isOpen: row.id == open, isFirst: index == 0).id(row.id)
                    if index < rows.count - 1 { HomeLine().padding(.vertical, 6) }
                }
            }
            Button { newGoal() } label: {
                HStack(spacing: 6) { HomeIcon(path: HomeIcons.plus, size: 13, stroke: 2); Text("Un autre objectif") }
            }
            .buttonStyle(HomeLinkButtonStyle()).padding(.top, 14)
            .disabled(rows.contains { $0.title.isEmpty }).accessibilityIdentifier("welcome-goal-add").id(Self.goalsEnd)
            let older = flow.olderGoals
            if !older.isEmpty {
                Text("Déjà dans tes objectifs : \(older.prefix(4).map(\.title).joined(separator: ", "))\(older.count > 4 ? ", et \(older.count - 4) de plus" : ""). Je n’y touche pas.")
                    .homeText(13, HomeTheme.muted).lineSpacing(3).fixedSize(horizontal: false, vertical: true).padding(.top, 18)
            }
        }
        .onAppearWhenShown { if let id = rows.last?.id, rows.last?.title.isEmpty == true { ask(.goal(id)) } }
    }
    static let goalsEnd = "welcome-goals-end"
    private func binding(_ row: WelcomeGoal) -> Binding<WelcomeGoal> {
        Binding { flow.answers.goals.first { $0.id == row.id } ?? row } set: { next in
            if let index = flow.answers.goals.firstIndex(where: { $0.id == row.id }) { flow.answers.goals[index] = next }
        }
    }
    private func newGoal() {
        let id = flow.addGoal()
        openGoal = id; ask(.goal(id))
    }
    private func tooLong(_ letters: Int, _ then: String) -> some View {
        Text("Trop long de \(FrenchCount.count(letters, "lettre", "lettres")). \(then)").homeText(12, HomeTheme.error).fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("welcome-goal-too-long")
    }

    private func goalRow(_ row: WelcomeGoal, _ goal: Binding<WelcomeGoal>, isOpen: Bool, isFirst: Bool) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Text("Je veux").homeText(17, .medium, HomeTheme.muted).accessibilityHidden(true)
                WelcomeField(label: "Je veux", placeholder: isFirst ? "sortir mon projet" : "courir un semi-marathon", text: Binding { goal.wrappedValue.text } set: { flow.write($0, in: row.id) }, size: 17)
                    .focused($focus, equals: .goal(row.id))
                    .onSubmit { if !row.title.isEmpty { newGoal() } }
                    .accessibilityIdentifier("welcome-goal")
                if flow.answers.goals.count > 1 || !row.title.isEmpty {
                    Button { flow.removeGoal(row.id) } label: { HomeIcon(path: HomeIcons.close, size: 13, stroke: 2) }
                        .buttonStyle(HomeIconButtonStyle()).help("Enlever").accessibilityLabel("Enlever cet objectif")
                }
            }
            if row.excess > 0 { tooLong(row.excess, "Raccourcis-le : la suite peut aller dans « Pourquoi ».") }
            if !isOpen {
                if !row.title.isEmpty {
                    Button { openGoal = row.id } label: { Text(summary(row)).homeText(13, HomeTheme.muted).lineLimit(2).multilineTextAlignment(.leading) }
                        .buttonStyle(.plain).accessibilityHint("Changer la date et la raison")
                }
            } else if !row.title.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Pour quand ?").homeText(13, .medium, HomeTheme.ink)
                    whenRow(goal)
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Pourquoi ?").homeText(13, .medium, HomeTheme.ink)
                    WelcomeField(label: "Pourquoi", placeholder: "Avec tes mots", text: Binding { goal.wrappedValue.why ?? "" } set: { goal.wrappedValue.why = $0.isEmpty ? nil : $0 }, size: 14, grows: true)
                        .focused($focus, equals: .why(row.id))
                        .onSubmit { newGoal() }
                        .accessibilityIdentifier("welcome-goal-why")
                    if row.reasonExcess > 0 { tooLong(row.reasonExcess, "Garde l’essentiel.") }
                    WelcomeFlow(spacing: 7) {
                        ForEach(WelcomeModel.whys, id: \.self) { why in
                            WelcomeChip(title: why, isOn: WelcomeGoal.holds(row.why, why)) { goal.wrappedValue.why = WelcomeGoal.toggled(row.why, why) }
                        }
                    }
                }
            }
        }
        .padding(.vertical, 6)
    }
    private func whyRow(_ goal: Binding<WelcomeGoal>) -> some View {
        let row = goal.wrappedValue
        return     }
    private func summary(_ row: WelcomeGoal) -> String {
        let due = row.due(today: flow.today).map { "D’ici le \(GoalText.day($0, today: flow.today))" }
        return [due ?? "Sans date", row.reason.map { $0.prefix(1).lowercased() + $0.dropFirst() }].compactMap { $0 }.joined(separator: ", ")
    }

    private func whenRow(_ goal: Binding<WelcomeGoal>) -> some View {
        let row = goal.wrappedValue, read = row.when == nil ? row.due(today: flow.today) : nil
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                if [.weeks, .months, .years].contains(row.when) {
                    HStack(spacing: 0) {
                        Text("Dans").homeText(13, HomeTheme.muted).padding(.trailing, 8)
                        stepButton("−", "Moins", row.count > 1) { goal.wrappedValue.count -= 1 }
                        Text("\(row.count)").homeText(14, .semibold, HomeTheme.ink).monospacedDigit().frame(width: 30)
                        stepButton("+", "Plus", row.count < 60) { goal.wrappedValue.count += 1 }
                    }
                }
                if row.when == .date {
                    DatePicker("Date de l’objectif", selection: Binding {
                        (row.date.flatMap(HabitDay.init(key:)) ?? flow.today + 90).start()
                    } set: { goal.wrappedValue.date = HabitDay($0).key }, in: (flow.today + 1).start()..., displayedComponents: .date)
                        .labelsHidden().datePickerStyle(.compact).fixedSize()
                }
                GoalSegment(label: "Pour quand", values: [(WelcomeGoal.When?.some(.weeks), "Semaines"), (.months, "Mois"), (.years, "Années"), (.date, "Une date"), (.open, "Sans date")],
                            selected: row.when, id: "welcome-when") { choice in
                    goal.wrappedValue.when = choice
                    if choice == .date, row.date == nil { goal.wrappedValue.date = (row.due(today: flow.today) ?? flow.today + 90).key }
                }
            }
            if let read { Text("J’ai lu : d’ici le \(GoalText.day(read, today: flow.today)).").homeText(12, HomeTheme.muted) }
            else if row.when != .open, row.when != .date, let due = row.due(today: flow.today) {
                Text("D’ici le \(GoalText.day(due, today: flow.today)).").homeText(12, HomeTheme.muted)
            }
        }
    }
    private func stepButton(_ sign: String, _ name: String, _ isOn: Bool, _ action: @escaping () -> Void) -> some View {
        Button(sign, action: action).buttonStyle(HomeSecondaryButtonStyle()).disabled(!isOn).accessibilityLabel(name)
    }

    // MARK: Day and night

    var dayStep: some View {
        VStack(alignment: .leading, spacing: 30) {
            WelcomeStrip(title: "Je travaille", startName: "Début", endName: "Fin", origin: WelcomeStripScale.day, color: HomeTheme.lime, id: "welcome-day",
                         span: Binding { flow.answers.day } set: { flow.answers.day = $0 })
            VStack(alignment: .leading, spacing: 10) {
                Text("Ces jours-là").homeText(14, .medium, HomeTheme.ink)
                HStack(spacing: 7) {
                    ForEach(1...7, id: \.self) { day in
                        let isOn = flow.answers.workDays.contains(day)
                        Button { flow.toggleDay(day) } label: {
                            Text(Self.letters[day - 1]).homeText(13, .medium, isOn ? HomeTheme.onBrand : HomeTheme.muted).frame(width: 34, height: 34)
                                .background(Circle().fill(isOn ? HomeTheme.lime : HomeTheme.chip)).contentShape(Circle())
                        }
                        .buttonStyle(.plain).accessibilityLabel(Self.dayNames[day - 1]).accessibilityAddTraits(isOn ? .isSelected : [])
                        .accessibilityIdentifier("welcome-day-\(day)")
                    }
                }
            }
        }
    }
    static let letters = ["L", "M", "M", "J", "V", "S", "D"]
    static let dayNames = ["Lundi", "Mardi", "Mercredi", "Jeudi", "Vendredi", "Samedi", "Dimanche"]

    var sleepStep: some View {
        VStack(alignment: .leading, spacing: 32) {
            WelcomeStrip(title: "Avant un jour de travail", startName: "Coucher", endName: "Lever", origin: WelcomeStripScale.night, color: HomeTheme.health, id: "welcome-night-work",
                         span: Binding { flow.answers.workNight } set: { flow.answers.workNight = $0 })
            WelcomeStrip(title: "Avant un jour libre", startName: "Coucher", endName: "Lever", origin: WelcomeStripScale.night, color: HomeTheme.health, id: "welcome-night-free",
                         span: Binding { flow.answers.freeNight } set: { flow.answers.freeNight = $0 })
            if flow.answers.workNight.minutes < 7 * 60 {
                Text("Moins de 7 heures au lit avant le travail. Un adulte a besoin de 7 heures de sommeil ou plus.").homeText(13, HomeTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Distractions

    var blocksStep: some View {
        let mine = flow.answers.sites.filter { id in !WelcomeSite.catalog.contains { $0.id == id } }
        return VStack(alignment: .leading, spacing: 14) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 138), spacing: 8)], spacing: 8) {
                ForEach(WelcomeSite.catalog + mine.map(WelcomeSite.of)) { site in siteButton(site) }
            }
            HStack(spacing: 8) {
                WelcomeField(label: "Un autre site", placeholder: "Un autre site : lequipe.fr", text: Binding { flow.answers.otherSite ?? "" } set: { flow.answers.otherSite = $0.isEmpty ? nil : $0 }, size: 13).focused($focus, equals: .site)
                    .onSubmit(addSite).frame(maxWidth: 270).accessibilityIdentifier("welcome-site-field")
                Button("Ajouter", action: addSite).buttonStyle(HomeSecondaryButtonStyle(tall: true)).disabled(flow.typedSite.isEmpty)
            }
        }
    }
    private func addSite() { flow.takeSite() }
    private func siteButton(_ site: WelcomeSite) -> some View {
        let isOn = flow.answers.sites.contains(site.id)
        return Button { flow.toggleSite(site.id) } label: {
            HStack(spacing: 9) {
                WebsiteIconView(host: site.id, size: 22)
                Text(site.name).homeText(13, .medium, HomeTheme.ink).lineLimit(1)
                Spacer(minLength: 0)
                if isOn { HomeIcon(path: HomeIcons.check, size: 13, stroke: 2.4).foregroundStyle(HomeTheme.ink) }
            }
            .padding(.horizontal, 11).frame(height: 44)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(isOn ? HomeTheme.lime.opacity(0.28) : HomeTheme.card))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(isOn ? HomeTheme.ink : HomeTheme.border, lineWidth: isOn ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(site.name).accessibilityAddTraits(isOn ? .isSelected : []).accessibilityIdentifier("welcome-site-\(site.id)")
    }

    // MARK: Rules

    var rulesStep: some View {
        VStack(alignment: .leading, spacing: 0) {
            if flow.answers.sites.isEmpty {
                HStack(spacing: 10) {
                    Text("Tu n’as choisi aucun site. Il reste une règle pour le soir.").homeText(13, HomeTheme.muted)
                    Button("Choisir des sites") { flow.open(.blocks) }.buttonStyle(HomeLinkButtonStyle())
                }
                .padding(.bottom, 14)
            }
            HomeLine()
            ForEach(flow.proposals) { proposal in
                ruleRow(proposal)
                HomeLine()
            }
            if let before = keptRules { Text(before).homeText(13, HomeTheme.muted).padding(.top, 16) }
        }
    }
    /// The rules already there: said, never touched.
    private var keptRules: String? {
        guard !flow.isGuest else { return nil }
        let mine = flow.isReview || !flow.facts.rules.isEmpty ? profile.listID : nil
        let count = (BlockingRuntime.shared.controller?.lists ?? []).filter { $0.id != mine && !$0.program.ranges.isEmpty }.count
        guard count > 0 else { return nil }
        return count == 1 ? "Ta liste d’avant garde ses règles. Je n’y touche pas." : "Tes \(count) listes d’avant gardent leurs règles. Je n’y touche pas."
    }

    private func ruleRow(_ proposal: WelcomeProposal) -> some View {
        let state = flow.state(proposal)
        return HStack(alignment: .center, spacing: 20) {
            VStack(alignment: .leading, spacing: 4) {
                Text(proposal.rule.title).homeText(15, .medium, HomeTheme.ink)
                Text(detail(proposal)).homeText(13, HomeTheme.muted).lineSpacing(2)
                ForEach(WelcomeText.hours(proposal.hours), id: \.self) { Text($0).homeText(13, HomeTheme.body).monospacedDigit() }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            switch state {
            case .offered:
                Button(flow.isGuest ? "Je la veux" : "Ajouter la règle") { flow.add(proposal) }.buttonStyle(HomeMainButtonStyle(small: true)).accessibilityIdentifier("welcome-rule-\(proposal.rule.rawValue)")
            case .changed:
                Button("Mettre à jour") { flow.add(proposal) }.buttonStyle(HomeMainButtonStyle(small: true)).accessibilityIdentifier("welcome-rule-\(proposal.rule.rawValue)")
                Button("Enlever") { flow.remove(proposal.rule) }.buttonStyle(HomeLinkButtonStyle())
            case .added:
                HStack(spacing: 8) {
                    HomeTick(done: true)
                    Text(flow.isGuest ? "Choisie" : "Ajoutée").homeText(13, HomeTheme.muted)
                    Button("Annuler") { flow.remove(proposal.rule) }.buttonStyle(HomeLinkButtonStyle()).accessibilityLabel("Annuler : \(proposal.rule.title)")
                }
                .accessibilityIdentifier("welcome-rule-\(proposal.rule.rawValue)-added")
            }
        }
        .padding(.vertical, 16)
    }
    private func detail(_ proposal: WelcomeProposal) -> String {
        switch proposal.rule {
        case .work: return "\(WelcomeSite.names(proposal.sites)) ne s’ouvrent pas."
        case .evening: return "Les mêmes sites, d’une heure avant de dormir jusqu’au réveil."
        case .red: return "Il rougit petit à petit, dès 1 h 30 avant de dormir."
        }
    }
}

// MARK: - Parts

struct WelcomeField: View {
    let label: String
    let placeholder: String
    @Binding var text: String
    var size: CGFloat = 15
    /// Up to four lines, for a sentence.
    var grows = false
    var body: some View {
        // The example is drawn apart: in the field it takes the colour of an answer.
        Group { if grows { TextField("", text: $text, axis: .vertical).lineLimit(1...4) } else { TextField("", text: $text) } }
            .textFieldStyle(.plain)
            .homeText(size, .medium, HomeTheme.ink)
            .overlay(alignment: .leading) {
                if text.isEmpty { Text(placeholder).homeText(size, HomeTheme.faint).lineLimit(1).allowsHitTesting(false).accessibilityHidden(true) }
            }
            .padding(.horizontal, 12).padding(.vertical, grows ? 8 : 0).frame(minHeight: max(34, size * 2.35), maxHeight: grows ? nil : max(34, size * 2.35))
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(HomeTheme.card))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(HomeTheme.lineStrong, lineWidth: 1))
            .accessibilityLabel(label)
    }
}

struct WelcomeChip: View {
    let title: String
    let isOn: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).homeText(13, .medium, isOn ? HomeTheme.onInk : HomeTheme.body).lineLimit(1).fixedSize()
                .padding(.horizontal, 12).frame(height: 30)
                .background(Capsule().fill(isOn ? HomeTheme.ink : HomeTheme.chip)).contentShape(Capsule())
        }
        .buttonStyle(.plain).accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Chips on as many lines as needed.
struct WelcomeFlow: Layout {
    var spacing: CGFloat = 8
    private func place(_ width: CGFloat, _ subviews: Subviews) -> (size: CGSize, points: [CGPoint]) {
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0, points: [CGPoint] = []
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += line + spacing; line = 0 }
            points.append(CGPoint(x: x, y: y))
            x += size.width + spacing; line = max(line, size.height); widest = max(widest, x - spacing)
        }
        return (CGSize(width: widest, height: y + line), points)
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { place(proposal.width ?? .infinity, subviews).size }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, point) in zip(subviews, place(bounds.width, subviews).points) { view.place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), proposal: .unspecified) }
    }
}
#endif                whyRow(goal)
            }
        }
        .padding(.vertical, 6)
    }
    private func summary(_ row: WelcomeGoal) -> String {
        let due = row.due(today: flow.today).map { "D’ici le \(GoalText.day($0, today: flow.today))" }
        return [due ?? "Sans date", row.reason.map { $0.prefix(1).lowercased() + $0.dropFirst() }].compactMap { $0 }.joined(separator: ", ")
    }

    private func whenRow(_ goal: Binding<WelcomeGoal>) -> some View {
        let row = goal.wrappedValue, read = row.when == nil ? row.due(today: flow.today) : nil
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                if [.weeks, .months, .years].contains(row.when) {
                    HStack(spacing: 0) {
                        Text("Dans").homeText(13, HomeTheme.muted).padding(.trailing, 8)
                        stepButton("−", "Moins", row.count > 1) { goal.wrappedValue.count -= 1 }
                        Text("\(row.count)").homeText(14, .semibold, HomeTheme.ink).monospacedDigit().frame(width: 30)
                        stepButton("+", "Plus", row.count < 60) { goal.wrappedValue.count += 1 }
                    }
                }
                if row.when == .date {
                    DatePicker("Date de l’objectif", selection: Binding {
                        (row.date.flatMap(HabitDay.init(key:)) ?? flow.today + 90).start()
                    } set: { goal.wrappedValue.date = HabitDay($0).key }, in: (flow.today + 1).start()..., displayedComponents: .date)
                        .labelsHidden().datePickerStyle(.compact).fixedSize()
                }
                GoalSegment(label: "Pour quand", values: [(WelcomeGoal.When?.some(.weeks), "Semaines"), (.months, "Mois"), (.years, "Années"), (.date, "Une date"), (.open, "Sans date")],
                            selected: row.when, id: "welcome-when") { choice in
                    goal.wrappedValue.when = choice
                    if choice == .date, row.date == nil { goal.wrappedValue.date = (row.due(today: flow.today) ?? flow.today + 90).key }
                }
            }
            if let read { Text("J’ai lu : d’ici le \(GoalText.day(read, today: flow.today)).").homeText(12, HomeTheme.muted) }
            else if row.when != .open, row.when != .date, let due = row.due(today: flow.today) {
                Text("D’ici le \(GoalText.day(due, today: flow.today)).").homeText(12, HomeTheme.muted)
            }
        }
    }
    private func stepButton(_ sign: String, _ name: String, _ isOn: Bool, _ action: @escaping () -> Void) -> some View {
        Button(sign, action: action).buttonStyle(HomeSecondaryButtonStyle()).disabled(!isOn).accessibilityLabel(name)
    }

    // MARK: Day and night

    var dayStep: some View {
        VStack(alignment: .leading, spacing: 30) {
            WelcomeStrip(title: "Je travaille", startName: "Début", endName: "Fin", origin: WelcomeStripScale.day, color: HomeTheme.lime, id: "welcome-day",
                         span: Binding { flow.answers.day } set: { flow.answers.day = $0 })
            VStack(alignment: .leading, spacing: 10) {
                Text("Ces jours-là").homeText(14, .medium, HomeTheme.ink)
                HStack(spacing: 7) {
                    ForEach(1...7, id: \.self) { day in
                        let isOn = flow.answers.workDays.contains(day)
                        Button { flow.toggleDay(day) } label: {
                            Text(Self.letters[day - 1]).homeText(13, .medium, isOn ? HomeTheme.onBrand : HomeTheme.muted).frame(width: 34, height: 34)
                                .background(Circle().fill(isOn ? HomeTheme.lime : HomeTheme.chip)).contentShape(Circle())
                        }
                        .buttonStyle(.plain).accessibilityLabel(Self.dayNames[day - 1]).accessibilityAddTraits(isOn ? .isSelected : [])
                        .accessibilityIdentifier("welcome-day-\(day)")
                    }
                }
            }
        }
    }
    static let letters = ["L", "M", "M", "J", "V", "S", "D"]
    static let dayNames = ["Lundi", "Mardi", "Mercredi", "Jeudi", "Vendredi", "Samedi", "Dimanche"]

    var sleepStep: some View {
        VStack(alignment: .leading, spacing: 32) {
            WelcomeStrip(title: "Avant un jour de travail", startName: "Coucher", endName: "Lever", origin: WelcomeStripScale.night, color: HomeTheme.health, id: "welcome-night-work",
                         span: Binding { flow.answers.workNight } set: { flow.answers.workNight = $0 })
            WelcomeStrip(title: "Avant un jour libre", startName: "Coucher", endName: "Lever", origin: WelcomeStripScale.night, color: HomeTheme.health, id: "welcome-night-free",
                         span: Binding { flow.answers.freeNight } set: { flow.answers.freeNight = $0 })
            if flow.answers.workNight.minutes < 7 * 60 {
                Text("Moins de 7 heures au lit avant le travail. Un adulte a besoin de 7 heures de sommeil ou plus.").homeText(13, HomeTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Distractions

    var blocksStep: some View {
        let mine = flow.answers.sites.filter { id in !WelcomeSite.catalog.contains { $0.id == id } }
        return VStack(alignment: .leading, spacing: 14) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 138), spacing: 8)], spacing: 8) {
                ForEach(WelcomeSite.catalog + mine.map(WelcomeSite.of)) { site in siteButton(site) }
            }
            HStack(spacing: 8) {
                WelcomeField(label: "Un autre site", placeholder: "Un autre site : lequipe.fr", text: Binding { flow.answers.otherSite ?? "" } set: { flow.answers.otherSite = $0.isEmpty ? nil : $0 }, size: 13).focused($focus, equals: .site)
                    .onSubmit(addSite).frame(maxWidth: 270).accessibilityIdentifier("welcome-site-field")
                Button("Ajouter", action: addSite).buttonStyle(HomeSecondaryButtonStyle(tall: true)).disabled(flow.typedSite.isEmpty)
            }
        }
    }
    private func addSite() { flow.takeSite() }
    private func siteButton(_ site: WelcomeSite) -> some View {
        let isOn = flow.answers.sites.contains(site.id)
        return Button { flow.toggleSite(site.id) } label: {
            HStack(spacing: 9) {
                WebsiteIconView(host: site.id, size: 22)
                Text(site.name).homeText(13, .medium, HomeTheme.ink).lineLimit(1)
                Spacer(minLength: 0)
                if isOn { HomeIcon(path: HomeIcons.check, size: 13, stroke: 2.4).foregroundStyle(HomeTheme.ink) }
            }
            .padding(.horizontal, 11).frame(height: 44)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(isOn ? HomeTheme.lime.opacity(0.28) : HomeTheme.card))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(isOn ? HomeTheme.ink : HomeTheme.border, lineWidth: isOn ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(site.name).accessibilityAddTraits(isOn ? .isSelected : []).accessibilityIdentifier("welcome-site-\(site.id)")
    }

    // MARK: Rules

    var rulesStep: some View {
        VStack(alignment: .leading, spacing: 0) {
            if flow.answers.sites.isEmpty {
                HStack(spacing: 10) {
                    Text("Tu n’as choisi aucun site. Il reste une règle pour le soir.").homeText(13, HomeTheme.muted)
                    Button("Choisir des sites") { flow.open(.blocks) }.buttonStyle(HomeLinkButtonStyle())
                }
                .padding(.bottom, 14)
            }
            HomeLine()
            ForEach(flow.proposals) { proposal in
                ruleRow(proposal)
                HomeLine()
            }
            if let before = keptRules { Text(before).homeText(13, HomeTheme.muted).padding(.top, 16) }
        }
    }
    /// The rules already there: said, never touched.
    private var keptRules: String? {
        guard !flow.isGuest else { return nil }
        let mine = flow.isReview || !flow.facts.rules.isEmpty ? profile.listID : nil
        let count = (BlockingRuntime.shared.controller?.lists ?? []).filter { $0.id != mine && !$0.program.ranges.isEmpty }.count
        guard count > 0 else { return nil }
        return count == 1 ? "Ta liste d’avant garde ses règles. Je n’y touche pas." : "Tes \(count) listes d’avant gardent leurs règles. Je n’y touche pas."
    }

    private func ruleRow(_ proposal: WelcomeProposal) -> some View {
        let state = flow.state(proposal)
        return HStack(alignment: .center, spacing: 20) {
            VStack(alignment: .leading, spacing: 4) {
                Text(proposal.rule.title).homeText(15, .medium, HomeTheme.ink)
                Text(detail(proposal)).homeText(13, HomeTheme.muted).lineSpacing(2)
                ForEach(WelcomeText.hours(proposal.hours), id: \.self) { Text($0).homeText(13, HomeTheme.body).monospacedDigit() }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            switch state {
            case .offered:
                Button(flow.isGuest ? "Je la veux" : "Ajouter la règle") { flow.add(proposal) }.buttonStyle(HomeMainButtonStyle(small: true)).accessibilityIdentifier("welcome-rule-\(proposal.rule.rawValue)")
            case .changed:
                Button("Mettre à jour") { flow.add(proposal) }.buttonStyle(HomeMainButtonStyle(small: true)).accessibilityIdentifier("welcome-rule-\(proposal.rule.rawValue)")
                Button("Enlever") { flow.remove(proposal.rule) }.buttonStyle(HomeLinkButtonStyle())
            case .added:
                HStack(spacing: 8) {
                    HomeTick(done: true)
                    Text(flow.isGuest ? "Choisie" : "Ajoutée").homeText(13, HomeTheme.muted)
                    Button("Annuler") { flow.remove(proposal.rule) }.buttonStyle(HomeLinkButtonStyle()).accessibilityLabel("Annuler : \(proposal.rule.title)")
                }
                .accessibilityIdentifier("welcome-rule-\(proposal.rule.rawValue)-added")
            }
        }
        .padding(.vertical, 16)
    }
    private func detail(_ proposal: WelcomeProposal) -> String {
        switch proposal.rule {
        case .work: return "\(WelcomeSite.names(proposal.sites)) ne s’ouvrent pas."
        case .evening: return "Les mêmes sites, d’une heure avant de dormir jusqu’au réveil."
        case .red: return "Il rougit petit à petit, dès 1 h 30 avant de dormir."
        }
    }
}

// MARK: - Parts

struct WelcomeField: View {
    let label: String
    let placeholder: String
    @Binding var text: String
    var size: CGFloat = 15
    /// Up to four lines, for a sentence.
    var grows = false
    var body: some View {
        // The example is drawn apart: in the field it takes the colour of an answer.
        Group { if grows { TextField("", text: $text, axis: .vertical).lineLimit(1...4) } else { TextField("", text: $text) } }
            .textFieldStyle(.plain)
            .homeText(size, .medium, HomeTheme.ink)
            .overlay(alignment: .leading) {
                if text.isEmpty { Text(placeholder).homeText(size, HomeTheme.faint).lineLimit(1).allowsHitTesting(false).accessibilityHidden(true) }
            }
            .padding(.horizontal, 12).padding(.vertical, grows ? 8 : 0).frame(minHeight: max(34, size * 2.35), maxHeight: grows ? nil : max(34, size * 2.35))
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(HomeTheme.card))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(HomeTheme.lineStrong, lineWidth: 1))
            .accessibilityLabel(label)
    }
}

struct WelcomeChip: View {
    let title: String
    let isOn: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).homeText(13, .medium, isOn ? HomeTheme.onInk : HomeTheme.body).lineLimit(1).fixedSize()
                .padding(.horizontal, 12).frame(height: 30)
                .background(Capsule().fill(isOn ? HomeTheme.ink : HomeTheme.chip)).contentShape(Capsule())
        }
        .buttonStyle(.plain).accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Chips on as many lines as needed.
struct WelcomeFlow: Layout {
    var spacing: CGFloat = 8
    private func place(_ width: CGFloat, _ subviews: Subviews) -> (size: CGSize, points: [CGPoint]) {
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0, points: [CGPoint] = []
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += line + spacing; line = 0 }
            points.append(CGPoint(x: x, y: y))
            x += size.width + spacing; line = max(line, size.height); widest = max(widest, x - spacing)
        }
        return (CGSize(width: widest, height: y + line), points)
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { place(proposal.width ?? .infinity, subviews).size }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, point) in zip(subviews, place(bounds.width, subviews).points) { view.place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), proposal: .unspecified) }
    }
}
#endif
