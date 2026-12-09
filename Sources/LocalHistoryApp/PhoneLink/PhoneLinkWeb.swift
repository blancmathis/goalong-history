#if os(macOS)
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
