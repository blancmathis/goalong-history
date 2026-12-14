#if os(macOS)
import Foundation
import SwiftUI
import AppleScreenTime
import AppleSystemScreenTime
import LocalHistoryCore
import LocalHistoryQueryCLI
@testable import LocalHistoryApp

/// Pages that show data read from another source: Temps d'écran with an imported day.
extension GalleryCatalog {
    private static func screenTimeCollection(_ day: Date) -> AppleSystemScreenTimeCollection {
        let provenance = AppleScreenTimeProvenance(
            api: AppleScreenTimeProvenance.screenTimeAgentAggregateAPI, collectorBundleIdentifier: "galerie",
            collectorVersion: "1", collectorPlatform: "macOS", authorization: .unknown, fetchPolicy: .live,
            euCustomerRequirementAcknowledged: false)
        let device = AppleScreenTimeDevice(id: "apple-system-current-mac:galerie", name: "MacBook de Léa", kind: .mac)
        let end = day.addingTimeInterval(86_400)
        let apps: [AppleScreenTimeApplicationUsage] = [
            .init(bundleIdentifier: "com.apple.dt.Xcode", displayName: "Xcode", duration: 5_400),
            .init(bundleIdentifier: "com.apple.Safari", displayName: "Safari", duration: 3_000),
            .init(bundleIdentifier: "website:docs.example.org", displayName: "docs.example.org", duration: 1_200),
            .init(bundleIdentifier: "com.apple.MobileSMS", displayName: "Messages", duration: 540),
            .init(bundleIdentifier: "com.apple.Notes", displayName: "Notes", duration: 300),
        ]
        let stored = AppleScreenTimeStoredExport(
            verification: .unsigned,
            envelope: .init(requestedStart: day, requestedEnd: end, requestedScope: .allDevices, provenance: provenance,
                            reports: [.init(device: device, lastUpdatedAt: GalleryClock.at(9, 35),
                                            // UI-15C (15): Apple's total covers the apps (1 h 30 + 50 + 9 + 5 min = 2 h 34).
                                            segments: [.init(start: day, end: day.addingTimeInterval(9_240),
                                                             totalScreenOnDuration: 9_240, applications: apps)])]))
        return .init(storedExport: stored, availableDevices: [device],
                     status: .init(kind: .ready, title: "Prêt", message: "Données de la galerie"),
                     deviceSourceLabels: [:], latestAppleUpdate: GalleryClock.at(9, 35),
                     knowledgeIntervalCount: 0, biomeIntervalCount: 0)
    }

    /// The command link the app installs (`~/.local/bin/goalong` → its own executable), in the entry's own home.
    /// Removed afterwards: the home is shared by the entries of a shard, and the « absent » states read the same place.
    private static func installCLILink(_ ctx: GalleryContext) throws {
        guard let executable = Bundle.main.executableURL else { throw GalleryError.fixture("exécutable introuvable") }
        let link = ctx.home.appendingPathComponent(".local/bin/goalong", isDirectory: false)
        try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: link)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: executable)
        ctx.cleanups.append { try? FileManager.default.removeItem(at: link) }
    }

    static var sourcesEntries: [GalleryEntry] {
        var screenTime: AppleScreenTimeDashboardModel?
        return [
            dashboard("terminal/installe", section: .cli, note: "la commande goalong est installée dans le Terminal",
                      configure: { _, ctx in try installCLILink(ctx) }),
            GalleryEntry("temps-ecran/telephone", sizes: [.fixed(510, 365), .fitWidth(900)], clock: .injected,
                         note: "Usage mobile sans lecture Apple, deux sources pour le même téléphone.") { _ in
                try GalleryFixtureHome.install(.recordingOn)
                let day = GoalongDeviceUsageFile.dayString(GalleryClock.today)
                for id in ["pixel-adb", "pixel-app"] {
                    let record: [String: Any] = [
                        "day": day, "screenOnSeconds": 5400, "pickups": 28,
                        "hours": [["hour": 8, "seconds": 900], ["hour": 9, "seconds": 2400], ["hour": 12, "seconds": 2100]],
                        "apps": [["package": "example.notes", "label": "Carnet de voyage et notes de préparation", "seconds": 3300, "opens": 8],
                                 ["package": "example.radio", "label": "Radio", "seconds": 2100, "opens": 2]],
                        "notifications": [["package": "example.notes", "count": 12]]
                    ]
                    let data = try JSONSerialization.data(withJSONObject: [
                        "schema": 1, "device": ["id": id, "name": "Pixel 11"], "days": [record]
                    ])
                    let value = try GoalongDeviceUsageFile.parse(data, importedAt: GalleryClock.at(13, 30))
                    try GoalongDeviceUsageStore.save(value, root: AppPaths.applicationSupportDirectory)
                }
                return AnyView(GoalongPhoneUsageSection(day: GalleryClock.today, refreshToken: nil, selectDay: { _ in }).padding(24))
            },
            GalleryEntry("temps-ecran/importe", sizes: [.window, .full(1240)], clock: .injected,
                         note: "un jour de Temps d'écran lu : applications et site",
                         ready: { _ in screenTime.map { $0.summary != nil && !$0.isBusy } ?? false }) { ctx in
                try GalleryFixtureHome.install(.recordingOn)
                GoalongCapabilityConsentStore.shared.set(.appleScreenTime, enabled: true, surface: .settings)
                let model = try GalleryFixtures.dashboardModel(ctx, .init(section: .screenTime))
                let built = AppleScreenTimeDashboardModel(
                    rootDirectory: AppPaths.screenTimeDirectory, deviceID: "galerie", selectedDay: GalleryClock.today,
                    refreshInterval: 3_600, includesUnfilteredSummary: true,
                    collectionProvider: { screenTimeCollection($0) })
                screenTime = built
                ctx.keep(built)
                ctx.cleanups.append { built.setActive(false) }
                return AnyView(GoalongScreenTimePage(model: model, screenTimeModel: built))
            },
        ]
    }
}
#endif
