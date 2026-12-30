#if os(macOS)
import Foundation
import SwiftUI
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// T-portage F2: one line for each blocked thing, its stop window and its limits.
extension GalleryCatalog {
    /// A video site and chess in two lists each, two lists with the same hours. Monday 15:10: everything runs.
    @MainActor static func blocageThings(at now: Date, joined: Bool = false) -> BlockingController {
        func range(_ start: Int, _ end: Int, _ lock: BlockLock, days: Set<Int> = Set(1...7)) -> BlockProgramRange {
            BlockProgramRange(weekdays: days, startMinute: start, endMinute: end, lock: lock)
        }
        func list(_ number: Int, _ name: String, _ site: String, _ ranges: [BlockProgramRange], quota: Int? = nil) -> BlockList {
            BlockList(id: UUID(uuidString: "00000000-0000-0000-0000-0000000000D\(number)")!, name: name, sites: [BlockSiteRule(pattern: site)],
                      program: BlockProgram(ranges: ranges), quotaMinutesPerDay: quota)
        }
        var document = BlockingDocument()
        document.lists = [
            list(1, "YouTube", "youtube.com", [range(0, 1_440, .password)], quota: 60),
            list(2, "YouTube – heures fermées", "youtube.com", [range(360, 1_080, .password), range(1_150, 1_210, .password)]),
            list(3, "Échecs", "chess.com", [range(0, 1_440, .password)], quota: 30),
            list(4, "Échecs – heures fermées", "chess.com", [range(1_260, 420, .typing)]),
            list(5, "Réseaux", "instagram.com", [range(540, 1_080, .locked, days: Set(1...5))]),
            list(6, "Jeux", "poki.com", [range(540, 1_080, .locked, days: Set(1...5))]),
            list(7, "Actualités", "lemonde.fr", [range(1_200, 1_320, .free)]),
        ]
        if joined {
            for pair in [0, 2] {
                let group = UUID(uuidString: "00000000-0000-0000-0000-0000000000E\(pair)")!
                document.lists[pair].group = group; document.lists[pair + 1].group = group
            }
        }
        if joined {
            // The two steps of one evening: not the same things, one line.
            var evening = list(8, "Soir", "spotify.com", [range(1_290, 1_380, .password)]), night = list(9, "Nuit", "kindle.com", [range(1_380, 480, .password)])
            evening.sites.append(BlockSiteRule(pattern: "kindle.com")); evening.mode = .allowOnly; night.mode = .allowOnly
            evening.group = UUID(uuidString: "00000000-0000-0000-0000-0000000000E8")!; night.group = evening.group
            document.lists += [evening, night]
        }
        document.passwordLock = BlockPasswordLock.make("rendu-fixe", at: now)
        var usage = BlockDayUsage(day: BlockingController.dayKey(now))
        usage.quotaSecondsUsed = [document.lists[0].id: 18 * 60, document.lists[2].id: 12 * 60]
        document.usage = usage
        return BlockingController(document: document, clock: { now }, continuous: { now.timeIntervalSince1970 }, runningApps: GalleryFixtures.noApps)
    }

    static var blocageSimpleEntries: [GalleryEntry] {
        let now = GalleryFixtures.blockingNow
        func new(_ ctx: GalleryContext) {
            ctx.defaults.set(true, forKey: GoalongNewInterface.key)
            GoalongNewInterface.currentOverride = true
            ctx.cleanups.append { GoalongNewInterface.currentOverride = nil }
        }
        func sheet(_ id: String, width: CGFloat, _ make: @escaping @MainActor (BlockingController) throws -> AnyView) -> GalleryEntry {
            panel("accueil/blocage-" + id, width: width, clock: .injected) { ctx in new(ctx); return try make(blocageThings(at: now, joined: true)) }
        }
        @MainActor func thing(_ blocking: BlockingController, _ name: String) throws -> BlocageThing {
            let rules = BlockRules.current(blocking: blocking, braise: nil, now: now)
            guard let value = BlocageThings.split(rules, lists: blocking.lists).things.first(where: { $0.name == name }) else { throw CocoaError(.coderValueNotFound) }
            return value
        }
        @MainActor func stop(_ blocking: BlockingController, _ name: String) throws -> BlocageStop {
            guard let value = BlocageStop.of(try thing(blocking, name), blocking: blocking, now: now) else { throw CocoaError(.coderValueNotFound) }
            return value
        }
        var entries: [GalleryEntry] = [836, 1_000].map { width in
            panel("accueil/blocage-choses-\(Int(width))", width: width, height: 900, clock: .injected) { ctx in
                new(ctx)
                return AnyView(BlocagePageNew(blocking: blocageThings(at: now), braise: nil, focus: nil, now: now))
            }
        }
        entries.append(panel("accueil/blocage-choses-reunies", width: 1_000, height: 900, clock: .injected) { ctx in
            new(ctx)
            return AnyView(BlocagePageNew(blocking: blocageThings(at: now, joined: true), braise: nil, focus: nil, now: now))
        })
        entries += [
            sheet("arreter-mot-de-passe", width: BlocageStopSheet.width) { AnyView(BlocageStopSheet(stop: try stop($0, "YouTube"), blocking: $0, onClose: { _ in })) },
            sheet("arreter-tout", width: BlocageStopSheet.width) { AnyView(BlocageStopSheet(stop: BlocageStop.all($0, now: now)!, blocking: $0, onClose: { _ in })) },
            sheet("arreter-limite", width: BlocageStopSheet.width) { AnyView(BlocageStopSheet(stop: try stop($0, "Échecs"), blocking: $0, onClose: { _ in })) },
            sheet("arreter-refus", width: BlocageStopSheet.width) {
                AnyView(BlocageStopSheet(stop: try stop($0, "YouTube"), blocking: $0, onClose: { _ in }, capsLock: true, initialRefusal: "Mot de passe incorrect."))
            },
            // The window of a protected rule when Goalong quits, pauses or weakens it (D33, D34).
            sheet("preuve-texte", width: ProofSheet.width) { _ in
                AnyView(ProofSheet(title: "Quitter Goalong", words: "Une règle est protégée (« Strict »).", proof: .text(String(repeating: "aB3kZ", count: 24)),
                                   check: { _ in nil }, onDone: { _ in }))
            },
            sheet("preuve-mots-de-passe", width: ProofSheet.width) { _ in
                AnyView(ProofSheet(title: "Quitter Goalong", words: "Une règle est protégée (« Mot de passe »). Entre son mot de passe pour continuer.",
                                   proof: .passwords([nil]), capsLock: true, check: { _ in nil }, onDone: { _ in }))
            },
            sheet("preuve-verrouillee", width: ProofSheet.width) { _ in
                AnyView(ProofSheet(title: "Affaiblir la règle", words: RuleStopGrant.lockedText, proof: .none, check: { _ in nil }, onDone: { _ in }))
            },
            sheet("limites", width: BlockRuleEditor.sheetWidth) {
                AnyView(BlocageLimitsSheet(blocking: $0, thing: try thing($0, "YouTube"), now: now, maxHeight: 4_000) {})
            },
            sheet("limites-arret", width: BlockRuleEditor.sheetWidth) {
                AnyView(BlocageLimitsSheet(blocking: $0, thing: try thing($0, "YouTube"), now: now, maxHeight: 4_000, openFold: .stop) {})
            },
            sheet("limites-mixtes", width: BlockRuleEditor.sheetWidth) {
                AnyView(BlocageLimitsSheet(blocking: $0, thing: try thing($0, "Échecs"), now: now, maxHeight: 4_000, openFold: .pauses) {})
            },
            sheet("limites-nouvelle", width: BlockRuleEditor.sheetWidth) { AnyView(BlocageLimitsSheet(blocking: $0, thing: nil, now: now, maxHeight: 4_000) {}) },
            sheet("chose-plusieurs-regles", width: BlockRuleEditor.sheetWidth) {
                AnyView(BlocageThingSheet(thing: try thing($0, "Échecs"), blocking: $0, now: now, onRule: { _ in }, onClose: {}))
            },
        ]
        return entries
    }
}
#endif
