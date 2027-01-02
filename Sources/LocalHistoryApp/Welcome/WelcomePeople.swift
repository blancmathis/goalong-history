#if os(macOS)
import AppKit
import SwiftUI

// MARK: - The file

typealias WelcomeGoalKind = Goal.Kind
typealias WelcomeGoalMeasure = Goal.Measure

/// Every answer of one person, as it goes out in the JSON. Nil is written `null`: never answered.
struct WelcomeReply: Codable, Equatable {
    /// Version 1 of the file had only the title, the reason and the date.
    struct Goal: Codable, Equatable {
        struct Action: Codable, Equatable {
            var title: String
            /// The day it was done.
            var done: String?
            func encode(to encoder: Encoder) throws {
                var all = encoder.container(keyedBy: CodingKeys.self)
                try all.encode(title, forKey: .title); try all.encode(done, forKey: .done)
            }
        }
        enum CodingKeys: String, CodingKey { case title, why, due, doneWhen, side, kind, measure, subgoals, actions }
        var title: String
        var why: String?
        /// « 2027-06-30 ».
        var due: String?
        /// « Fini quand », or « Ça va bien quand » for one without an end.
        var doneWhen: String?
        /// `time`, or `health`. A goal under another has the side of the first one.
        var side: GoalSide?
        /// `finish`, or `ongoing`. Nil: the file did not say.
        var kind: WelcomeGoalKind?
        var measure: WelcomeGoalMeasure?
        var subgoals: [Goal] = []
        var actions: [Action] = []
        func encode(to encoder: Encoder) throws {
            var all = encoder.container(keyedBy: CodingKeys.self)
            try all.encode(title, forKey: .title); try all.encode(why, forKey: .why); try all.encode(due, forKey: .due)
            try all.encode(doneWhen, forKey: .doneWhen); try all.encode(side, forKey: .side); try all.encode(kind, forKey: .kind)
            try all.encode(measure, forKey: .measure); try all.encode(subgoals, forKey: .subgoals); try all.encode(actions, forKey: .actions)
        }
    }
    static let dayNames = ["lundi", "mardi", "mercredi", "jeudi", "vendredi", "samedi", "dimanche"]
    struct Hours: Codable, Equatable { var start: String; var end: String }
    struct Night: Codable, Equatable { var bed: String; var wake: String }
    struct Site: Codable, Equatable { var name: String; var site: String }
    struct Times: Codable, Equatable { var days: [String]; var start: String; var end: String }
    /// `rule`: the name Goalong knows it by, to put it in place from the file later.
    struct Rule: Codable, Equatable { var rule: String; var title: String; var times: [Times] }

    var firstName: String?
    var goals: [Goal] = []
    var workDays: [String]?
    var workHours: Hours?
    var sleepBeforeWork: Night?
    var sleepBeforeFreeDay: Night?
    var distractions: [Site] = []
    /// The rules wanted, or already added for the person of this Mac.
    var rules: [Rule] = []

    init() {}
    init(_ profile: MemberProfile, goals: GoalBook, rules: [WelcomeRule: [WelcomeHours]]) {
        let days = { (days: [Int]) in days.sorted().map { Self.dayNames[$0 - 1] } }
        firstName = profile.firstName.isEmpty ? nil : profile.firstName
        self.goals = Self.goals(goals)
        workDays = profile.workDays.map(days)
        workHours = profile.day.map { .init(start: Self.hour($0.start), end: Self.hour($0.end)) }
        sleepBeforeWork = profile.workNight.map { .init(bed: Self.hour($0.start), wake: Self.hour($0.end)) }
        sleepBeforeFreeDay = profile.freeNight.map { .init(bed: Self.hour($0.start), wake: Self.hour($0.end)) }
        distractions = (profile.chosen ?? profile.sites).map { .init(name: WelcomeSite.of($0).name, site: $0) }
        self.rules = WelcomeRule.allCases.compactMap { rule in
            rules[rule].map { .init(rule: rule.rawValue, title: rule.title, times: $0.map { .init(days: days(Array($0.days)), start: Self.hour($0.start), end: Self.hour($0.end)) }) }
        }
    }
    /// The active goals with all that was written in them, each under its own.
    private static func goals(_ book: GoalBook) -> [Goal] {
        let active = book.goals.filter { $0.status == .active }, ids = Set(active.map(\.id))
        func under(_ parent: UUID?, _ side: GoalSide?) -> [Goal] {
            active.filter { goal in parent == nil ? goal.parentID.map(ids.contains) != true : goal.parentID == parent }.map { goal in
                let side = side ?? goal.side
                return Goal(title: goal.title, why: goal.why, due: goal.due?.key, doneWhen: goal.doneWhen.isEmpty ? nil : goal.doneWhen, side: side, kind: goal.kind,
                            measure: goal.measure, subgoals: under(goal.id, side),
                            actions: book.actions.filter { $0.goalID == goal.id }.map { .init(title: $0.title, done: $0.done?.key) })
            }
        }
        return under(nil, nil)
    }
    /// Always « 09:00 », whatever the Mac shows.
    static func hour(_ minute: Int) -> String { String(format: "%02d:%02d", minute / 60, minute % 60) }

    func encode(to encoder: Encoder) throws {
        var all = encoder.container(keyedBy: CodingKeys.self)
        try all.encode(firstName, forKey: .firstName); try all.encode(goals, forKey: .goals)
        try all.encode(workDays, forKey: .workDays); try all.encode(workHours, forKey: .workHours)
        try all.encode(sleepBeforeWork, forKey: .sleepBeforeWork); try all.encode(sleepBeforeFreeDay, forKey: .sleepBeforeFreeDay)
        try all.encode(distractions, forKey: .distractions); try all.encode(rules, forKey: .rules)
    }
}

extension WelcomeReply.Goal {
    /// What version 1 did not have is simply missing.
    init(from decoder: Decoder) throws {
        let all = try decoder.container(keyedBy: CodingKeys.self)
        title = try all.decode(String.self, forKey: .title)
        why = try all.decodeIfPresent(String.self, forKey: .why)
        due = try all.decodeIfPresent(String.self, forKey: .due)
        doneWhen = try all.decodeIfPresent(String.self, forKey: .doneWhen)
        side = try all.decodeIfPresent(GoalSide.self, forKey: .side)
        kind = try all.decodeIfPresent(WelcomeGoalKind.self, forKey: .kind)
        measure = try all.decodeIfPresent(WelcomeGoalMeasure.self, forKey: .measure)
        subgoals = try all.decodeIfPresent([WelcomeReply.Goal].self, forKey: .subgoals) ?? []
        actions = try all.decodeIfPresent([Action].self, forKey: .actions) ?? []
    }
}

/// The file of one person or of several: always a list, so four files are read like one.
struct WelcomeExport: Codable, Equatable {
    static let name = "goalong-onboarding"
    /// 2: everything written in a goal. Version 1 is still read (`WelcomeFile`).
    static let current = 2
    var format = Self.name
    var version = Self.current
    var exportedAt: String
    var people: [WelcomeReply]

    init(_ people: [WelcomeReply], now: Date = Date()) { self.people = people; exportedAt = ISO8601DateFormatter().string(from: now) }
    var text: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
    /// « goalong-alex.json », or « goalong-4-personnes.json ».
    var fileName: String {
        guard people.count == 1 else { return "goalong-\(people.count)-personnes.json" }
        let name = (people[0].firstName ?? "").folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "fr_FR"))
            .map { $0.isASCII && ($0.isLetter || $0.isNumber) ? String($0) : "-" }.joined().trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return "goalong-\(name.isEmpty ? "reponses" : name).json"
    }
}

// MARK: - The others

struct WelcomePerson: Codable, Equatable, Identifiable {
    var id = UUID()
    var isDone = false
    var reply = WelcomeReply()
}
struct WelcomePeopleBook: PageBook {
    static let current = 1
    var version = 1
    var people: [WelcomePerson] = []
    var isValid: Bool { people.count <= 200 }
}

/// Several people answer on one Mac: each has their own folder in `Profile/people/`. Nothing of theirs reaches the
/// profile, the goals or the rules of the person of this Mac.
@MainActor final class WelcomePeople: ObservableObject {
    /// The one answering now.
    struct Seat: Identifiable {
        let id: UUID
        let wasDone: Bool
        let center: ProfileCenter
        let goals: GoalsCenter
    }
    static let shared = WelcomePeople(root: PageFileStore<WelcomePeopleBook>.standard(folder: "Profile", name: "people").directory)
    static var current: WelcomePeople {
        #if DEBUG
        if let gallery { return gallery }
        #endif
        return shared
    }
    #if DEBUG
    static var gallery: WelcomePeople?
    #endif

    @Published private(set) var people: [WelcomePerson] = []
    @Published private(set) var seat: Seat?
    @Published private(set) var notice: String?
    /// « Les réponses de chacun », over whatever page is shown.
    @Published var sheet: Sheet?
    struct Sheet: Identifiable {
        let id = UUID()
        var file: WelcomeExport?
        /// « Mettre en place depuis un fichier », instead of the list.
        var setup: WelcomeSetupModel?
    }
    /// Set by the questions on screen: what is typed there is kept before someone else takes the seat.
    var beforeLeaving: (() -> Void)?
    /// The same, and the questions stay on screen.
    var keepTyped: (() -> Void)?
    /// The questions on screen start again from what is written: a file was put in place under them.
    @Published private(set) var round = 0
    private let root: URL
    private let store: PageFileStore<WelcomePeopleBook>
    private var isReadOnly = false

    init(root: URL) {
        self.root = root
        store = .init(directory: root, name: "people")
        do { people = try store.load().book.people } catch { isReadOnly = true; notice = Self.unreadable }
    }

    private func folder(_ id: UUID) -> URL { root.appendingPathComponent("people", isDirectory: true).appendingPathComponent(id.uuidString, isDirectory: true) }

    /// Nil: someone new. The questions are on screen after it when `seat` is set.
    func answer(_ id: UUID?) {
        beforeLeaving?(); release(); sheet = nil
        if let id { resume(id) } else { start() }
    }
    /// The questions are no longer on screen.
    func release() { beforeLeaving = nil; keepTyped = nil }

    // MARK: From a file

    /// The menu « Fichier », Réglages, the first screen: a file is chosen, then what it changes is shown. Always for the person of this Mac.
    func pickSetup() { WelcomeSetupPanel.pick { [weak self] in self?.setUp($0) } }
    func setUp(_ url: URL) {
        keepTyped?()
        let setup = WelcomeSetupModel(center: .current, goals: { .current }, rules: .live)
        setup.onPlaced = { [weak self, weak setup] in if let setup { self?.placed(setup.center) } }
        sheet = .init(setup: setup)
        setup.read(url)
    }
    /// The questions of the person of this Mac still held the former answers: they go on at the accesses.
    private func placed(_ center: ProfileCenter) {
        guard seat == nil, beforeLeaving != nil else { return center.clearDraft() }
        release()
        center.start(at: .calendar); round += 1
    }
    /// macOS asks the person itself: the questions open there.
    func goToAccesses() {
        if seat != nil { beforeLeaving?(); leave() }
        release(); sheet = nil
        ProfileCenter.current.start(at: .calendar); round += 1
    }

    /// The answers of the one at the keyboard, ready to share.
    func share() {
        guard let seat else { return sheet = .init() }
        record(isDone: true)
        sheet = .init(file: people.first { $0.id == seat.id }.map { WelcomeExport([$0.reply]) })
    }

    func start() {
        leave()
        let person = WelcomePerson()
        guard change({ $0.append(person) }) else { return }
        sit(person)
    }
    func resume(_ id: UUID) {
        leave()
        if let person = people.first(where: { $0.id == id }) { sit(person) }
    }
    private func sit(_ person: WelcomePerson) {
        let folder = folder(person.id)
        seat = Seat(id: person.id, wasDone: person.isDone, center: ProfileCenter(profiles: .init(directory: folder, name: "profile"), drafts: .init(directory: folder, name: "welcome")),
                    goals: GoalsCenter(store: .init(directory: folder, name: "goals")))
    }
    /// After each question: the list, and the file, follow what is written.
    func record(isDone: Bool = false) {
        guard let seat, seat.center.isLoaded else { return }
        let reply = WelcomeReply(seat.center.profile, goals: seat.goals.book, rules: Self.rules(seat.center.profile))
        change { people in
            guard let index = people.firstIndex(where: { $0.id == seat.id }) else { return }
            people[index].reply = reply
            if isDone { people[index].isDone = true }
        }
    }
    /// Someone who answered nothing leaves no line behind.
    func leave(isDone: Bool = false) {
        guard let seat else { return }
        record(isDone: isDone)
        seat.center.flush()
        self.seat = nil
        if people.first(where: { $0.id == seat.id })?.reply == WelcomeReply(), seat.center.draft.answers == WelcomeAnswers.empty(like: seat.center.draft.answers) { remove(seat.id) }
    }
    func remove(_ id: UUID) {
        guard seat?.id != id, change({ $0.removeAll { $0.id == id } }) else { return }
        try? FileManager.default.removeItem(at: folder(id))
    }

    @discardableResult private func change(_ edit: (inout [WelcomePerson]) -> Void) -> Bool {
        var next = people
        edit(&next)
        guard next != people else { return true }
        guard !isReadOnly else { notice = Self.unreadable; return false }
        do { try store.save(.init(people: next)) } catch { notice = ProfileCenter.unsaved; return false }
        people = next; notice = nil
        return true
    }
    static let unreadable = "Les réponses des autres personnes sont illisibles. Goalong les a gardées sans y toucher."

    // MARK: Their rules

    /// Only wanted: nothing is blocked on this Mac.
    static func rules(_ profile: MemberProfile) -> [WelcomeRule: [WelcomeHours]] {
        Dictionary(uniqueKeysWithValues: WelcomeProposal.all(WelcomeAnswers(profile)).filter { profile.ranges[$0.rule.rawValue] != nil }.map { ($0.rule, $0.hours) })
    }
    /// A Mac that is asked nothing.
    static var system: WelcomeSystem {
        WelcomeSystem(check: { _, done in done(.accessibility) }, openAccess: { _, _ in }, isOn: { _ in false }, enable: { _ in nil }, restart: { _ in },
                      proof: { WelcomeProof() }, isPaused: { false }, resume: {}, calendar: { .noData }, askCalendar: { .noData }, events: { [] }, openCalendar: {},
                      rules: rules,
                      addRule: { proposal, profile in
                          var next = profile
                          next.ranges[proposal.rule.rawValue] = []
                          return .init(profile: next, refusal: nil)
                      },
                      removeRule: { rule, profile in
                          var next = profile
                          next.ranges[rule.rawValue] = nil
                          return .init(profile: next, refusal: nil)
                      })
    }

    /// The person of this Mac.
    static func own() -> WelcomeReply {
        let profile = ProfileCenter.current.profile
        return WelcomeReply(profile, goals: GoalsCenter.current.book, rules: WelcomeRuleStore.now(profile))
    }
}

extension WelcomeAnswers {
    /// Untouched answers, with the identifiers of `other`: two empty rows are not two goals.
    static func empty(like other: WelcomeAnswers) -> WelcomeAnswers {
        var value = WelcomeAnswers()
        value.goals = other.goals.allSatisfy(\.title.isEmpty) ? other.goals : []
        return value
    }
}

// MARK: - Views

/// The first launch of the person of this Mac, or of the one who answers now.
struct WelcomeHost: View {
    let model: DashboardViewModel
    @ObservedObject private var people = WelcomePeople.current
    var body: some View { WelcomeView(model: model, seat: people.seat).id("\(people.seat?.id.uuidString ?? "") \(people.round)") }
}

/// « Les réponses de chacun »: who answered, and the file to share. Exactly what goes in it is shown first.
struct WelcomePeopleSheet: View {
    /// Opens the questions, on the person given; nil, a new one.
    let onAnswer: (UUID?) -> Void
    let onClose: () -> Void
    @ObservedObject private var store = WelcomePeople.current
    @ObservedObject private var center = ProfileCenter.current
    @State private var left: Set<UUID> = []
    @State private var withoutMe = false
    @State private var removing: UUID?
    @State private var file: WelcomeExport?
    @State private var message: String?

    init(onAnswer: @escaping (UUID?) -> Void, onClose: @escaping () -> Void, file: WelcomeExport? = nil) {
        self.onAnswer = onAnswer; self.onClose = onClose
        _file = State(initialValue: file)
        // Someone else at the keyboard: their own file, not the answers of everyone.
        let people = WelcomePeople.current
        if let seat = people.seat { _withoutMe = State(initialValue: true); _left = State(initialValue: Set(people.people.map(\.id)).subtracting([seat.id])) }
    }

    private var others: [WelcomePerson] { store.people.filter { $0.id != store.seat?.id || $0.reply != WelcomeReply() } }
    private var chosen: [WelcomeReply] { (withoutMe ? [] : [WelcomePeople.own()]) + others.filter { !left.contains($0.id) }.map(\.reply) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            BlocageSheetHeader(title: file == nil ? "Les réponses de chacun" : "Ce qui sera dans le fichier", onClose: onClose).padding(.horizontal, 24).padding(.top, 22)
            if let file { preview(file) } else { list }
        }
        .frame(width: 520).background(HomeTheme.card)
        .goalongDismissOnOutsideClick(onCancel: onClose)
        .onAppearWhenShown { center.load() }
        .accessibilityElement(children: .contain).accessibilityIdentifier("welcome-people")
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Chacun répond à son tour sur ce Mac. Les réponses des autres restent à part : elles ne changent ni ton profil, ni tes objectifs, ni tes règles. Le fichier contient les personnes cochées.")
                .homeText(13, HomeTheme.muted).lineSpacing(3).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 24).padding(.top, 6).padding(.bottom, 14)
            GoalongSheetScroll(cap: 340) {
                VStack(spacing: 0) {
                    row(center.profile.firstName.isEmpty ? "Toi" : "\(center.profile.firstName) (toi)", "Sur ce Mac", isOn: !withoutMe, toggle: { withoutMe.toggle() }) { EmptyView() }
                    ForEach(others) { person in
                        HomeLine()
                        row(person.reply.firstName ?? "Sans prénom", person.isDone ? "Terminé" : "Pas fini", isOn: !left.contains(person.id),
                            toggle: { if left.remove(person.id) == nil { left.insert(person.id) } }) { actions(person) }
                    }
                }.padding(.horizontal, 24)
            }
            if let notice = store.notice { Text(notice).homeText(13, HomeTheme.error).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 24).padding(.top, 12) }
            HStack(spacing: 10) {
                Button("Une autre personne") { onAnswer(nil) }.buttonStyle(HomeSecondaryButtonStyle(tall: true)).accessibilityIdentifier("welcome-people-add")
                Spacer(minLength: 12)
                Button("Exporter en JSON") { file = WelcomeExport(chosen) }.buttonStyle(HomeMainButtonStyle()).disabled(chosen.isEmpty).accessibilityIdentifier("welcome-people-export")
            }
            .padding(.horizontal, 24).padding(.vertical, 20)
        }
    }
    private func row<Actions: View>(_ name: String, _ detail: String, isOn: Bool, toggle: @escaping () -> Void, @ViewBuilder actions: () -> Actions) -> some View {
        HStack(spacing: 12) {
            Button(action: toggle) {
                HStack(spacing: 12) {
                    HomeTick(done: isOn)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name).homeText(14, .medium, HomeTheme.ink).lineLimit(1)
                        Text(detail).homeText(12, HomeTheme.muted)
                    }
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel("\(name), \(detail)").accessibilityValue(isOn ? "Dans le fichier" : "Pas dans le fichier").accessibilityAddTraits(isOn ? .isSelected : [])
            actions()
        }
        .frame(height: 54)
    }
    @ViewBuilder private func actions(_ person: WelcomePerson) -> some View {
        if removing == person.id {
            Button("Garder") { removing = nil }.buttonStyle(HomeLinkButtonStyle())
            Button("Supprimer ses réponses") { removing = nil; store.remove(person.id) }.buttonStyle(HomeSecondaryButtonStyle())
        } else if person.id != store.seat?.id {
            Button("Supprimer") { removing = person.id }.buttonStyle(HomeLinkButtonStyle())
            Button(person.isDone ? "Revoir" : "Reprendre") { onAnswer(person.id) }.buttonStyle(HomeSecondaryButtonStyle())
        }
    }

    private func preview(_ file: WelcomeExport) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Rien ne part tout seul : tu enregistres le fichier, puis tu l’envoies à qui tu veux.").homeText(13, HomeTheme.muted)
                .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 24).padding(.top, 6).padding(.bottom, 14)
            ScrollView {
                Text(file.text).font(.system(size: 12, design: .monospaced)).foregroundStyle(HomeTheme.body).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(14)
            }
            .frame(height: 340).background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(HomeTheme.canvas)).padding(.horizontal, 24)
            .accessibilityIdentifier("welcome-people-json")
            if let message { Text(message).homeText(13, HomeTheme.muted).padding(.horizontal, 24).padding(.top, 12) }
            HStack(spacing: 10) {
                Button("Retour") { self.file = nil; message = nil }.buttonStyle(HomeSecondaryButtonStyle(tall: true))
                Spacer(minLength: 12)
                Button("Copier") { message = GoalongClipboardWriter.copy(file.text) ? "Copié." : "La copie n’a pas marché. Réessaie." }.buttonStyle(HomeSecondaryButtonStyle(tall: true))
                Button("Enregistrer le fichier") { save(file) }.buttonStyle(HomeMainButtonStyle()).accessibilityIdentifier("welcome-people-save")
            }
            .padding(.horizontal, 24).padding(.vertical, 20)
        }
    }
    private func save(_ file: WelcomeExport) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]; panel.nameFieldStringValue = file.fileName
        let end = { (answer: NSApplication.ModalResponse) in
            guard answer == .OK, let url = panel.url else { return }
            do { try Data(file.text.utf8).write(to: url, options: .atomic); message = "Enregistré : \(url.lastPathComponent)." } catch { message = "Le fichier n’a pas pu être enregistré. Choisis un autre dossier." }
        }
        if let window = NSApp.keyWindow { panel.beginSheetModal(for: window, completionHandler: end) } else { panel.begin(completionHandler: end) }
    }
}

/// The sheet, over the whole window: asked from the menu « Fichier », from Réglages or from the end of the questions.
struct WelcomePeoplePresenter: ViewModifier {
    /// Puts the questions on screen.
    let show: () -> Void
    @ObservedObject private var people = WelcomePeople.current
    func body(content: Content) -> some View {
        content.sheet(item: $people.sheet) { sheet in
            if let setup = sheet.setup {
                WelcomeSetupSheet(model: setup, onPick: people.pickSetup, onAccess: { people.goToAccesses(); show() }, onClose: { people.sheet = nil }).goalongControls()
            } else {
                WelcomePeopleSheet(onAnswer: { id in
                    people.answer(id)
                    if people.seat != nil { show() }
                }, onClose: { people.sheet = nil }, file: sheet.file).goalongControls()
            }
        }
    }
}
#endif
