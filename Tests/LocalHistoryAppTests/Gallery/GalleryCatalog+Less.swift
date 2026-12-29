#if os(macOS)
import Foundation
import SwiftUI
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// T-portage L2: « Moins de » in Objectifs, its sheet and its banner; the programmes on the page of a goal.
extension GalleryCatalog {
    static var lessEntries: [GalleryEntry] {
        func use(_ state: GalleryLess.State, goals: GalleryGoals.State = .full, rounds: GalleryRounds.State = .none, limits: Bool = true, _ ctx: GalleryContext) throws {
            let habits = try GalleryHabits.center(goals == .empty ? .empty : .full)
            HabitsCenter.gallery = habits
            GoalsCenter.gallery = try GalleryGoals.center(goals, habits: habits)
            LessCenter.gallery = try GalleryLess.center(state)
            let programmes = try GalleryRounds.center(rounds)
            if let goal = GoalsCenter.current.book.goals.first(where: { $0.title.hasPrefix("Lancer la plateforme") }) {
                programmes.change { book in for index in book.rounds.indices { book.rounds[index].goalID = goal.id } }
            }
            RoundsCenter.gallery = programmes
            HomeModel.gallery = limits ? try GalleryHomeFixtures.make(.full) : HomeModel.Gallery()
            ctx.defaults.set(true, forKey: GoalongNewInterface.key)
            GoalongNewInterface.currentOverride = true
            ctx.cleanups.append {
                HabitsCenter.gallery = nil; GoalsCenter.gallery = nil; LessCenter.gallery = nil; RoundsCenter.gallery = nil; HomeModel.gallery = nil
                GoalongNewInterface.currentOverride = nil; GoalsPage.gallerySentence = nil; GoalsPage.galleryOpens = nil
            }
        }
        func page(_ id: String, _ state: GalleryLess.State, goals: GalleryGoals.State = .empty, limits: Bool = true, width: CGFloat = 1_240,
                  themes: [GalleryTheme] = GalleryTheme.standard, sentence: String? = nil, note: String? = nil) -> GalleryEntry {
            dashboard("objectifs/" + id, section: .goals, sizes: [.full(width)], themes: themes, note: note, prepare: { ctx in
                try use(state, goals: goals, limits: limits, ctx)
                GoalsPage.gallerySentence = sentence
            })
        }
        func programmes(_ id: String, _ rounds: GalleryRounds.State, width: CGFloat = 1_240) -> GalleryEntry {
            dashboard("objectifs/" + id, section: .goals, sizes: [.full(width)], prepare: { ctx in
                try use(.none, rounds: rounds, ctx)
                GoalsPage.galleryOpens = { center in center.book.goals.first { $0.title.hasPrefix("Lancer la plateforme") }?.id }
            })
        }
        func sheet(_ id: String, _ state: GalleryLess.State = .full, blocks: Bool = false, isOff: Bool = false, themes: [GalleryTheme] = GalleryTheme.standard,
                   _ draft: @escaping @MainActor (LessCenter) -> LessDraft) -> GalleryEntry {
            panel("objectifs/" + id, width: LessSheet.width, themes: themes, clock: .injected) { ctx in
                try use(state, ctx)
                return AnyView(LessSheet(draft: draft(.current), less: .current, blocking: isOff ? nil : GoalsLimits.live, blocks: blocks) {})
            }
        }
        return [
            page("moins", .full, themes: GalleryTheme.withContrast), page("moins-900", .full, width: 900),
            page("moins-vide", .none, limits: false, note: "Aucun objectif, aucun maximum : une seule ligne pour en créer un."),
            page("moins-avec-objectifs", .full, goals: .full),
            page("moins-sans-mesure", .unmeasured, limits: false, note: "Goalong n’a rien vu aujourd’hui : « Pas de mesure », jamais zéro."),
            page("moins-long", .long, limits: false), page("moins-long-900", .long, limits: false, width: 900),
            page("moins-phrase", .none, goals: .full, sentence: "au plus 30 min de TikTok par jour"),
            page("moins-abime", .damaged),
            sheet("moins-fiche-nouvelle") { _ in LessDraft() },
            sheet("moins-fiche-phrase") { _ in LessDraft(thing: .site("tiktok.com"), minutes: 30) },
            sheet("moins-fiche-bloquer", blocks: true) { _ in LessDraft(thing: .site("tiktok.com"), minutes: 30) },
            sheet("moins-fiche-blocage-eteint", blocks: true, isOff: true) { _ in LessDraft(thing: .site("tiktok.com"), minutes: 30) },
            sheet("moins-fiche", themes: GalleryTheme.withContrast) { LessDraft(limitID: $0.book.limits.first?.id) },
            sheet("moins-fiche-sans-mesure", .unmeasured) { LessDraft(limitID: $0.book.limits.first?.id) },
            panel("objectifs/moins-banniere", width: MomentNoticeBanner.size.width + 40, themes: GalleryTheme.withContrast, clock: .injected) { ctx in
                try use(.full, ctx)
                let notice = MomentNotice(what: .less(UUID()), day: HabitDay(GalleryClock.now), due: GalleryClock.now, title: "\(LessText.minutes(31)) sur youtube.com aujourd’hui",
                                          detail: "Ton maximum : \(LessText.minutes(30)) par jour")
                return AnyView(MomentNoticeBanner(notice: notice, canWait: false) { _ in }.padding(20).background(HomeTheme.canvas))
            },
            programmes("programmes", .current), programmes("programmes-900", .current, width: 900),
            programmes("programmes-retard", .late), programmes("programmes-long", .long),
        ]
    }
}

/// Maximums at the gallery's own Friday. The days are given: nothing is read on this Mac.
@MainActor enum GalleryLess {
    enum State { case full, none, long, unmeasured, damaged }

    static func center(_ state: State) throws -> LessCenter {
        let support = AppPaths.applicationSupportDirectory
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        // The store follows no symbolic link: the HOME under `/tmp` goes through `realpath`.
        let real = realpath(support.path, nil).map { pointer -> String in defer { free(pointer) }; return String(cString: pointer) }
        let directory = URL(fileURLWithPath: real ?? support.path, isDirectory: true).appendingPathComponent("gallery-less", isDirectory: true)
        if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
        let store = PageFileStore<LessBook>(directory: directory, name: "less"), today = HabitDay(GalleryClock.now)
        var book = LessBook()
        func add(_ thing: LessThing, _ minutes: Int, ago: Int = 20) { book.limits.append(LessLimit(thing: thing, minutes: minutes, created: today - ago)) }
        if state != .none {
            add(.site("youtube.com"), 30, ago: 6); add(.site("reddit.com"), 20); add(LessThing(name: "Messages", bundle: "com.apple.MobileSMS"), 45, ago: 0)
        }
        if state == .long {
            add(.site("une-adresse-de-site-vraiment-tres-longue-qui-ne-tient-pas.example.com"), 1_430)
            add(LessThing(name: "Une app avec un nom beaucoup trop long pour une seule ligne", bundle: "test.long"), 75)
            for host in ["x.com", "instagram.com", "facebook.com", "tiktok.com", "netflix.com"] { add(.site(host), 15) }
        }
        try store.save(book)
        if state == .damaged {
            book.limits.removeLast(); try store.save(book)
            try Data("{\"version\":1,\"limits\":[".utf8).write(to: directory.appendingPathComponent("less.json"))
        }
        func day(_ youtube: Double, _ reddit: Double, unseen: Double = 0) -> LessReading {
            LessReading(isMeasured: true, unseen: unseen * 60,
                        apps: ["com.apple.MobileSMS": .init(name: "Messages", seconds: 540), "test.long": .init(name: "Une app", seconds: 4_500), "com.apple.dt.Xcode": .init(name: "Xcode", seconds: 7_200)],
                        sites: ["youtube.com": youtube * 60, "reddit.com": reddit * 60, "github.com": 1_900, "x.com": 960])
        }
        let missing = LessReading()
        let days: [HabitDay: LessReading] = [
            today: state == .unmeasured ? missing : day(18, 26), today - 1: day(24, 12), today - 2: day(42, 30), today - 3: missing,
            today - 4: day(11, 5, unseen: 90), today - 5: day(29, 19), today - 6: day(35, 0), today - 7: day(20, 8),
        ]
        return LessCenter(store: store, clock: { GalleryClock.now }, readings: days) { days[$0] }
    }
}
#endif
