#if os(macOS)
import SwiftUI
@testable import LocalHistoryApp

/// T-deblocage D1b-2: « tant que je n’ai pas fait… » and the row « Passages ».
extension GalleryCatalog {
    static var blocageUntilEntries: [GalleryEntry] {
        let F = GalleryFixtures.self
        func new(_ ctx: GalleryContext) {
            ctx.defaults.set(true, forKey: GoalongNewInterface.key)
            GoalongNewInterface.currentOverride = true
            ctx.cleanups.append { GoalongNewInterface.currentOverride = nil }
        }
        let offered = [BlocageUntilChoice(kind: .habit, thingID: "run", title: "Courir"),
                       BlocageUntilChoice(kind: .routine, thingID: "00000000-0000-0000-0000-0000000000D1", title: "Routine du matin")]
        func rule(_ per: BlockUntilThing.Per = .day, _ amount: Int = 1) -> BlockUntilRule {
            var rule = BlockUntilRule(id: UUID(uuidString: "00000000-0000-0000-0000-0000000000D0")!, listIDs: [F.socialID],
                                      things: [BlockUntilThing(kind: .habit, id: "run", amount: amount, per: per)])
            rule.passes = BlockPasses(id: rule.id)
            return rule
        }
        func form(_ id: String, _ value: BlockUntilRule, choices: [BlocageUntilChoice]? = nil, fold: BlocageUntilForm.Fold? = nil,
                  saved: Bool = false, refusal: String? = nil, clash: Bool = false) -> GalleryEntry {
            panel("tant-que/" + id, width: BlockRuleEditor.sheetWidth, clock: .injected) { ctx in
                new(ctx)
                let now = F.sunday
                var document = BlockingDocument(lists: [F.socialList, F.videoList, F.focusList])
                if saved { document.untilRules = [.rule(value)] }
                let blocking = BlockingController(document: document, clock: { now }, continuous: { now.timeIntervalSince1970 }, runningApps: F.noApps)
                blocking.untilFacts = { .known(BlockUntilProgress(title: $0.id == "run" ? "Courir" : "Routine du matin", source: $0.kind.isMeasured ? .measured : .declared)) }
                blocking.untilWorkPlaces = { .init(apps: [], hosts: clash ? Set(F.socialList.sites.map(\.host)) : []) }
                blocking.refresh()
                return AnyView(BlocageUntilForm(blocking: blocking, rule: value, now: now, cap: 4_000, choices: choices ?? offered, fold: fold, refusal: refusal,
                                                onMoment: saved ? nil : { _, _ in }, onClose: {})
                    .environment(\.openHabits, {})
                    .frame(width: BlockRuleEditor.sheetWidth).background(HomeTheme.card).foregroundStyle(HomeTheme.body))
            }
        }
        var limited = rule(); limited.limitMinute = 1_080
        var locked = rule(); locked.lock = .locked
        var fortnight = rule(); fortnight.passes = BlockPasses(id: fortnight.id, count: 1, per: .days(14), keep: 2)
        var three = rule(); three.things += [.work(60), .training(3, per: .week)]
        var either = rule(); either.things += [.sessions(2)]; either.need = .any
        var work = rule(); work.things = [.work(90)]
        return [
            form("creation-tout", three), form("creation-une-au-choix", either), form("creation-mesure", work, clash: true),
            form("creation-pourquoi", work, fold: .reason),
            panel("tant-que/reglages-arret-par-defaut", width: 720, clock: .injected) { ctx in
                new(ctx)
                return AnyView(VStack(spacing: 0) { BlockDefaultLockRow(hasPassword: true, first: true); BlockDefaultLockRow(hasPassword: false) }
                    .padding(24).background(HomeTheme.card).foregroundStyle(HomeTheme.body))
            },
            form("creation-jour", limited),
            form("creation-semaine", rule(.week, 3)),
            form("creation-vide", BlocageUntilForm.fresh(lists: []), choices: []),
            form("creation-refus", locked, fold: .stop),
            form("creation-passages", fortnight, fold: .passes),
            form("creation-non-ecrite", rule(), refusal: BlockingController.untilStoreText),
            form("lecture-seule", rule(), saved: true),
            panel("tant-que/heures-fixes-passages", width: BlockRuleEditor.sheetWidth, clock: .injected) { ctx in
                new(ctx)
                var draft = BlockRuleDraft()
                draft.endMinute = 18 * 60; draft.listIDs = [F.socialID]
                draft.passes = BlockPasses(id: F.socialID)
                return AnyView(BlockRuleEditor(subject: .new, blocking: F.blockingIdle(), braise: nil, focus: nil, now: F.sunday, trigger: .schedule, draft: draft,
                                               maxHeight: 4_000, sessionDraft: FocusComposerDraft(), edits: .init(), fold: .passes, onClose: {}))
            }
        ]
    }
}
#endif
