#if os(macOS)
import AppKit
import LocalHistoryCore
import SwiftUI

/// « Blocage » of the new interface (T-portage C1): the title, what went wrong if something did, the rules, the lists.
/// Sessions, protection and distraction words are in Réglages › Travail et concentration (`SettingsWorkFold`).
@MainActor struct BlocagePageNew: View {
    enum Sheet: Identifiable {
        case rule(BlockRuleEditor.Subject)
        /// Nil = a new list.
        case list(UUID?)
        case live, preview
        /// The limits of one thing that several rules hold.
        case thing(BlocageThing)
        /// One thing and its limits, in one window. Nil = a new rule.
        case limits(BlocageThing?)
        /// A new rule already filled, from the empty page.
        case start(BlocageStart)
        /// A rule « tant que je n’ai pas fait… ».
        case until(BlockUntilRule)

        var id: String {
            switch self {
            case .rule(let subject): return "rule-\(subject.id)"
            case .list(let id): return "list-\(id?.uuidString ?? "new")"
            case .live: return "live"
            case .preview: return "preview"
            case .thing(let thing): return thing.id
            case .limits(let thing): return "limits-\(thing?.id ?? "new")"
            case .start(let start): return "start-\(start.rawValue)"
            case .until(let rule): return "until-\(rule.id.uuidString)"
            }
        }
    }

    /// Nil = the module is off or did not start: the page keeps its shape and offers to turn it on at the first action.
    let blocking: BlockingController?
    let braise: BraiseController?
    let focus: ConcentrationController?
    var now: Date?
    var target: BlocagesTarget = .top
    var request = 0
    let preparedStore: PreparedSessionStore
    var concentrationFailed = false
    var measurementError: String?
    /// The apps and sites used today, for a new list. Empty = nothing measured.
    var todayUsage: () async -> [GoalongActivityUsageItem] = { [] }
    var onOpenRecording: () -> Void = {}
    var onOpenWork: () -> Void = {}
    var onOpenScreen: () -> Void = {}
    var onOpenSettings: (SettingsWorkPart) -> Void = { _ in }
    /// Opens « Accessibilité » in macOS.
    var onOpenAccess: () -> Void = {}
    @State private var sheet: Sheet?
    @State private var stop: BlocageRuleStops.Request?
    @State private var refusal: String?
    /// Many lists: their cards show when asked.
    @State private var showsLists = false
    /// The action asked while the module is off.
    @State private var waiting: Sheet?
    @Environment(\.openRoutine) private var openRoutine
    @ObservedObject private var surveillance = JevSurveillanceStore.shared

    init(blocking: BlockingController?, braise: BraiseController?, focus: ConcentrationController?, now: Date? = nil,
         target: BlocagesTarget = .top, request: Int = 0, preparedStore: PreparedSessionStore = .shared, concentrationFailed: Bool = false,
         measurementError: String? = nil, sheet: Sheet? = nil, todayUsage: @escaping () async -> [GoalongActivityUsageItem] = { [] },
         onOpenRecording: @escaping () -> Void = {}, onOpenWork: @escaping () -> Void = {}, onOpenScreen: @escaping () -> Void = {},
         onOpenSettings: @escaping (SettingsWorkPart) -> Void = { _ in }, onOpenAccess: @escaping () -> Void = {}) {
        (self.blocking, self.braise, self.focus, self.now) = (blocking, braise, focus, now)
        (self.target, self.request, self.preparedStore) = (target, request, preparedStore)
        (self.concentrationFailed, self.measurementError) = (concentrationFailed, measurementError)
        self.todayUsage = todayUsage
        self.onOpenRecording = onOpenRecording; self.onOpenWork = onOpenWork
        self.onOpenScreen = onOpenScreen; self.onOpenSettings = onOpenSettings
        self.onOpenAccess = onOpenAccess
        _sheet = State(initialValue: sheet)
    }

    var body: some View {
        TimelineView(.periodic(from: Date(), by: 30)) { context in // wall: display tick
            let now = self.now ?? GoalongToday.timeline(context.date)
            GeometryReader { area in
                ScrollViewReader { proxy in
                    ScrollView {
                        ObservedOptional(object: focus) { focus in
                            ObservedOptional(object: braise) { braise in
                                ObservedOptional(object: blocking) { blocking in
                                    content(width: area.size.width, now: now, blocking: blocking, braise: braise, focus: focus)
                                }
                            }
                        }
                    }
                    .onAppearWhenShown { go(target, proxy: proxy) }
                    .onChange(of: BlocagesRequest(target: target, count: request)) { value in go(value.target, proxy: proxy) }
                }
            }
        }
        .background(HomeTheme.canvas)
        .background { if !isLive { BlocageListeners(blocking: blocking, braise: braise) } }
        .modifier(BlocageRuleStops(request: $stop, blocking: blocking, braise: braise) { refusal = $0 })
        .accessibilityIdentifier("blocage-page")
        // « Relancer » from the menu bar or the shortcut, when the session needs the window (a protected stop).
        .onReceive(preparedStore.$request) { session in
            guard let session else { return }
            sheet = .rule(.prepared(session))
            DispatchQueue.main.async { preparedStore.request = nil }
        }
        // Back from macOS with the access given: the line goes at once.
        .onReceiveWhileShown(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if blocking?.siteBlockingAvailable == false { blocking?.refresh() }
        }
        // « Ouvre Jeux → », from the sheet of a habit or of a routine.
        .onReceive(UntilRuleRequest.shared.$rule) { id in
            guard let id else { return }
            if let rule = blocking?.untilRule(id) { sheet = .until(rule) }
            DispatchQueue.main.async { UntilRuleRequest.shared.rule = nil }
        }
        .environment(\.openJevSettings) { sheet = nil; onOpenSettings(.jev) }
        .sheet(item: $sheet) { value in
            sheetContent(value).environment(\.openJevSettings) { sheet = nil; onOpenSettings(.jev) }.goalongControls()
        }
        .alert("Allumer Blocage ?", isPresented: Binding(get: { waiting != nil }, set: { if !$0 { waiting = nil } })) {
            Button("Allumer") {
                let next = waiting
                GoalongModuleStore.shared.setEnabled(.blocking, true)
                DispatchQueue.main.async { sheet = next }
            }
            Button("Annuler", role: .cancel) {}
        } message: { Text("Les règles et les listes viennent de ce module. Tes règles déjà écrites reprennent aussitôt.") }
    }

    private var isLive: Bool { if case .live = sheet { return true } else { return false } }

    private func go(_ target: BlocagesTarget, proxy: ScrollViewProxy) {
        if target == .lists { showsLists = true; DispatchQueue.main.async { proxy.scrollTo(BlocagesTarget.lists, anchor: .top) } }
    }

    /// A rule or a list needs the module: off, its button first offers to turn it on.
    private func open(_ value: Sheet) {
        if blocking == nil { waiting = value } else { sheet = value }
    }

    @ViewBuilder private func sheetContent(_ value: Sheet) -> some View {
        switch value {
        case .rule(let subject):
            BlockRuleEditor(subject: subject, blocking: blocking, braise: braise, focus: focus, now: now, preparedStore: preparedStore,
                            onOpenRecording: onOpenRecording, onOpenWork: onOpenWork,
                            onPrepareRed: { _ = BraiseRuntime.shared.ensureController() }, onOpenLive: { sheet = .live },
                            onClose: { sheet = nil })
        case .list(let id):
            if let blocking {
                BlocageListSheet(controller: blocking, listID: id, now: now ?? GoalongToday.now, usage: todayUsage) { _ in sheet = nil }
            }
        case .live:
            BlocageLiveSheet(blocking: blocking, braise: braise, focus: focus, now: now) { sheet = nil }
        case .thing(let thing):
            if let blocking {
                BlocageThingSheet(thing: thing, blocking: blocking, now: now ?? GoalongToday.now, onRule: { sheet = .rule(.rule($0)) }) { sheet = nil }
            }
        case .limits(let thing):
            if let blocking {
                BlocageLimitsSheet(blocking: blocking, thing: thing, now: now ?? GoalongToday.now, usage: todayUsage, onOther: { sheet = .rule(.new) },
                                   onList: { sheet = .list($0) }) { sheet = nil }
            }
        case .start(let start):
            if let blocking {
                BlocageLimitsSheet(blocking: blocking, thing: nil, now: now ?? GoalongToday.now, usage: todayUsage, start: start.limits,
                                   onOther: { sheet = .rule(.new) }, onList: { sheet = .list($0) }) { sheet = nil }
            }
        case .until(let rule):
            if let blocking { BlocageUntilSheet(blocking: blocking, rule: rule, now: now ?? GoalongToday.now) { sheet = nil } }
        case .preview:
            let date = now ?? GoalongToday.now
            BlocageScreenPreview(rule: rules(blocking, braise, now: date).first { $0.runsNow && !$0.lists.isEmpty },
                                 lists: blocking?.lists ?? [], now: date) { sheet = nil }
        }
    }

    private func rules(_ blocking: BlockingController?, _ braise: BraiseController?, now: Date) -> [BlockRule] {
        BlockRules.current(blocking: blocking, braise: braise, jev: surveillance.error == nil ? surveillance.document.ranges : [], now: now)
    }

    // MARK: Blocks

    /// The page of the mock-up: 24 or 48 points at each side, 1 024 at most.
    static func contentWidth(_ page: CGFloat) -> CGFloat { min(1_024, page - 2 * margin(page)) }
    static func margin(_ page: CGFloat) -> CGFloat { page <= 840 ? 24 : 48 }
    static func columns(_ page: CGFloat) -> Int { page <= 640 ? 1 : page <= 840 ? 2 : 3 }

    private func content(width: CGFloat, now: Date, blocking: BlockingController?, braise: BraiseController?,
                         focus: ConcentrationController?) -> some View {
        let narrow = width <= 840
        let rules = rules(blocking, braise, now: now)
        return VStack(alignment: .leading, spacing: 0) {
            Text(GoalongPageName.blocking).homeText(26, .medium, tracking: -0.6, HomeTheme.ink).frame(height: HomeLayout.titleHeight)
                .accessibilityAddTraits(.isHeader)
            let notices = notices(blocking: blocking, focus: focus)
            if !notices.isEmpty {
                VStack(spacing: 10) { ForEach(notices) { BlocageNoticeCard(notice: $0) } }.padding(.top, 20)
            }
            rulesSection(rules, now: now, blocking: blocking, braise: braise, focus: focus).padding(.top, 28)
            listsSection(rules, width: Self.contentWidth(width), columns: Self.columns(width), now: now, blocking: blocking)
                .id(BlocagesTarget.lists).padding(.top, 28)
        }
        .frame(width: max(0, Self.contentWidth(width)), alignment: .leading)
        .padding(.top, narrow ? 24 : 32).padding(.bottom, narrow ? 36 : 48)
        .frame(maxWidth: .infinity)
    }

    /// `all`: the way out of a night with six rules, one password and not one by rule (D70).
    private func header(_ title: String, action: String, id: String, all: BlocageStop? = nil, perform: @escaping () -> Void) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Text(title).homeText(14, .semibold, tracking: -0.1, HomeTheme.ink).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if let all {
                Button(all.isFree ? "Tout désactiver" : "Tout désactiver…") { stop = .stop(all) }.buttonStyle(HomeLinkButtonStyle())
                    .accessibilityIdentifier("blocages-stop-all")
            }
            Button(action, action: perform).buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier(id)
        }
        .frame(height: 24)
    }

    private func rulesSection(_ all: [BlockRule], now: Date, blocking: BlockingController?, braise: BraiseController?,
                              focus: ConcentrationController?) -> some View {
        let rules = all.filter { !$0.isRedOnly }, screens = all.count - rules.count
        let (things, rest) = BlocageThings.split(rules, lists: blocking?.lists ?? [])
        let live = BlocageNow.rows(blocking: blocking, braise: braise, focus: focus, watch: surveillance.runningOwn(now: now), now: now)
        let until = BlocageUntilRow.rows(blocking, now: now), unreadable = blocking?.unreadableUntilRules ?? 0
        let above = live.count + until.count + (unreadable > 0 ? 1 : 0)
        let lists = blocking?.lists ?? []
        let hasPreview = BlocageScreenPreview.presentation(rule: nil, lists: lists, now: now) != nil
        // D73: many rules are read by moment of the day, each with fewer words.
        let sections = BlocageMoment.sections(things), titled = sections.count > 1
        return VStack(alignment: .leading, spacing: 12) {
            header("Règles", action: "+ Nouvelle règle", id: "blocages-new-rule", all: BlocageStop.all(blocking, now: now)) { open(.limits(nil)) }
                // ⌘N only opens the sheet: nothing is written before « Enregistrer la règle ».
                .background(Button("") { open(.limits(nil)) }.keyboardShortcut("n", modifiers: .command)
                    .opacity(0).accessibilityHidden(true).allowsHitTesting(false))
            if rules.isEmpty, above == 0 {
                if blocking == nil {
                    HStack(spacing: 10) {
                        Text("Blocage est éteint. Tes règles et tes listes sont gardées.").homeText(12, HomeTheme.muted)
                        Button("Allumer →") { GoalongModuleStore.shared.setEnabled(.blocking, true) }
                            .buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("module-enable-blocking")
                    }
                } else {
                    BlocageFirstCard(onNew: { open(.limits(nil)) }, onStart: { open(.start($0)) })
                }
            } else if above > 0 || !titled {
                VStack(spacing: 0) {
                    ForEach(Array(live.enumerated()), id: \.element.id) { index, item in
                        if index > 0 { HomeLine() }
                        Button { if let id = item.routine, !item.running { openRoutine(id) } else { sheet = .live } } label: {
                            BlocageRow(sentence: item.sentence, state: item.state, level: item.level, locked: item.locked, running: item.running,
                                       stop: item.stop)
                        }
                        .buttonStyle(HomeRowButtonStyle(spread: 12)).accessibilityElement(children: .combine)
                        .accessibilityHint(item.routine != nil && !item.running ? "Ouvre la routine" : "Ouvre « En cours »").accessibilityIdentifier("blocage-live-\(index)")
                        .overlay(alignment: .trailing) {
                            if let value = item.stop { BlocageStopButton(stop: value, id: "blocage-live-stop-\(index)") { stop = .stop(value) } }
                        }
                    }
                    ForEach(Array(until.enumerated()), id: \.element.id) { index, value in
                        if index > 0 || !live.isEmpty { HomeLine() }
                        row(value, index: index)
                    }
                    if unreadable > 0 {
                        if !live.isEmpty || !until.isEmpty { HomeLine() }
                        BlocageRow(sentence: BlocageUntilRow.unreadable(unreadable), note: BlocageUntilRow.unreadableNote, state: "Ne bloque rien")
                            .accessibilityElement(children: .combine).accessibilityIdentifier("blocage-until-unreadable")
                    }
                    if !titled {
                        ForEach(Array(things.enumerated()), id: \.element.id) { index, thing in
                            if index > 0 || above > 0 { HomeLine() }
                            row(thing, index: index, now: now, blocking: blocking)
                        }
                        others(rest, of: rules, after: things.count, line: above > 0 || !things.isEmpty, now: now, blocking: blocking)
                    }
                }
                .padding(.horizontal, 24).padding(.vertical, 4).homeCard(shadow: true)
            }
            if titled {
                ForEach(Array(sections.enumerated()), id: \.element.moment) { place, section in
                    let before = sections[..<place].reduce(0) { $0 + $1.things.count }
                    moment(section.moment?.title ?? "", id: section.moment?.rawValue ?? "", first: place == 0 && above == 0) {
                        ForEach(Array(section.things.enumerated()), id: \.element.id) { index, thing in
                            if index > 0 { HomeLine() }
                            row(thing, index: before + index, short: true, now: now, blocking: blocking)
                        }
                    }
                }
                if !rest.isEmpty {
                    moment("Écran et surveillance", id: "others", first: false) {
                        others(rest, of: rules, after: things.count, line: false, now: now, blocking: blocking)
                    }
                }
            }
            if let blocking {
                ForEach(Array(things.filter(\.canJoin).enumerated()), id: \.element.id) { index, thing in
                    BlocageJoinLine(thing: thing, index: index) { refusal = thing.join(blocking) }
                }
            }
            let hides = !rules.isEmpty || !until.isEmpty || blocking?.activeBlocks.contains { $0.end > now } == true
            if hides || screens > 0 {
                HStack(spacing: 14) {
                    if hides { Text("Les apps sont masquées, jamais fermées.").homeText(12, HomeTheme.muted) }
                    if hasPreview, hides {
                        Button("Voir cet écran →") { sheet = .preview }.buttonStyle(HomeLinkButtonStyle())
                            .accessibilityIdentifier("blocage-preview")
                    }
                    if screens > 0 {
                        Button("\(FrenchCount.count(screens, "règle", "règles")) dans \(GoalongPageName.screen) →", action: onOpenScreen)
                            .buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("blocage-screen-rules")
                    }
                }
            }
        }
    }

    /// One moment of the day: its title, then its rules in one card.
    private func moment(_ title: String, id: String, first: Bool, @ViewBuilder rows: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).homeText(12, .medium, HomeTheme.muted).accessibilityAddTraits(.isHeader).accessibilityIdentifier("blocages-moment-\(id)")
            VStack(spacing: 0) { rows() }.padding(.horizontal, 24).padding(.vertical, 4).homeCard(shadow: true)
        }
        .padding(.top, first ? 0 : 10)
    }

    /// The red screen and the surveillance of a rule keep a line of their own.
    private func others(_ rest: [BlockRule], of rules: [BlockRule], after count: Int, line: Bool, now: Date, blocking: BlockingController?) -> some View {
        ForEach(Array(rest.enumerated()), id: \.element.id) { index, rule in
            if index > 0 || line { HomeLine() }
            row(rule, whole: rules.first { $0.id == rule.id } ?? rule, index: count + index, now: now, blocking: blocking)
        }
    }

    /// A rule « tant que je n’ai pas fait… ». While it blocks, its sheet is read-only and says so.
    private func row(_ value: BlocageUntilRow, index: Int) -> some View {
        Button { open(.until(value.rule)) } label: {
            BlocageRow(sentence: value.sentence, note: value.note, state: value.state, level: value.level, locked: value.rule.lock == .locked,
                       running: value.running, stop: value.stop, resumes: value.resumes)
        }
        .buttonStyle(HomeRowButtonStyle(spread: 12))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(value.spoken)
        .accessibilityHint("Ouvre la règle").accessibilityIdentifier("blocage-until-\(index)")
        .contextMenu {
            Button(value.running ? "Voir…" : "Modifier…") { open(.until(value.rule)) }
            if let stopping = value.stop { Button(stopping.isFree ? "Désactiver cette fois" : "Désactiver cette fois…") { stop = .stop(stopping) } }
            if value.resumes { Button(BlocageResumeButton.title) { resume([value.rule.id]) } }
        }
        .overlay(alignment: .trailing) {
            if let stopping = value.stop { BlocageStopButton(stop: stopping, id: "blocage-until-stop-\(index)") { stop = .stop(stopping) } }
            else if value.resumes { BlocageResumeButton(name: value.sentence, id: "blocage-until-resume-\(index)") { resume([value.rule.id]) } }
        }
    }

    /// One thing and all its limits. « Désactiver… » stops what closes it now. `short`: under a title, only what the title and the dot do not say.
    private func row(_ thing: BlocageThing, index: Int, short: Bool = false, now: Date, blocking: BlockingController?) -> some View {
        let held = thing.lock
        let level = held.map { rule in BlocageWords.level(rule.lock, passwordName: rule.key.passwordProfileID.flatMap { blocking?.passwordProfileName($0) }) } ?? ""
        let stopping = BlocageStop.of(thing, blocking: blocking, now: now)
        let note = ([thing.limits(short: short)] + Set(thing.rules.compactMap { $0.pauseBudget(blocking: blocking) }).sorted()).joined(separator: " · ")
        let words = thing.state(blocking: blocking, now: now), stopped = thing.stopped(blocking)
        // Under a title of moment, « En cours » repeats the lime dot; at rest the row says when it comes back.
        let said = BlocageWords.comesBack(BlockRules.combined(thing.rules.map(\.state)), now: now) ?? (short && words == "En cours" ? nil : words), title = short ? thing.name : thing.title
        return Button { open(thing) } label: {
            BlocageRow(sentence: title, note: note, state: said, level: short && thing.waits && held?.lock != .locked ? nil : level, locked: held?.lock == .locked, running: thing.runsNow, stop: stopping,
                       resumes: !stopped.isEmpty)
        }
        .buttonStyle(HomeRowButtonStyle(spread: 12))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(thing.title). \(note). \(words). Arrêt : \(level).")
        .accessibilityHint("Ouvre ses limites").accessibilityIdentifier("blocages-rule-\(index)")
        .contextMenu {
            Button("Modifier…") { open(thing) }
            if thing.rules.count == 1, let rule = thing.rules.first {
                Button("Dupliquer…") { open(.rule(.preset(BlockRulePreset(copying: rule)))) }
            }
            if thing.runsNow { Button("Pauses et tentatives…") { sheet = .live } }
            if let stopping { Button(stopping.isFree ? "Désactiver cette fois" : "Désactiver cette fois…") { stop = .stop(stopping) } }
            if !stopped.isEmpty { Button(BlocageResumeButton.title) { resume(stopped) } }
            if thing.rules.count == 1, let rule = thing.rules.first {
                Divider()
                Button("Supprimer…", role: .destructive) { stop = .delete(rule) }
            }
        }
        .overlay(alignment: .trailing) {
            if let stopping { BlocageStopButton(stop: stopping, id: "blocages-stop-\(index)") { stop = .stop(stopping) } }
            else if !stopped.isEmpty { BlocageResumeButton(name: thing.title, id: "blocages-resume-\(index)") { resume(stopped) } }
        }
    }

    /// No proof: the rule only blocks again.
    private func resume(_ ids: Set<UUID>) { refusal = blocking?.resumeStopped(ids) }

    private func open(_ thing: BlocageThing) {
        if thing.editable != nil { open(.limits(thing)) }
        else if thing.rules.count == 1, let rule = thing.rules.first { open(.rule(.rule(rule))) } else { open(.thing(thing)) }
    }

    /// The red screen or the surveillance of a rule. `whole` = the rule with its lists: its sheet shows everything.
    private func row(_ rule: BlockRule, whole: BlockRule, index: Int, now: Date, blocking: BlockingController?) -> some View {
        let level = BlocageWords.level(rule.lock, passwordName: rule.key.passwordProfileID.flatMap { blocking?.passwordProfileName($0) })
        let note = rule.pauseBudget(blocking: blocking), words = BlocageWords.state(rule, now: now)
        return Button { open(.rule(.rule(whole))) } label: {
            BlocageRow(sentence: BlocageWords.phrase(rule, lists: []), note: note, state: words, level: level,
                       locked: rule.lock == .locked, running: rule.runsNow)
        }
        .buttonStyle(HomeRowButtonStyle(spread: 12))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(BlocageWords.phrase(rule, lists: [])). \(note.map { $0 + ". " } ?? "")\(words). Arrêt : \(level).")
        .accessibilityHint("Ouvre la règle").accessibilityIdentifier("blocages-rule-\(index)")
        .contextMenu {
            Button("Modifier…") { open(.rule(.rule(whole))) }
            Button("Dupliquer…") { open(.rule(.preset(BlockRulePreset(copying: whole)))) }
            if whole.lists.isEmpty {
                Divider()
                Button("Supprimer…", role: .destructive) { stop = .delete(whole) }
            }
        }
    }

    private func listsSection(_ rules: [BlockRule], width: CGFloat, columns: Int, now: Date, blocking: BlockingController?) -> some View {
        let lists = BlocageThings.cards(blocking?.lists ?? []), card = (width - CGFloat(columns - 1) * 14) / CGFloat(columns)
        // D73: more than three rows of cards repeat the names of the rules: they wait behind one line.
        let folds = lists.count > 3 * columns, closed = folds && !showsLists
        return VStack(alignment: .leading, spacing: 12) {
            header("Listes", action: "+ Nouvelle liste", id: "blocking-new-list") { open(.list(nil)) }
            if folds {
                Button(closed ? "Voir les \(lists.count) listes" : "Masquer les listes") { showsLists.toggle() }
                    .buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("blocages-lists-toggle")
            }
            if let blocking {
                if lists.isEmpty { Text("Aucune liste pour l’instant.").homeText(12, HomeTheme.muted).accessibilityIdentifier("blocage-no-list") }
                ForEach(Array(stride(from: 0, to: closed ? 0 : lists.count, by: columns)), id: \.self) { first in
                    HStack(alignment: .top, spacing: 14) {
                        ForEach(lists[first..<min(first + columns, lists.count)], id: \.[0].id) { list in
                            listCard(list, rules: rules, width: card, now: now, blocking: blocking)
                        }
                        Spacer(minLength: 0)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, first == 0 ? 0 : 2)
                }
                if let removed = blocking.undoableDeletion {
                    HStack(spacing: 10) {
                        Text("« \(removed.name) » supprimée.").homeText(12, HomeTheme.muted)
                        Button("Annuler") { blocking.undoDeletion() }.buttonStyle(HomeLinkButtonStyle())
                            .accessibilityIdentifier("blocking-undo-delete")
                    }
                    .accessibilityElement(children: .contain).accessibilityIdentifier("blocking-undo-bar")
                }
            }
        }
    }

    /// The lists of one rule are one card: what they block is the same.
    private func listCard(_ lists: [BlockList], rules: [BlockRule], width: CGFloat, now: Date, blocking: BlockingController) -> some View {
        var list = lists.min { $0.name.count < $1.name.count } ?? lists[0]
        list.name = BlocageThings.name(lists.map(\.name))
        let shown = list, ids = Set(lists.map(\.id))
        let locked = lists.contains { $0.program.isLocked(at: now) } || blocking.activeBlocks.contains { $0.lock == .locked && !ids.isDisjoint(with: $0.listIDs) }
        return listCard(shown, ids: ids, locked: locked, rules: rules, width: width, blocking: blocking)
    }

    private func listCard(_ list: BlockList, ids: Set<UUID>, locked: Bool, rules: [BlockRule], width: CGFloat, blocking: BlockingController) -> some View {
        Button { sheet = .list(list.id) } label: {
            BlocageListCard(list: list, uses: BlocageThings.uses(ids, rules: rules, lists: blocking.lists) + BlocageNow.routineUses(ids, blocking)
                                + BlocageUntilRow.uses(ids, blocking), locked: locked, width: width)
        }
        .buttonStyle(HomeRowButtonStyle(radius: HomeTheme.cardRadius))
        .frame(width: max(0, width)).homeCard(shadow: true)
        .accessibilityElement(children: .combine).accessibilityHint("Modifier la liste").accessibilityIdentifier("blocking-list-\(list.name)")
        .contextMenu {
            Button("Modifier") { sheet = .list(list.id) }
            // A list that protects something is not deleted here: its sheet says why, and asks.
            Button("Supprimer", role: .destructive) { if !blocking.deleteWithUndo(list.id) { sheet = .list(list.id) } }
                .disabled(blocking.isStricterOnly(list.id))
        }
    }

    // MARK: What went wrong

    /// Without the macOS access, no address is read: a list that needs one hides the whole browser. Nil = nothing to say.
    static func accessText(available: Bool, lists: [BlockList]) -> String? {
        guard !available, lists.contains(where: BlockingRules.hasSites) else { return nil }
        return "Goalong n’a pas l’accès « Accessibilité » de macOS. Sans lui, bloquer un site masque tout le navigateur."
    }

    private func notices(blocking: BlockingController?, focus: ConcentrationController?) -> [BlocageNotice] {
        var values: [BlocageNotice] = []
        if let refusal { values.append(.init(id: "refusal", text: refusal, onClose: { self.refusal = nil })) }
        if let blocking, let error = blocking.error, sheet == nil {
            values.append(.init(id: "blocking-error", text: error, onClose: { blocking.error = nil }))
        }
        if let blocking, let text = Self.accessText(available: blocking.siteBlockingAvailable, lists: blocking.lists) {
            values.append(.init(id: "blocking-access", text: text, action: "Donner l’accès", perform: onOpenAccess))
        }
        if let blocking, BlockingProtectionDetails.showsRetry(blocking.protection), let help = BlockingProtectionDetails.levelHelp(blocking.protection) {
            values.append(.init(id: "blocking-guard-error", text: help, action: "Réessayer", perform: { blocking.retryGuardService() }))
        }
        if let focus, let error = focus.error {
            values.append(.init(id: "concentration-error", text: FocusUIError.message(raw: error), onClose: { focus.error = nil }))
        }
        if concentrationFailed {
            values.append(.init(id: "blocages-sessions-failed", text: "Les séances de concentration n’ont pas pu démarrer. Tes données restent intactes."))
        }
        if focus != nil, let note = ConcentrationPageContent.measurementNote(measurementError) {
            values.append(.init(id: "concentration-measurement-error", text: note))
        }
        if let restored = surveillance.restoredNotice { values.append(.init(id: "surveillance-restored", text: restored)) }
        return values
    }
}

/// Something the member must know: an error, a refusal, a rule put back. Closed by its cross when it can be.
struct BlocageNotice: Identifiable {
    let id: String
    let text: String
    var action: String?
    var perform: (() -> Void)?
    var onClose: (() -> Void)?

    init(id: String, text: String, action: String? = nil, perform: (() -> Void)? = nil, onClose: (() -> Void)? = nil) {
        (self.id, self.text, self.action, self.perform, self.onClose) = (id, text, action, perform, onClose)
    }
}

struct BlocageNoticeCard: View {
    let notice: BlocageNotice

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            HomeIcon(path: HomeIcons.alert, size: 16, stroke: 1.8).foregroundStyle(HomeTheme.error)
            Text(notice.text).homeText(13, HomeTheme.ink).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let action = notice.action, let perform = notice.perform {
                Button(action, action: perform).buttonStyle(HomeSecondaryButtonStyle()).accessibilityIdentifier("\(notice.id)-action")
            }
            if let close = notice.onClose {
                Button(action: close) { HomeIcon(path: HomeIcons.close, size: 14, stroke: 2) }
                    .buttonStyle(HomeIconButtonStyle()).help("Fermer").accessibilityLabel("Fermer ce message")
            }
        }
        .padding(.vertical, 12).padding(.leading, 24).padding(.trailing, 16).frame(minHeight: 53).homeCard()
        .accessibilityElement(children: .contain).accessibilityIdentifier(notice.id)
    }
}
#endif
