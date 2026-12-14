#if os(macOS)
import CryptoKit
import Foundation
import JavaScriptCore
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
    /// T-c1 O: the Mac's « Demande de modification » window, replaced by a fake one (see `fakeMacWindow`).
    private var macUptime: TimeInterval = 1_000
    private var prompts: [BlockListAsk.Prompt] = []
    private var acceptOnMac: ((String) -> Void)?
    private var declineOnMac: (() -> Void)?

    final class FakeWindow: BlockListAskPresenting {
        func show(message: String) {}
        func close() {}
    }

    /// No test shows the Mac's window: the ask gives its prompt and its two answers to the test.
    /// `live`: the ask's clock runs (the browser preview), plus the seconds the test adds; else it is fixed.
    private func fakeMacWindow(live: Bool = false) {
        let ask = BlockListAsk.shared, present = ask.present
        ask.resetForTesting()
        ask.runsTimer = false
        ask.uptime = { [unowned self] in (live ? ProcessInfo.processInfo.systemUptime : 0) + self.macUptime }
        ask.present = { [unowned self] prompt, accept, decline in
            self.prompts.append(prompt); self.acceptOnMac = accept; self.declineOnMac = decline
            return FakeWindow()
        }
        addTeardownBlock { @MainActor in
            ask.resetForTesting()
            ask.present = present
            ask.uptime = { ProcessInfo.processInfo.systemUptime }
        }
    }

    /// The part of page.js that holds its words and the rules of « Demander une modification », run as it is written.
    private func pageRules() throws -> JSContext {
        let script = try String(contentsOf: Self.sources.appendingPathComponent("page.js"), encoding: .utf8)
        let start = try XCTUnwrap(script.range(of: "  // MARK: words")), end = try XCTUnwrap(script.range(of: "  // MARK: views"))
        let context = try XCTUnwrap(JSContext())
        context.exceptionHandler = { _, error in XCTFail("page.js: \(error?.toString() ?? "?")") }
        context.evaluateScript("var state = { timeZone: 'UTC' };\n" + String(script[start.lowerBound..<end.lowerBound]))
        return context
    }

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
        XCTAssertEqual(Self.count("storageSet(", in: script), 5, "its definition, the device id, the link twice, a pending list change")
        XCTAssertEqual(Self.count("storageSet(STORE_KEY, JSON.stringify(state.link))", in: script), 2)
        XCTAssertEqual(Self.count("storageSet(DEVICE_KEY, id)", in: script), 1)
        // T-c1 O: a list change that waits on the Mac is kept (its id and its words) until its end, and nothing else.
        XCTAssertEqual(Self.count("storageSet(CHANGE_KEY, ", in: script), 1)
        XCTAssertEqual(Self.count("storageRemove(CHANGE_KEY)", in: script), 3, "at its end, when the link goes, at a start without one")
        // The one password the page sends is the pause's. A list change goes through one builder, which has no such field.
        XCTAssertEqual(Self.count("password:", in: script), 1)
        XCTAssertTrue(script.contains("var body = { kind: pending.kind, listId: pending.listId, password: input.value };"))
        XCTAssertTrue(script.contains("function changeBody(listId, what) { return { kind: 'change', listId: listId, change: what }; }"))
        XCTAssertEqual(Self.count("kind: 'change'", in: script), 1)
        XCTAssertEqual(Self.count("api('POST', '/v1/requests', changeBody(listId, what))", in: script), 1)
        XCTAssertEqual(Self.count("api('POST', '/v1/requests'", in: script), 2, "the pause with its password, the change without one")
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

    func testDayLabelsFollowTheMacClockAtBothTimeChanges() throws {
        let js = try pageRules()
        js.evaluateScript("state.timeZone = 'Europe/Paris'")
        func days(_ a: String, _ b: String) -> Int32? {
            js.evaluateScript("dayOffset(new Date('\(a)'), new Date('\(b)'))")?.toInt32()
        }
        XCTAssertEqual(days("2026-03-29T22:15:00Z", "2026-03-28T23:15:00Z"), 1)
        XCTAssertEqual(days("2026-10-24T22:15:00Z", "2026-10-25T23:15:00Z"), -1)
        XCTAssertEqual(days("2026-10-25T22:45:00Z", "2026-10-24T22:15:00Z"), 0)
    }

    func testRefreshKeepsOneLinkAndOneDayAndDistinguishesUnreadablePlans() throws {
        let script = try String(contentsOf: Self.sources.appendingPathComponent("page.js"), encoding: .utf8)
        let start = try XCTUnwrap(script.range(of: "  function refresh()"))
        let end = try XCTUnwrap(script.range(of: "  // MARK: pairing", range: start.upperBound..<script.endIndex))
        let js = try pageRules()
        js.evaluateScript("""
            state.link = {}; state.plan = {day: 'yesterday'};
            var mode = 'planUnavailable', calls = [], renders = 0;
            function render() { renders++; }
            function api(method, path) {
              calls.push(path);
              if (path === '/v1/status') return Promise.resolve({timeZone: 'UTC'});
              if (path === '/v1/today') {
                if (mode === 'replace') { state.link = {}; state.refreshing = true; }
                return Promise.resolve({day: '2026-11-25'});
              }
              if (path === '/v1/block-lists') return Promise.resolve({lists: []});
              return Promise.reject({code: mode, message: 'Réessayez.'});
            }
            """ + String(script[start.lowerBound..<end.lowerBound]))
        js.evaluateScript("refresh()")
        XCTAssertEqual(js.evaluateScript("calls.join(',')")?.toString(),
                       "/v1/status,/v1/today,/v1/block-lists,/v1/plan?day=2026-11-25")
        XCTAssertEqual(js.evaluateScript("state.planError")?.toString(), "Réessayez.")
        XCTAssertTrue(js.evaluateScript("!state.plan && !state.planMissing && !state.offline && !state.refreshing").toBool())
        js.evaluateScript("mode = 'notFound'; refresh()")
        XCTAssertTrue(js.evaluateScript("!state.planError && state.planMissing && renders === 2").toBool())
        js.evaluateScript("calls = []; mode = 'replace'; refresh()")
        XCTAssertEqual(js.evaluateScript("calls.join(',')")?.toString(), "/v1/status,/v1/today")
        XCTAssertTrue(js.evaluateScript("state.refreshing && renders === 2").toBool())
    }

    // MARK: Asking for a list change (T-c1 O)

    func testTheChangeRulesOfThePage() throws {
        let js = try pageRules()
        func text(_ code: String) -> String { js.evaluateScript("String(" + code + ")")?.toString() ?? "" }
        // Four typed digits make an hour; only the end takes 24:00.
        XCTAssertEqual(text("clockOf('0900', false)"), "09:00")
        XCTAssertEqual(text("clockOf('2359', false)"), "23:59")
        XCTAssertEqual(text("clockOf('2400', true)"), "24:00")
        for bad in ["clockOf('2400', false)", "clockOf('2401', true)", "clockOf('0960', false)", "clockOf('900', false)", "clockOf('09:0', false)"] {
            XCTAssertEqual(text(bad), "null", bad)
        }
        XCTAssertEqual(text("shownClock('0') + ' ' + shownClock('09') + ' ' + shownClock('090') + ' ' + shownClock('0900')"), "0 09 09:0 09:00")
        XCTAssertEqual(text("rangeProblem([], '0900', '1000')"), "Choisissez au moins un jour.")
        XCTAssertEqual(text("rangeProblem([1], '09', '1000')"), "Tapez le début et la fin en 4 chiffres : 0900 pour 09:00.")
        XCTAssertEqual(text("rangeProblem([1], '2400', '1000')"), "Début : une heure de 00:00 à 23:59.")
        XCTAssertEqual(text("rangeProblem([1], '0900', '2401')"), "Fin : une heure de 00:00 à 24:00.")
        XCTAssertEqual(text("rangeProblem([1], '0900', '0900')"), "Le début et la fin sont identiques. Pour une journée entière : 00:00 à 24:00.")
        XCTAssertEqual(text("rangeProblem([1], '0000', '2400')"), "null")
        XCTAssertEqual(text("addRangeChange([], '0900', '1000', 'none')"), "null")
        XCTAssertEqual(text("JSON.stringify(addRangeChange([7, 1, 7, 9], '2230', '0600', 'locked'))"),
                       #"{"type":"addRange","weekdays":[1,7],"start":"22:30","end":"06:00","protection":"none"}"#, "never a locked range from here")
        // The same words as the Android app.
        XCTAssertEqual(text("weekdayWords([5, 1, 2, 3, 4])"), "lun.–ven.")
        XCTAssertEqual(text("weekdayWords([6, 7])"), "week-end")
        XCTAssertEqual(text("weekdayWords([1, 3])"), "lun., mer.")
        XCTAssertEqual(text("weekdayWords([1, 2, 3, 4, 5, 6, 7])"), "tous les jours")
        XCTAssertEqual(text("weekdayWords([])"), "aucun jour")
        XCTAssertEqual(text("rangeLine({ weekdays: [1, 2, 3, 4, 5], start: '22:00', end: '06:00' })"), "lun.–ven. · 22:00–06:00 le lendemain")
        XCTAssertEqual(text("rangeLine({ weekdays: [6, 7], start: '00:00', end: '24:00' })"), "week-end · 00:00–24:00")
        XCTAssertEqual(text("[rangeProtection('password'), rangeProtection('locked'), rangeProtection('none'), rangeProtection(undefined)].join()"),
                       "Avec mot de passe,Verrouillée,Sans mot de passe,Sans mot de passe")
        // Quota: 5 min steps under 1 h, 15 min up to 3 h, 30 min after; from 5 min to 12 h.
        XCTAssertEqual(text("[nextQuota(30, true), nextQuota(60, true), nextQuota(60, false), nextQuota(180, true), nextQuota(180, false), nextQuota(5, false), nextQuota(720, true), nextQuota(7, true), nextQuota(7, false)].join()"),
                       "35,75,55,210,165,5,720,10,5")
        // A quota is a time allowed: more of it weakens.
        XCTAssertEqual(text("[quotaWeakens(null, 30), quotaWeakens(1800, 30), quotaWeakens(1800, 45), quotaWeakens(1800, 15)].join()"), "true,false,true,false")
        XCTAssertEqual(text("quotaHint(1800, 30, true, false)"), "C’est le quota actuel.")
        XCTAssertEqual(text("quotaHint(1800, 15, true, true)"), "Moins de temps permis : la limite est renforcée, appliqué tout de suite.")
        XCTAssertEqual(text("quotaHint(1800, 45, true, false)"), "Plus de temps permis : la limite est affaiblie, vous validerez sur votre Mac, avec votre mot de passe.")
        XCTAssertEqual(text("quotaHint(null, 30, false, false)"), "Un quota donne du temps permis chaque jour : la limite est affaiblie, appliqué tout de suite si rien ne protège cette limite.")
        XCTAssertEqual(text("quotaHint(1800, 45, true, true)"), "Plus de temps permis affaiblirait la limite : impossible par une demande, elle a une plage verrouillée.")
        // T-c1 R: a protected list that blocks now. The Mac would answer 403: no « vous validerez sur votre Mac », no « Demander ».
        XCTAssertEqual(text("[blocksNow({ activeNow: true, protection: 'password' }), blocksNow({ activeNow: true, protection: 'locked' }), blocksNow({ activeNow: true, protection: 'none' }), blocksNow({ activeNow: false, protection: 'password' }), blocksNow(undefined)].join()"),
                       "true,true,false,false,false", "an older Mac: `protection` alone")
        XCTAssertEqual(text("[blocksNow({ activeNow: true, protection: 'none', lock: 'typing' }), blocksNow({ activeNow: true, protection: 'none', lock: 'free' }), blocksNow({ activeNow: true, protection: 'password', lock: 'password' }), blocksNow({ activeNow: false, protection: 'none', lock: 'typing' })].join()"),
                       "true,false,true,false", "`lock` also names a « Difficile » block")
        let blocked = text("quotaHint(1800, 45, true, false, true)")
        XCTAssertEqual(blocked, "Plus de temps permis affaiblirait la limite : impossible tant qu’elle bloque. Réessayez après la fin du blocage.")
        XCTAssertFalse(blocked.contains("validerez"))
        XCTAssertEqual(text("quotaHint(null, 30, true, false, true)"),
                       "Un quota donnerait du temps permis chaque jour : la limite serait affaiblie. Impossible tant qu’elle bloque. Réessayez après la fin du blocage.")
        XCTAssertEqual(text("quotaHint(1800, 15, true, false, true)"), "Moins de temps permis : la limite est renforcée, appliqué tout de suite.", "what hardens still passes during the block")
        XCTAssertEqual(text("[quotaButton(1800, 45, true, false), quotaButton(1800, 45, true, true), quotaButton(1800, 45, false, false), quotaButton(1800, 15, true, false), quotaButton(null, 30, true, true)].join('|')"),
                       "Demander ce quota|Régler ce quota|Régler ce quota|Régler ce quota|Régler ce quota")
        XCTAssertEqual(text("[countdown(272), countdown(300), countdown(32), countdown(-4)].join('|')"), "4\u{a0}min\u{a0}32\u{a0}s|5\u{a0}min|32\u{a0}s|0\u{a0}s")
        XCTAssertEqual(text("retryIn(45, 0)"), "Réessayez dans 45 s.")
        XCTAssertEqual(text("retryIn(3600, Date.UTC(2026, 10, 25, 11, 0))"), "Réessayez dans 1 h (à 11:00).")
        // The follow-up of a request, state by state.
        XCTAssertEqual(text("['pending', 'applied', 'declined', 'expired', 'failed', 'lost', 'later'].map(function (status) { return ticketTitle({ status: status, asked: true }); }).join('|')"),
                       "En attente sur votre Mac|Acceptée sur votre Mac|Refusée sur votre Mac|Demande expirée|Acceptée, mais pas appliquée|Demande introuvable sur le Mac|Réponse inconnue du Mac")
        XCTAssertEqual(text("ticketTitle({ status: 'applied', asked: false }) + '|' + ticketTitle({ status: 'expired', cancelled: true })"), "Appliquée tout de suite|Demande annulée")
        XCTAssertEqual(text("ticketText({ status: 'declined', message: 'Refusé sur le Mac. Rien n’a changé.' })"), "Refusé sur le Mac. Rien n’a changé.")
        XCTAssertEqual(text("ticketText({ status: 'expired' })"), "Pas de réponse sur le Mac à temps. Rien n’a changé.")
        XCTAssertTrue(text("ticketText({ status: 'pending' })").hasPrefix("Validez sur votre Mac :"))
        XCTAssertEqual(text("changeSummary({ type: 'setQuota', quotaSecondsPerDay: 2700 }, { quotaSecondsPerDay: 1800 })"), "Quota du jour : 45 min au lieu de 30 min")
        XCTAssertEqual(text("changeSummary({ type: 'setQuota', quotaSecondsPerDay: null }, { quotaSecondsPerDay: 1800 })"), "Retirer le quota du jour")
        XCTAssertEqual(text("changeSummary({ type: 'removeRange', rangeId: 'x' }, { ranges: [] })"), "Retirer une plage")
        XCTAssertEqual(text("validId('7A1C9E52-0B3D-4C8F-A611-0123456789AB')"), "7A1C9E52-0B3D-4C8F-A611-0123456789AB")
        for bad in ["validId('../v1/unpair')", "validId('7a1c9e52-0b3d-4c8f-a611-0123456789ab/cancel')", "validId(12)", "validId(undefined)"] {
            XCTAssertEqual(text(bad), "null", bad)
        }
    }

    /// What the page builds goes to the real service: the Mac reads it, applies what hardens at once, and asks in its
    /// own window for what weakens a « Mot de passe » list. The page never sends a password on this path.
    func testWhatThePageAsksIsWhatTheMacReads() async throws {
        fakeMacWindow()
        let js = try pageRules()
        let evening = BlockList(name: "Soir", sites: [.init(pattern: "video.example")],
                                program: BlockProgram(ranges: [BlockProgramRange(weekdays: Set(1...7), startMinute: 20 * 60, endMinute: 22 * 60, lock: .password)]),
                                quotaMinutesPerDay: 30)
        let blocking = try controller([evening])
        let service = service(blocking), token = try await pair(service, id: phoneID)
        func text(_ code: String) -> String { js.evaluateScript("String(" + code + ")")?.toString() ?? "" }
        /// The lists as the Mac gives them, read by the page's own rules.
        func readLists() async throws {
            let lists = await service.handle(request("GET", "/v1/block-lists", token: token))
            js.setObject(String(decoding: lists.body, as: UTF8.self), forKeyedSubscript: "raw" as NSString)
            js.evaluateScript("var list = JSON.parse(raw).lists[0];")
        }
        func ask(_ change: String) async throws -> (status: Int, answer: [String: Any]) {
            let json = text("JSON.stringify(changeBody(list.id, \(change)))")
            let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any], json)
            XCTAssertEqual(Set(sent.keys), ["kind", "listId", "change"], "the list and the change: no password field")
            XCTAssertNil((sent["change"] as? [String: Any])?["password"])
            var posted = request("POST", "/v1/requests", token: token)
            posted.body = Data(json.utf8)
            let response = await service.handle(posted)
            return (response.status, try object(response))
        }
        func state(_ id: String) async throws -> [String: Any] { try object(await service.handle(request("GET", "/v1/requests/\(id)", token: token))) }

        try await readLists()
        XCTAssertEqual(text("rangeLine(list.ranges[0])"), "tous les jours · 20:00–22:00")
        XCTAssertEqual(text("[guarded(list), hasLockedRange(list), removeNeedsMac(list.ranges[0], list.protection)].join()"), "true,false,true")
        XCTAssertEqual(text("validId(list.ranges[0].id)"), evening.program.ranges[0].id.uuidString)

        // A range more hardens: applied at once, even with a password on the new range.
        let added = try await ask("addRangeChange([7, 6], '2230', '0600', 'password')")
        XCTAssertEqual(added.status, 200)
        XCTAssertEqual(added.answer["status"] as? String, "applied")
        let night = try XCTUnwrap(blocking.list(evening.id)?.program.ranges.last)
        XCTAssertEqual(blocking.list(evening.id)?.program.ranges.count, 2)
        XCTAssertEqual([night.weekdays.sorted(), [night.startMinute, night.endMinute % 1_440]], [[6, 7], [22 * 60 + 30, 6 * 60]])
        XCTAssertEqual(night.effectiveLock, .password)
        // Less time allowed hardens too.
        XCTAssertEqual(text("quotaWeakens(list.quotaSecondsPerDay, nextQuota(30, false))"), "false")
        let lower = try await ask("{ type: 'setQuota', quotaSecondsPerDay: nextQuota(30, false) * 60 }")
        XCTAssertEqual(lower.status, 200)
        XCTAssertEqual(blocking.list(evening.id)?.quotaMinutesPerDay, 25)
        XCTAssertTrue(prompts.isEmpty, "no window for what hardens")

        // More time allowed weakens a « Mot de passe » list: the page says « Demander ce quota », the Mac opens its window.
        try await readLists()
        XCTAssertEqual(text("quotaWeakens(list.quotaSecondsPerDay, 45) && guarded(list)"), "true")
        XCTAssertEqual(text("changeSummary({ type: 'setQuota', quotaSecondsPerDay: 2700 }, list)"), "Quota du jour : 45 min au lieu de 25 min")
        let higher = try await ask("{ type: 'setQuota', quotaSecondsPerDay: 45 * 60 }")
        XCTAssertEqual(higher.status, 202)
        XCTAssertEqual(higher.answer["status"] as? String, "pending")
        XCTAssertEqual(higher.answer["secondsLeft"] as? Int, 300)
        let first = try XCTUnwrap(higher.answer["requestId"] as? String)
        XCTAssertEqual(text("validId('\(first)')"), first, "the id the page puts in the address of its reads")
        XCTAssertEqual(prompts.count, 1)
        XCTAssertEqual(prompts.last?.listName, "Soir")
        XCTAssertTrue(prompts.last?.requester.contains("iPhone") ?? false, prompts.last?.requester ?? "")
        XCTAssertEqual(blocking.list(evening.id)?.quotaMinutesPerDay, 25, "nothing changes before « Accepter »")
        let waiting = try await state(first)
        XCTAssertEqual(waiting["status"] as? String, "pending")
        acceptOnMac?("code")
        let accepted = try await state(first)
        XCTAssertEqual(accepted["status"] as? String, "applied")
        XCTAssertEqual(blocking.list(evening.id)?.quotaMinutesPerDay, 45)

        // Removing a « Mot de passe » range: asked, refused on the Mac, nothing changed; the next one waits.
        let removal = try await ask("{ type: 'removeRange', rangeId: validId(list.ranges[0].id) }")
        XCTAssertEqual(removal.status, 202)
        let second = try XCTUnwrap(removal.answer["requestId"] as? String)
        declineOnMac?()
        let refused = try await state(second)
        XCTAssertEqual(refused["status"] as? String, "declined")
        js.setObject(refused["message"] as? String, forKeyedSubscript: "message" as NSString)
        XCTAssertEqual(text("ticketText({ status: 'declined', message: message })"), "Refusé sur le Mac. Rien n’a changé.")
        XCTAssertEqual(blocking.list(evening.id)?.program.ranges.count, 2)
        let again = try await ask("{ type: 'removeRange', rangeId: validId(list.ranges[0].id) }")
        XCTAssertEqual(again.status, 429)
        XCTAssertEqual(again.answer["error"] as? String, "throttled")
        let wait = try XCTUnwrap(again.answer["retryAfterSeconds"] as? Int)
        XCTAssertTrue((1...60).contains(wait), "\(wait)")
        XCTAssertEqual(text("retryIn(\(wait), 0)"), wait == 60 ? "Réessayez dans 60 s." : "Réessayez dans \(wait) s.")
        XCTAssertEqual(prompts.count, 2, "no window for a request refused")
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
    /// T-c1 O: the Mac's « Demande de modification » window is a fake one. Each prompt is written to `window`; the file
    /// `answer` (`accept` or `decline`) answers it, and `advance` (seconds) moves the ask's clock: a wait or an expiry
    /// without waiting.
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

        fakeMacWindow(live: true)
        let service = service(blocking)
        let fixed = plan
        service.environment.plan = { day in day == "2026-11-25" ? fixed : nil }
        let (server, port) = try await loopbackServer(service)
        defer { server.stop() }
        try "\(port)".write(to: folder.appendingPathComponent("port"), atomically: true, encoding: .utf8)
        let stop = folder.appendingPathComponent("stop").path
        var shown: String?, written = 0
        let answer = folder.appendingPathComponent("answer"), advance = folder.appendingPathComponent("advance")
        let start = ContinuousClock.now
        while !FileManager.default.fileExists(atPath: stop), ContinuousClock.now - start < .seconds(600) {
            if service.currentPairing == nil { service.startPairing() }
            if let code = service.currentPairing?.code, code != shown {
                shown = code
                try code.write(to: folder.appendingPathComponent("code"), atomically: true, encoding: .utf8)
            }
            if prompts.count != written, let prompt = prompts.last {
                written = prompts.count
                try "\(written)\n\(prompt.text)".write(to: folder.appendingPathComponent("window"), atomically: true, encoding: .utf8)
            }
            if let text = try? String(contentsOf: answer, encoding: .utf8) {
                try FileManager.default.removeItem(at: answer)
                switch text.trimmingCharacters(in: .whitespacesAndNewlines) {
                case "accept": acceptOnMac?("code")
                case "decline": declineOnMac?()
                default: break
                }
            }
            if let text = try? String(contentsOf: advance, encoding: .utf8) {
                try FileManager.default.removeItem(at: advance)
                macUptime += TimeInterval(text.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
    }
}
#endif
