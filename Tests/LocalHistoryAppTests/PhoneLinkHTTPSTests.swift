#if os(macOS)
import CryptoKit
import Foundation
import XCTest
@testable import LocalHistoryApp

/// T-c1 J: HTTPS for the web page through `tailscale serve` (tailnet only). The `Host` and `Origin` accepted, the
/// moved page at the plain address, and the commands sent to Tailscale, against a fake CLI that holds a copy of a
/// real configuration (the member's own ports and a Funnel port must stay as they are). Tailscale itself is never run.
@MainActor final class PhoneLinkHTTPSTests: XCTestCase {
    private let https = "mac.tail1234.ts.net:47733"
    private let target = "http://100.101.102.103:47731"

    // MARK: Host and Origin

    func testTheHTTPSPageIsAcceptedAndThePlainPageNoLonger() {
        func refusal(_ headers: [String: String], https: String?, method: String = "POST", path: String = "/v1/pair") -> Int? {
            let value = PhoneLinkRequest(method: method, path: path, headers: headers)
            return PhoneLinkServer.refusal(value, host: "100.101.102.103", port: 47731, https: https)?.status
        }
        let json = ["content-type": "application/json"]
        let app = json.merging(["host": "100.101.102.103:47731"]) { $1 }
        let plainPage = app.merging(["origin": "http://100.101.102.103:47731", "sec-fetch-site": "same-origin"]) { $1 }
        let httpsPage = json.merging(["host": https, "origin": "https://\(https)", "sec-fetch-site": "same-origin"]) { $1 }

        // HTTPS chosen: the HTTPS page and the app; never the plain page.
        XCTAssertNil(refusal(httpsPage, https: https))
        XCTAssertNil(refusal(httpsPage.merging(["host": "Mac.Tail1234.ts.net:47733"]) { $1 }, https: https), "a name in capitals")
        XCTAssertNil(refusal(["host": https], https: https, method: "GET", path: "/"), "the page itself")
        XCTAssertNil(refusal(app, https: https), "the Android app: no Origin, the address of the QR code")
        XCTAssertEqual(refusal(plainPage, https: https), 400, "a browser at the plain address")
        XCTAssertEqual(refusal(["host": "100.101.102.103:47731", "origin": "http://100.101.102.103:47731"], https: https, method: "GET", path: "/v1/status"), 400)
        for origin in ["https://100.101.102.103:47731", "http://\(https)", "https://mac.tail1234.ts.net", "https://other.tail1234.ts.net:47733", "null"] {
            XCTAssertEqual(refusal(httpsPage.merging(["origin": origin]) { $1 }, https: https), 400, origin)
        }
        XCTAssertEqual(refusal(httpsPage.merging(["host": "other.tail1234.ts.net:47733"]) { $1 }, https: https), 400, "another name")
        XCTAssertEqual(refusal(httpsPage.merging(["sec-fetch-site": "cross-site"]) { $1 }, https: https), 400)
        XCTAssertEqual(refusal(httpsPage.merging(["content-type": "text/plain"]) { $1 }, https: https), 400)

        // HTTPS not chosen: as before, and the HTTPS name is unknown.
        XCTAssertNil(refusal(plainPage, https: nil))
        XCTAssertEqual(refusal(httpsPage, https: nil), 400)
        XCTAssertEqual(refusal(["host": https], https: nil, method: "GET", path: "/"), 400)
    }

    func testTheProxyMayHoldEveryConnection() {
        let open = Array(repeating: "100.101.102.103", count: 6)
        XCTAssertTrue(PhoneLinkServer.mayAccept(peer: "100.101.102.103", open: open, proxy: true))
        XCTAssertFalse(PhoneLinkServer.mayAccept(peer: "100.101.102.103", open: open))
        XCTAssertFalse(PhoneLinkServer.mayAccept(peer: "100.101.102.103", open: Array(repeating: "100.101.102.103", count: 16), proxy: true))
    }

    // MARK: The moved page

    func testThePlainAddressSendsBrowsersToHTTPSAndEmptiesTheirStorage() throws {
        func get(_ path: String, host: String) -> PhoneLinkRequest {
            PhoneLinkRequest(method: "GET", path: path, headers: ["host": host])
        }
        let moved = try XCTUnwrap(PhoneLinkRuntime.movedPage(get("/", host: "100.101.102.103:47731"), https: https))
        let html = String(decoding: moved.body, as: UTF8.self)
        let script = "try{localStorage.clear()}catch(e){}location.replace(\"https://\(https)/\")"
        XCTAssertTrue(html.contains("<script>\(script)</script>"), html)
        let hash = Data(SHA256.hash(data: Data(script.utf8))).base64EncodedString()
        XCTAssertTrue(moved.headers.contains { $0.hasPrefix("Content-Security-Policy: default-src 'none'; script-src 'sha256-\(hash)'") }, "\(moved.headers)")
        XCTAssertNil(PhoneLinkRuntime.movedPage(get("/", host: https), https: https), "the HTTPS page itself")
        XCTAssertNil(PhoneLinkRuntime.movedPage(get("/icon.svg", host: "100.101.102.103:47731"), https: https))
        XCTAssertNil(PhoneLinkRuntime.movedPage(get("/", host: "100.101.102.103:47731"), https: nil), "HTTPS not chosen")
        // A name that is not a plain host and port never reaches a script.
        let odd = String(decoding: PhoneLinkWeb.movedResponse(to: "evil\")</script>:1").body, as: UTF8.self)
        XCTAssertFalse(odd.contains("<script>"), odd)
        XCTAssertFalse(odd.contains("evil"), odd)
    }

    func testTheMacPageGivesTheHTTPSAddressOnceChosen() {
        XCTAssertEqual(PhoneLinkPage.webAddress(.listening(address: "100.101.102.103"), port: 47731, https: https), "https://\(https)")
        XCTAssertEqual(PhoneLinkPage.webAddress(.listening(address: "100.101.102.103"), port: 47731), "http://100.101.102.103:47731")
        XCTAssertNil(PhoneLinkPage.webAddress(.noTailscale, port: 47731, https: https))
        XCTAssertEqual(PhoneLinkPage.httpsCommand(httpsPort: 47733, target: target),
                       "tailscale serve --bg --https=47733 http://100.101.102.103:47731")
    }

    // MARK: Tailscale's configuration

    /// A copy of a real `tailscale serve status --json` (2026-12-09, names changed): the member's own ports, one
    /// of them open to Funnel.
    private static let memberConfig = """
    {"TCP":{"10000":{"HTTPS":true},"443":{"HTTPS":true},"8443":{"HTTPS":true},"8446":{"HTTPS":true}},
     "Web":{"mac.tail1234.ts.net:10000":{"Handlers":{"/":{"Proxy":"http://127.0.0.1:8771"}}},
            "mac.tail1234.ts.net:443":{"Handlers":{"/":{"Proxy":"http://127.0.0.1:3773"}}},
            "mac.tail1234.ts.net:8443":{"Handlers":{"/":{"Proxy":"http://127.0.0.1:3773"}}},
            "mac.tail1234.ts.net:8446":{"Handlers":{"/":{"Proxy":"http://127.0.0.1:3774"}}}},
     "AllowFunnel":{"mac.tail1234.ts.net:10000":true}}
    """
    private static let status = #"{"Self":{"DNSName":"Mac.Tail1234.ts.net.","TailscaleIPs":["100.101.102.103"]}}"#

    /// A fake `tailscale`: answers `status` and `serve status`, applies `serve --bg --https=…` and `serve … off` to
    /// its configuration like the real one, and records every call.
    final class FakeTailscale: @unchecked Sendable {
        private let lock = NSLock()
        var config: [String: Any]
        var calls: [[String]] = []
        var status = PhoneLinkHTTPSTests.status
        var missing = false
        /// Applied after a change, to play a Tailscale that does more than asked.
        var sideEffect: ((inout [String: Any]) -> Void)?

        init(_ json: String = PhoneLinkHTTPSTests.memberConfig) {
            config = PhoneLinkTailscaleServe.serveConfig(json) ?? [:]
        }

        var serve: PhoneLinkTailscaleServe {
            PhoneLinkTailscaleServe(run: { [self] arguments in self.answer(arguments) })
        }

        func answer(_ arguments: [String]) -> PhoneLinkTailscaleServe.Output {
            lock.lock(); defer { lock.unlock() }
            calls.append(arguments)
            if missing { return .init(status: -1, text: "", missing: true) }
            if arguments == PhoneLinkTailscaleServe.statusArguments { return .init(status: 0, text: status) }
            if arguments == PhoneLinkTailscaleServe.serveStatusArguments {
                let data = try! JSONSerialization.data(withJSONObject: config, options: [.sortedKeys])
                return .init(status: 0, text: String(decoding: data, as: UTF8.self))
            }
            guard arguments.first == "serve", let flag = arguments.first(where: { $0.hasPrefix("--https=") }) else {
                return .init(status: 1, text: "unknown")
            }
            let port = String(flag.dropFirst("--https=".count))
            let hostPort = "mac.tail1234.ts.net:\(port)"
            var tcp = config["TCP"] as? [String: Any] ?? [:], web = config["Web"] as? [String: Any] ?? [:]
            if arguments.last == "off" {
                tcp[port] = nil; web[hostPort] = nil
            } else {
                tcp[port] = ["HTTPS": true]; web[hostPort] = ["Handlers": ["/": ["Proxy": arguments.last!]]]
            }
            config["TCP"] = tcp; config["Web"] = web
            sideEffect?(&config)
            return .init(status: 0, text: "")
        }
    }

    func testReadingTheConfiguration() throws {
        XCTAssertEqual(PhoneLinkTailscaleServe.dnsName(Data(Self.status.utf8)), "mac.tail1234.ts.net")
        XCTAssertNil(PhoneLinkTailscaleServe.dnsName(Data(#"{"Self":{"DNSName":"mac.example.com."}}"#.utf8)), "only a .ts.net name")
        XCTAssertNil(PhoneLinkTailscaleServe.dnsName(Data(#"{"Self":{"DNSName":""}}"#.utf8)))
        XCTAssertNil(PhoneLinkTailscaleServe.dnsName(Data("not json".utf8)))
        let config = try XCTUnwrap(PhoneLinkTailscaleServe.serveConfig(Self.memberConfig))
        XCTAssertEqual(PhoneLinkTailscaleServe.proxy(config, hostPort: "mac.tail1234.ts.net:443"), "http://127.0.0.1:3773")
        XCTAssertTrue(PhoneLinkTailscaleServe.funnel(config, hostPort: "mac.tail1234.ts.net:10000"))
        XCTAssertFalse(PhoneLinkTailscaleServe.funnel(config, hostPort: "mac.tail1234.ts.net:443"))
        XCTAssertTrue(PhoneLinkTailscaleServe.portUsed(config, httpsPort: 443))
        XCTAssertFalse(PhoneLinkTailscaleServe.portUsed(config, httpsPort: 47733))
        XCTAssertEqual(PhoneLinkTailscaleServe.serveConfig("")?.count, 0)
        XCTAssertTrue(PhoneLinkTailscaleServe.isHostPort(https))
        for odd in ["mac.ts.net", "mac.ts.net:0", "mac.ts.net:99999", "Mac.ts.net:1", "a\"b.ts.net:1", "a/b.ts.net:1", ":1"] {
            XCTAssertFalse(PhoneLinkTailscaleServe.isHostPort(odd), odd)
        }
    }

    func testEnablingAddsOneTailnetEntryAndLeavesTheRestAsItWas() async throws {
        let fake = FakeTailscale()
        let before = PhoneLinkTailscaleServe.rest(fake.config, httpsPort: 47733, hostPort: https)
        let result = await fake.serve.enable(httpsPort: 47733, target: target)
        XCTAssertEqual(try result.get(), https)
        XCTAssertEqual(fake.calls, [["status", "--json"], ["serve", "status", "--json"],
                                    ["serve", "--bg", "--https=47733", target], ["serve", "status", "--json"]])
        XCTAssertFalse(fake.calls.joined().contains { $0.lowercased().contains("funnel") }, "never Funnel")
        XCTAssertEqual(PhoneLinkTailscaleServe.proxy(fake.config, hostPort: https), target)
        XCTAssertFalse(PhoneLinkTailscaleServe.funnel(fake.config, hostPort: https))
        XCTAssertEqual(PhoneLinkTailscaleServe.rest(fake.config, httpsPort: 47733, hostPort: https), before)
        XCTAssertTrue(PhoneLinkTailscaleServe.funnel(fake.config, hostPort: "mac.tail1234.ts.net:10000"), "the member's Funnel stays")

        // Again: already there, nothing run.
        fake.calls = []
        let again = await fake.serve.enable(httpsPort: 47733, target: target)
        XCTAssertEqual(try again.get(), https)
        XCTAssertFalse(fake.calls.contains { $0.contains("--bg") })

        // Removing: Goalong's entry only.
        fake.calls = []
        _ = try await fake.serve.disable(httpsPort: 47733, hostPort: https, target: target).get()
        XCTAssertEqual(fake.calls, [["serve", "status", "--json"], ["serve", "--https=47733", "off"], ["serve", "status", "--json"]])
        XCTAssertNil(PhoneLinkTailscaleServe.proxy(fake.config, hostPort: https))
        XCTAssertEqual(PhoneLinkTailscaleServe.rest(fake.config, httpsPort: 47733, hostPort: https), before)
        // Gone already: success, nothing run.
        fake.calls = []
        _ = try await fake.serve.disable(httpsPort: 47733, hostPort: https, target: target).get()
        XCTAssertEqual(fake.calls, [["serve", "status", "--json"]])
    }

    func testAPortUsedByTheMemberIsNeverTouched() async {
        let fake = FakeTailscale()
        let taken = await fake.serve.enable(httpsPort: 443, target: target)
        XCTAssertEqual(taken, .failure(.portTaken(443)))
        XCTAssertFalse(fake.calls.contains { $0.contains("--bg") }, "nothing run")
        let funnelPort = await fake.serve.enable(httpsPort: 10000, target: target)
        XCTAssertEqual(funnelPort, .failure(.portTaken(10000)))
        // Removing never removes the member's entry on that port.
        fake.calls = []
        let removal = await fake.serve.disable(httpsPort: 443, hostPort: "mac.tail1234.ts.net:443", target: target)
        XCTAssertEqual(removal.map { _ in true }, .failure(.portTaken(443)))
        XCTAssertFalse(fake.calls.contains { $0.contains("off") })
    }

    func testFunnelOrAnyOtherChangeIsReported() async {
        let funnel = FakeTailscale()
        funnel.sideEffect = { config in
            var allow = config["AllowFunnel"] as? [String: Any] ?? [:]; allow["mac.tail1234.ts.net:47733"] = true; config["AllowFunnel"] = allow
        }
        let funnelResult = await funnel.serve.enable(httpsPort: 47733, target: target)
        XCTAssertEqual(funnelResult, .failure(.funnel(47733)))

        let other = FakeTailscale()
        other.sideEffect = { config in
            var allow = config["AllowFunnel"] as? [String: Any] ?? [:]; allow["mac.tail1234.ts.net:10000"] = nil; config["AllowFunnel"] = allow
        }
        let otherResult = await other.serve.enable(httpsPort: 47733, target: target)
        XCTAssertEqual(otherResult, .failure(.othersChanged))

        let missing = FakeTailscale(); missing.missing = true
        let missingResult = await missing.serve.enable(httpsPort: 47733, target: target)
        XCTAssertEqual(missingResult, .failure(.missing))

        let offline = FakeTailscale(); offline.status = #"{"Self":{"DNSName":""}}"#
        let offlineResult = await offline.serve.enable(httpsPort: 47733, target: target)
        XCTAssertEqual(offlineResult, .failure(.notConnected))
        XCTAssertEqual(offline.calls, [["status", "--json"]])
    }

    // MARK: The runtime

    func testEnablingFromThePageRemovesBrowsersLinkedOverPlainHTTP() async throws {
        let suite = "phone-link-https-test-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("phone-link-https-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let fake = FakeTailscale()
        let service = PhoneLinkService(environment: PhoneLinkService.Environment(),
                                       store: PhoneLinkStore(directory: root.appendingPathComponent("PhoneLink")))
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func device(_ id: String, _ platform: String) -> PhoneLinkDevice {
            PhoneLinkDevice(id: id, name: id, platform: platform, appVersion: nil, tokenHash: String(repeating: "0", count: 64), pairedAt: now, lastSeen: nil)
        }
        service.showForGallery(code: "ABCDEFGH", expires: now, devices: [device("safari", "web"), device("pixel", "android")])
        let runtime = PhoneLinkRuntime(defaults: defaults, port: 47731, loopback: false, interfaces: { [] },
                                       makeService: { service }, httpsPort: 47733, tailscaleServe: fake.serve)
        XCTAssertNil(runtime.httpsHost)
        await runtime.enableHTTPS()
        XCTAssertNil(runtime.httpsHost, "not listening: nothing to proxy to, nothing run")
        XCTAssertEqual(fake.calls, [])

        runtime.showForGallery(address: "100.101.102.103", service: service)
        XCTAssertEqual(runtime.httpsTarget, target)
        await runtime.enableHTTPS()
        XCTAssertEqual(runtime.httpsHost, https)
        XCTAssertEqual(defaults.string(forKey: PhoneLinkRuntime.httpsHostKey), https)
        XCTAssertEqual(runtime.devices.map(\.id), ["pixel"], "the browser linked over HTTP is removed, the app stays")
        XCTAssertNotNil(runtime.httpsMessage)
        XCTAssertEqual(PhoneLinkRuntime(defaults: defaults, interfaces: { [] }, makeService: { service }).httpsHost, https, "kept")

        await runtime.disableHTTPS()
        XCTAssertNil(runtime.httpsHost)
        XCTAssertNil(defaults.string(forKey: PhoneLinkRuntime.httpsHostKey))
        XCTAssertNil(PhoneLinkTailscaleServe.proxy(fake.config, hostPort: https))
        XCTAssertTrue(PhoneLinkTailscaleServe.funnel(fake.config, hostPort: "mac.tail1234.ts.net:10000"))

        // A refusal keeps the plain address and says why.
        fake.config = PhoneLinkTailscaleServe.serveConfig(#"{"TCP":{"47733":{"HTTPS":true}}}"#)!
        await runtime.enableHTTPS()
        XCTAssertNil(runtime.httpsHost)
        XCTAssertEqual(runtime.httpsMessage, PhoneLinkTailscaleServe.Failure.portTaken(47733).message)
        runtime.resetAfterGallery()
        runtime.shutdown()
    }
}
#endif
