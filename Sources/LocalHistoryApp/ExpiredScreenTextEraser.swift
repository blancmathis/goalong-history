#if os(macOS)
    import Darwin
    import Foundation
    import LocalHistoryCore

    /// Removes the text seen on screen from one expired summary. The first bytes tell a new summary from an older one:
    /// an older one is not decoded and never written.
    enum ExpiredScreenTextEraser {
        enum Failure: Error { case unreadable, unknownFields }

        static let activityMemorySuffix = ".memory.json"
        static let computerHistorySuffix = ".computer-history.json"
        static let mirrorSuffix = "-goalong-computer-history.md"
        private static let maximumBytes = 128 * 1_024 * 1_024

        static func isNewSummary(_ file: URL) -> Bool {
            let name = file.lastPathComponent
            guard name.hasSuffix(activityMemorySuffix) || name.hasSuffix(computerHistorySuffix),
                let start = read(file, upTo: ScreenTextExpiry.recognitionByteCount)
            else { return false }
            return ScreenTextExpiry.isRecorded(inFirstBytes: start)
        }

        /// `mirrorDirectory` holds the optional Codex copies of the computer-history summaries.
        static func erase(_ file: URL, day: Date, mirrorDirectory: URL?) throws {
            let directory = file.deletingLastPathComponent()
            if file.lastPathComponent.hasSuffix(computerHistorySuffix) {
                try ComputerHistoryStore(
                    rootDirectory: directory.deletingLastPathComponent(),
                    codexMemoryDirectory: mirrorDirectory ?? directory
                ).eraseScreenText(for: day)
            } else {
                try eraseActivityMemory(file)
            }
        }

        private static func eraseActivityMemory(_ file: URL) throws {
            guard let data = read(file, upTo: maximumBytes + 1), data.count <= maximumBytes else { throw Failure.unreadable }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let memory = try decoder.decode(ActivityMemory.self, from: data)
            guard memory.accessibleTextExpiry != nil else { return }
            // A later version may add fields this one does not know: writing the file again would lose them.
            guard let found = try JSONSerialization.jsonObject(with: data) as? NSDictionary,
                let known = try JSONSerialization.jsonObject(with: encode(memory)) as? NSDictionary,
                found == known
            else { throw Failure.unknownFields }

            // The page goes first: the record in the JSON stays until everything is done, so a failure is tried again.
            let page = file.deletingPathExtension().appendingPathExtension("md")
            var information = stat()
            if lstat(page.path, &information) == 0 {
                guard let text = read(page, upTo: maximumBytes) else { throw Failure.unreadable }
                try write(
                    Data(ActivityMemoryMarkdownRenderer.erasingScreenText(in: String(decoding: text, as: UTF8.self), of: memory).utf8),
                    to: page
                )
            }
            try write(encode(memory.erasingScreenText()), to: file)
        }

        /// Same form as the files the analysis writes.
        private static func encode(_ memory: ActivityMemory) throws -> Data {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            return try encoder.encode(memory)
        }

        private static func write(_ data: Data, to file: URL) throws {
            try GoalongOwnedAtomicFileWriter.write(data, to: file)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        }

        private static func read(_ file: URL, upTo count: Int) -> Data? {
            let descriptor = file.path.withCString { open($0, O_RDONLY | O_CLOEXEC | O_NOFOLLOW) }
            guard descriptor >= 0 else { return nil }
            let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
            var information = stat()
            guard fstat(descriptor, &information) == 0, (information.st_mode & S_IFMT) == S_IFREG else { return nil }
            return try? handle.read(upToCount: count) ?? Data()
        }
    }
#endif
