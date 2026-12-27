#if os(macOS)
import CryptoKit
import Foundation

/// T-mobile D1: values and print of the v2's answers. Pure, usable off the main thread.
enum PhoneLinkJSON {
    /// Sorted keys: the same data always gives the same bytes, so the same print.
    static func data(_ object: Any) -> Data {
        (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed])) ?? Data("null".utf8)
    }
    /// The first 16 hex digits of the SHA-256.
    static func print(_ data: Data) -> String {
        SHA256.hash(data: data).prefix(8).map { String(format: "%02x", $0) }.joined()
    }
    static func print(_ object: Any) -> String { print(data(object)) }

    /// `null` = not measured, never 0.
    static func orNull(_ value: Any?) -> Any { value ?? NSNull() }
    /// As it is written, without the binary tail (`0.4`, not `0.40000000000000002`).
    static func number(_ value: Double) -> Any {
        value.isFinite ? NSDecimalNumber(string: "\(value)", locale: Locale(identifier: "en_US_POSIX")) : NSNull()
    }

    static func iso(_ date: Date, _ zone: TimeZone) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = zone
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }
    /// With or without fractions of a second.
    static func date(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: text)
    }

    // MARK: Reading what a phone sent

    /// A JSON number; `true` is not one.
    static func double(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(), number.doubleValue.isFinite else { return nil }
        return number.doubleValue
    }
    /// `true` or `false`; 1 is not one.
    static func bool(_ value: Any?) -> Bool? {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
        return number.boolValue
    }
    static func uuid(_ value: Any?) -> UUID? { (value as? String).flatMap(UUID.init(uuidString:)) }
    /// True when a key of this name is anywhere inside.
    static func holds(key: String, in value: Any) -> Bool {
        if let object = value as? [String: Any] {
            return object.contains { $0.key.lowercased() == key || holds(key: key, in: $0.value) }
        }
        return (value as? [Any])?.contains { holds(key: key, in: $0) } ?? false
    }
}

/// What a page holds at one moment: its state and its data, already written. `tag` leaves `asOf` out: it moves only when
/// something the phone shows has moved.
struct PhoneLinkPhoto: Sendable, Equatable {
    enum State: String, Sendable {
        case ready, reading, partial, off, denied, error
    }
    let state: State
    let day: String
    /// The hour of the data, not of the answer.
    var asOf: Date
    /// The JSON of `data`; nil = `null`.
    let data: Data?
    let tag: String

    init(_ state: State, day: String, asOf: Date, data: Data? = nil) {
        self.state = state; self.day = day; self.asOf = asOf; self.data = data
        tag = PhoneLinkJSON.print(Data("{\"data\":".utf8) + (data ?? Data("null".utf8)) + Data(",\"day\":\"\(day)\",\"state\":\"\(state.rawValue)\"}".utf8))
    }

    /// `{"v":2,"asOf",…,"data"}`, or 304 when the phone already has this tag.
    func response(ifNoneMatch: String?, zone: TimeZone) -> PhoneLinkResponse {
        let etag = "ETag: \"\(tag)\"", hour = PhoneLinkJSON.iso(asOf, zone)
        if Self.matches(ifNoneMatch, tag: tag) {
            return PhoneLinkResponse(status: 304, body: Data(), headers: [etag, "X-Goalong-As-Of: \(hour)"])
        }
        // Keys in order, as `PhoneLinkResponse.json` writes them.
        let body = Data("{\"asOf\":\"\(hour)\",\"data\":".utf8) + (data ?? Data("null".utf8))
            + Data(",\"day\":\"\(day)\",\"state\":\"\(state.rawValue)\",\"timeZone\":".utf8) + PhoneLinkJSON.data(zone.identifier) + Data(",\"v\":2}".utf8)
        return PhoneLinkResponse(status: 200, body: body, headers: [etag])
    }

    static func matches(_ header: String?, tag: String) -> Bool {
        guard let header else { return false }
        return header.split(separator: ",").contains { item in
            var item = item.trimmingCharacters(in: .whitespaces)
            if item.hasPrefix("W/") { item.removeFirst(2) }
            return item == "*" || item == "\"\(tag)\""
        }
    }

    /// The object's JSON, at most `maximum` bytes: past it, `list` loses its last rows and `"truncated": true` says so.
    static func fit(_ object: [String: Any], list: String, maximum: Int) -> Data {
        let whole = PhoneLinkJSON.data(object)
        guard whole.count > maximum, let rows = object[list] as? [Any] else { return whole }
        var next = object
        next["truncated"] = true
        next[list] = [Any]()
        var size = PhoneLinkJSON.data(next).count, kept: [Any] = []
        for row in rows {
            size += PhoneLinkJSON.data(row).count + 1
            guard size <= maximum else { break }
            kept.append(row)
        }
        next[list] = kept
        return PhoneLinkJSON.data(next)
    }
}
#endif
