#if os(macOS)
import Ambiance
import AppKit
import Combine
import SwiftUI
import XCTest
@testable import LocalHistoryApp

final class BlockingActivationRegressionTests: XCTestCase {
    /// T-050 B2c: the panel's list switches gave way to the running rules. A « Libre » rule stops from the panel with
    /// the page switch's own call.
    @MainActor func testNativePanelStopsAFreeRunningRule() throws {
        guard ProcessInfo.processInfo.environment["GOALONG_BLOCKING_UI_TESTS"] == "1" else {
            throw XCTSkip("Opt-in native blocking activation with an in-memory list")
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        app.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        let suite = "blocking-activation-" + UUID().uuidString
        let root = URL(fileURLWithPath: "/private/tmp/" + suite)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let modules = GoalongModuleStore(defaults: defaults)
        modules.setEnabled(.blocking, true)
        let allDay = BlockProgramRange(weekdays: Set(1...7), startMinute: 0, endMinute: 1_440, lock: .free)
        let list = BlockList(name: "Régression", sites: [.init(pattern: "example.invalid")], program: BlockProgram(ranges: [allDay]))
        let controller = BlockingController(document: BlockingDocument(lists: [list]),
            backend: StandardBlockingBackend(), runningApps: { [] })
        defer { controller.shutdown() }
        controller.observe(BlockingObservation(bundleIdentifier: "com.apple.Safari", pid: -1,
            windowFrame: CGRect(x: 100, y: 100, width: 300, height: 200), isBrowser: true,
            url: "example.invalid", privateWindow: false, at: Date()))
        let subscription = controller.$activeBlocks.dropFirst().sink { _ in
            XCTAssertTrue(Thread.isMainThread, "Blocking state must publish on the main thread")
        }
        defer { subscription.cancel() }
        let model = MenuBarPanelModel(state: CaptureState(isGloballyPaused: { false }), modules: modules,
            concentration: { nil }, ambianceModule: AmbianceModule(settings: AmbianceSettings(defaults: defaults), supportDirectory: { root }),
            blocking: { controller }, onTogglePause: {}, onOpenSection: { _ in }, onOpenDay: {}, onShowClassicMenu: {})
        model.braise = { nil }; model.surveillanceRanges = { [] }
        model.refreshRuntimeState()
        let host = NSHostingController(rootView: MenuBarPanelView(model: model))
        let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 340, height: 800),
            styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let anchor = NSButton(title: "Panneau", target: nil, action: nil)
        window.contentView = anchor
        window.makeKeyAndOrderFront(nil)
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = host
        popover.contentSize = NSSize(width: 340, height: 700)
        popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .maxX)
        defer { popover.close(); window.orderOut(nil); window.contentView = nil }
        pump()
        XCTAssertEqual(controller.activeBlocks.first?.listIDs, [list.id])
        XCTAssertEqual(model.live.first?.stop, .now)
        XCTAssertTrue(try press("Arrêter : Bloque Régression", in: host.view))
        pump()
        XCTAssertTrue(controller.activeBlocks.isEmpty)
        XCTAssertEqual(controller.list(list.id)?.program.ranges, [allDay], "Stopping this window keeps the recurrence")

        // Follow the page's actual controls in the same isolated window, including the native SwiftUI sheet.
        popover.close()
        let prepared = PreparedSessionStore(defaults: defaults)
        var openedModules = false
        let page = NSHostingController(rootView: BlocagesPageContent(blocking: controller, braise: nil, focus: nil,
                                                                    preparedStore: prepared, onOpenModules: { openedModules = true }).goalongControls())
        window.setContentSize(NSSize(width: 720, height: 750))
        window.contentViewController = page
        defer { window.contentViewController = nil }
        pump()
        XCTAssertTrue(try press("blocages-quick-block", in: page.view))
        pump(); pump()
        let editor = try XCTUnwrap(window.attachedSheet?.contentView)
        let initialSize = editor.frame.size
        XCTAssertTrue(controller.activeBlocks.isEmpty)
        XCTAssertTrue(try press("blocking-pick-Régression", in: editor))
        pump()
        XCTAssertEqual(editor.frame.size, initialSize, "Picking the first short list must not move the confirmation button")
        XCTAssertTrue(controller.activeBlocks.isEmpty, "Selection alone never starts a block")
        XCTAssertTrue(try press("block-rule-start-session", in: editor))
        pump(); pump()
        XCTAssertNil(window.attachedSheet)
        XCTAssertEqual(controller.activeBlocks.first?.listIDs, [list.id])
        XCTAssertEqual(prepared.document.last?.span, .minutes(25))
        XCTAssertEqual(prepared.document.last?.mode, .block)
        let activeID = try XCTUnwrap(controller.activeBlocks.first?.id)
        XCTAssertFalse(openedModules)
        XCTAssertTrue(try press("blocages-protection-modules", in: page.view))
        pump()
        XCTAssertTrue(openedModules)
        XCTAssertEqual(controller.activeBlocks.map(\.id), [activeID], "Opening Modules is navigation, never an implicit stop")
        XCTAssertTrue(try press("blocking-stop", in: page.view))
        pump()
        XCTAssertTrue(controller.activeBlocks.isEmpty)
        XCTAssertEqual(controller.list(list.id)?.program.ranges, [allDay])

        // Configuring Jev from an unsaved rule must not replace the rule's sheet or write its schedule.
        XCTAssertTrue(try press("blocages-new-rule", in: page.view))
        pump(); pump()
        let draft = try XCTUnwrap(window.attachedSheet)
        let form = try XCTUnwrap(draft.contentView)
        XCTAssertTrue(try press("blocking-pick-Régression", in: form))
        pump()
        XCTAssertTrue(try press("block-rule-jev-setup", in: form))
        pump(); pump()
        let setup = try XCTUnwrap(draft.attachedSheet?.contentView)
        XCTAssertTrue(try press("block-rule-close", in: setup))
        pump(); pump()
        XCTAssertTrue(window.attachedSheet === draft)
        XCTAssertNil(draft.attachedSheet)
        XCTAssertTrue(try press("block-rule-cancel", in: form))
        pump(); pump()
        XCTAssertNil(window.attachedSheet)
        XCTAssertEqual(controller.list(list.id)?.program.ranges, [allDay])
        XCTAssertTrue(controller.activeBlocks.isEmpty)

        // The app's composer uses this same controller entry point.
        controller.start(listIDs: [list.id], until: Date().addingTimeInterval(600), lock: .free)
        XCTAssertEqual(controller.activeBlocks.count, 1)
        XCTAssertNil(controller.error)
    }

    @MainActor private func pump() {
        RunLoop.current.run(until: Date().addingTimeInterval(0.35))
    }

    @MainActor private func press(_ label: String, in view: NSView) throws -> Bool {
        func value(_ object: NSObject, _ name: String) -> AnyObject? {
            let selector = NSSelectorFromString(name)
            guard object.responds(to: selector), let method = object.method(for: selector) else { return nil }
            typealias Getter = @convention(c) (AnyObject, Selector) -> Unmanaged<AnyObject>?
            return unsafeBitCast(method, to: Getter.self)(object, selector)?.takeUnretainedValue()
        }
        var pending: [Any] = [view], seen = Set<ObjectIdentifier>()
        while let candidate = pending.popLast(), seen.count < 10_000 {
            guard let object = candidate as? NSObject, seen.insert(ObjectIdentifier(object)).inserted else { continue }
            if value(object, "accessibilityLabel") as? String == label || value(object, "accessibilityIdentifier") as? String == label {
                let selector = NSSelectorFromString("accessibilityPerformPress")
                if object.responds(to: selector), let method = object.method(for: selector) {
                    typealias Press = @convention(c) (AnyObject, Selector) -> Bool
                    return unsafeBitCast(method, to: Press.self)(object, selector)
                }
            }
            pending.append(contentsOf: value(object, "accessibilityChildren") as? [Any] ?? [])
            if let child = object as? NSView { pending.append(contentsOf: child.subviews) }
        }
        XCTFail("Missing native panel button: \(label)")
        throw NSError(domain: "BlockingActivationRegressionTests", code: 1)
    }
}
#endif
