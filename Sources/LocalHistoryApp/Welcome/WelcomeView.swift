#if os(macOS)
import SwiftUI

/// The first launch: one question a screen at the left, what Goalong knows at the right.
struct WelcomeView: View {
    let dashboard: DashboardViewModel
    @StateObject private var model: WelcomeModel
    @ObservedObject private var center: ProfileCenter
    @ObservedObject var login = LaunchAtLoginManager.shared
    @ObservedObject var checkin = CheckinCenter.current
    @Environment(\.goalongReduceMotion) private var reduceMotion
    @FocusState var focus: WelcomeFocus?
    @State var openGoal: UUID?
    @State var showsChoices = false

    init(model dashboard: DashboardViewModel, system: WelcomeSystem? = nil, seat: WelcomePeople.Seat? = nil) {
        self.dashboard = dashboard
        let center = seat?.center ?? ProfileCenter.current
        _center = ObservedObject(wrappedValue: center)
        let system = seat == nil ? system ?? .live(dashboard) : WelcomePeople.system
        _model = StateObject(wrappedValue: WelcomeModel(system: system, center: center,
            isReview: seat?.wasDone ?? dashboard.hasFinishedWelcome, newInterface: GoalongNewInterface.current, isGuest: seat != nil,
            goals: seat.map { seat in { seat.goals } }))
    }
    /// The steps are in other files.
    var flow: WelcomeModel { model }
    var profile: MemberProfile { center.profile }

    var body: some View {
        GeometryReader { area in
            let wide = area.size.width >= 1_000 && model.step != .hello
            HStack(spacing: 0) {
                page.frame(maxWidth: .infinity, maxHeight: .infinity)
                if wide {
                    WelcomeSheet(model: model, profile: center.profile).frame(width: min(384, area.size.width * 0.34))
                        .transition(.opacity)
                }
            }
        }
        .background(HomeTheme.canvas)
        .environment(\.goalongRecordingModel, dashboard)
        .taskWhenShown(id: model.step) {
            guard model.step.isLive, model.system.isLive else { return }
            login.refresh()
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                if Task.isCancelled { return }
                model.refresh()
                if model.step == .start { login.refresh() }
            }
        }
        .sheet(isPresented: $showsChoices) {
            GoalongRecordingSetupSheet(model: dashboard) { model.refresh() }
        }
        .onAppearWhenShown {
            WelcomePeople.current.beforeLeaving = leave
            WelcomePeople.current.keepTyped = { model.saveTyped() }
        }
        .onChange(of: model.step) { _ in if model.isGuest { WelcomePeople.current.record() } }
        // Without the container, the name of the page replaces the names of the buttons under it.
        .accessibilityElement(children: .contain).accessibilityIdentifier("welcome")
    }

    @ViewBuilder private var page: some View {
        if model.isLoaded {
            VStack(spacing: 0) {
                GeometryReader { area in
                    let small = area.size.height < 640
                    ScrollViewReader { scroll in
                        ScrollView {
                            VStack(alignment: .leading, spacing: 0) {
                                WelcomeOtto(step: model.step, moves: model.system.isLive && !reduceMotion, width: small ? 60 : 88).padding(.bottom, small ? 16 : 26)
                                heading.padding(.bottom, small ? 20 : 26)
                                content
                            }
                            .id(model.step)
                            .transition(reduceMotion ? .opacity : .asymmetric(insertion: .opacity.combined(with: .offset(y: 10)), removal: .opacity))
                            .frame(maxWidth: 620, alignment: .leading)
                            .padding(.horizontal, 56).padding(.top, small ? 32 : 60).padding(.bottom, small ? 20 : 28)
                            .frame(maxWidth: .infinity, minHeight: area.size.height, alignment: .center)
                        }
                        .onChange(of: openGoal) { _ in showGoal(scroll) }
                        // The date and the reason come under the first letter.
                        .onChange(of: model.answers.goals.last?.title.isEmpty) { _ in showGoal(scroll) }
                    }
                }
                footer
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.24), value: model.step)
        } else { Color.clear.accessibilityLabel("Goalong s’ouvre") }
    }

    /// The tenth goal is written in sight, like the first.
    private func showGoal(_ scroll: ScrollViewProxy) {
        guard model.step == .goals, let last = model.answers.goals.last?.id else { return }
        let open = openGoal ?? last
        DispatchQueue.main.async { if open == last { scroll.scrollTo(Self.goalsEnd, anchor: .bottom) } else { scroll.scrollTo(open) } }
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(greeting).homeText(24, .semibold, tracking: -0.4, HomeTheme.faint)
            Text(question).homeText(24, .semibold, tracking: -0.4, HomeTheme.ink)
            if let hint { Text(hint).homeText(14, HomeTheme.muted).lineSpacing(3).padding(.top, 8) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader).accessibilityIdentifier("welcome-question-\(model.step.rawValue)")
    }

    private var greeting: String {
        let name = profile.firstName
        switch model.step {
        case .hello: return "Salut, moi c’est Otto."
        case .goals: return name.isEmpty ? "Enchanté." : "Enchanté, \(name)."
        case .day: return model.answers.goals.contains { $0.goalID != nil } ? "C’est noté." : "D’accord."
        case .sleep: return "Maintenant, la base de tout."
        case .blocks: return "Parlons de ce qui gêne."
        case .rules: return "Voilà ce que je te propose."
        case .calendar: return "Et tes rendez-vous ?"
        case .window: return "Le plus important."
        case .disk: return "Ton Mac en sait déjà un peu."
        case .start: return "On y est presque."
        case .ready: return summary.greeting
        }
    }
    private var question: String {
        switch model.step {
        case .hello: return "On met tout en place ensemble. Comment tu t’appelles ?"
        case .goals: return "Qu’est-ce que tu veux faire avancer ?"
        case .day: return "À quoi ressemble une journée normale ?"
        case .sleep: return "Quand dors-tu ?"
        case .blocks: return "Qu’est-ce qui te distrait ?"
        case .rules: return "Quelles règles veux-tu ?"
        case .calendar: return "Je peux lire ton calendrier ?"
        case .window: return "Je peux voir la fenêtre devant toi ?"
        case .disk: return "Je peux m’en servir ?"
        case .start: return "Je m’ouvre avec ton Mac ?"
        case .ready: return summary.title
        }
    }
    private var hint: String? {
        switch model.step {
        case .hello, .ready: return nil
        case .goals: return "Travail, santé, plaisir : écris ce qui compte en ce moment. Un seul suffit."
        case .day: return "Je m’en sers pour te proposer des règles aux bonnes heures."
        case .sleep: return "Je m’en sers pour calmer le Mac avant que tu te couches."
        case .blocks: return "Choisis ce qui te prend plus de temps que tu ne veux."
        case .rules where model.isGuest: return "Choisis celles que tu voudrais. Rien n’est bloqué sur ce Mac."
        case .rules: return "Chaque règle s’ajoute d’un clic. Elle reste libre : tu l’arrêtes ou tu la changes quand tu veux."
        case .calendar: return "Tes rendez-vous s’affichent dans ta journée. Je les lis sur ce Mac, je n’y change rien."
        case .window: return "C’est comme ça que je compte ton temps, et que je sais quand une règle s’applique."
        case .disk: return "Deux choses que tu peux ajouter à ton historique. Elles restent sur ce Mac."
        case .start: return "Sinon, une journée commence sans moi et tes règles attendent."
        }
    }

    @ViewBuilder private var content: some View {
        switch model.step {
        case .hello: helloStep
        case .goals: goalsStep
        case .day: dayStep
        case .sleep: sleepStep
        case .blocks: blocksStep
        case .rules: rulesStep
        case .calendar: calendarStep
        case .window: windowStep
        case .disk: diskStep
        case .start: startStep
        case .ready: readyStep
        }
        if let error = model.error ?? center.notice {
            Text(error).homeText(13, HomeTheme.error).fixedSize(horizontal: false, vertical: true).padding(.top, 16)
                .accessibilityIdentifier("welcome-error")
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 10) {
            if model.index > 0, model.step != .ready || !model.isReview {
                Button("Retour") { model.back() }.buttonStyle(HomeSecondaryButtonStyle(tall: true)).accessibilityIdentifier("welcome-back")
            }
            if model.isReview || model.isGuest {
                Button(model.isGuest && model.step == .ready ? "Terminer" : "Fermer") { close() }.buttonStyle(HomeSecondaryButtonStyle(tall: true)).keyboardShortcut(.cancelAction).accessibilityIdentifier("welcome-close")
            }
            Spacer(minLength: 12)
            if model.step == .hello, !model.isReview {
                Button("Tout passer") { model.skipAll() }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("welcome-skip-all")
            }
            if model.step != .ready, !passes {
                Button("Passer") { model.skip() }.buttonStyle(HomeLinkButtonStyle()).padding(.horizontal, 8).accessibilityIdentifier("welcome-skip")
            }
            Button(mainTitle) { model.step != .ready ? model.advance() : model.isGuest ? WelcomePeople.current.share() : open() }
                .buttonStyle(HomeMainButtonStyle()).disabled(!canContinue)
                // Return writes a goal or a site in the field: there it is not the button of the page.
                .keyboardShortcut([.goals, .blocks].contains(model.step) ? nil : .defaultAction)
                .accessibilityIdentifier("welcome-continue")
        }
        .padding(.horizontal, 56).padding(.vertical, 18)
        .overlay(alignment: .top) { HomeLine() }
        .background(HomeTheme.canvas)
    }

    private var mainTitle: String {
        if model.step == .ready { return model.isGuest ? "Créer le fichier JSON" : "Ouvrir Goalong" }
        if model.isReview, model.isChanged(model.step) || model.isProposed(model.step) { return "Enregistrer et continuer" }
        if model.isReturning { return "C’est bon" }
        return model.step == .rules && model.proposals.allSatisfy { model.state($0) == .offered } ? "Continuer sans règle" : "Continuer"
    }
    private var canContinue: Bool {
        if model.isReview { return true }
        switch model.step {
        case .hello: return !model.name.isEmpty
        case .goals: return model.answers.goals.contains { !$0.title.isEmpty }
        case .blocks: return !model.answers.sites.isEmpty || !model.typedSite.isEmpty
        case .calendar: return model.facts.hasCalendar
        case .window: return model.facts.on.contains(.localComputerHistory)
        default: return true
        }
    }
    /// Nothing to pass: the step is done, or it only shows.
    private var passes: Bool {
        if model.isReview { return !model.isProposed(model.step) }
        switch model.step {
        case .calendar, .window: return canContinue
        case .rules, .disk, .start: return true
        default: return false
        }
    }

    private func open() {
        model.finish()
        WelcomePeople.current.release()
        if !model.isReview { dashboard.selectSection(GoalongNewInterface.startSection(on: dashboard.newInterface)) }
        dashboard.dismissWelcome()
    }
    private func close() {
        leave()
        WelcomePeople.current.release()
        // Someone else answered before the person of this Mac was done: back to their own questions.
        if !model.isGuest || dashboard.hasFinishedWelcome { dashboard.dismissWelcome() }
    }
    /// What is typed is kept, and the seat is free.
    private func leave() {
        model.close()
        if model.isGuest { WelcomePeople.current.leave(isDone: model.step == .ready) }
        else if model.step == .ready { dashboard.dismissWelcome() }
    }

    var rows: [WelcomeModel.Row] {
        model.rows(login: login.isRegistered, asks: GoalongNewInterface.current && checkin.book.paused.count < CheckinKind.allCases.count)
    }
    private var summary: (greeting: String, title: String) {
        let missing = rows.filter { !$0.isDone }.count, name = profile.firstName, end = name.isEmpty ? "." : ", \(name)."
        if missing == 0 { return ("Merci\(end)", model.isGuest ? "Tes réponses sont prêtes." : "Tout est prêt.") }
        let left = missing == 1 ? "Il manque une chose." : "Il manque \(missing) choses."
        if model.isGuest { return ("Merci\(end)", left) }
        return WelcomeText.recording(model.facts).isGood ? ("Goalong marche\(end)", left) : ("Pas encore prêt\(end)", left)
    }
}

enum WelcomeFocus: Hashable { case name, goal(UUID), why(UUID), site }

/// Otto wakes up at each question, then keeps still.
struct WelcomeOtto: View {
    let step: WelcomeStep
    let moves: Bool
    var width: CGFloat = 88
    @State private var since: Date?

    var body: some View {
        Group {
            if moves, let since {
                TimelineView(.animation(minimumInterval: 1 / 60, paused: false)) { context in
                    let elapsed = context.date.timeIntervalSince(since)
                    OttoMaskDrawing(frame: OttoMask.frame(.idle, gesture: true, at: elapsed), width: width)
                }
            } else { OttoMaskDrawing(frame: OttoMask.still(.idle), width: width) }
        }
        .accessibilityHidden(true)
        .taskWhenShown(id: step) {
            guard moves else { return }
            since = Date()
            try? await Task.sleep(nanoseconds: UInt64((OttoMask.lasts(.idle, gesture: true) + 0.1) * 1_000_000_000))
            if !Task.isCancelled { since = nil }
        }
    }
}

/// « Ce que je sais de toi »: every line opens its question again.
struct WelcomeSheet: View {
    @ObservedObject var model: WelcomeModel
    let profile: MemberProfile

    private struct Part: Identifiable { let step: WelcomeStep; let title: String; let lines: [String]; var id: WelcomeStep { step } }
    private var parts: [Part] {
        let answers = model.answers, facts = model.facts, place = { (step: WelcomeStep) in model.steps.firstIndex(of: step) ?? 0 }
        let seen = { (step: WelcomeStep, saved: Bool) in saved || model.step == step || model.done.contains(step) && place(step) < model.index }
        var parts = [Part(step: .hello, title: "Toi", lines: profile.firstName.isEmpty ? [] : [profile.firstName])]
        if model.steps.contains(.goals) {
            let titles: [String] = (answers.goals.map(\.title) + model.olderGoals.map(\.title)).filter { !$0.isEmpty }
            // Five fit; above, four and how many are left.
            let lines: [String] = titles.count > 5 ? Array(titles.prefix(4)) + ["et \(titles.count - 4) de plus"] : titles
            parts.append(Part(step: .goals, title: "Tes objectifs", lines: lines))
        }
        parts.append(Part(step: .day, title: "Ta journée", lines: seen(.day, profile.day != nil)
            ? [WelcomeText.span(answers.day), WelcomeText.sentence(BlockingFormat.weekdays(Set(answers.workDays)))] : []))
        parts.append(Part(step: .sleep, title: "Ton sommeil", lines: seen(.sleep, profile.workNight != nil)
            ? ["\(WelcomeText.span(answers.workNight)) avant le travail", "\(WelcomeText.span(answers.freeNight)) avant un jour libre"] : []))
        parts.append(Part(step: .blocks, title: "Ce qui te distrait", lines: answers.sites.isEmpty ? [] : [WelcomeSite.names(answers.sites, limit: 5)]))
        parts.append(Part(step: .rules, title: "Tes règles", lines: WelcomeRule.allCases.filter { facts.rules[$0] != nil }.map(\.title)))
        guard !model.isGuest else { return parts }
        var allowed: [String] = []
        if facts.on.contains(.localComputerHistory) { allowed.append("La fenêtre devant toi") }
        if facts.on.contains(.calendar) { allowed.append("Ton calendrier") }
        if facts.on.contains(.appleScreenTime) { allowed.append("Temps d’écran") }
        if facts.on.contains(.aiConversations) { allowed.append("Tes échanges avec l’IA") }
        parts.append(Part(step: model.step == .calendar || model.step == .disk || model.step == .start ? model.step : .window, title: "Ce que je peux lire", lines: allowed))
        return parts
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Ce que je sais de toi").homeText(16, .semibold, tracking: -0.2, HomeTheme.ink)
                Text("Ça reste sur ce Mac.").homeText(13, HomeTheme.muted).padding(.top, 3).padding(.bottom, 12)
                ForEach(parts) { part in line(part) }
            }
            .padding(.horizontal, 26).padding(.top, 26).padding(.bottom, 20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .homeCard()
            .padding(.trailing, 28).padding(.leading, 4).padding(.vertical, 28)
        }
        .accessibilityIdentifier("welcome-sheet")
    }

    private func line(_ part: Part) -> some View {
        let isNow = part.step == model.step
        return Button { model.open(part.step) } label: {
            VStack(alignment: .leading, spacing: 5) {
                Text(part.title).homeText(12, .medium, isNow ? HomeTheme.ink : part.lines.isEmpty ? HomeTheme.faint : HomeTheme.muted)
                if part.lines.isEmpty {
                    Capsule().fill(HomeTheme.chip).frame(width: 60 + CGFloat(part.title.count) * 5, height: 7).padding(.top, 4)
                } else {
                    ForEach(part.lines, id: \.self) { Text($0).homeText(13, HomeTheme.ink).lineLimit(2).multilineTextAlignment(.leading) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 11)
        }
        .buttonStyle(HomeRowButtonStyle(spread: 12)).disabled(isNow || !model.canOpen(part.step))
        .accessibilityLabel(part.title + (part.lines.isEmpty ? ", pas encore répondu" : " : " + part.lines.joined(separator: ", ")))
        .accessibilityIdentifier("welcome-sheet-\(part.step.rawValue)")
    }
}

extension WelcomeRule {
    var title: String {
        switch self {
        case .work: return "Rien qui distrait pendant le travail"
        case .evening: return "Rien qui distrait le soir"
        case .red: return "Un écran plus doux le soir"
        }
    }
}
#endif
