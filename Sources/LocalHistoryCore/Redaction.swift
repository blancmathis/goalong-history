import Foundation

public enum StringSanitizer {
    public static func clean(_ input: String?, maxLength: Int) -> String? {
        guard let input else { return nil }

        let whitespaceNormalized = input.replacingOccurrences(
            of: "[\\r\\n\\t]+",
            with: " ",
            options: .regularExpression
        )

        let filteredScalars = whitespaceNormalized.unicodeScalars.filter { scalar in
            switch scalar.value {
            case 0x7F...0x9F:
                return false
            case 0x20...0xD7FF, 0xE000...0xFFFD, 0x10000...0x10FFFF:
                return true
            default:
                return false
            }
        }

        let cleaned = String(String.UnicodeScalarView(filteredScalars))
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !cleaned.isEmpty else { return nil }
        if cleaned.count <= maxLength { return cleaned }
        return String(cleaned.prefix(maxLength)) + "…"
    }
}

public enum PrivacyClassifier {
    public static func containsPrivateMarker(in values: [String?], markers: [String]) -> Bool {
        let prepared = preparedMarkers(markers)
        guard !prepared.ascii.isEmpty || !prepared.other.isEmpty else { return false }
        return values.contains { value in
            guard let value, !value.isEmpty else { return false }
            // Up to 80 labels per window, several times a minute: plain ASCII needs no locale-aware search.
            if prepared.foldsASCII, value.utf8.allSatisfy({ $0 < 0x80 }) {
                let bytes = value.utf8.map { $0 >= 0x41 && $0 <= 0x5A ? $0 + 0x20 : $0 }
                return prepared.ascii.contains { contains(bytes, $0) }
            }
            let folded = value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            let bytes = Array(folded.utf8)
            return prepared.ascii.contains { contains(bytes, $0) }
                || prepared.other.contains { folded.localizedCaseInsensitiveContains($0) }
        }
    }

    private struct Markers {
        let source: [String], locale: String
        /// Folded markers, split: an ASCII one is searched as bytes, any other with the locale-aware search.
        var ascii: [[UInt8]] = [], other: [String] = []
        /// False where the locale folds ASCII letters differently (Turkish dotless i).
        let foldsASCII: Bool
    }
    private static let markersLock = NSLock()
    private static var cachedMarkers: Markers?

    /// The configured markers rarely change: fold them once per list and locale.
    private static func preparedMarkers(_ markers: [String]) -> Markers {
        let locale = Locale.current.identifier
        markersLock.lock(); defer { markersLock.unlock() }
        if let cachedMarkers, cachedMarkers.locale == locale, cachedMarkers.source == markers { return cachedMarkers }
        var value = Markers(source: markers, locale: locale,
                            foldsASCII: !["tr", "az", "lt"].contains(String(locale.prefix(2))))
        for marker in markers {
            let folded = marker.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !folded.isEmpty else { continue }
            if folded.utf8.allSatisfy({ $0 < 0x80 }) { value.ascii.append(Array(folded.utf8)) } else { value.other.append(folded) }
        }
        cachedMarkers = value
        return value
    }

    private static func contains(_ haystack: [UInt8], _ needle: [UInt8]) -> Bool {
        guard let first = needle.first, haystack.count >= needle.count else { return false }
        for start in 0...(haystack.count - needle.count) where haystack[start] == first {
            if haystack[start..<(start + needle.count)].elementsEqual(needle) { return true }
        }
        return false
    }
}

public enum URLRedactor {
    private static let sensitiveParameterNames: Set<String> = [
        "access_token", "auth", "authorization", "code", "credential", "jwt",
        "key", "magic", "nonce", "oauth_token", "password", "refresh_token",
        "secret", "session", "sessionid", "signature", "sso", "state", "ticket", "token",
        "id_token", "api_key", "apikey", "api-key", "client_secret", "code_verifier", "otp", "sig",
        "x-amz-signature", "x-amz-credential", "x-amz-security-token", "private_key", "passwd", "pwd",
        "bearer", "assertion", "samlresponse", "x-goog-signature", "x-goog-credential",
    ]
    private static let sensitiveNameSuffixes = ["_token", "-token", "_secret", "-secret", "_password", "_apikey", "_api_key", "signature"]

    private static func isSensitiveParameter(_ name: String) -> Bool {
        sensitiveParameterNames.contains(name) || sensitiveNameSuffixes.contains { name.hasSuffix($0) }
    }

    public static func sanitize(
        _ rawValue: String?,
        redactAllQueryValues: Bool,
        maxLength: Int
    ) -> URLSnapshot? {
        guard let cleaned = StringSanitizer.clean(rawValue, maxLength: maxLength * 2) else {
            return nil
        }

        guard var components = URLComponents(string: cleaned) else {
            // Fail closed: never serialize a value that could not be parsed and redacted.
            return nil
        }

        var redactionApplied = false

        if components.user != nil {
            components.user = nil
            redactionApplied = true
        }
        if components.password != nil {
            components.password = nil
            redactionApplied = true
        }
        if components.fragment != nil {
            components.fragment = nil
            redactionApplied = true
        }

        if let items = components.queryItems, !items.isEmpty {
            components.queryItems = items.map { item in
                let normalizedName = item.name.lowercased()
                if redactAllQueryValues || isSensitiveParameter(normalizedName) {
                    if item.value != nil { redactionApplied = true }
                    return URLQueryItem(name: item.name, value: nil)
                }
                return item
            }
        }

        let rendered = components.string ?? cleaned
        let finalValue = StringSanitizer.clean(rendered, maxLength: maxLength) ?? rendered
        if finalValue.count < rendered.count { redactionApplied = true }

        return URLSnapshot(
            value: finalValue,
            host: components.host?.lowercased(),
            redactionApplied: redactionApplied
        )
    }

    public static func domain(_ host: String?, matches excludedDomains: [String]) -> Bool {
        guard let host = host?.lowercased(), !host.isEmpty else { return false }

        return excludedDomains.contains { rawDomain in
            let domain =
                rawDomain
                .lowercased()
                .trimmingCharacters(in: CharacterSet(charactersIn: ". "))
            guard !domain.isEmpty else { return false }
            return host == domain || host.hasSuffix("." + domain)
        }
    }
}
