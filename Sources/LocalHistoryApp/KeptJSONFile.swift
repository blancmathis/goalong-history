#if os(macOS)
import Foundation

/// One JSON file of a page's own folder in LocalHistory (Practices/, Training/). Written whole, the version before it kept
/// beside it. An unreadable file is never replaced: the first write moves it aside under a dated name. Reading writes nothing.
struct KeptJSONFile<Value: Codable> {
    let url: URL
    var maximumBytes = 4 * 1024 * 1024

    enum Loaded {
        case missing
        case value(Value)
        /// The file cannot be read: what the copy before it holds, when that one can.
        case damaged(previous: Value?)
    }

    var previousURL: URL { url.deletingPathExtension().appendingPathExtension("previous.json") }

    func load() -> Loaded {
        guard Self.exists(url) else { return .missing }
        if let value = try? decode(url) { return .value(value) }
        return .damaged(previous: try? decode(previousURL))
    }

    func save(_ value: Value) throws {
        let folder = url.deletingLastPathComponent(), files = FileManager.default
        guard BraiseStore.isFreeOfSymlinks(folder) else { throw CocoaError(.fileWriteNoPermission) }
        try files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard BraiseStore.isFreeOfSymlinks(folder) else { throw CocoaError(.fileWriteNoPermission) }
        if Self.exists(url) {
            if (try? decode(url)) != nil {
                try BraiseStore.write(BraiseStore.read(url, maximumBytes: maximumBytes), to: previousURL)
            } else {
                _ = try BraiseStore.moveDamagedFileAside(url, base: url.deletingPathExtension().lastPathComponent)
            }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]; encoder.dateEncodingStrategy = .iso8601
        try BraiseStore.write(encoder.encode(value), to: url)
    }

    private func decode(_ url: URL) throws -> Value {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(Value.self, from: BraiseStore.read(url, maximumBytes: maximumBytes))
    }

    /// Any directory entry, a dangling link included.
    private static func exists(_ url: URL) -> Bool { (try? FileManager.default.attributesOfItem(atPath: url.path)) != nil }
}
#endif
