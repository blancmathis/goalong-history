#if os(macOS)
import AgentActivity
import Foundation
import SwiftUI
@testable import LocalHistoryApp
import LocalHistoryCore

/// T-portage R10b: pages that had kept the old drawing, in the new interface.
extension GalleryCatalog {
    @MainActor private static func showNew(_ ctx: GalleryContext) {
        ctx.defaults.set(true, forKey: GoalongNewInterface.key)
        GoalongNewInterface.currentOverride = true
        ctx.cleanups.append { GoalongNewInterface.currentOverride = nil }
    }

    static var restyledPageEntries: [GalleryEntry] {
        func access(_ id: String, _ status: SourceAccessStatus, _ capability: GoalongCapability, width: CGFloat = 900, note: String) -> GalleryEntry {
            panel("sources/acces-" + id, width: width, clock: .injected, note: note) { ctx in
                showNew(ctx)
                return AnyView(SourceAccessMissing(capability: capability, status: status, onCheck: {}).frame(height: 420))
            }
        }
        return [
            dashboard("reglages/fichier-signe", section: .share, sizes: [.full(1_240)], fixture: .realistic,
                      note: "Réglages › Export › Fichier signé, nouvelle interface, des apps et des sites", prepare: { ctx in showNew(ctx) }),
            dashboard("reglages/fichier-signe-900", section: .share, sizes: [.full(900)], fixture: .realistic,
                      note: "Fichier signé à 900 : sans la colonne des gestes", prepare: { ctx in showNew(ctx) }),
            dashboard("reglages/fichier-signe-vide", section: .share, sizes: [.full(900)], fixture: .recordingOn,
                      note: "Fichier signé, rien ce jour-là", prepare: { ctx in showNew(ctx) }),
            access("temps-ecran", .fullDiskAccess, .appleScreenTime, note: "Temps d’écran sans accès : une phrase, un bouton"),
            access("temps-ecran-900", .screenTimeSetup, .appleScreenTime, width: 680, note: "Temps d’écran éteint sur le Mac, fenêtre de 900"),
            panel("sante/nouveau-vide", width: 800, scrolling: true, clock: .injected, note: "feuille Santé d’Apple, nouvelle interface, aucun fichier") { ctx in
                showNew(ctx)
                return AnyView(GoalongHealthImportSheet())
            },
            panel("sante/nouveau-vide-900", width: 690, scrolling: true, clock: .injected, note: "feuille Santé d’Apple au plus étroit, fenêtre de 900") { ctx in
                showNew(ctx)
                return AnyView(GoalongHealthImportSheet())
            },
            panel("sante/nouveau-lecture", width: 800, scrolling: true, clock: .injected, note: "feuille Santé d’Apple, nouvelle interface, lecture en cours") { ctx in
                showNew(ctx)
                return AnyView(GoalongHealthImportSheet(gallery: .reading))
            },
            panel("sante/nouveau-erreur", width: 690, scrolling: true, clock: .injected, note: "feuille Santé d’Apple, nouvelle interface, fichier refusé, fenêtre de 900") { ctx in
                showNew(ctx)
                return AnyView(GoalongHealthImportSheet(gallery: .failed("Ce fichier n’a pas pu être lu.")))
            },
            panel("conversations-ia/nouveau-dossier", width: 480, clock: .injected, note: "Modifier un dossier de conversations, nouvelle interface") { ctx in
                showNew(ctx)
                return AnyView(AgentFolderEditorNew(folder: AgentWatchedFolder(id: "galerie", displayName: "Claude Code", path: "/Users/lea/.claude/projects", provider: .claudeCode,
                                                                              addedAt: GalleryClock.today), onSave: { _ in }, onCancel: {}))
            },
            panel("sante/nouveau-reussi", width: 800, scrolling: true, clock: .injected, note: "feuille Santé d’Apple, nouvelle interface, journée gardée") { ctx in
                showNew(ctx)
                let result = try galleryHealthImport()
                return AnyView(GoalongHealthImportSheet(gallery: .imported(result, message: "1 journée Santé conservée sur ce Mac. Aucun envoi effectué.")))
            },
        ]
    }
}
#endif
