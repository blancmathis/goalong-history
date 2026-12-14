// swift-tools-version: 5.9

import PackageDescription
import Foundation

let cliInfoPlistPath = ProcessInfo.processInfo.environment["LOCALHISTORY_CLI_INFO_PLIST"]

var packageDependencies: [Package.Dependency] = [
    .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.9.6"),
]
var appDependencies: [Target.Dependency] = [
    "Ambiance",
    "BraiseCore",
    "LocalHistoryCore",
    "AppleScreenTime",
    "AppleSystemScreenTime",
    "AgentActivity",
    "LocalHistoryQueryCLI",
    "GoalongGuardCore",
    "GoalongMenuBarRelay",
    .target(name: "GoalongPhoneKey", condition: .when(platforms: [.macOS])),
    .product(name: "Sparkle", package: "Sparkle"),
]
let appExcludes: [String] = [
    "AppAttestManager.swift",
    "CommitmentUploader.swift",
    "LocalOnlySoftwareUpdateManager.swift",
    "LocalOnlyCodexAppServerClient.swift",
    // T-c1 H: sources of the phone link's web page, joined into PhoneLinkWebAssets.swift by scripts/generate_phone_link_web.py.
    "PhoneLink/Web",
]
let appSwiftSettings: [SwiftSetting] = [.define("GOALONG_UNIFIED_APP")]
let appTestExcludes: [String] = [
    "CommitmentUploaderTests.swift",
]

let package = Package(
    name: "LocalHistory",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(name: "BraiseCore", targets: ["BraiseCore"]),
        .library(name: "Ambiance", targets: ["Ambiance"]),
        .executable(name: "goalong-relauncher", targets: ["GoalongRelauncher"]),
        .executable(name: "goalong-blocking-guard", targets: ["GoalongGuard"]),
        .executable(name: "goalong-guard-test-host", targets: ["GoalongGuardTestHost"]),
        .executable(name: "goalong-menubar-helper", targets: ["GoalongMenuBarHelper"]),
        .library(name: "AppleScreenTime", targets: ["AppleScreenTime"]),
        .library(name: "AppleSystemScreenTime", targets: ["AppleSystemScreenTime"]),
        .library(name: "AgentActivity", targets: ["AgentActivity"]),
        .executable(name: "LocalHistory", targets: ["LocalHistoryApp"]),
        .executable(name: "goalong", targets: ["GoalongCLI"]),
        .executable(name: "goalong-history-query", targets: ["GoalongCLI"]),
    ],
    dependencies: packageDependencies,
    targets: [
        .target(name: "BraiseCore", path: "Features/Braise/Sources"),
        .testTarget(name: "BraiseCoreTests", dependencies: ["BraiseCore", "GoalongHeadlessTestSupport"], path: "Features/Braise/Tests"),
        // Size over speed: keeps Ambiance under its 1 MB binary budget for ~0.1 % of one core.
        .target(name: "OndeDSP", path: "Features/Ambiance/Engine/OndeDSP", publicHeadersPath: "include",
                cSettings: [.unsafeFlags(["-Os"], .when(configuration: .release))]),
        .target(name: "OndeCore", dependencies: ["OndeDSP"], path: "Features/Ambiance/Engine/OndeCore",
                exclude: ["GenerativeRenderer.swift", "TransitionRenderer.swift", "PlaybackSelection.swift"]),
        .target(name: "Ambiance", dependencies: ["OndeCore", "OndeDSP", "AppleScreenTime"], path: "Features/Ambiance/Sources"),
        .testTarget(name: "AmbianceTests", dependencies: ["Ambiance", "OndeCore", "GoalongHeadlessTestSupport"], path: "Features/Ambiance/Tests"),
        .executableTarget(name: "GoalongRelauncher", dependencies: ["GoalongGuardCore"], path: "Sources/GoalongRelauncher"),
        // Kill protection during a severe block (spec K): pure logic shared by the guard and the app.
        .target(name: "GoalongGuardCore", path: "Sources/GoalongGuardCore",
                linkerSettings: [.linkedFramework("Security", .when(platforms: [.macOS]))]),
        .executableTarget(
            name: "GoalongGuard",
            dependencies: ["GoalongGuardCore"],
            path: "Sources/GoalongGuard",
            linkerSettings: [
                .linkedFramework("AppKit", .when(platforms: [.macOS])),
                .linkedFramework("Security", .when(platforms: [.macOS])),
            ]
        ),
        // T-048 C4: the menu bar icon under a second bundle id when Control Centre blocks the app's own.
        .target(name: "GoalongMenuBarRelay", path: "Sources/GoalongMenuBarRelay"),
        .target(
            name: "GoalongPhoneKey",
            linkerSettings: [.linkedFramework("Security", .when(platforms: [.macOS]))]
        ),
        .executableTarget(
            name: "GoalongMenuBarHelper",
            dependencies: ["GoalongMenuBarRelay"],
            path: "Sources/GoalongMenuBarHelper",
            linkerSettings: [.linkedFramework("AppKit", .when(platforms: [.macOS]))]
        ),
        // Only for scripts/test_guard_launchd.sh (opt-in); never embedded in Goalong.
        .executableTarget(name: "GoalongGuardTestHost", path: "Sources/GoalongGuardTestHost"),
        .testTarget(
            name: "GoalongGuardCoreTests",
            dependencies: ["GoalongGuardCore", "LocalHistoryCore", "GoalongHeadlessTestSupport"],
            path: "Tests/GoalongGuardCoreTests"
        ),
        .target(
            name: "AppleScreenTime",
            path: "Features/AppleScreenTime/Sources"
        ),
        .target(
            name: "LocalHistoryCore",
            path: "Sources/LocalHistoryCore"
        ),
        .target(
            name: "AppleSystemScreenTime",
            dependencies: ["AppleScreenTime"],
            path: "Features/AppleSystemScreenTime/Sources",
            linkerSettings: [
                .linkedFramework("AppKit", .when(platforms: [.macOS])),
                .linkedLibrary("sqlite3", .when(platforms: [.macOS])),
            ]
        ),
        .target(
            name: "AgentActivity",
            dependencies: ["LocalHistoryCore"],
            path: "Features/AgentActivity/Sources",
            linkerSettings: [
                .linkedLibrary("sqlite3", .when(platforms: [.macOS]))
            ]
        ),
        .executableTarget(
            name: "LocalHistoryApp",
            dependencies: appDependencies,
            path: "Sources/LocalHistoryApp",
            exclude: appExcludes,
            swiftSettings: appSwiftSettings,
            linkerSettings: [
                .linkedFramework("AppKit", .when(platforms: [.macOS])),
                .linkedFramework("SwiftUI", .when(platforms: [.macOS])),
                .linkedFramework("ApplicationServices", .when(platforms: [.macOS])),
                .linkedFramework("CoreGraphics", .when(platforms: [.macOS])),
                .linkedFramework("Carbon", .when(platforms: [.macOS])),
                .linkedFramework("LocalAuthentication", .when(platforms: [.macOS])),
                .linkedFramework("Security", .when(platforms: [.macOS])),
                .linkedFramework("ServiceManagement", .when(platforms: [.macOS])),
                .linkedLibrary("sqlite3", .when(platforms: [.macOS])),
                .unsafeFlags(
                    ["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"],
                    .when(platforms: [.macOS])
                ),
            ]
        ),
        .target(
            name: "LocalHistoryQueryCLI",
            dependencies: [
                "LocalHistoryCore", "AppleScreenTime", "AppleSystemScreenTime", "AgentActivity",
            ],
            path: "Sources/LocalHistoryQueryCLI"
        ),
        .executableTarget(
            name: "GoalongCLI",
            dependencies: ["LocalHistoryQueryCLI"],
            path: "Sources/GoalongCLI",
            linkerSettings: cliInfoPlistPath.map {
                [
                    .unsafeFlags(
                        [
                            "-Xlinker", "-sectcreate",
                            "-Xlinker", "__TEXT",
                            "-Xlinker", "__info_plist",
                            "-Xlinker", $0,
                        ],
                        .when(platforms: [.macOS])
                    )
                ]
            } ?? []
        ),
        // Test-only ObjC hook: windows invisible, no activation, no LaunchServices opens (see its header).
        .target(
            name: "GoalongHeadlessTestSupport",
            path: "Tests/GoalongHeadlessTestSupport",
            linkerSettings: [.linkedFramework("AppKit", .when(platforms: [.macOS]))]
        ),
        .testTarget(
            name: "LocalHistoryCoreTests",
            dependencies: ["LocalHistoryCore", "GoalongHeadlessTestSupport"],
            path: "Tests/LocalHistoryCoreTests"
        ),
        .testTarget(
            name: "AppleScreenTimeTests",
            dependencies: ["AppleScreenTime", "GoalongHeadlessTestSupport"],
            path: "Features/AppleScreenTime/Tests"
        ),
        .testTarget(
            name: "AgentActivityTests",
            dependencies: ["AgentActivity", "GoalongHeadlessTestSupport"],
            path: "Features/AgentActivity/Tests"
        ),
        .testTarget(
            name: "LocalHistoryAppTests",
            dependencies: ["LocalHistoryApp", "LocalHistoryCore", "AppleScreenTime", "AppleSystemScreenTime", "Ambiance", "BraiseCore", "GoalongMenuBarRelay", "GoalongHeadlessTestSupport"],
            path: "Tests/LocalHistoryAppTests",
            exclude: appTestExcludes,
            swiftSettings: appSwiftSettings
        ),
        .testTarget(
            name: "LocalHistoryQueryCLITests",
            dependencies: ["LocalHistoryQueryCLI", "AppleScreenTime", "AppleSystemScreenTime", "BraiseCore", "GoalongHeadlessTestSupport"],
            path: "Tests/LocalHistoryQueryCLITests"
        ),
    ],
    swiftLanguageVersions: [.v5],
    cLanguageStandard: .c11
)
