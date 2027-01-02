#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryCore
@testable import LocalHistoryQueryCLI

/// T-mobile D5: the screens where the member allows a phone (contract §7). The buttons are pressed in a window that is
/// never shown; the phone then asks, and only what the member said leaves.
@MainActor final class PhoneLinkShareScreenTests: XCTestCase {
    private var world: PhoneLinkV2World!
    private var phones: PhoneLinkRuntime!
    private var windows: [NSWindow] = []
    private var defaults: UserDefaults!
    private let suite = "goalong-phone-share-\(UUID().uuidString)"

    override func setUp() async throws {
        world = try PhoneLinkV2World()
        let service = world.service!, clock = world.clock
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        phones = PhoneLinkRuntime(defaults: defaults, port: 0, loopback: false, interfaces: { [] }, makeService: { service })
        phones.showForGallery(address: "100.64.0.1", service: service) // on, without any listener
        GoalongToday.galleryClock = { clock.now }
        // Materialize only this test process's SwiftUI accessibility tree.
        NSApplication.shared.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
    }
    override func tearDown() async throws {
        windows.forEach { $0.contentView = nil; $0.close() }; windows = []
        GoalongToday.galleryClock = nil; GoalongNewInterface.currentOverride = nil
        phones.shutdown(); defaults.removePersistentDomain(forName: suite)
        world.end(); phones = nil; world = nil
    }

    // MARK: Pressing

    private struct Node {
        let object: NSObject
        func value(_ name: String) -> AnyObject? {
            let selector = NSSelectorFromString(name)
            guard object.responds(to: selector), let method = object.method(for: selector) else { return nil }
            typealias Getter = @convention(c) (AnyObject, Selector) -> Unmanaged<AnyObject>?
            return unsafeBitCast(method, to: Getter.self)(object, selector)?.takeUnretainedValue()
        }
        func press() {
            let selector = NSSelectorFromString("accessibilityPerformPress")
            guard object.responds(to: selector), let method = object.method(for: selector) else { return }
            typealias Press = @convention(c) (AnyObject, Selector) -> Bool
            _ = unsafeBitCast(method, to: Press.self)(object, selector)
        }
    }
    private func pump() { RunLoop.current.run(until: Date().addingTimeInterval(0.25)) }
    private func show(_ view: some View) -> NSView {
        let host = NSHostingView(rootView: view.frame(width: 520, height: 1_400, alignment: .top))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 1_400), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false; window.alphaValue = 0; window.contentView = host
        windows.append(window); pump()
        return host
    }
    private func node(_ identifier: String, in view: NSView) -> Node? {
        var pending: [Any] = [view], seen = Set<ObjectIdentifier>()
        while let value = pending.popLast(), seen.count < 10_000 {
            guard let object = value as? NSObject, seen.insert(ObjectIdentifier(object)).inserted else { continue }
            let node = Node(object: object)
            if node.value("accessibilityIdentifier") as? String == identifier { return node }
            pending.append(contentsOf: node.value("accessibilityChildren") as? [Any] ?? [])
            if let child = object as? NSView { pending.append(contentsOf: child.subviews) }
        }
        return nil
    }
    private func press(_ identifier: String, in view: NSView, line: UInt = #line) throws {
        try XCTUnwrap(node(identifier, in: view), "no \(identifier)", line: line).press(); pump()
    }

    // MARK: Asking, as the phone

    private var device: PhoneLinkDevice? { world.service.devices.first }
    private func states() async throws -> [String: String] {
        var out: [String: String] = [:]
        for name in ["now", "home", "calendar", "goals", "journal", "trends"] {
            out[name] = try PhoneLinkV2World.object(await world.settled("/v2/" + name))["state"] as? String
        }
        return out
    }
    private func assertDenied(_ message: String = "", line: UInt = #line) async throws {
        let all = try await states()
        XCTAssertEqual(Set(all.values), ["denied"], message, line: line)
        let refused = await world.act("goal.action", ["goalId": UUID().uuidString, "title": "Non"]); XCTAssertEqual(refused.status, 403, message, line: line)
    }

    /// Both looks: denied, « Autoriser », each switch off then on, « Ne plus partager ».
    private func walk(_ screen: () -> AnyView, allow: String, stop: String, share: String) async throws {
        try await world.pair()
        let v1 = await world.send("GET", "/v1/status").body
        try await assertDenied("an old phone has nothing before the click")
        let view = show(screen())
        XCTAssertNil(device?.sharing, "opening the screen allows nothing")
        XCTAssertNil(node(share + "-journal", in: view), "no switch before the permission")

        try press(allow, in: view)
        XCTAssertEqual(device?.sharing, PhoneLinkSharing(allowedAt: world.clock.now)); XCTAssertEqual(device?.sharing?.health, false, "health is off at first")
        let open = try await states(); XCTAssertFalse(open.values.contains("denied"), "\(open)")
        let trends = try await settledData("/v2/trends"); XCTAssertTrue(trends["health"] is NSNull)

        try press(share + "-journal", in: view)
        let journal = try await states(); XCTAssertEqual(journal["journal"], "denied"); XCTAssertEqual(journal["trends"], "denied"); XCTAssertNotEqual(journal["goals"], "denied")
        let home = try await settledData("/v2/home"); XCTAssertTrue(home["usage"] is NSNull, "at once")
        try press(share + "-journal", in: view); XCTAssertEqual(device?.sharing?.journal, true)

        let asked = try await settledData("/v2/journal"); XCTAssertFalse(asked["checkins"] is NSNull)
        try press(share + "-checkins", in: view)
        let quiet = try await settledData("/v2/journal"); XCTAssertTrue(quiet["checkins"] is NSNull)
        let now = try await settledData("/v2/now"); XCTAssertTrue(now["checkin"] is NSNull)
        try press(share + "-checkins", in: view); XCTAssertEqual(device?.sharing?.checkins, true)

        try press(share + "-health", in: view)
        let healthy = try await settledData("/v2/trends"); XCTAssertNotNil(healthy["health"] as? [String: Any])
        try press(share + "-health", in: view)
        let without = try await settledData("/v2/trends"); XCTAssertTrue(without["health"] is NSNull)

        try press(stop, in: view); XCTAssertNil(device?.sharing); XCTAssertNotNil(node(allow, in: view))
        try await assertDenied("stopped at once")
        let after = await world.send("GET", "/v1/status").body
        XCTAssertEqual(try JSONSerialization.jsonObject(with: v1) as? NSDictionary, try JSONSerialization.jsonObject(with: after) as? NSDictionary, "the v1 answers the same")
    }
    private func settledData(_ path: String) async throws -> [String: Any] {
        let response = await world.settled(path)
        return try XCTUnwrap(PhoneLinkV2World.object(response)["data"] as? [String: Any], path)
    }

    func testTheSheetOfSourcesAllowsSwitchesAndStops() async throws {
        GoalongNewInterface.currentOverride = true
        try await walk({ AnyView(SourceDeviceSheet(phones: phones, id: PhoneLinkV2World.phone, onMore: {}, onClose: {})) },
                       allow: "source-share-allow", stop: "source-share-stop", share: "source-share")
    }
    func testTheOldPageAllowsSwitchesAndStops() async throws {
        struct Row: View {
            @ObservedObject var phones: PhoneLinkRuntime
            var body: some View { ForEach(phones.devices) { PhoneLinkDeviceShare(phones: phones, device: $0) } }
        }
        try await walk({ AnyView(Row(phones: phones)) }, allow: "phone-link-share-allow", stop: "phone-link-share-stop", share: "phone-link-share")
    }

    /// A switch left on screen after « Ne plus partager » gives nothing back, and two quick clicks do not undo each other.
    func testASwitchNeverAllowsAgain() async throws {
        try await world.pair(sharing: PhoneLinkSharing(allowedAt: world.clock.now))
        let old = try XCTUnwrap(device), binding = phones.sharing(of: old) { _ in }
        binding.wrappedValue[share: .journal] = false; binding.wrappedValue[share: .health] = true
        XCTAssertEqual(device?.sharing?.journal, false); XCTAssertEqual(device?.sharing?.health, true)
        phones.setSharing(nil, for: old.id)
        binding.wrappedValue[share: .journal] = true
        XCTAssertNil(device?.sharing)
    }

    func testABrowserHasNoButton() async throws {
        try await world.pair(platform: "web")
        for view in [show(SourceDeviceSheet(phones: phones, id: PhoneLinkV2World.phone, onMore: {}, onClose: {})), show(PhoneLinkDeviceShare(phones: phones, device: try XCTUnwrap(device)))] {
            for id in ["source-share-allow", "phone-link-share-allow", "source-share-journal", "phone-link-share-journal"] { XCTAssertNil(node(id, in: view), id) }
        }
        XCTAssertFalse(phones.setSharing(PhoneLinkSharing(allowedAt: world.clock.now), for: PhoneLinkV2World.phone)); XCTAssertNil(device?.sharing)
    }

    // MARK: Before a code

    func testNoCodeBeforeTheClickAndTheCodeCarriesTheChoices() async throws {
        for (view, prefix, button) in [(show(SourcePairSheet(phones: phones, device: .android, onMore: {}, onClose: {})), "source-pair-share", "source-pair-show-code"),
                                       (show(PhoneLinkPairChoice(phones: phones)), "phone-link-pair-share", "phone-link-pair")] {
            XCTAssertNil(world.service.currentPairing, "\(prefix): the screen first says what leaves")
            try press(button, in: view)
            XCTAssertEqual(world.service.currentPairing?.sharing, PhoneLinkSharing(allowedAt: world.clock.now), prefix)
            phones.cancelPairing(); pump()
        }
        let view = show(PhoneLinkPairChoice(phones: phones))
        try press("phone-link-pair-share-journal", in: view); try press("phone-link-pair-share-health", in: view)
        XCTAssertNil(world.service.currentPairing)
        try press("phone-link-pair", in: view)
        let chosen = try XCTUnwrap(world.service.currentPairing?.sharing)
        XCTAssertFalse(chosen.journal); XCTAssertTrue(chosen.checkins); XCTAssertTrue(chosen.health)
    }
    func testTheCodeForABrowserGivesNothingOfTheV2() throws {
        let view = show(SourcePairSheet(phones: phones, onMore: {}, onClose: {}))
        try press("source-pair-show-code", in: view)
        XCTAssertNotNil(world.service.currentPairing); XCTAssertNil(world.service.currentPairing?.sharing)
        try press("source-pair-android", in: view)
        XCTAssertNil(world.service.currentPairing, "the app receives other things: said first")
        XCTAssertNotNil(node("source-pair-share-journal", in: view))
    }

    // MARK: Only a click

    /// Everything a phone can send: no route, no field and no action gives a right.
    func testAPhoneCannotGiveItselfARight() async throws {
        let given: [String: Any] = ["allowedAt": world.now, "journal": true, "checkins": true, "health": true]
        let code = try XCTUnwrap(world.service.startPairing()).code
        _ = await world.send("POST", "/v1/pair", json: ["code": code, "deviceId": PhoneLinkV2World.phone, "deviceName": "Pixel 11", "platform": "android", "sharing": given, "share": given])
        XCTAssertNotNil(device); XCTAssertNil(device?.sharing)
        world.restart(); try await world.pair(); XCTAssertNil(device?.sharing)
        let paths = ["/v1/status", "/v1/requests", "/v1/device-usage", "/v2/now", "/v2/settings", "/v2/share", "/v2/sharing", "/v2/actions", "/v2/goals"]
        for method in ["GET", "POST", "PUT", "PATCH", "DELETE"] { for path in paths { _ = await world.send(method, path, json: ["sharing": given, "share": given, "id": UUID().uuidString, "type": "settings.save", "args": given]) } }
        for type in Array(world.service.v2.actions.types.keys) + ["share.set", "settings.save", "device.allow"] { _ = await world.act(type, ["sharing": given, "deviceId": PhoneLinkV2World.phone, "journal": true]) }
        XCTAssertNotNil(device); XCTAssertNil(device?.sharing)
        try await assertDenied()
    }

    /// In the sources, a right is given by the two phone screens and nowhere else: no command line, no link, no agent.
    func testOnlyTheTwoScreensGiveARight() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let screens: Set<String> = ["PhoneLinkShareViews.swift", "SourcePhoneShare.swift", "SourceSheet.swift"]
        // The rights are defined, kept and read there; the code carries them.
        let core: Set<String> = ["PhoneLinkSharing.swift", "PhoneLinkService.swift", "PhoneLinkRuntime.swift", "PhoneLinkPairing.swift", "PhoneLinkMeasures.swift"]
        let gives = try NSRegularExpression(pattern: #"setSharing\((?!rules)|startPairing\(|PhoneLinkSharing\(|\.sharing(\?|!)?(\.\w+)? = "#)
        let runtime = try NSRegularExpression(pattern: #"PhoneLinkRuntime\.shared\.(\w+)"#)
        var callers = Set<String>(), scanned = 0
        for folder in ["Sources", "Features"] {
            let files = try XCTUnwrap(FileManager.default.enumerator(at: root.appendingPathComponent(folder), includingPropertiesForKeys: nil))
            for case let url as URL in files where url.pathExtension == "swift" {
                scanned += 1
                let text = try String(contentsOf: url, encoding: .utf8), all = NSRange(text.startIndex..., in: text), name = url.lastPathComponent
                if gives.firstMatch(in: text, range: all) != nil, text.contains("PhoneLink"), !core.contains(name) { callers.insert(name) }
                for match in runtime.matches(in: text, range: all) {
                    let used = (text as NSString).substring(with: match.range(at: 1))
                    XCTAssertTrue(["recordingPaused", "start", "shutdown"].contains(used), "\(name) uses PhoneLinkRuntime.shared.\(used)")
                }
            }
        }
        XCTAssertGreaterThan(scanned, 300); XCTAssertEqual(callers, screens)
        // The memory-only one of the measures, and nothing else, sits outside a click.
        let measures = try String(contentsOf: root.appendingPathComponent("Sources/LocalHistoryApp/PhoneLink/PhoneLinkMeasures.swift"), encoding: .utf8)
        XCTAssertFalse(measures.contains("setSharing(")); XCTAssertFalse(measures.contains("startPairing("))
    }

    // MARK: Words

    func testTheWordsFollowTheInterface() {
        GoalongNewInterface.currentOverride = true
        for text in [PhoneLinkShare.offer, PhoneLinkShare.acts, PhoneLinkShare.simple, PhoneLinkShare.never, PhoneLinkPage.subtitle, PhoneLinkPage.wifiText, PhoneLinkPage.httpsOnText, PhoneLinkPage.httpsOffText]
            + PhoneLinkShare.all.map(\.detail) + PhoneLinkPage.rights.map(\.text) {
            XCTAssertNil(tu(text).range(of: #"\b([Vv]ous|[Vv]otre|[Vv]os|\p{L}+ez)\b"#, options: .regularExpression), tu(text))
        }
        let plain = PhoneLinkPage.plainRights.map(\.text) + [PhoneLinkPage.plainLink, PhoneLinkPage.plainWifi, PhoneLinkPage.plainHTTPSOn, PhoneLinkPage.plainHTTPSOff]
        for text in plain {
            XCTAssertNil(text.range(of: #"\b([Vv]ous|[Vv]otre|[Vv]os|quotas?|plages?|processus|HTTPS|Funnel|certificat|routeur)\b"#, options: .regularExpression), text)
        }
        XCTAssertEqual(PhoneLinkPage.plainRights.count, PhoneLinkPage.rights.count, "nothing the phone may do is left out")
        XCTAssertEqual(PhoneLinkPage.shownStatus(.off, port: 1, wifiListening: false), "Éteinte.")
        XCTAssertEqual(tu(PhoneLinkShare.offer), "L’app complète reçoit aussi ton plan, ton agenda, tes objectifs, tes habitudes, ton journal, tes réponses et tes notes. La santé reste coupée.")
        XCTAssertTrue(tu(PhoneLinkPage.subtitle).hasPrefix("Vois ta journée, tes limites et ton plan sur ton téléphone, et demande une pause"))
        GoalongNewInterface.currentOverride = false
        XCTAssertEqual(tu(PhoneLinkShare.offer), PhoneLinkShare.offer)
        XCTAssertEqual(PhoneLinkShare.allow("Pixel 11"), "Autoriser l’app complète sur Pixel 11")
        XCTAssertLessThan(PhoneLinkShare.allow(String(repeating: "a", count: 100)).count, 60)
    }
}
#endif
