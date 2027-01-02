#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import LocalHistoryApp

/// Behind a workout that runs, VoiceOver reads nothing of the pages (note R9b, n° 8). Off screen, no window.
@MainActor final class WorkoutVoiceOverTests: XCTestCase {
    /// What VoiceOver walks: the unignored children, from the content of the window down. Never `subviews`.
    private func spoken(_ root: NSView) -> Set<String> {
        let before = NSApplication.shared.accessibilityAttributeValue(ViewSwitchAX.enhancedUI)
        NSApplication.shared.accessibilitySetValue(true, forAttribute: ViewSwitchAX.enhancedUI)
        defer { NSApplication.shared.accessibilitySetValue(before ?? false, forAttribute: ViewSwitchAX.enhancedUI) }
        root.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        root.layoutSubtreeIfNeeded()
        var found = Set<String>(), seen = Set<ObjectIdentifier>(), pending = NSAccessibility.unignoredChildren(from: [root])
        while let value = pending.popLast(), seen.count < 5_000 {
            guard let object = value as? NSObject, seen.insert(ObjectIdentifier(object)).inserted,
                  ViewSwitchAX.flag(object, "isAccessibilityHidden") != true else { continue }
            for name in ["accessibilityLabel", "accessibilityTitle", "accessibilityValue"] {
                if let text = ViewSwitchAX.read(object, name) as? String { found.insert(text) }
            }
            pending.append(contentsOf: NSAccessibility.unignoredChildren(from: ViewSwitchAX.read(object, "accessibilityChildren") as? [Any] ?? []))
        }
        return found
    }

    func testThePagesBehindAWorkoutAreNotRead() throws {
        let host = DashboardWindowContent(rootView: Button("Menu derrière") {})
        let page = NSHostingView(rootView: Button("Modifier derrière") {})
        page.frame = host.pageLayer.bounds
        host.pageLayer.addSubview(page)
        defer { TrainingLive.shared.show(nil, now: 0) }
        XCTAssertTrue(spoken(host).isSuperset(of: ["Menu derrière", "Modifier derrière"]), "the two are read before")

        let workout = Workout(name: "Footing", steps: [WorkoutStep(name: "Allure facile", sets: 1, goal: .seconds(600), restSeconds: 0)])
        TrainingLive.shared.show(try XCTUnwrap(WorkoutPlayer(workout, now: 0)), now: 1)
        let during = spoken(host)
        XCTAssertTrue(during.contains("Terminer"), "the workout is read: \(during.sorted())")
        XCTAssertTrue(during.isDisjoint(with: ["Menu derrière", "Modifier derrière"]), "\(during.sorted())")
        // Without the filter of the window's content, AppKit gives the page in the place of its hidden layer.
        print("R13c plain layers:", host.subviews.map { layer in "\(type(of: layer)) hidden \(layer.isAccessibilityHidden()): \(spoken(layer).sorted())" })

        TrainingLive.shared.show(nil, now: 0)
        XCTAssertTrue(spoken(host).isSuperset(of: ["Menu derrière", "Modifier derrière"]), "they come back at its end")
    }
}
#endif
