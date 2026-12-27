#if os(macOS)
import Foundation

/// T-c1 « Liaison téléphone »: the HTTP/1.1 subset the phone speaks (contract `.orchestrateur/T-c1-liaison-contrat.md`).
/// One request per connection, a `Content-Length` body only (no chunked body, no keep-alive), JSON UTF-8 answers.
struct PhoneLinkRequest: Equatable {
    var method: String
    var path: String
    var query: [String: String] = [:]
    /// Header names in lower case.
    var headers: [String: String] = [:]
    var body = Data()
    /// Set by the server: nothing is done for a request that waited past it (`timedOut`).
    var deadline: ContinuousClock.Instant?
    /// Set by the server: who decides this request, the handler or the deadline. Never both.
    var fate: PhoneLinkRequestFate?

    /// The `Authorization: Bearer <token>` value, or nil.
    var bearerToken: String? {
        guard let value = headers["authorization"] else { return nil }
        let parts = value.split(separator: " ", maxSplits: 1)
        guard parts.count == 2, parts[0].lowercased() == "bearer" else { return nil }
        let token = parts[1].trimmingCharacters(in: .whitespaces)
        return token.isEmpty ? nil : token
    }
}

/// One request is decided once: the handler begins it, or the server's deadline ends it. The phone then reads
/// `timedOut` only when nothing was applied, and a begun request always gets its real answer.
final class PhoneLinkRequestFate: @unchecked Sendable, Equatable {
    private enum State { case waiting, begun, expired }
    private let lock = NSLock()
    private var state = State.waiting

    /// The handler starts work. False: the deadline came first, do nothing.
    func begin() -> Bool { lock.withLock { if state == .waiting { state = .begun }; return state == .begun } }
    /// The deadline. False: the handler has begun, its answer follows.
    func expire() -> Bool { lock.withLock { if state == .waiting { state = .expired }; return state == .expired } }

    static func == (left: PhoneLinkRequestFate, right: PhoneLinkRequestFate) -> Bool { left === right }
}

/// The contract's error codes and their HTTP status.
enum PhoneLinkErrorCode: String {
    case unauthorized, notPaired, badRequest, notFound, locked, wrongPassword, throttled, disabled, tooLarge
    /// The request waited more than 10 s on the Mac: nothing was applied, the phone may send it again.
    case timedOut
    /// v2: the object changed on the Mac (its present state comes along); the hour asked is taken; the gesture waited
    /// too long; to be done on the Mac; a module or a file of the Mac that cannot be written now.
    case conflict, taken, expired, needsMac, off

    var status: Int {
        switch self {
        case .unauthorized, .notPaired: return 401
        case .badRequest: return 400
        case .notFound: return 404
        case .locked, .wrongPassword, .needsMac: return 403
        case .conflict, .taken: return 409
        case .expired: return 410
        case .throttled: return 429
        case .disabled, .timedOut, .off: return 503
        case .tooLarge: return 413
        }
    }
}

struct PhoneLinkResponse: Equatable {
    var status: Int
    var body: Data
    /// JSON for every `/v1/` route; the web page and its files name their own type (`PhoneLinkWeb`).
    var contentType = "application/json; charset=utf-8"
    /// More header lines (« Name: value »), for the web page: its Content-Security-Policy.
    var headers: [String] = []

    /// A JSON object answer (sorted keys: stable for tests and diffs).
    static func json(_ object: [String: Any], status: Int = 200) -> PhoneLinkResponse {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data("{}".utf8)
        return PhoneLinkResponse(status: status, body: data)
    }

    /// `{"error": code, "message": texte FR, "retryAfterSeconds"?: n}` plus `extra` fields.
    /// The one answer to a request that waited past its deadline.
    static let timedOut = PhoneLinkResponse.error(.timedOut, "Le Mac a répondu trop tard : rien n’a été appliqué. Réessayez.")

    static func error(_ code: PhoneLinkErrorCode, _ message: String, retryAfter: Int? = nil,
                      extra: [String: Any] = [:]) -> PhoneLinkResponse {
        var object = extra
        object["error"] = code.rawValue
        object["message"] = message
        if let retryAfter { object["retryAfterSeconds"] = max(1, retryAfter) }
        return json(object, status: code.status)
    }

    var retryAfterSeconds: Int? {
        ((try? JSONSerialization.jsonObject(with: body)) as? [String: Any])?["retryAfterSeconds"] as? Int
    }

    static func reason(_ status: Int) -> String {
        switch status {
        case 200: return "OK"
        case 202: return "Accepted"
        case 304: return "Not Modified"
        case 400: return "Bad Request"
        case 401: return "Unauthorized"
        case 403: return "Forbidden"
        case 404: return "Not Found"
        case 405: return "Method Not Allowed"
        case 409: return "Conflict"
        case 410: return "Gone"
        case 411: return "Length Required"
        case 413: return "Payload Too Large"
        case 429: return "Too Many Requests"
        case 431: return "Request Header Fields Too Large"
        case 503: return "Service Unavailable"
        default: return "Error"
        }
    }

    /// The bytes on the wire. `Connection: close`: the server ends the connection after each answer.
    func serialized() -> Data {
        var head = "HTTP/1.1 \(status) \(Self.reason(status))\r\n"
        // A 304 has no body: its length would be the one of the answer the phone already holds.
        if status != 304 {
            head += "Content-Type: \(contentType)\r\n"
            head += "Content-Length: \(body.count)\r\n"
        }
        head += "Cache-Control: no-store\r\n"
        // Never read as another type, never embedded by a page of another origin. No CORS header, ever.
        head += "X-Content-Type-Options: nosniff\r\n"
        head += "Cross-Origin-Resource-Policy: same-origin\r\n"
        for line in headers { head += line + "\r\n" }
        if let retry = retryAfterSeconds { head += "Retry-After: \(retry)\r\n" }
        head += "Connection: close\r\n\r\n"
        return Data(head.utf8) + body
    }
}

/// Reads one request from the bytes received so far. Pure: the server feeds it the buffer after each read.
enum PhoneLinkHTTPParser {
    static let maximumHeaderBytes = 16 * 1024
    /// A device-usage upload of 31 days stays far below this.
    static let maximumBodyBytes = 2 * 1024 * 1024
    /// Every other route: a pairing or a pause request is a few hundred bytes (`/v1/pair` is read without a token).
    static let maximumSmallBodyBytes = 8 * 1024

    static func maximumBodyBytes(path: String) -> Int {
        path == "/v1/device-usage" ? maximumBodyBytes : maximumSmallBodyBytes
    }

    enum Outcome: Equatable {
        case incomplete
        case request(PhoneLinkRequest)
        case invalid(PhoneLinkResponse)
    }

    static func parse(_ data: Data) -> Outcome {
        let separator = Data("\r\n\r\n".utf8)
        guard let end = data.range(of: separator) else {
            return data.count > maximumHeaderBytes
                ? .invalid(.error(.tooLarge, "En-têtes trop longs.")) : .incomplete
        }
        // Same answer whether the end of the headers came in the same packet or not.
        guard end.lowerBound <= maximumHeaderBytes else { return .invalid(.error(.tooLarge, "En-têtes trop longs.")) }
        guard let head = String(data: data[data.startIndex..<end.lowerBound], encoding: .utf8) else {
            return .invalid(.error(.badRequest, "En-têtes illisibles."))
        }
        var lines = head.components(separatedBy: "\r\n")
        let requestLine = lines.removeFirst().split(separator: " ", omittingEmptySubsequences: false)
        guard requestLine.count == 3, ["HTTP/1.1", "HTTP/1.0"].contains(String(requestLine[2])),
              requestLine[0].allSatisfy({ $0.isASCII && $0.isUppercase }), !requestLine[0].isEmpty,
              requestLine[1].hasPrefix("/") else {
            return .invalid(.error(.badRequest, "Requête HTTP invalide."))
        }
        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { return .invalid(.error(.badRequest, "En-tête invalide.")) }
            let name = line[line.startIndex..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, name.allSatisfy({ $0.isASCII && !$0.isWhitespace }) else {
                return .invalid(.error(.badRequest, "En-tête invalide."))
            }
            // A repeated Content-Length, Authorization, Host or Origin is ambiguous: refused, never guessed.
            if headers[name] != nil, ["content-length", "authorization", "host", "transfer-encoding", "origin"].contains(name) {
                return .invalid(.error(.badRequest, "En-tête en double."))
            }
            headers[name] = value
        }
        guard headers["transfer-encoding"] == nil else {
            return .invalid(.error(.badRequest, "Corps par morceaux non pris en charge : envoyez Content-Length."))
        }
        let (path, query) = split(String(requestLine[1]))
        guard let path else { return .invalid(.error(.badRequest, "Adresse invalide.")) }
        var length = 0
        if let raw = headers["content-length"] {
            guard let value = Int(raw), value >= 0, raw.allSatisfy(\.isNumber) else {
                return .invalid(.error(.badRequest, "Content-Length invalide."))
            }
            // Refused from the header alone, before the body is read.
            let maximum = maximumBodyBytes(path: path)
            guard value <= maximum else {
                return .invalid(.error(.tooLarge, maximum == maximumBodyBytes ? "Corps trop grand (2 Mo au plus)." : "Corps trop grand (8 Ko au plus pour cette route)."))
            }
            length = value
        }
        let bodyStart = end.upperBound
        guard data.endIndex - bodyStart >= length else { return .incomplete }
        let body = Data(data[bodyStart..<(bodyStart + length)])
        return .request(PhoneLinkRequest(method: String(requestLine[0]), path: path, query: query, headers: headers, body: body))
    }

    /// `/v1/today?day=2026-12-09` → (`/v1/today`, [day: 2026-12-09]). Nil path when it cannot be decoded.
    static func split(_ target: String) -> (String?, [String: String]) {
        guard let components = URLComponents(string: "http://phone.invalid" + target) else { return (nil, [:]) }
        var query: [String: String] = [:]
        for item in components.queryItems ?? [] where query[item.name] == nil { query[item.name] = item.value ?? "" }
        let path = components.path.isEmpty ? "/" : components.path
        return (path, query)
    }
}
#endif
