#if os(macOS)
import CryptoKit
import Foundation
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryQueryCLI

/// T-c1 H: the web page the phone link serves for a phone without the app (iPhone, any browser). What is served and
/// with which headers, the one `Origin` accepted, `POST /v1/unpair`, and the page's sources against the generated
/// file. Disposable folders, an injected clock: no window, no real data.
@MainActor final class PhoneLinkWebTests: XCTestCase {
    private final class Clock { var now = ISO8601DateFormatter().date(from: "2026-11-25T10:00:00Z")! }
    private let clock = Clock()
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("phone-link-web-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private var utc: Calendar {
        var value = Calendar(identifier: .gregorian); value.timeZone = TimeZone(identifier: "UTC")!
        return value
    }

    private func controller(_ lists: [BlockList]) throws -> BlockingController {
        let clock = clock
        let document = BlockingDocument(lists: lists, passwordLock: try XCTUnwrap(BlockPasswordLock.make("code", at: clock.now)))
        let value = BlockingController(document: document, clock: { clock.now }, store: nil, calendar: utc,
            continuous: { clock.now.timeIntervalSince1970 }, boot: { "phone-link-web-test" }, runsTimers: false, runningApps: { [] })
        addTeardownBlock { @MainActor in value.shutdown() }
        return value
    }

    private func service(_ blocking: BlockingController? = nil) -> PhoneLinkService {
        let clock = clock, root = root!
        var environment = PhoneLinkService.Environment()
        environment.wallClock = { clock.now }
        environment.timeZone = { TimeZone(identifier: "UTC")! }
        environment.macName = { "Mac de test" }
        environment.goalongVersion = "0.6.999"
        environment.blocking = { blocking }
        environment.usageRoot = root
        environment.plan = { _ in nil }
        return PhoneLinkService(environment: environment, store: PhoneLinkStore(directory: root.appendingPathComponent("PhoneLink")))
    }

    private func request(_ method: String, _ path: String, token: String? = nil, json: Any? = nil) -> PhoneLinkRequest {
        var value = PhoneLinkRequest(method: method, path: path)
        if let token { value.headers["authorization"] = "Bearer \(token)" }
        if let json { value.body = try! JSONSerialization.data(withJSONObject: json) }
        return value
    }

    private func object(_ response: PhoneLinkResponse) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: response.body) as? [String: Any])
    }

    private let phoneID = "7a1c9e52-0b3d-4c8f-a611-0123456789ab"
    private let otherID = "3f2b8c1e-5d4a-4b6e-9f00-1234567890ab"

    private func pair(_ service: PhoneLinkService, id: String) async throws -> String {
        let code = try XCTUnwrap(service.startPairing()).code
        let response = await service.handle(request("POST", "/v1/pair", json: [
            "code": code, "deviceId": id, "deviceName": "iPhone", "platform": "web", "appVersion": "web-1",
        ]))
        XCTAssertEqual(response.status, 200)
        return try XCTUnwrap(object(response)["deviceToken"] as? String)
    }

    private func loopbackServer(_ service: PhoneLinkService) async throws -> (PhoneLinkServer, UInt16) {
        let server = PhoneLinkServer(host: "127.0.0.1", port: 0) { request, _ in await service.handle(request) }
        let ready = expectation(description: "listening")
        final class Box: @unchecked Sendable { var port: UInt16 = 0 }
        let box = Box()
        server.onState = { state in if case .ready(let port) = state, box.port == 0 { box.port = port; ready.fulfill() } }
        try server.start()
        await fulfillment(of: [ready], timeout: 5)
        return (server, box.port)
    }

    private static var sources: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/LocalHistoryApp/PhoneLink/Web", isDirectory: true)
    }

    private static func count(_ needle: String, in text: String) -> Int { text.components(separatedBy: needle).count - 1 }

    // MARK: The page and its sources

    func testThePageIsBuiltFromItsSourcesAndLoadsNothingElse() throws {
        func text(_ name: String) throws -> String { try String(contentsOf: Self.sources.appendingPathComponent(name), encoding: .utf8) }
        func hash(_ value: String) -> String { "sha256-" + Data(SHA256.hash(data: Data(value.utf8))).base64EncodedString() }
        let css = try text("page.css").trimmingCharacters(in: .newlines), script = try text("page.js").trimmingCharacters(in: .newlines)
        let page = try text("page.html").replacingOccurrences(of: "{{CSS}}", with: css).replacingOccurrences(of: "{{JS}}", with: script)
        let drift = "run python3 scripts/generate_phone_link_web.py"
        XCTAssertEqual(String(decoding: PhoneLinkWebAssets.page, as: UTF8.self), page, drift)
        XCTAssertEqual(PhoneLinkWebAssets.styleHash, hash(css), drift)
        XCTAssertEqual(PhoneLinkWebAssets.scriptHash, hash(script), drift)
        XCTAssertEqual(PhoneLinkWebAssets.icon, try Data(contentsOf: Self.sources.appendingPathComponent("icon.svg")), drift)
        XCTAssertEqual(PhoneLinkWebAssets.touchIcon, try Data(contentsOf: Self.sources.appendingPathComponent("apple-touch-icon.png")), drift)

        // One style sheet and one script, both inline: the two hashes of the policy cover all the page runs.
        XCTAssertEqual(Self.count("<style", in: page), 1)
        XCTAssertEqual(Self.count("<script", in: page), 1)
        // No address of another host anywhere, and nothing loaded but the page's own three files.
        XCTAssertFalse(page.contains("://"), "no absolute address in the page")
        XCTAssertFalse(page.contains(" src="), "no script, picture or frame loaded")
        let links = page.components(separatedBy: " href=\"").dropFirst().map { String($0.prefix { $0 != "\"" }) }
        XCTAssertEqual(links.sorted(), ["/apple-touch-icon.png", "/icon.svg", "/manifest.webmanifest"])
        // Nothing the policy would block, and no text of the Mac ever read as code.
        XCTAssertNil(page.range(of: #" on[a-z]+\s*="#, options: .regularExpression), "no inline handler")
        XCTAssertFalse(page.contains(" style=\""), "no inline style attribute")
        for word in ["innerHTML", "outerHTML", "insertAdjacentHTML", "document.write", "eval(", "new Function", "setAttribute('style'"] {
            XCTAssertFalse(script.contains(word), word)
        }
        // Kept in the browser: the link token and the device id, in localStorage, through one function. Never the password.
        for word in ["document.cookie", "sessionStorage", "indexedDB", "serviceWorker", "caches."] { XCTAssertFalse(script.contains(word), word) }
        XCTAssertEqual(Self.count("localStorage.setItem", in: script), 1)
        XCTAssertEqual(Self.count("storageSet(", in: script), 4, "its definition, the device id, the link twice")
        XCTAssertEqual(Self.count("storageSet(STORE_KEY, JSON.stringify(state.link))", in: script), 2)
        XCTAssertEqual(Self.count("storageSet(DEVICE_KEY, id)", in: script), 1)
        XCTAssertFalse(script.contains("state.password"), "the password is not kept in the page's state")
        XCTAssertTrue(page.contains(#"id="password-input" type="password" autocomplete="off""#))
    }

    func testThePageAndItsFilesAreServedWithoutATokenAndTheDataIsNot() async throws {
        let service = service()
        let page = await service.handle(request("GET", "/"))
        XCTAssertEqual(page.status, 200)
        XCTAssertEqual(page.body, PhoneLinkWebAssets.page)
        let wire = String(decoding: page.serialized().prefix(1_500), as: UTF8.self)
        XCTAssertTrue(wire.hasPrefix("HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\n"), wire)
        let policy = "default-src 'none'; script-src '\(PhoneLinkWebAssets.scriptHash)'; style-src '\(PhoneLinkWebAssets.styleHash)'; "
            + "img-src 'self'; connect-src 'self'; manifest-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'"
        XCTAssertEqual(PhoneLinkWeb.contentSecurityPolicy, policy)
        for word in ["unsafe", "*", "http", "data:", "blob:"] { XCTAssertFalse(policy.contains(word), word) }
        for header in ["Content-Security-Policy: \(policy)", "Cache-Control: no-store", "X-Content-Type-Options: nosniff",
                       "X-Frame-Options: DENY", "Referrer-Policy: no-referrer", "Cross-Origin-Resource-Policy: same-origin",
                       "Connection: close"] {
            XCTAssertTrue(wire.contains(header + "\r\n"), header)
        }
        XCTAssertFalse(wire.contains("Access-Control"), "no CORS header, ever")
        XCTAssertFalse(wire.contains("Set-Cookie"))

        let manifest = await service.handle(request("GET", "/manifest.webmanifest"))
        XCTAssertEqual(manifest.contentType, "application/manifest+json; charset=utf-8")
        let value = try object(manifest)
        XCTAssertEqual(value["name"] as? String, "Goalong")
        XCTAssertEqual(value["start_url"] as? String, "/")
        XCTAssertEqual(value["display"] as? String, "standalone")
        XCTAssertEqual((value["icons"] as? [[String: Any]])?.compactMap { $0["src"] as? String }, ["/icon.svg", "/apple-touch-icon.png"])
        let icon = await service.handle(request("GET", "/icon.svg"))
        XCTAssertEqual(icon.contentType, "image/svg+xml")
        XCTAssertTrue(String(decoding: icon.body, as: UTF8.self).hasPrefix("<svg "))
        let touch = await service.handle(request("GET", "/apple-touch-icon.png"))
        XCTAssertEqual(touch.contentType, "image/png")
        XCTAssertEqual(Array(touch.body.prefix(4)), [0x89, 0x50, 0x4E, 0x47])

        // The files hold no data; every data route still asks for the token.
        for path in ["/v1/status", "/v1/today", "/v1/block-lists", "/v1/plan", "/index.html", "/v1"] {
            let refused = await service.handle(request("GET", path))
            XCTAssertEqual(refused.status, 401, path)
            XCTAssertEqual(refused.contentType, "application/json; charset=utf-8")
        }
        let posted = await service.handle(request("POST", "/", json: [:]))
        XCTAssertEqual(posted.status, 401)
        let unpair = await service.handle(request("POST", "/v1/unpair", json: [:]))
        XCTAssertEqual(unpair.status, 401)
    }

    // MARK: Origin

    func testOnlyThePagesOwnOriginIsAccepted() async throws {
        func refusal(_ headers: [String: String], method: String = "POST", path: String = "/v1/pair") -> Int? {
            var value = PhoneLinkRequest(method: method, path: path); value.headers = headers
            return PhoneLinkServer.refusal(value, host: "100.64.0.1", port: 47731)?.status
        }
        let app = ["host": "100.64.0.1:47731", "content-type": "application/json"]
        let page = app.merging(["origin": "http://100.64.0.1:47731"]) { $1 }
        XCTAssertNil(refusal(app), "the phone's app: no Origin")
        XCTAssertNil(refusal(page), "the page this listener serves")
        XCTAssertNil(refusal(page.merging(["sec-fetch-site": "same-origin"]) { $1 }))
        XCTAssertNil(refusal(["host": "100.64.0.1:47731", "origin": "http://100.64.0.1:47731"], method: "GET", path: "/v1/status"))
        for other in ["https://100.64.0.1:47731", "http://100.64.0.1", "http://100.64.0.1:47732", "http://100.64.0.1:80",
                      "http://100.64.0.1:47731/", "http://100.64.0.1:47731 ", "HTTP://100.64.0.1:47731", "http://100.64.0.2:47731",
                      "http://mac.tailnet.ts.net:47731", "http://localhost:47731", "http://127.0.0.1:47731", "https://page.example",
                      "http://100.64.0.1:47731.page.example", "http://page.example@100.64.0.1:47731", "null", "",
                      "http://100.64.0.1:47731, https://page.example"] {
            XCTAssertEqual(refusal(app.merging(["origin": other]) { $1 }), 400, other)
            XCTAssertEqual(refusal(["host": "100.64.0.1:47731", "origin": other], method: "GET", path: "/v1/status"), 400, other)
            XCTAssertEqual(refusal(["host": "100.64.0.1:47731", "origin": other], method: "GET", path: "/"), 400, other)
        }
        // The right Origin does not excuse the rest: the Host and the JSON type are still asked.
        XCTAssertEqual(refusal(page.merging(["host": "page.example:47731"]) { $1 }), 400, "DNS rebinding")
        XCTAssertEqual(refusal(page.merging(["content-type": "text/plain"]) { $1 }), 400)
        // Where the browser says how the request was made, only the page's own calls reach the data routes.
        for site in ["cross-site", "same-site", "none", ""] {
            XCTAssertEqual(refusal(app.merging(["sec-fetch-site": site]) { $1 }), 400, site)
            XCTAssertEqual(refusal(["host": "100.64.0.1:47731", "sec-fetch-site": site], method: "GET", path: "/v1/today"), 400, site)
        }
        XCTAssertNil(refusal(["host": "100.64.0.1:47731", "sec-fetch-site": "cross-site"], method: "GET", path: "/"), "a link to the page opens it")
        XCTAssertNil(refusal(["host": "100.64.0.1:47731", "sec-fetch-site": "none"], method: "GET", path: "/"), "typed in the address bar")
        // Two Origin headers: refused, never guessed.
        let twice = "POST /v1/pair HTTP/1.1\r\nHost: 100.64.0.1:47731\r\nOrigin: http://100.64.0.1:47731\r\nOrigin: https://page.example\r\nContent-Length: 0\r\n\r\n"
        guard case .invalid(let invalid) = PhoneLinkHTTPParser.parse(Data(twice.utf8)) else { return XCTFail("refused") }
        XCTAssertEqual(invalid.status, 400)

        // On the wire.
        let service = service()
        let code = try XCTUnwrap(service.startPairing())
        let (server, port) = try await loopbackServer(service)
        defer { server.stop() }
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        func post(_ path: String, origin: String?, token: String? = nil, json: [String: Any]) async throws -> (Int?, [String: Any], HTTPURLResponse?) {
            var value = URLRequest(url: URL(string: "http://127.0.0.1:\(port)\(path)")!)
            value.httpMethod = "POST"
            value.setValue("application/json", forHTTPHeaderField: "Content-Type")
            if let origin { value.setValue(origin, forHTTPHeaderField: "Origin") }
            if let token { value.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
            value.httpBody = try JSONSerialization.data(withJSONObject: json)
            let (data, response) = try await session.data(for: value)
            let http = response as? HTTPURLResponse
            return (http?.statusCode, (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:], http)
        }
        let body: [String: Any] = ["code": code.code, "deviceId": phoneID, "deviceName": "iPhone", "platform": "web", "appVersion": "web-1"]
        // Another page that knows the right code, JSON and all: refused, and the code is neither used nor counted.
        for other in ["http://localhost:\(port)", "http://127.0.0.1:\(port + 1)", "https://127.0.0.1:\(port)", "null", "https://page.example"] {
            let (status, _, http) = try await post("/v1/pair", origin: other, json: body)
            XCTAssertEqual(status, 400, other)
            XCTAssertNil(http?.value(forHTTPHeaderField: "Access-Control-Allow-Origin"))
        }
        for _ in 0..<6 { _ = try await post("/v1/pair", origin: "https://page.example", json: ["code": "AAAAAAAA", "deviceId": phoneID, "platform": "web"]) }
        XCTAssertEqual(service.currentPairing, code, "still valid, no failure counted")
        XCTAssertTrue(service.devices.isEmpty)
        // The page served by this listener pairs.
        let own = "http://127.0.0.1:\(port)"
        let (status, paired, _) = try await post("/v1/pair", origin: own, json: body)
        XCTAssertEqual(status, 200)
        let token = try XCTUnwrap(paired["deviceToken"] as? String)
        XCTAssertEqual(service.devices.map(\.platform), ["web"])
        // Its token from another page: still refused. From the page itself: the phone removes its own link.
        let (stolen, _, _) = try await post("/v1/unpair", origin: "http://localhost:\(port)", token: token, json: [:])
        XCTAssertEqual(stolen, 400)
        XCTAssertEqual(service.devices.count, 1)
        let (removed, answer, _) = try await post("/v1/unpair", origin: own, token: token, json: [:])
        XCTAssertEqual(removed, 200)
        XCTAssertEqual(answer["status"] as? String, "removed")
        XCTAssertTrue(service.devices.isEmpty)
        // The page itself comes whole from the listener, with its policy.
        let (html, response) = try await session.data(from: URL(string: "http://127.0.0.1:\(port)/")!)
        XCTAssertEqual(html, PhoneLinkWebAssets.page)
        let http = try XCTUnwrap(response as? HTTPURLResponse)
        XCTAssertEqual(http.value(forHTTPHeaderField: "Content-Security-Policy"), PhoneLinkWeb.contentSecurityPolicy)
        XCTAssertEqual(http.value(forHTTPHeaderField: "Content-Type"), "text/html; charset=utf-8")
    }

    // MARK: Unpair

    func testAPhoneRemovesItsOwnLinkOnly() async throws {
        let service = service()
        let mine = try await pair(service, id: phoneID), other = try await pair(service, id: otherID)
        var changes = 0
        service.onChange = { changes += 1 }
        let wrongMethod = await service.handle(request("GET", "/v1/unpair", token: mine))
        XCTAssertEqual(wrongMethod.status, 404)
        XCTAssertEqual(service.devices.count, 2)
        let gone = await service.handle(request("POST", "/v1/unpair", token: mine, json: ["deviceId": otherID]))
        XCTAssertEqual(gone.status, 200)
        XCTAssertEqual(try object(gone)["status"] as? String, "removed")
        XCTAssertEqual(service.devices.map(\.id), [otherID], "its own link, whatever the body names")
        XCTAssertGreaterThan(changes, 0, "the Mac's page redraws")
        let again = await service.handle(request("POST", "/v1/unpair", token: mine, json: [:]))
        XCTAssertEqual(again.status, 401)
        let status = await service.handle(request("GET", "/v1/status", token: mine))
        XCTAssertEqual(status.status, 401, "the token stops at once")
        let kept = await service.handle(request("GET", "/v1/status", token: other))
        XCTAssertEqual(kept.status, 200)
        // On disk too: a new Goalong does not read the phone back.
        let reread = PhoneLinkStore(directory: root.appendingPathComponent("PhoneLink")).load(now: clock.now)
        XCTAssertEqual(reread.devices.map(\.id), [otherID])
    }

    func testTheMacPageGivesTheAddressOfTheWebPage() {
        XCTAssertEqual(PhoneLinkPage.webAddress(.listening(address: "100.111.37.125"), port: 47731), "http://100.111.37.125:47731")
        XCTAssertEqual(PhoneLinkPage.webAddress(.listening(address: "100.111.37.125"), port: 47731), PhoneLinkWeb.origin(host: "100.111.37.125", port: 47731))
        for status in [PhoneLinkRuntime.Status.off, .starting, .noTailscale, .failed("Port déjà utilisé.")] {
            XCTAssertNil(PhoneLinkPage.webAddress(status, port: 47731))
        }
    }

    // MARK: A real browser (opt-in)

    /// Serves the real page on 127.0.0.1 with fixed data, for a headless browser (captures, T-c1 H).
    /// `GOALONG_PHONE_LINK_WEB_PREVIEW` = a folder: the test writes `port` and `code` there (a new code whenever the
    /// last one is used), and stops when `stop` appears, or after 10 min.
    func testServeThePageForABrowser() async throws {
        guard let path = ProcessInfo.processInfo.environment["GOALONG_PHONE_LINK_WEB_PREVIEW"], !path.isEmpty else {
            throw XCTSkip("Opt-in: serves the phone link's page on 127.0.0.1 for a headless browser")
        }
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let social = BlockList(name: "Réseaux sociaux", sites: [.init(pattern: "social.example"), .init(pattern: "fil.example")],
                               apps: [.init(bundleIdentifier: "com.example.social", name: "Social")],
                               program: BlockProgram(ranges: [BlockProgramRange(weekdays: Set(1...5), startMinute: 9 * 60, endMinute: 12 * 60, lock: .password)]))
        let videos = BlockList(name: "Vidéos", sites: [.init(pattern: "tube.example")], quotaMinutesPerDay: 30)
        let deep = BlockList(name: "Travail profond", apps: [.init(bundleIdentifier: "com.example.game", name: "Jeu")],
                             program: BlockProgram(ranges: [BlockProgramRange(weekdays: Set(1...7), startMinute: 8 * 60, endMinute: 11 * 60, lock: .locked)]))
        let night = BlockList(name: "Sas de nuit", sites: [.init(pattern: "video.example")],
                              program: BlockProgram(ranges: [BlockProgramRange(weekdays: Set(1...7), startMinute: 22 * 60, endMinute: 23 * 60 + 30, lock: .password)]))
        let blocking = try controller([social, videos, deep, night])
        blocking.deviceUsageReader = { [root] in GoalongDeviceUsageStore.days(on: $0, root: root!) }
        let usage: [String: Any] = ["schema": 1, "device": ["id": "pixel-11", "name": "Pixel 11", "platform": "android"],
            "generatedAt": "2026-11-25T09:52:00Z", "timeZone": "UTC",
            "days": [["day": "2026-11-25", "screenOnSeconds": 4_380, "pickups": 21,
                      "listUsage": [["listId": videos.id.uuidString, "seconds": 1_080]]]]]
        try GoalongDeviceUsageStore.save(try GoalongDeviceUsageFile.parse(JSONSerialization.data(withJSONObject: usage)), root: root)

        var report = FocusPlanItem(title: "Écrire le rapport du trimestre")
        report.estimateMinutes = 90; report.project = "Goalong"; report.nextAction = "Relire le plan en trois parties"
        report.doneWhen = "Le brouillon est envoyé"
        var call = FocusPlanItem(title: "Rappeler le comptable"); call.estimateMinutes = 15
        var walk = FocusPlanItem(title: "Marcher 30 minutes"); walk.status = .done
        var plan = FocusPlan(day: "2026-11-25")
        plan.intention = "Finir le rapport avant midi."
        plan.items = [report, call, walk]
        plan.agenda = FocusAgenda(timeZoneID: "UTC")
        plan.agenda?.slots = [FocusAgendaSlot(title: "Marche", startMinute: 8 * 60, endMinute: 8 * 60 + 30, fixed: true),
                              FocusAgendaSlot(itemID: report.id, title: "Écrire le rapport du trimestre", startMinute: 9 * 60 + 30, endMinute: 11 * 60),
                              FocusAgendaSlot(itemID: call.id, title: "Rappeler le comptable", startMinute: 14 * 60, endMinute: 14 * 60 + 15)]
        var review = FocusAgentProcess(title: "Revue du lot Android"); review.project = "Goalong"; review.status = .readyForReview
        var question = FocusAgentProcess(title: "Migration des réglages"); question.status = .waitingForYou
        question.question = "Garder les anciens réglages ou repartir de zéro ?"
        plan.processes = [review, question]

        let service = service(blocking)
        let fixed = plan
        service.environment.plan = { day in day == "2026-11-25" ? fixed : nil }
        let (server, port) = try await loopbackServer(service)
        defer { server.stop() }
        try "\(port)".write(to: folder.appendingPathComponent("port"), atomically: true, encoding: .utf8)
        let stop = folder.appendingPathComponent("stop").path
        var shown: String?
        let start = ContinuousClock.now
        while !FileManager.default.fileExists(atPath: stop), ContinuousClock.now - start < .seconds(600) {
            if service.currentPairing == nil { service.startPairing() }
            if let code = service.currentPairing?.code, code != shown {
                shown = code
                try code.write(to: folder.appendingPathComponent("code"), atomically: true, encoding: .utf8)
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
    }
}
#endif
