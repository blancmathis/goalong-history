#if os(macOS)
import AgentActivity
import Foundation
import SwiftUI
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// T-portage C4: « Sources » of the new interface. What the readers would say is given: no agenda, no phone, no folder is read.
extension GalleryCatalog {
    static var sourcesPageEntries: [GalleryEntry] {
        let all: Set<SourceKind> = [.calendar, .conversations, .screenTime]
        let full = SourceFacts(enabled: all, access: [.conversations: .ready, .screenTime: .ready], lastHealthDay: "2026-10-22")
        let week = SourceWeek(meetings: 14, slots: 6, sleep: [7.2 * 3_600], conversations: [.claudeCode: 8, .codex: 3])
        func phones(_ ctx: GalleryContext, linked: Bool, code: Bool = false, platform: String = "android", shares: Bool = false, tailscale: Bool = true) {
            let now = GoalongToday.now
            var environment = PhoneLinkService.Environment()
            environment.wallClock = { now }; environment.macName = { "Mac" }; environment.usageRoot = ctx.home
            let service = PhoneLinkService(environment: environment, store: nil)
            service.showForGallery(code: code ? "K7QH3MZP" : "", expires: now.addingTimeInterval(code ? 600 : -1), devices: linked ? [
                PhoneLinkDevice(id: "3f2b8c1e-5d4a-4b6e-9f00-1234567890ab", name: platform == "web" ? "iPhone (Safari)" : "Pixel 11", platform: platform, appVersion: "0.1.0", tokenHash: "",
                                pairedAt: now.addingTimeInterval(-86_400), lastSeen: now.addingTimeInterval(-300), sharing: shares ? PhoneLinkSharing(allowedAt: now) : nil),
            ] : [])
            PhoneLinkRuntime.shared.showForGallery(address: tailscale ? "100.101.102.103" : nil, service: service)
            ctx.cleanups.append { PhoneLinkRuntime.shared.resetAfterGallery() }
        }
        func page(_ id: String, _ facts: SourceFacts, week: SourceWeek = SourceWeek(), linked: Bool = true, sizes: [GallerySize] = [.full(1_240)],
                  themes: [GalleryTheme] = GalleryTheme.standard, note: String? = nil, serves: (calendar: String, conversations: String)? = nil) -> GalleryEntry {
            dashboard("sources/" + id, section: .sources, sizes: sizes, themes: themes, fixture: .recordingOn, note: note, reached: { SourcesModel.inFlight == 0 }, prepare: { ctx in
                ctx.defaults.set(true, forKey: GoalongNewInterface.key)
                GoalongNewInterface.currentOverride = true
                SourcesModel.gallery = .init(facts: facts, week: week)
                if let serves {
                    let goals = try GalleryGoals.show(ctx)
                    if let first = GalleryGoals.id(serves.calendar, in: goals), let second = GalleryGoals.id(serves.conversations, in: goals) {
                        SourcesModel.gallery?.uses = [.calendar: SourceUse(goals: [first: 5.4 * 3_600], total: 10 * 3_600),
                                                      .conversations: SourceUse(goals: [second: 6 * 3_600, first: 2 * 3_600], total: 9.3 * 3_600)]
                    }
                }
                if linked { phones(ctx, linked: true) }
                ctx.cleanups.append { SourcesModel.gallery = nil; GoalongNewInterface.currentOverride = nil }
            })
        }
        /// « Téléphone », opened from Réglages: off, then a code, then a linked phone.
        func phone(_ id: String, sizes: [GallerySize] = [.full(1_240), .full(900)], _ show: (@MainActor (GalleryContext) -> Void)? = nil) -> GalleryEntry {
            dashboard("telephone/nouveau-" + id, section: .phone, sizes: sizes, fixture: .recordingOn, prepare: { ctx in
                ctx.defaults.set(true, forKey: GoalongNewInterface.key)
                GoalongNewInterface.currentOverride = true
                ctx.cleanups.append { GoalongNewInterface.currentOverride = nil }
                show?(ctx)
            })
        }
        func sheet(_ id: String, width: CGFloat = 480, _ view: @escaping @MainActor (GalleryContext) throws -> AnyView) -> GalleryEntry {
            panel("sources/feuille-" + id, width: width, clock: .injected) { ctx in
                GoalongNewInterface.currentOverride = true
                ctx.cleanups.append { SourcesModel.gallery = nil; GoalongNewInterface.currentOverride = nil }
                return try view(ctx)
            }
        }
        func source(_ kind: SourceKind, _ facts: SourceFacts) -> (GalleryContext) -> AnyView {
            { _ in
                SourcesModel.gallery = .init(facts: facts, week: week)
                let model = SourcesModel()
                Task { await model.load() }
                return AnyView(SourceSheet(kind: kind, sources: model, isLocked: false, onConnect: {}, onRepair: { _ in }, onOpen: {}, onClose: {}))
            }
        }
        var stopped = full
        stopped.calendar = .permissionDenied
        var reminders = full
        reminders.reminders = .permissionDenied
        let first = SourceFacts()
        return [
            page("page", full, week: week, sizes: [.window, .full(1_240)]),
            page("page-900", full, week: week, sizes: [.full(900)]), page("page-1720", full, week: week, sizes: [.full(1_720)]),
            page("objectifs", full, week: week, note: "L’objectif servi, la barre et sa légende ; Santé et Temps d’écran n’ont pas de lien, donc pas de barre",
                 serves: ("Lancer la plateforme", "Retrouver la forme")),
            page("objectifs-900", full, week: week, sizes: [.full(900)], note: "Étroit : la barre sans l’étiquette", serves: ("Lancer la plateforme", "Retrouver la forme")),
            page("objectifs-long", full, week: week, serves: ("Lancer la plateforme", GalleryGoals.longTitle)),
            phone("page"), phone("pret") { phones($0, linked: false) }, phone("sans-tailscale") { phones($0, linked: false, tailscale: false) },
            phone("code") { phones($0, linked: false, code: true) }, phone("a-autoriser") { phones($0, linked: true) }, phone("relie") { phones($0, linked: true, shares: true) },
            page("premier-jour", first, linked: false, sizes: [.full(1_240), .full(900)]),
            page("arretee", stopped, week: week, note: "macOS refuse l’agenda : la ligne et le compte le disent"),
            page("rappels-refuses", reminders, week: week, note: "L’agenda est lu, macOS refuse les rappels : la ligne le dit, le compte ne change pas"),
            sheet("calendrier-rappels", source(.calendar, reminders)),
            sheet("calendrier", source(.calendar, full)), sheet("calendrier-arretee", source(.calendar, stopped)), sheet("calendrier-connecter", source(.calendar, first)),
            sheet("sante", source(.health, full)), sheet("conversations", source(.conversations, full)), sheet("projets-connecter", source(.projects, full)),
            sheet("mac") { ctx in
                let model = try GalleryFixtures.dashboardModel(ctx, .init(section: .sources))
                return AnyView(SourceMacSheet(settingsStore: model.settingsStore, state: SourceMacState(), onChoose: {}, onPause: {}, onResume: {}, onClose: {}))
            },
            sheet("telephone") { ctx in
                phones(ctx, linked: true)
                return AnyView(SourceDeviceSheet(phones: .shared, id: "3f2b8c1e-5d4a-4b6e-9f00-1234567890ab", onMore: {}, onClose: {}))
            },
            sheet("telephone-autorise") { ctx in
                phones(ctx, linked: true, shares: true)
                return AnyView(SourceDeviceSheet(phones: .shared, id: "3f2b8c1e-5d4a-4b6e-9f00-1234567890ab", onMore: {}, onClose: {}))
            },
            sheet("telephone-navigateur") { ctx in
                phones(ctx, linked: true, platform: "web")
                return AnyView(SourceDeviceSheet(phones: .shared, id: "3f2b8c1e-5d4a-4b6e-9f00-1234567890ab", onMore: {}, onClose: {}))
            },
            sheet("lier-iphone-choix", width: 440) { ctx in
                phones(ctx, linked: false)
                return AnyView(SourcePairSheet(phones: .shared, onMore: {}, onClose: {}))
            },
            sheet("lier-android-choix", width: 440) { ctx in
                phones(ctx, linked: false)
                return AnyView(SourcePairSheet(phones: .shared, device: .android, onMore: {}, onClose: {}))
            },
            sheet("lier-iphone", width: 440) { ctx in
                phones(ctx, linked: false, code: true)
                return AnyView(SourcePairSheet(phones: .shared, asked: true, onMore: {}, onClose: {}))
            },
            sheet("lier-android", width: 440) { ctx in
                phones(ctx, linked: false, code: true)
                return AnyView(SourcePairSheet(phones: .shared, device: .android, asked: true, onMore: {}, onClose: {}))
            },
            sheet("lier-eteint", width: 440) { _ in AnyView(SourcePairSheet(phones: .shared, onMore: {}, onClose: {})) },
        ]
    }
}
#endif
