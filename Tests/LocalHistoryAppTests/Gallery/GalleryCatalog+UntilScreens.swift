#if os(macOS)
import SwiftUI
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// T-deblocage D1b-3: the rules « tant que je n’ai pas fait… » in the page « Blocage », and on the screen of a blocked app or site.
extension GalleryCatalog {
    static var untilScreenEntries: [GalleryEntry] {
        let F = GalleryFixtures.self
        let ruleID = UUID(uuidString: "00000000-0000-0000-0000-0000000000D0")!
        func new(_ ctx: GalleryContext) {
            ctx.defaults.set(true, forKey: GoalongNewInterface.key)
            GoalongNewInterface.currentOverride = true
            ctx.cleanups.append { GoalongNewInterface.currentOverride = nil }
        }
        // MARK: The page
        func rule(_ number: Int, _ thing: String, kind: BlockUntilThing.Kind = .habit, per: BlockUntilThing.Per = .day, amount: Int = 1, list: UUID) -> BlockUntilRule {
            var rule = BlockUntilRule(id: UUID(uuidString: "00000000-0000-0000-0000-0000000000E\(number)")!, listIDs: [list],
                                      things: [BlockUntilThing(kind: kind, id: thing, amount: amount, per: per)])
            rule.passes = BlockPasses(id: rule.id)
            return rule
        }
        func page(_ id: String, width: CGFloat = 1_000, _ rules: [BlockUntilRule], skipped: UUID? = nil, unreadable: Int = 0) -> GalleryEntry {
            panel("tant-que-page/" + id, width: width, height: 700, clock: .injected) { ctx in
                new(ctx)
                let now = F.sunday, calendar = GalleryClock.calendar
                let today = BlockUntilDay.key(BlockUntilDay.civil(at: now, calendar: calendar), calendar: calendar)
                var social = F.socialList, video = F.videoList
                social.program = BlockProgram(); video.program = BlockProgram()
                var document = BlockingDocument(lists: [social, video, F.focusList])
                document.untilRules = rules.map(BlockUntilEntry.rule) + Array(repeating: BlockUntilEntry.unreadable(.object(["id": .int(1)])), count: unreadable)
                if let skipped { document.programSkips = [skipped: BlockUntilDay.end(of: BlockUntilDay.civil(at: now, calendar: calendar), calendar: calendar)] }
                let blocking = BlockingController(document: document, clock: { now }, calendar: calendar, continuous: { now.timeIntervalSince1970 }, runningApps: F.noApps)
                blocking.untilFacts = { thing in
                    if thing.kind.isMeasured {
                        return .known(BlockUntilProgress(title: "", source: .measured, measures: [today: .init(value: thing.countsMinutes ? 38 : 1)], blind: thing.kind == .work ? .paused : nil))
                    }
                    switch thing.id {
                    case "run": return .known(BlockUntilProgress(title: "Courir"))
                    case "read": return .known(BlockUntilProgress(title: "Lire", doneDays: [today]))
                    case "swim": return .known(BlockUntilProgress(title: "Nager", weekdays: [BlockingSchedule.isoWeekday(now, calendar: calendar) % 7 + 1]))
                    case "morning": return .known(BlockUntilProgress(title: "Routine du matin", steps: 7, place: .init(day: today, step: 3)))
                    default: return .missing
                    }
                }
                blocking.refresh()
                return AnyView(BlocagePageNew(blocking: blocking, braise: nil, focus: nil, now: now))
            }
        }
        var limited = rule(1, "run", per: .week, amount: 3, list: F.socialID)
        limited.limitMinute = 20 * 60; limited.weekdays = Set(1...7)
        let morning = rule(2, "morning", kind: .routine, list: F.videoID), read = rule(3, "read", list: F.videoID)
        let swim = rule(4, "swim", list: F.socialID), gone = rule(5, "gone", list: F.socialID), skipped = rule(6, "run", list: F.videoID)
        var locked = rule(7, "run", list: F.socialID)
        locked.lock = .locked; locked.limitMinute = 18 * 60; locked.passes = nil

        // T-deblocage D2: several things, and what the Mac measures.
        var several = rule(8, "run", list: F.socialID), either = rule(9, "run", list: F.videoID), work = rule(0, "run", list: F.videoID)
        several.things += [.work(60), .training()]; either.things += [.sessions(2)]; either.need = .any; work.things = [.work(60)]

        // MARK: The screens
        let next = GalleryClock.at(4, 0, dayOffset: 7), limit = GalleryClock.at(20, 0)
        func pass(_ left: Int = 1, day: Bool = true, _ refusal: String? = nil) -> BlockPassOffer {
            BlockPassOffer(blockID: ruleID, left: left, next: next, isDay: day, refusal: refusal)
        }
        func habit(_ pass: BlockPassOffer?, progress: String? = "1 fois sur 3 cette semaine", marked: Bool = false, limit: Date? = nil) -> BlockScreenOffer {
            BlockScreenOffer(listID: F.socialID, until: BlockUntilOffer(ruleID: ruleID, line: "Courir d’abord", progress: progress, canDeclare: true, isMarked: marked, limit: limit, pass: pass))
        }
        let morningID = UUID(uuidString: "00000000-0000-0000-0000-0000000000D1")!
        func steps(_ steps: [BlockUntilStep], any: Bool = false, line: String? = nil, _ pass: BlockPassOffer?, limit: Date? = nil) -> BlockScreenOffer {
            BlockScreenOffer(listID: F.socialID, until: BlockUntilOffer(ruleID: ruleID, line: line ?? (any ? "D’abord, une au choix" : "D’abord, tout ça"), canDeclare: false,
                                                                        limit: limit, pass: pass, steps: steps, isAny: any))
        }
        let ran = BlockUntilStep(thing: .init(kind: .habit, id: "run"), title: "Courir", isDone: true, detail: "fait")
        let toRun = BlockUntilStep(thing: .init(kind: .habit, id: "run"), title: "Courir", canDeclare: true)
        let hour = BlockUntilStep(thing: .work(60), title: "1 h de travail", detail: "38 min sur 1 h")
        let paused = BlockUntilStep(thing: .work(60), title: "1 h de travail", detail: "38 min sur 1 h", reason: BlockUntilBlind.paused.text, canDeclare: true, canResume: true)
        let unseen = BlockUntilStep(thing: .work(600, per: .week), title: "10 h de travail", detail: "6 h 40 sur 10 h cette semaine", reason: BlockUntilBlind.unseen.text, canDeclare: true)
        let workout = BlockUntilStep(thing: .training(), title: "1 entraînement")
        let begun = BlockUntilStep(thing: .init(kind: .routine, id: morningID.uuidString), title: "Routine du matin", detail: "étape 3 sur 7", routineID: morningID, hasBegun: true)
        let long = BlockUntilStep(thing: .init(kind: .habit, id: "long"), title: "Ranger le bureau, préparer les affaires du lendemain et relire la liste de la semaine",
                                  detail: "2 fois sur 3 cette semaine", canDeclare: true)
        func routine(begun: Bool) -> BlockScreenOffer {
            BlockScreenOffer(listID: F.socialID, until: BlockUntilOffer(ruleID: ruleID, line: "Ta routine du matin d’abord", progress: begun ? "étape 3 sur 7" : nil,
                                                                        canDeclare: false, routineID: UUID(), hasBegun: begun, pass: pass()))
        }
        func said(_ screen: BlockScreenOffer, _ text: String?) -> BlockScreenAnswer? { text.map { BlockScreenAnswer(asked: screen, screen: screen, said: $0) } }
        func app(_ id: String, _ screen: BlockScreenOffer, themes: [GalleryTheme] = GalleryTheme.standard, asks: Bool = false, says: String? = nil,
                 others: Bool = false, returnName: String? = "Notes", code: Bool = false) -> GalleryEntry {
            panel("tant-que-ecran/app-" + id, width: 1_240, height: 900, themes: themes, clock: .injected) { ctx in
                new(ctx)
                return AnyView(CoveredAppShield(presentation: CoveredAppPresentation(appName: "Musique", bundleIdentifier: "com.apple.Music", listName: "Jeux",
                                                                                     end: GalleryClock.at(20, 0), lock: .free, returnName: returnName, screen: screen),
                                                release: { _, _ in .ok }, answer: said(screen, says), asksPass: asks, startsWithCode: code, othersOpen: others))
            }
        }
        func site(_ id: String, _ screen: BlockScreenOffer, themes: [GalleryTheme] = GalleryTheme.standard, asks: Bool = false, says: String? = nil,
                  reason: BlockingVeilPresentation.Reason = .site("chess.com"), others: Bool = false, pauses: Bool = false,
                  width: CGFloat = 1_240, height: CGFloat = 900) -> GalleryEntry {
            panel("tant-que-ecran/site-" + id, width: width, height: height, themes: themes, clock: .injected) { ctx in
                new(ctx)
                var value = BlockingVeilPresentation(reason: reason, listName: "Jeux", start: GalleryClock.at(4, 0), end: GalleryClock.at(20, 0), lock: .free, screen: screen)
                if pauses { value.breakMinutes = 5; value.breaksLeft = 2; value.graceMinutes = 2 }
                return AnyView(BlockedSiteVeil(presentation: value, now: GalleryClock.at(15, 10), onNote: {}, answer: said(screen, says), asksPass: asks, othersOpen: others))
            }
        }
        let hours = BlockScreenOffer(listID: F.socialID, pass: pass(2, day: false))
        let none = "Plus de passage. Le prochain : \(HomeDate.text(next, "EEEE d MMMM"))."
        // B1: « Autres choix » open, with every way at once, then with none of a rule.
        func whole(_ screen: BlockScreenOffer) -> BlockScreenOffer {
            var screen = screen
            screen.codeRelease = true
            screen.openActions = [BlockOpenAction(id: ruleID, title: "Ouvrir le plan de la semaine", url: "https://example.com")]
            return screen
        }
        let everything = whole(steps([long, begun, paused], pass(), limit: limit)), plain = BlockScreenOffer(listID: F.socialID), coded = BlockScreenOffer(listID: F.socialID, codeRelease: true)
        let choices: [GalleryEntry] = [
            // D70: the password is in sight on the closed screen.
            app("code", coded), app("code-saisie", coded, code: true), site("code", coded),
            app("autres", steps([ran, hour, toRun], pass()), themes: GalleryTheme.withContrast, others: true), app("autres-tout", everything, others: true, returnName: nil),
            app("autres-routine", routine(begun: true), others: true), app("autres-code", whole(habit(pass())), code: true), app("autres-vide", plain, others: true),
            site("autres", steps([ran, hour, toRun], pass()), themes: GalleryTheme.withContrast, others: true), site("autres-tout", everything, others: true, pauses: true),
            site("autres-petite-fenetre", everything, others: true, pauses: true, width: 700, height: 480), site("vide", plain),
        ]
        let things: [GalleryEntry] = [
            page("plusieurs", [several, either, work]), page("plusieurs-836", width: 836, [several, either]),
            app("tout", steps([ran, hour, workout], pass()), themes: GalleryTheme.withContrast), app("une-au-choix", steps([toRun, hour], any: true, pass(), limit: limit)),
            app("mesure-seule", steps([hour], line: "1 h de travail d’abord", pass())), app("en-pause", steps([ran, paused], pass())),
            app("pas-verifiable", steps([unseen, begun], pass(0, none))), app("tout-long", steps([long, begun, paused], pass(), limit: limit)),
            app("verifie", steps([ran, hour], pass()), says: BlockingUntilWords.checked),
            site("tout", steps([ran, hour, workout], pass()), themes: GalleryTheme.withContrast), site("une-au-choix", steps([toRun, hour], any: true, pass())),
            site("tout-long", steps([long, begun, paused], pass(), limit: limit)), site("lecture", steps([ran, hour], pass()), says: BlockingUntilWords.checking),
        ]
        let one: [GalleryEntry] = [
            page("en-cours", [limited, morning]), page("etats", [read, swim, gone, skipped], skipped: skipped.id, unreadable: 1),
            page("etats-836", width: 836, [limited, read, gone]), page("verrouille", [locked]), page("illisible", [], unreadable: 2),
            app("habitude", habit(pass()), themes: GalleryTheme.withContrast), app("habitude-jour", habit(nil, progress: nil, limit: limit)),
            app("habitude-deja-faite", habit(pass(), marked: true)), site("habitude-deja-faite", habit(pass(), marked: true)),
            app("routine", routine(begun: true)), app("routine-a-commencer", routine(begun: false)),
            app("passer", habit(pass()), asks: true), app("passage-zero", habit(pass(0, none))),
            app("passage-inutile", habit(pass(1, "Une autre règle garde Musique fermé jusqu’à 06:00."))),
            app("refus", habit(pass()), says: BlockingUntilWords.lost), app("heures-fixes", hours), app("heures-fixes-passer", hours, asks: true),
            site("habitude", habit(pass(), limit: limit), themes: GalleryTheme.withContrast), site("routine", routine(begun: true)),
            site("passer", habit(pass(2)), asks: true), site("passage-zero", habit(pass(0, none))), site("heures-fixes", hours),
            site("note", habit(pass()), says: "C’est noté. Une journée compte une seule fois."),
            site("navigateur", habit(nil), reason: .unsupportedBrowser("Orion")),
        ]
        return choices + things + one
    }
}
#endif
