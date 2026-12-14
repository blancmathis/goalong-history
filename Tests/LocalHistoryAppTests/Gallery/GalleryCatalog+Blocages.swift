#if os(macOS)
import Foundation
import SwiftUI
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// The one page « Blocages » and its rule editor (docs/spec-blocages-20261110.md), on the gallery clock.
/// The lists, the sessions and the red screen come from the fixtures of their old pages.
extension GalleryCatalog {
    /// Three prepared sessions (T-050 B2a), in the context's own defaults: the last one relaunched with ⌃⌥⌘R.
    @MainActor static func preparedSessions(_ ctx: GalleryContext) -> PreparedSessionStore {
        let F = GalleryFixtures.self, store = ctx.keep(PreparedSessionStore(defaults: ctx.defaults))
        var morning = PreparedSession(id: UUID(uuidString: "00000000-0000-0000-0000-0000000000B1")!, name: "Écriture du matin")
        morning.span = .minutes(90); morning.listIDs = [F.socialID, F.videoID]; morning.red = true
        var pomodoro = PreparedSession(id: UUID(uuidString: "00000000-0000-0000-0000-0000000000B2")!, name: "Relecture")
        pomodoro.pomodoro = true; pomodoro.cycles = 4; pomodoro.intent = "Relire les épreuves"
        pomodoro.listIDs = [F.socialID]; pomodoro.lock = .locked
        var evening = PreparedSession(id: UUID(uuidString: "00000000-0000-0000-0000-0000000000B3")!, name: "Soirée sans écran")
        evening.span = .until(minute: 22 * 60); evening.wholeMac = true; evening.lock = .locked
        [morning, pomodoro, evening].forEach(store.save)
        store.recordLast(morning); store.setShortcut(.controlOptionCommandS)
        return store
    }

    static var blocagesEntries: [GalleryEntry] {
        let F = GalleryFixtures.self
        func page(_ id: String, height: CGFloat, themes: [GalleryTheme] = GalleryTheme.standard,
                  _ make: @escaping @MainActor (GalleryContext) throws -> BlocagesPageContent) -> GalleryEntry {
            panel(id, width: 900, height: height, themes: themes, clock: .injected) { ctx in AnyView(try make(ctx)) }
        }
        /// The real editor, without the height limit of its sheet, so the capture shows the whole form.
        func sheet(_ id: String, _ make: @escaping @MainActor (GalleryContext) throws -> BlockRuleEditor) -> GalleryEntry {
            panel(id, width: BlockRuleEditor.width, clock: .injected) { ctx in AnyView(try make(ctx)) }
        }
        @MainActor func rule(_ blocking: BlockingController, _ braise: BraiseController?) throws -> BlockRule {
            guard let rule = BlockRules.current(blocking: blocking, braise: braise, now: F.sunday).first else {
                throw CocoaError(.coderValueNotFound)
            }
            return rule
        }
        @MainActor func prepared(_ ctx: GalleryContext) -> PreparedSessionStore { preparedSessions(ctx) }
        return [
            // T-050 B2a: « Relancer la dernière séance » and the prepared sessions under « Lancer une séance… ».
            page("blocages/seances-preparees", height: 1_600) { ctx in
                BlocagesPageContent(blocking: F.blockingIdle(), braise: try braise(ctx),
                                    focus: try GalleryConcentrationFixtures().empty(), now: F.sunday, measures: [],
                                    sessionDraft: FocusComposerDraft(), preparedStore: prepared(ctx))
            },
            // A prepared session open again: its name, its « Quand » alone, « Supprimer » and « Enregistrer ».
            sheet("blocages/editeur-seance-preparee") { ctx in
                let store = prepared(ctx)
                return BlockRuleEditor(subject: .prepared(store.document.sessions[0]), blocking: F.blockingIdle(),
                                       braise: try braise(ctx), focus: nil, now: F.sunday, maxHeight: 4_000,
                                       sessionDraft: FocusComposerDraft(), preparedStore: store, onClose: {})
            },
            // A new member: no list, no rule, the red screen never used, Concentration off.
            page("blocages/vide", height: 1_000, themes: GalleryTheme.withContrast) { _ in
                BlocagesPageContent(blocking: F.blockingEmpty(), braise: nil, focus: nil, now: F.blockingNow)
            },
            // Every module off: the page still says what each part is and how to turn it on.
            page("blocages/modules-coupes", height: 900) { _ in
                BlocagesPageContent(blocking: nil, braise: nil, focus: nil, now: F.blockingNow)
            },
            // At rest on Sunday: the rules by the clock, the red screen on by hand, the sessions folded.
            page("blocages/regles", height: 1_600, themes: GalleryTheme.withContrast) { ctx in
                BlocagesPageContent(blocking: F.blockingIdle(), braise: try braise(ctx),
                                    focus: try GalleryConcentrationFixtures().empty(), now: F.sunday, measures: [],
                                    sessionDraft: FocusComposerDraft())
            },
            // Monday 15:10: a locked block runs and the weekday rule runs under it.
            page("blocages/blocage-en-cours", height: 1_600) { _ in
                BlocagesPageContent(blocking: F.blockingActive(), braise: nil, focus: nil, now: F.blockingNow)
            },
            page("blocages/mot-de-passe", height: 1_600) { _ in
                BlocagesPageContent(blocking: F.blockingGuarded(), braise: nil, focus: nil, now: F.blockingNow)
            },
            page("blocages/seance-en-cours", height: 1_600) { _ in
                let fixtures = GalleryConcentrationFixtures()
                return BlocagesPageContent(blocking: fixtures.blocking, braise: nil, focus: try fixtures.pomodoro(),
                                           now: GalleryConcentrationFixtures.now, measures: [], sessionDraft: FocusComposerDraft())
            },
            // The dépliants open: the plan of the day, the protection and the red screen by hand.
            page("blocages/depliants", height: 3_000) { ctx in
                let fixtures = GalleryConcentrationFixtures()
                let planned = try fixtures.planned()
                return BlocagesPageContent(blocking: fixtures.blocking, braise: try braise(ctx), focus: planned.controller,
                                           now: GalleryConcentrationFixtures.now, measures: planned.measures,
                                           sessionDraft: FocusComposerDraft(), open: [.plan, .protection, .redSafety])
            },
            // « Séance » in Continu, without an intention: a block that starts now, with the red screen and the brightness.
            sheet("blocages/bloquer-maintenant") { ctx in
                BlockRuleEditor(subject: .quickBlock, blocking: F.blockingIdle(), braise: try braise(ctx), focus: nil,
                                now: F.sunday, draft: BlockRuleDraft(), maxHeight: 4_000, onClose: {})
            },
            sheet("blocages/bloquer-selection") { ctx in
                var draft = BlockRuleDraft()
                draft.listIDs = [F.socialID]
                return BlockRuleEditor(subject: .quickBlock, blocking: F.blockingIdle(), braise: try braise(ctx), focus: nil,
                                       now: F.sunday, draft: draft, maxHeight: 4_000, onClose: {})
            },
            sheet("blocages/bloquer-premiere-liste") { _ in
                BlockRuleEditor(subject: .quickBlock, blocking: F.blockingEmpty(), braise: nil, focus: nil,
                                now: F.blockingNow, draft: BlockRuleDraft(), maxHeight: 4_000, onClose: {})
            },
            sheet("blocages/liste-nom-long") { _ in
                let day = F.sunday
                let title = "Sites d’actualité, réseaux sociaux et plateformes de vidéos à éviter pendant les périodes de rédaction"
                let list = BlockList(name: title, keywords: ["actualités"])
                let c = BlockingController(document: BlockingDocument(lists: [list]), clock: { day },
                                           continuous: { day.timeIntervalSince1970 }, runningApps: F.noApps)
                var draft = BlockRuleDraft()
                draft.listIDs = [list.id]
                return BlockRuleEditor(subject: .new, blocking: c, braise: nil, focus: nil,
                                       now: day, draft: draft, maxHeight: 4_000, sessionDraft: FocusComposerDraft(), onClose: {})
            },
            sheet("blocages/editeur-maintenant") { ctx in
                BlockRuleEditor(subject: .new, blocking: F.blockingIdle(), braise: try braise(ctx), focus: nil,
                                now: F.sunday, trigger: .session, maxHeight: 4_000, sessionDraft: FocusComposerDraft(), onClose: {})
            },
            // « Pendant » on « Autre… »: the precise length (hours and minutes, 5-minute steps).
            sheet("blocages/editeur-maintenant-autre") { ctx in
                let preset = BlockRulePreset(id: "gallery-autre", title: "Séance de 1 h 30", trigger: .session,
                                             draft: BlockRuleDraft(), minutes: 90)
                return BlockRuleEditor(subject: .preset(preset), blocking: F.blockingIdle(), braise: try braise(ctx), focus: nil,
                                       now: F.sunday, maxHeight: 4_000, sessionDraft: FocusComposerDraft(), onClose: {})
            },
            // « Toujours »: every day, 24 hours a day; « Verrouillé » greyed with its reason.
            sheet("blocages/editeur-toujours") { ctx in
                BlockRuleEditor(subject: .new, blocking: F.blockingIdle(), braise: try braise(ctx), focus: nil,
                                now: F.sunday, trigger: .always, maxHeight: 4_000, sessionDraft: FocusComposerDraft(), onClose: {})
            },
            sheet("blocages/editeur-seance") { _ in
                let fixtures = GalleryConcentrationFixtures()
                var draft = FocusComposerDraft()
                draft.kind = .pomodoro; draft.cycles = 4
                draft.intent = "Relire les épreuves"; draft.blockListIds = [GalleryConcentrationFixtures.socialID]
                return BlockRuleEditor(subject: .session(draft), blocking: fixtures.blocking, braise: nil, focus: try fixtures.empty(),
                                       now: GalleryConcentrationFixtures.now, maxHeight: 4_000, sessionDraft: FocusComposerDraft(), onClose: {})
            },
            sheet("blocages/editeur-horaire") { ctx in
                BlockRuleEditor(subject: .new, blocking: F.blockingIdle(), braise: try braise(ctx), focus: nil,
                                now: F.sunday, trigger: .schedule, maxHeight: 4_000, sessionDraft: FocusComposerDraft(), onClose: {})
            },
            // The red screen was never used: the rule can still be written, the screen part says how to prepare it.
            sheet("blocages/editeur-horaire-sans-ecran-rouge") { _ in
                BlockRuleEditor(subject: .new, blocking: F.blockingIdle(), braise: nil, focus: nil,
                                now: F.sunday, trigger: .schedule, maxHeight: 4_000, sessionDraft: FocusComposerDraft(), onClose: {})
            },
            sheet("blocages/editeur-regle") { ctx in
                let blocking = F.blockingIdle(), red = try braise(ctx)
                return BlockRuleEditor(subject: .rule(try rule(blocking, red)), blocking: blocking, braise: red,
                                       focus: nil, now: F.sunday, maxHeight: 4_000, sessionDraft: FocusComposerDraft(), onClose: {})
            },
            // T-060 L2b: a « Mot de passe » rule on a named password, and the picker for a session.
            sheet("blocages/editeur-regle-mot-de-passe") { _ in
                let blocking = F.blockingNamedRule()
                guard let rule = BlockRules.current(blocking: blocking, braise: nil, now: F.sunday).first(where: { $0.lock == .password }) else {
                    throw CocoaError(.coderValueNotFound)
                }
                var draft = BlockRuleDraft(rule)
                draft.passwordProfileID = blocking.passwordProfiles.first?.id
                return BlockRuleEditor(subject: .rule(rule), blocking: blocking, braise: nil, focus: nil, now: F.sunday,
                                       draft: draft, maxHeight: 4_000, sessionDraft: FocusComposerDraft(), onClose: {})
            },
            sheet("blocages/editeur-maintenant-mot-de-passe") { _ in
                var draft = BlockRuleDraft()
                draft.lock = .password
                return BlockRuleEditor(subject: .new, blocking: F.blockingNamedPasswords(), braise: nil, focus: nil,
                                       now: F.sunday, trigger: .session, draft: draft, maxHeight: 4_000,
                                       sessionDraft: FocusComposerDraft(), onClose: {})
            },
            // Monday 15:10, inside the hours of a locked rule: the editor says what the protection refuses.
            sheet("blocages/editeur-regle-verrouillee") { _ in
                var social = F.socialList
                social.program = BlockProgram(ranges: [BlockProgramRange(weekdays: Set(1...5), startMinute: 14 * 60, endMinute: 18 * 60,
                                                                         lock: .locked)])
                var document = BlockingDocument()
                document.lists = [social, F.videoList, F.focusList]
                let now = F.blockingNow
                let blocking = BlockingController(document: document, clock: { now }, continuous: { now.timeIntervalSince1970 },
                                                  runningApps: F.noApps)
                guard let rule = BlockRules.current(blocking: blocking, braise: nil, now: now).first(where: { $0.lock == .locked }) else {
                    throw CocoaError(.coderValueNotFound)
                }
                return BlockRuleEditor(subject: .rule(rule), blocking: blocking, braise: nil, focus: nil, now: now, maxHeight: 4_000,
                                       sessionDraft: FocusComposerDraft(), onClose: {})
            },
            // The Jev rule to set up: no key, history on and a work definition (the former « surveillance/a-configurer »).
            sheet("blocages/editeur-jev") { _ in
                try GalleryFixtureHome.install(.recordingOn)
                try JevWorkContextStore.shared.save("Atlas : préparer le lancement de l’app mobile.",
                    applications: "Xcode, Terminal et GitHub pour Atlas.", content: "Documentation Swift.",
                    procrastination: "youtube.com, Messages")
                return BlockRuleEditor(subject: .jev, blocking: F.blockingIdle(), braise: nil, focus: nil, now: F.sunday,
                                       maxHeight: 4_000, sessionDraft: FocusComposerDraft(), onClose: {})
            },
        ]
    }
}
#endif
