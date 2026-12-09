#if os(macOS)
import CryptoKit
import Foundation

/// T-c1 H: the web page the phone link serves itself, for a phone without the app (iPhone, any browser).
/// One HTML file with its style sheet and its script inline, a manifest and two icons: nothing comes from another
/// host. These files hold no data and need no token; every `/v1/` route still asks for the device token.
/// Sources: `PhoneLink/Web/`, joined by `scripts/generate_phone_link_web.py` into `PhoneLinkWebAssets`.
enum PhoneLinkWeb {
    /// The page may run its one inline script and style sheet (named by hash), show its own icons and call its own
    /// origin. Nothing else: no other host, no frame, no form target, no inline handler.
    static let contentSecurityPolicy = [
        "default-src 'none'", "script-src '\(PhoneLinkWebAssets.scriptHash)'", "style-src '\(PhoneLinkWebAssets.styleHash)'",
        "img-src 'self'", "connect-src 'self'", "manifest-src 'self'", "base-uri 'none'", "form-action 'none'",
        "frame-ancestors 'none'",
    ].joined(separator: "; ")

    /// The origin a browser names for the page this listener serves. A request's `Origin` is accepted only when it
    /// is exactly this text (see `PhoneLinkServer.refusal`).
    static func origin(host: String, port: UInt16) -> String { "http://\(host):\(port)" }

    /// T-c1 J: the origin of the page served over HTTPS by `tailscale serve` (tailnet only), from its
    /// `<name>.ts.net:<port>` (see `PhoneLinkTailscaleServe`).
    static func httpsOrigin(_ hostPort: String) -> String { "https://\(hostPort)" }

    /// T-c1 J: once the member chose HTTPS, the plain address no longer serves the page. A browser that opens it
    /// (an old bookmark, Tailscale connected) gets this one: it empties the storage of the plain origin (the token
    /// of a browser linked over HTTP) and goes to the HTTPS address. `hostPort` comes from `tailscale status`, checked
    /// by `PhoneLinkTailscaleServe.isHostPort`; anything else gets no script.
    static func movedResponse(to hostPort: String) -> PhoneLinkResponse {
        let target = PhoneLinkTailscaleServe.isHostPort(hostPort) ? httpsOrigin(hostPort) + "/" : nil
        let script = target.map { "try{localStorage.clear()}catch(e){}location.replace(\"\($0)\")" } ?? ""
        let hash = "'sha256-" + Data(SHA256.hash(data: Data(script.utf8))).base64EncodedString() + "'"
        let link = target.map { "<p><a href=\"\($0)\">\($0)</a></p>" } ?? ""
        let html = """
        <!doctype html><html lang="fr"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width">\
        <title>Goalong</title></head><body><p>Goalong s’ouvre maintenant en HTTPS.</p>\(link)\
        \(script.isEmpty ? "" : "<script>\(script)</script>")</body></html>
        """
        return PhoneLinkResponse(status: 200, body: Data(html.utf8), contentType: "text/html; charset=utf-8", headers: [
            "Content-Security-Policy: default-src 'none'; script-src \(hash); base-uri 'none'; form-action 'none'; frame-ancestors 'none'",
            "Referrer-Policy: no-referrer", "X-Frame-Options: DENY",
        ])
    }

    /// The page or one of its files, or nil for any other request.
    static func response(_ request: PhoneLinkRequest) -> PhoneLinkResponse? {
        guard request.method == "GET" else { return nil }
        switch request.path {
        case "/":
            return PhoneLinkResponse(status: 200, body: PhoneLinkWebAssets.page, contentType: "text/html; charset=utf-8", headers: [
                "Content-Security-Policy: \(contentSecurityPolicy)", "Referrer-Policy: no-referrer", "X-Frame-Options: DENY",
                "Cross-Origin-Opener-Policy: same-origin", "Permissions-Policy: camera=(), microphone=(), geolocation=()",
            ])
        case "/manifest.webmanifest": return file(PhoneLinkWebAssets.manifest, "application/manifest+json; charset=utf-8")
        case "/icon.svg": return file(PhoneLinkWebAssets.icon, "image/svg+xml")
        case "/apple-touch-icon.png": return file(PhoneLinkWebAssets.touchIcon, "image/png")
        default: return nil
        }
    }

    private static func file(_ body: Data, _ type: String) -> PhoneLinkResponse {
        PhoneLinkResponse(status: 200, body: body, contentType: type, headers: ["Content-Security-Policy: default-src 'none'"])
    }
}
#endif
