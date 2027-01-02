#if os(macOS)
import Foundation
import SwiftUI
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// The first launch: every question, new and answered, on a Mac that is invented.
extension GalleryCatalog {
    static var onboardingEntries: [GalleryEntry] {
        func scene(_ id: String, _ step: WelcomeStep, sizes: [GallerySize] = [.fixed(1240, 790)], themes: [GalleryTheme] = GalleryTheme.standard,
                   answers: WelcomeAnswers = GalleryWelcome.answers, profile: MemberProfile = GalleryWelcome.profile, review: Bool = false,
                   facts: GalleryWelcome.Mac = .init(), login: LaunchAtLoginManager.State = .disabled, goals: GalleryGoals.State = .empty, note: String? = nil) -> GalleryEntry {
            var center: ProfileCenter?
            return GalleryEntry(id, sizes: sizes, themes: themes, clock: .injected, note: note, ready: { _ in center?.isLoaded == true }) { ctx in
                ctx.defaults.set(true, forKey: GoalongNewInterface.key)
                GoalongNewInterface.currentOverride = true
                let habits = try GalleryHabits.center(goals == .empty ? .empty : .full)
                HabitsCenter.gallery = habits; GoalsCenter.gallery = try GalleryGoals.center(goals, habits: habits)
                CheckinCenter.gallery = CheckinCenter(store: .init(directory: try GalleryWelcome.folder("welcome-checkin"), name: "checkin"), clock: { GalleryClock.now }, plan: { _, _ in })
                LaunchAtLoginManager.galleryState = login
                LaunchAtLoginManager.shared.refresh()
                let made = try GalleryWelcome.center(step, answers: answers, profile: profile)
                ProfileCenter.gallery = made; center = made
                ctx.cleanups.append {
                    HabitsCenter.gallery = nil; GoalsCenter.gallery = nil; CheckinCenter.gallery = nil; ProfileCenter.gallery = nil
                    LaunchAtLoginManager.galleryState = nil; GoalongNewInterface.currentOverride = nil
                }
                if review { ctx.defaults.set(true, forKey: "didShowLocalHistoryConsentOnboardingV5") }
                let model = try GalleryFixtures.dashboardModel(ctx, .init(showWelcome: true))
                return AnyView(WelcomeView(model: model, system: GalleryWelcome.system(facts)))
            }
        }
        /// `people` 0: a file that is refused.
        func setup(_ id: String, people: Int = 1, empty: Bool = false, placed: Bool = false) -> GalleryEntry {
            var model: WelcomeSetupModel?
            return GalleryEntry(id, sizes: [.fitWidth(560)], clock: .injected, ready: { _ in model?.phase != .reading }) { ctx in
                let profile = empty ? MemberProfile() : GalleryWelcome.profile, center = try GalleryWelcome.center(.hello, answers: WelcomeAnswers(profile), profile: profile)
                let goals = GoalsCenter(store: .init(directory: try GalleryWelcome.folder("gallery-setup-goals"), name: "goals"), clock: { GalleryClock.now })
                if !empty {
                    _ = goals.add("Courir un semi-marathon"); _ = goals.add("Lire")
                    if var run = goals.book.goals.first { run.why = "Pour voir"; goals.save(run) }
                }
                let made = WelcomeSetupModel(center: center, goals: { goals }, rules: .init(now: { _ in [:] }, isProtected: { _, _ in false }, add: { .init(profile: $1, refusal: nil) }, remove: { .init(profile: $1, refusal: nil) }))
                made.take(people == 0 ? .failure(WelcomeFile.Failure.newer) : .success(WelcomeExport(Array(GalleryWelcome.file.prefix(people)), now: GalleryClock.now)))
                if placed { center.load { made.confirm() } }
                model = made
                return AnyView(WelcomeSetupSheet(model: made, onPick: {}, onAccess: {}, onClose: {}))
            }
        }
        let blank = WelcomeAnswers(), nobody = MemberProfile()
        var full = GalleryWelcome.Mac(); full.isAllowed = true; full.isOn = true; full.calendar = .ready; full.rules = Set(WelcomeRule.allCases)
        var waiting = full; waiting.proof = WelcomeProof()
        var refused = GalleryWelcome.Mac(); refused.calendar = .permissionDenied
        var part = full; part.calendar = .noData; part.isAllowed = false; part.isOn = false; part.rules = [.work]
        var late = GalleryWelcome.answers; late.workNight = .init(start: 60, end: 7 * 60); late.freeNight = .init(start: 2 * 60, end: 10 * 60)
        let small: [GallerySize] = [.fixed(900, 620)]
        return [
            scene("onboarding/prenom", .hello, answers: blank, profile: nobody),
            scene("onboarding/prenom-900", .hello, sizes: small, answers: blank, profile: nobody),
            scene("onboarding/objectifs-vide", .goals, answers: blank),
            scene("onboarding/objectifs", .goals),
            scene("onboarding/objectifs-900", .goals, sizes: small),
            scene("onboarding/objectifs-dix", .goals, answers: GalleryWelcome.ten, note: "Dix objectifs : le dernier est ouvert."),
            scene("onboarding/objectifs-mots", .goals, answers: GalleryWelcome.words, note: "Un objectif trop long, et une raison écrite avec ses mots."),
            scene("onboarding/journee", .day),
            scene("onboarding/journee-900", .day, sizes: small),
            scene("onboarding/sommeil", .sleep),
            scene("onboarding/sommeil-court", .sleep, answers: late),
            scene("onboarding/distractions", .blocks),
            scene("onboarding/distractions-900", .blocks, sizes: small),
            scene("onboarding/regles", .rules),
            scene("onboarding/regles-ajoutees", .rules, answers: late, facts: full, note: "Deux ajoutées, une à mettre à jour après un changement d’heures."),
            scene("onboarding/calendrier", .calendar),
            scene("onboarding/calendrier-refuse", .calendar, facts: refused),
            scene("onboarding/calendrier-connecte", .calendar, facts: full),
            scene("onboarding/acces", .window),
            scene("onboarding/acces-900", .window, sizes: small),
            scene("onboarding/acces-preuve-attendue", .window, facts: waiting),
            scene("onboarding/acces-preuve", .window, facts: full),
            scene("onboarding/disque", .disk),
            scene("onboarding/ouverture", .start),
            scene("onboarding/ouverture-accord", .start, login: .requiresApproval),
            scene("onboarding/pret-manque", .ready, facts: part),
            scene("onboarding/pret", .ready, themes: GalleryTheme.withContrast, facts: full, login: .enabled, goals: .full),
            scene("onboarding/pret-900", .ready, sizes: small, facts: part),
            scene("onboarding/revoir", .hello, review: true, facts: full, login: .enabled, goals: .full, note: "« Revoir le démarrage » : chaque réponse est enregistrée, aucune règle n’est ajoutée sans un clic."),
            GalleryEntry("onboarding/partage", sizes: [.fitWidth(520)], clock: .injected, ready: { _ in ProfileCenter.gallery?.isLoaded == true }) { ctx in
                try GalleryWelcome.people(ctx)
                return AnyView(WelcomePeopleSheet(onAnswer: { _ in }, onClose: {}))
            },
            GalleryEntry("onboarding/partage-json", sizes: [.fitWidth(520)], clock: .injected, ready: { _ in ProfileCenter.gallery?.isLoaded == true }) { ctx in
                try GalleryWelcome.people(ctx)
                return AnyView(WelcomePeopleSheet(onAnswer: { _ in }, onClose: {}, file: WelcomeExport(WelcomePeople.current.people.map(\.reply), now: GalleryClock.now)))
            },
            setup("onboarding/fichier-neuf", empty: true), setup("onboarding/fichier-rempli"), setup("onboarding/fichier-personnes", people: 2),
            setup("onboarding/fichier-refus", people: 0), setup("onboarding/fichier-place", empty: true, placed: true),
        ]
    }
}

@MainActor enum GalleryWelcome {
    struct Mac {
        var isAllowed = false
        var isOn = false
        var calendar = GoalongSystemSourceStatus.noData
        var rules: Set<WelcomeRule> = []
        var proof = WelcomeProof(window: GalleryClock.now.addingTimeInterval(-4), input: GalleryClock.now.addingTimeInterval(-60))
    }

    static let answers: WelcomeAnswers = {
        var value = WelcomeAnswers()
        value.firstName = "Alex"
        value.goals = [WelcomeGoal(text: "sortir mon projet", when: .months, count: 6, why: "Pour la liberté"),
                       WelcomeGoal(text: "courir un semi-marathon d’ici juin", why: "Pour ma santé")]
        value.sites = ["youtube.com", "instagram.com", "tiktok.com", "x.com", "lequipe.fr"]
        return value
    }()
    static let ten: WelcomeAnswers = {
        var value = answers
        value.goals = ["sortir mon projet d’ici juin", "courir un semi-marathon", "lire 12 livres", "dormir avant minuit", "appeler mes parents chaque semaine", "apprendre l’espagnol",
                       "mettre 3000 € de côté", "cuisiner le soir", "voir mes amis", "ranger mes photos"].map { WelcomeGoal(text: $0) }
        return value
    }()
    static let words: WelcomeAnswers = {
        var value = answers
        value.goals = [WelcomeGoal(text: "apprendre à jouer du piano assez bien pour accompagner ma sœur à la fête de la musique du village en juin prochain"),
                       WelcomeGoal(text: "courir un semi-marathon", why: "J’en rêve depuis dix ans et je veux le faire avec mon frère avant ses quarante ans, pour ma santé")]
        return value
    }()
    /// A file of two people.
    static let file: [WelcomeReply] = {
        var zoe = WelcomeReply(), sam = WelcomeReply()
        zoe.firstName = "Zoé"; zoe.workDays = ["lundi", "mardi", "jeudi"]; zoe.workHours = .init(start: "09:30", end: "17:30"); zoe.sleepBeforeWork = .init(bed: "23:00", wake: "07:00")
        zoe.distractions = [.init(name: "YouTube", site: "youtube.com"), .init(name: "Chess.com", site: "chess.com")]
        zoe.goals = [.init(title: "Courir un semi-marathon", why: "Pour ma santé", due: "2027-06-30", doneWhen: "La ligne passée", side: .health, kind: .finish,
                           measure: .init(unit: "km", target: 21), subgoals: [.init(title: "Courir trois fois par semaine", side: .health, kind: .ongoing)], actions: [.init(title: "S’inscrire")]),
                     .init(title: "Lire", kind: .finish)]
        zoe.rules = [.init(rule: "work", title: WelcomeRule.work.title, times: [.init(days: ["lundi", "mardi", "jeudi"], start: "09:30", end: "17:30")])]
        sam.firstName = "Sam"
        return [zoe, sam]
    }()
    static let profile: MemberProfile = {
        var value = MemberProfile()
        value.firstName = "Alex"; value.workDays = answers.workDays; value.day = answers.day
        value.workNight = answers.workNight; value.freeNight = answers.freeNight; value.sites = answers.sites
        return value
    }()

    static func folder(_ name: String) throws -> URL {
        let support = AppPaths.applicationSupportDirectory
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        let real = realpath(support.path, nil).map { pointer -> String in defer { free(pointer) }; return String(cString: pointer) }
        let folder = URL(fileURLWithPath: real ?? support.path, isDirectory: true).appendingPathComponent(name, isDirectory: true)
        if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
        return folder
    }
    static func center(_ step: WelcomeStep, answers: WelcomeAnswers, profile: MemberProfile) throws -> ProfileCenter {
        let folder = try folder("gallery-profile")
        let profiles = PageFileStore<MemberProfile>(directory: folder, name: "profile"), drafts = PageFileStore<WelcomeDraft>(directory: folder, name: "welcome")
        try profiles.save(profile)
        try drafts.save(WelcomeDraft(step: step.rawValue, done: WelcomeStep.allCases.prefix { $0 != step }.map(\.rawValue), answers: answers))
        return ProfileCenter(profiles: profiles, drafts: drafts)
    }
    /// The person of this Mac, and two others who answered on it.
    static func people(_ ctx: GalleryContext) throws {
        let root = try folder("gallery-people"), store = PageFileStore<WelcomePeopleBook>(directory: root, name: "people")
        var zoe = WelcomePerson(isDone: true), sam = WelcomePerson()
        var other = profile; other.firstName = "Zoé"; other.sites = ["youtube.com", "chess.com"]
        zoe.reply = WelcomeReply(other, goals: GoalBook(), rules: [.work: [.init(days: [1, 2, 3, 4, 5], start: 540, end: 1_080)]])
        var begun = MemberProfile(); begun.firstName = "Sam"
        sam.reply = WelcomeReply(begun, goals: GoalBook(), rules: [:])
        try store.save(WelcomePeopleBook(people: [zoe, sam]))
        WelcomePeople.gallery = WelcomePeople(root: root)
        ProfileCenter.gallery = try center(.ready, answers: answers, profile: profile)
        ctx.cleanups.append { WelcomePeople.gallery = nil; ProfileCenter.gallery = nil }
    }
    static func system(_ mac: Mac) -> WelcomeSystem {
        let hours = Dictionary(uniqueKeysWithValues: WelcomeProposal.all(answers).map { ($0.rule, $0.hours) })
        return WelcomeSystem(
            check: { capability, done in done(mac.isAllowed ? .ready : capability == .localComputerHistory ? .accessibility : capability == .aiConversations ? .ready : .fullDiskAccess) },
            openAccess: { _, _ in }, isOn: { capability in mac.isOn && (capability != .calendar || mac.calendar == .ready) }, enable: { _ in nil }, restart: { _ in },
            proof: { mac.proof },
            recorded: { RecordingSignal.allCases.map { $0.title.prefix(1).lowercased() + $0.title.dropFirst() } + ["texte affiché à l’écran"] }, isPaused: { false }, resume: {}, calendar: { mac.calendar }, askCalendar: { mac.calendar },
            events: {
                let now = GalleryClock.now
                return [("Réunion d’équipe", 1), ("Revue de design", 3), ("Dentiste", 5), ("Appel avec Léa", 7)].map { title, hour in
                    GoalongCalendarEvent(id: title, start: now.addingTimeInterval(Double(hour) * 3_600), end: now.addingTimeInterval(Double(hour) * 3_600 + 1_800),
                                         allDay: false, availability: 0, title: title, calendarName: "Travail", attendeeCount: 0)
                }
            },
            openCalendar: {}, rules: { _ in hours.filter { mac.rules.contains($0.key) } },
            addRule: { _, profile in .init(profile: profile, refusal: nil) }, removeRule: { _, profile in .init(profile: profile, refusal: nil) }, isLive: false)
    }
}
#endif
