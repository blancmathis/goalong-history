#if os(macOS)
    import AppKit
    import CoreFoundation
    import Darwin
    import Foundation
    import LocalHistoryCore

    enum CodexAppServerError: LocalizedError {
        case executableUnavailable
        case launchFailed(String)
        case processExited(String)
        case timeout(String)
        case protocolLimitExceeded(String)
        case malformedResponse(String)
        case server(String)
        case loginFailed(String)
        case accountNotChatGPT(String)
        case signedOut
        case homeBusy
        case generationFailed(String)

        var errorDescription: String? {
            switch self {
            case .executableUnavailable:
                return tu("Codex n’est pas installé. Installez Codex (ligne de commande), puis revenez ici pour connecter ChatGPT.")
            case .launchFailed(let message):
                return "Codex n’a pas pu démarrer : \(Self.boundedDetail(message))"
            case .processExited(let message):
                return message.isEmpty
                    ? "Codex s’est arrêté de façon inattendue."
                    : "Codex s’est arrêté de façon inattendue : \(Self.boundedDetail(message))"
            case .timeout(let operation):
                return tu("Codex n’a pas répondu à temps (\(Self.boundedDetail(operation))). Réessayez dans un instant.")
            case .protocolLimitExceeded(let message):
                return "La réponse de Codex dépasse la limite de sécurité de Goalong : \(Self.boundedDetail(message))"
            case .malformedResponse(let message):
                return "Codex a renvoyé une réponse invalide : \(Self.boundedDetail(message))"
            case .server(let message):
                return "Codex a signalé une erreur : \(Self.boundedDetail(message))"
            case .loginFailed(let message):
                return message.isEmpty
                    ? "La connexion à ChatGPT n’a pas abouti."
                    : "La connexion à ChatGPT a échoué : \(Self.boundedDetail(message))"
            case .accountNotChatGPT(let mode):
                return
                    tu("Goalong n’utilise pas les identifiants \(Self.boundedDetail(mode)) actifs, car ils peuvent être facturés comme un usage de l’API. Connectez-vous plutôt avec ChatGPT.")
            case .signedOut:
                return tu("Vous n’êtes pas connecté à ChatGPT. Connectez-vous, puis réessayez.")
            case .homeBusy:
                return tu("Une autre analyse utilise déjà la connexion Codex de Goalong. Réessayez dans un instant.")
            case .generationFailed(let message):
                return message.isEmpty
                    ? "L’analyse n’a pas abouti."
                    : "L’analyse n’a pas abouti : \(Self.boundedDetail(message))"
            }
        }

        private static func boundedDetail(_ value: String) -> String {
            CodexAppServerLimits.boundedUTF8(
                ActivitySemanticTextSanitizer.redact(value) ?? "",
                maximumBytes: 4_096
            )
        }
    }

    /// One process-wide lease per Codex home. Two Codex processes on the same directory would
    /// rewrite each other's `config.toml` (different permission profiles) and prune each other's
    /// live state, so a session holds the lease from `prepareCodexHome` until its process has
    /// exited and the exit prune has run.
    final class CodexHomeLease {
        private static let condition = NSCondition()
        private static var held = Set<String>()

        private let key: String
        private let lock = NSLock()
        private var released = false

        private init(key: String) { self.key = key }

        static func acquire(for directory: URL, waiting timeout: TimeInterval) throws -> CodexHomeLease {
            let key = canonicalKey(for: directory)
            let deadline = Date().addingTimeInterval(max(0, timeout))
            condition.lock()
            defer { condition.unlock() }
            while held.contains(key) {
                guard condition.wait(until: deadline) else { throw CodexAppServerError.homeBusy }
            }
            held.insert(key)
            return CodexHomeLease(key: key)
        }

        /// Resolves symlinks of the nearest existing ancestor, so the key is the same before and
        /// after the directory is created (`/var` versus `/private/var`).
        private static func canonicalKey(for directory: URL) -> String {
            var existing = directory.standardizedFileURL
            var suffix: [String] = []
            while !FileManager.default.fileExists(atPath: existing.path), existing.pathComponents.count > 1 {
                suffix.insert(existing.lastPathComponent, at: 0)
                existing.deleteLastPathComponent()
            }
            var resolved = existing.resolvingSymlinksInPath()
            for component in suffix { resolved.appendPathComponent(component) }
            return resolved.path
        }

        func release() {
            lock.lock()
            let alreadyReleased = released
            released = true
            lock.unlock()
            guard !alreadyReleased else { return }
            Self.condition.lock()
            Self.held.remove(key)
            Self.condition.broadcast()
            Self.condition.unlock()
        }
    }

    struct CodexAppServerLimits {
        var maximumProtocolLineBytes = 8 * 1_024 * 1_024
        var maximumBufferedStdoutBytes = 8 * 1_024 * 1_024 + 65_536
        var maximumDeferredMessages = 512
        var maximumDeferredBytes = 16 * 1_024 * 1_024
        var maximumMessages = 20_000
        var maximumBlankLines = 4_096
        var maximumBlankLineBytes = 65_536
        var maximumRecapCandidateBytes = 2 * 1_024 * 1_024
        var maximumRecapMarkdownBytes = 1 * 1_024 * 1_024
        var maximumStderrBytes = 65_536
        var maximumErrorBytes = 4_096

        static let production = CodexAppServerLimits()

        static func boundedUTF8(_ value: String, maximumBytes: Int) -> String {
            guard maximumBytes > 0, value.utf8.count > maximumBytes else {
                return maximumBytes > 0 ? value : ""
            }
            let marker = Data("…".utf8)
            let prefixLimit =
                maximumBytes >= marker.count
                ? maximumBytes - marker.count
                : maximumBytes
            var prefix = Data(value.utf8.prefix(prefixLimit))
            while !prefix.isEmpty, String(data: prefix, encoding: .utf8) == nil {
                prefix.removeLast()
            }
            let suffix = maximumBytes >= marker.count ? "…" : ""
            return (String(data: prefix, encoding: .utf8) ?? "") + suffix
        }
    }

    enum CodexAppServerWireEncoder {
        static func encode(
            _ object: [String: Any],
            limits: CodexAppServerLimits = .production
        ) throws -> Data {
            guard JSONSerialization.isValidJSONObject(object) else {
                throw CodexAppServerError.malformedResponse("Goalong a tenté d’envoyer un JSON invalide.")
            }
            var data = try JSONSerialization.data(withJSONObject: object, options: [])
            guard data.count <= limits.maximumProtocolLineBytes else {
                throw CodexAppServerError.protocolLimitExceeded(
                    "une ligne JSON envoyée dépasse \(limits.maximumProtocolLineBytes) octets."
                )
            }
            data.append(0x0A)
            return data
        }
    }

    enum CodexAppServerTimedWriter {
        static func prepareNonBlocking(_ descriptor: Int32) throws {
            let flags = Darwin.fcntl(descriptor, F_GETFL)
            guard flags >= 0,
                Darwin.fcntl(descriptor, F_SETFL, flags | O_NONBLOCK) >= 0
            else {
                throw CodexAppServerError.launchFailed(String(cString: strerror(errno)))
            }
        }

        static func write(
            _ data: Data,
            to descriptor: Int32,
            deadline: Date,
            operation: String,
            errorDetail: () -> String = { "" }
        ) throws {
            var offset = 0
            try data.withUnsafeBytes { bytes in
                while offset < bytes.count {
                    let remaining = deadline.timeIntervalSinceNow
                    guard remaining > 0 else {
                        throw CodexAppServerError.timeout(operation)
                    }
                    var pollDescriptor = pollfd(
                        fd: descriptor,
                        events: Int16(POLLOUT | POLLHUP | POLLERR),
                        revents: 0
                    )
                    let timeoutMilliseconds = Int32(
                        min(max(remaining * 1_000, 0), Double(Int32.max))
                    )
                    let pollResult = Darwin.poll(&pollDescriptor, 1, timeoutMilliseconds)
                    if pollResult == 0 {
                        throw CodexAppServerError.timeout(operation)
                    }
                    if pollResult < 0 {
                        if errno == EINTR { continue }
                        throw CodexAppServerError.processExited(errorDetail())
                    }
                    if pollDescriptor.revents & Int16(POLLHUP | POLLERR | POLLNVAL) != 0 {
                        throw CodexAppServerError.processExited(errorDetail())
                    }

                    let written = Darwin.write(
                        descriptor,
                        bytes.baseAddress?.advanced(by: offset),
                        bytes.count - offset
                    )
                    if written < 0, errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK {
                        continue
                    }
                    guard written > 0 else {
                        throw CodexAppServerError.processExited(errorDetail())
                    }
                    offset += written
                }
            }
        }
    }

    enum CodexAppServerMessageRouter {
        static func strictIntegerID(from value: Any?) -> Int? {
            guard let number = value as? NSNumber,
                CFGetTypeID(number) != CFBooleanGetTypeID()
            else { return nil }
            let integerEncodings: Set<String> = ["c", "s", "i", "l", "q", "C", "S", "I", "L", "Q"]
            guard integerEncodings.contains(String(cString: number.objCType)) else { return nil }
            return Int(number.stringValue)
        }

        static func responseID(in message: [String: Any]) throws -> Int? {
            guard message.keys.contains("id") else { return nil }
            guard let id = strictIntegerID(from: message["id"]) else {
                throw CodexAppServerError.malformedResponse(
                    "l’identifiant d’une réponse JSON-RPC n’est pas un entier."
                )
            }
            return id
        }

        static func notificationMethod(in message: [String: Any]) throws -> String {
            guard try responseID(in: message) == nil else {
                throw CodexAppServerError.malformedResponse(
                    "une réponse JSON-RPC ne correspond à aucune demande."
                )
            }
            guard let method = message["method"] as? String, !method.isEmpty else {
                throw CodexAppServerError.malformedResponse(
                    "la méthode d’une notification JSON-RPC est absente."
                )
            }
            return method
        }
    }

    struct CodexStreamingRedactor {
        private var pending = ""

        mutating func append(_ delta: String) -> String {
            guard !delta.isEmpty else { return "" }
            pending.append(delta)
            guard let newline = pending.lastIndex(of: "\n") else { return "" }
            let boundary = pending.index(after: newline)
            let completeLines = String(pending[..<boundary])
            pending = String(pending[boundary...])
            guard let redacted = ActivitySemanticTextSanitizer.redact(completeLines) else {
                return ""
            }
            return redacted + "\n"
        }

        mutating func finish() -> String {
            defer { pending = "" }
            return ActivitySemanticTextSanitizer.redact(pending) ?? ""
        }
    }

    struct CodexAppServerMessageDecoder {
        private(set) var outputBuffer = Data()
        private(set) var messageCount = 0
        private(set) var blankLineCount = 0
        private(set) var blankLineBytes = 0

        let limits: CodexAppServerLimits

        init(limits: CodexAppServerLimits = .production) {
            self.limits = limits
        }

        mutating func append(_ data: Data) throws {
            guard !data.isEmpty else { return }
            guard data.count <= limits.maximumBufferedStdoutBytes - outputBuffer.count else {
                throw CodexAppServerError.protocolLimitExceeded(
                    "la sortie de Codex dépasse \(limits.maximumBufferedStdoutBytes) octets en attente."
                )
            }
            outputBuffer.append(data)
            try validateLineLengths()
        }

        mutating func popMessage() throws -> [String: Any]? {
            while let newline = outputBuffer.firstIndex(of: 0x0A) {
                let line = Data(outputBuffer[..<newline])
                outputBuffer.removeSubrange(...newline)
                guard !line.isEmpty else {
                    try recordBlankLine(byteCount: 1)
                    continue
                }
                return try decode(line)
            }
            return nil
        }

        mutating func finish() throws -> [String: Any]? {
            guard !outputBuffer.isEmpty else { return nil }
            let line = outputBuffer
            outputBuffer.removeAll(keepingCapacity: false)
            return try decode(line)
        }

        private func validateLineLengths() throws {
            var lineStart = outputBuffer.startIndex
            while lineStart < outputBuffer.endIndex,
                let newline = outputBuffer[lineStart...].firstIndex(of: 0x0A)
            {
                guard outputBuffer.distance(from: lineStart, to: newline) <= limits.maximumProtocolLineBytes else {
                    throw CodexAppServerError.protocolLimitExceeded(
                        "une ligne JSON dépasse \(limits.maximumProtocolLineBytes) octets."
                    )
                }
                lineStart = outputBuffer.index(after: newline)
            }
            guard
                outputBuffer.distance(from: lineStart, to: outputBuffer.endIndex)
                    <= limits.maximumProtocolLineBytes
            else {
                throw CodexAppServerError.protocolLimitExceeded(
                    "une ligne JSON dépasse \(limits.maximumProtocolLineBytes) octets sans fin de ligne."
                )
            }
        }

        private mutating func decode(_ line: Data) throws -> [String: Any] {
            guard messageCount < limits.maximumMessages else {
                throw CodexAppServerError.protocolLimitExceeded(
                    "plus de \(GoalongUIFormat.count(limits.maximumMessages, "message")) JSON ont été reçus."
                )
            }
            messageCount += 1
            do {
                let value = try JSONSerialization.jsonObject(with: line, options: [])
                guard let dictionary = value as? [String: Any] else {
                    throw CodexAppServerError.malformedResponse("une ligne JSON n’est pas un objet.")
                }
                return dictionary
            } catch let error as CodexAppServerError {
                throw error
            } catch {
                let preview = CodexAppServerLimits.boundedUTF8(
                    String(decoding: line, as: UTF8.self),
                    maximumBytes: limits.maximumErrorBytes
                )
                throw CodexAppServerError.malformedResponse(
                    "une ligne JSON est illisible : \(preview)"
                )
            }
        }

        private mutating func recordBlankLine(byteCount: Int) throws {
            guard blankLineCount < limits.maximumBlankLines,
                byteCount <= limits.maximumBlankLineBytes - blankLineBytes
            else {
                throw CodexAppServerError.protocolLimitExceeded(
                    "trop de lignes vides ont été reçues."
                )
            }
            blankLineCount += 1
            blankLineBytes += byteCount
        }
    }

    struct CodexAppServerDeferredMessageQueue {
        private struct Entry {
            let message: [String: Any]
            let byteCount: Int
        }

        private var entries: [Entry] = []
        private(set) var byteCount = 0
        let limits: CodexAppServerLimits

        init(limits: CodexAppServerLimits = .production) {
            self.limits = limits
        }

        var count: Int { entries.count }

        mutating func append(_ message: [String: Any]) throws {
            let encoded = try JSONSerialization.data(withJSONObject: message, options: [])
            guard entries.count < limits.maximumDeferredMessages else {
                throw CodexAppServerError.protocolLimitExceeded(
                    "plus de \(GoalongUIFormat.count(limits.maximumDeferredMessages, "message")) en attente sans demande correspondante."
                )
            }
            guard encoded.count <= limits.maximumDeferredBytes - byteCount else {
                throw CodexAppServerError.protocolLimitExceeded(
                    "les messages en attente dépassent \(limits.maximumDeferredBytes) octets."
                )
            }
            entries.append(Entry(message: message, byteCount: encoded.count))
            byteCount += encoded.count
        }

        mutating func removeFirst() -> [String: Any]? {
            guard !entries.isEmpty else { return nil }
            let entry = entries.removeFirst()
            byteCount -= entry.byteCount
            return entry.message
        }

        mutating func removeFirst(where predicate: ([String: Any]) -> Bool) -> [String: Any]? {
            guard let index = entries.firstIndex(where: { predicate($0.message) }) else { return nil }
            let entry = entries.remove(at: index)
            byteCount -= entry.byteCount
            return entry.message
        }
    }

    struct CodexRecapOutputCollector {
        private var streamed = ""
        private var streamedBytes = 0
        private var finalText: String?
        let limits: CodexAppServerLimits

        init(limits: CodexAppServerLimits = .production) {
            self.limits = limits
        }

        mutating func append(delta: String) throws {
            let deltaBytes = delta.utf8.count
            guard deltaBytes <= limits.maximumRecapCandidateBytes - streamedBytes else {
                throw CodexAppServerError.protocolLimitExceeded(
                    "le bilan reçu en flux dépasse \(limits.maximumRecapCandidateBytes) octets."
                )
            }
            streamed.append(delta)
            streamedBytes += deltaBytes
        }

        mutating func setFinalText(_ text: String) throws {
            guard text.utf8.count <= limits.maximumRecapCandidateBytes else {
                throw CodexAppServerError.protocolLimitExceeded(
                    "le bilan final dépasse \(limits.maximumRecapCandidateBytes) octets."
                )
            }
            finalText = text
        }

        func completedMarkdown() throws -> String {
            let trimmed = (finalText ?? streamed).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                throw CodexAppServerError.generationFailed("Codex a renvoyé une réponse vide.")
            }

            let markdown: String
            if let data = trimmed.data(using: .utf8),
                let object = try? JSONSerialization.jsonObject(with: data, options: []),
                let dictionary = object as? [String: Any],
                let structuredMarkdown = dictionary["markdown"] as? String,
                !structuredMarkdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            {
                markdown = structuredMarkdown.trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                markdown = trimmed
            }
            guard let redactedMarkdown = ActivitySemanticTextSanitizer.redact(markdown),
                !redactedMarkdown.isEmpty
            else {
                throw CodexAppServerError.generationFailed("Codex a renvoyé une réponse vide.")
            }
            guard redactedMarkdown.utf8.count <= limits.maximumRecapMarkdownBytes else {
                throw CodexAppServerError.protocolLimitExceeded(
                    "le texte du bilan dépasse \(limits.maximumRecapMarkdownBytes) octets."
                )
            }
            return redactedMarkdown
        }

        func completedAssessment() throws -> ChatGPTDailyAssessment {
            let raw = finalText ?? streamed
            guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw CodexAppServerError.generationFailed("Codex a renvoyé une réponse vide.")
            }
            guard raw.utf8.count <= limits.maximumRecapMarkdownBytes else {
                throw CodexAppServerError.protocolLimitExceeded(
                    "le bilan quotidien dépasse \(limits.maximumRecapMarkdownBytes) octets."
                )
            }
            return try ChatGPTDailyAssessment.decode(raw)
        }
    }

    struct ChatGPTDailyAssessment: Codable, Equatable {
        static let requiredSummaryLineCount = 5
        static let maximumSummaryLineBytes = 512

        let productivityScore: Int
        let confidenceScore: Int
        let summaryLines: [String]
        /// Exact final assistant bytes observed on the local app-server stream.
        /// This is transient and is retained only as the bounded generated result,
        /// never as a copy of the source conversation context.
        let rawResponse: String?
        let threadID: String?
        let turnID: String?

        init(
            productivityScore: Int,
            confidenceScore: Int,
            summaryLines: [String],
            rawResponse: String? = nil,
            threadID: String? = nil,
            turnID: String? = nil
        ) throws {
            guard (0...100).contains(productivityScore), (0...100).contains(confidenceScore) else {
                throw CodexAppServerError.malformedResponse(
                    "les notes du bilan doivent être comprises entre 0 et 100."
                )
            }
            guard summaryLines.count == Self.requiredSummaryLineCount else {
                throw CodexAppServerError.malformedResponse(
                    "le bilan doit contenir exactement cinq lignes."
                )
            }
            let sanitized = summaryLines.map { raw -> String in
                let redacted = ActivitySemanticTextSanitizer.redact(raw) ?? ""
                return CodexAppServerLimits.boundedUTF8(
                    redacted.trimmingCharacters(in: .whitespacesAndNewlines),
                    maximumBytes: Self.maximumSummaryLineBytes
                )
            }
            guard sanitized.allSatisfy({ !$0.isEmpty }) else {
                throw CodexAppServerError.malformedResponse(
                    "une ligne du bilan est vide."
                )
            }
            self.productivityScore = productivityScore
            self.confidenceScore = confidenceScore
            self.summaryLines = sanitized
            self.rawResponse = rawResponse
            self.threadID = threadID
            self.turnID = turnID
        }

        static func decode(_ raw: String) throws -> ChatGPTDailyAssessment {
            guard let data = raw.data(using: .utf8) else {
                throw CodexAppServerError.malformedResponse("le bilan n’est pas un texte UTF-8 valide.")
            }
            do {
                let decoded = try JSONDecoder().decode(Unvalidated.self, from: data)
                return try ChatGPTDailyAssessment(
                    productivityScore: decoded.productivityScore,
                    confidenceScore: decoded.confidenceScore,
                    summaryLines: decoded.summaryLines,
                    rawResponse: raw
                )
            } catch let error as CodexAppServerError {
                throw error
            } catch {
                throw CodexAppServerError.malformedResponse(
                    "le bilan ne respecte pas le format attendu."
                )
            }
        }

        var markdown: String {
            summaryLines.joined(separator: "\n")
        }

        func withTransport(threadID: String, turnID: String?) throws -> ChatGPTDailyAssessment {
            try ChatGPTDailyAssessment(
                productivityScore: productivityScore,
                confidenceScore: confidenceScore,
                summaryLines: summaryLines,
                rawResponse: rawResponse,
                threadID: threadID,
                turnID: turnID
            )
        }

        private struct Unvalidated: Decodable {
            let productivityScore: Int
            let confidenceScore: Int
            let summaryLines: [String]
        }
    }

    /// The work classification: the daily recap's model with a low effort, so a call stays
    /// short. The recap contract above does not change.
    enum CodexWorkClassificationContract {
        static let model = CodexDailyAssessmentContract.model
        static let reasoningEffort = "low"
    }

    enum CodexDailyAssessmentContract {
        static let definitionID = GoalongDailyAnalysisDefinition.identifier
        static let definitionRevision = GoalongDailyAnalysisDefinition.revision
        static let model = "gpt-5.6-luna"
        static let reasoningEffort = "high"
        static let threadStartTimeout: TimeInterval = 120
        static let turnStartTimeout: TimeInterval = 120
        static let generationTimeout: TimeInterval = 900

        static var outputSchema: [String: Any] {
            [
                "type": "object",
                "properties": [
                    "productivityScore": [
                        "type": "integer",
                        "minimum": 0,
                        "maximum": 100,
                    ],
                    "confidenceScore": [
                        "type": "integer",
                        "minimum": 0,
                        "maximum": 100,
                    ],
                    "summaryLines": [
                        "type": "array",
                        "items": [
                            "type": "string",
                            "minLength": 1,
                            "maxLength": ChatGPTDailyAssessment.maximumSummaryLineBytes,
                        ],
                        "minItems": ChatGPTDailyAssessment.requiredSummaryLineCount,
                        "maxItems": ChatGPTDailyAssessment.requiredSummaryLineCount,
                    ],
                ],
                "required": ["productivityScore", "confidenceScore", "summaryLines"],
                "additionalProperties": false,
            ]
        }
    }

    struct CodexAccount: Equatable {
        let type: String
        let email: String?
        let planType: String?

        var isManagedChatGPT: Bool { type.lowercased() == "chatgpt" }

        var displayPlan: String? {
            guard let planType, !planType.isEmpty else { return nil }
            return planType.prefix(1).uppercased() + planType.dropFirst()
        }
    }

    struct CodexLoginStart {
        let loginID: String
        let authorizationURL: URL
    }

    enum CodexExecutableLocator {
        static func locate(
            environment: [String: String] = ProcessInfo.processInfo.environment,
            fileManager: FileManager = .default,
            bundle: Bundle = .main
        ) -> URL? {
            var candidates: [URL] = []

            if let override = environment["GOALONG_CODEX_PATH"]?.trimmingCharacters(in: .whitespacesAndNewlines),
                !override.isEmpty
            {
                candidates.append(URL(fileURLWithPath: override))
            }

            if let executableDirectory = bundle.executableURL?.deletingLastPathComponent() {
                candidates.append(executableDirectory.appendingPathComponent("codex", isDirectory: false))
                candidates.append(
                    executableDirectory
                        .deletingLastPathComponent()
                        .appendingPathComponent("Helpers/codex", isDirectory: false)
                )
            }
            if let sharedSupport = bundle.sharedSupportURL {
                candidates.append(sharedSupport.appendingPathComponent("codex", isDirectory: false))
            }

            let home = fileManager.homeDirectoryForCurrentUser
            candidates.append(contentsOf: [
                home.appendingPathComponent(".local/bin/codex", isDirectory: false),
                home.appendingPathComponent(".volta/bin/codex", isDirectory: false),
                home.appendingPathComponent(".bun/bin/codex", isDirectory: false),
                home.appendingPathComponent(".npm-global/bin/codex", isDirectory: false),
                home.appendingPathComponent("Library/pnpm/codex", isDirectory: false),
                URL(fileURLWithPath: "/opt/homebrew/bin/codex"),
                URL(fileURLWithPath: "/usr/local/bin/codex"),
                URL(fileURLWithPath: "/usr/bin/codex"),
            ])

            if let path = environment["PATH"] {
                candidates.append(
                    contentsOf: path.split(separator: ":").map {
                        URL(fileURLWithPath: String($0), isDirectory: true)
                            .appendingPathComponent("codex", isDirectory: false)
                    })
            }

            let nodeVersions = home.appendingPathComponent(".nvm/versions/node", isDirectory: true)
            if let versions = try? fileManager.contentsOfDirectory(
                at: nodeVersions,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) {
                candidates.append(
                    contentsOf: versions.sorted { $0.lastPathComponent > $1.lastPathComponent }.map {
                        $0.appendingPathComponent("bin/codex", isDirectory: false)
                    })
            }

            var seen = Set<String>()
            for candidate in candidates {
                let normalized = candidate.standardizedFileURL.path
                guard seen.insert(normalized).inserted else { continue }
                if fileManager.isExecutableFile(atPath: normalized) {
                    return URL(fileURLWithPath: normalized, isDirectory: false)
                }
            }
            return nil
        }
    }

    /// Minimal, reviewed stdio bridge to `codex app-server`.
    ///
    /// The bridge never invokes a shell and never accepts an arbitrary executable or argument list.
    /// Codex owns and refreshes ChatGPT credentials; Goalong only receives account metadata and
    /// streamed agent output. Each operation gets a fresh process and closes it afterwards.
    final class CodexAppServerSession {
        static let recapPermissionProfile = "goalong-recap"
        static let siteAnalysisPermissionProfile = "goalong-site-analysis"

        private let process = Process()
        private let inputPipe = Pipe()
        private let outputPipe = Pipe()
        private let errorPipe = Pipe()
        private let limits: CodexAppServerLimits
        private let siteAnalysisOnly: Bool
        private var stdoutDecoder: CodexAppServerMessageDecoder
        private var deferredMessages: CodexAppServerDeferredMessageQueue
        private var nextRequestID = 1
        private let stderrLock = NSLock()
        private var stderrData = Data()
        private let closeLock = NSLock()
        /// Logical cancel: set by `close()`, checked before every pipe access.
        private var closed = false
        /// Pipe accesses in progress. `close()` never closes a handle under one: the last one out does it.
        private var activeIO = 0
        private var handlesClosed = false
        private var globalPauseObserver: NSObjectProtocol?

        init(
            executableURL: URL,
            codexHomeURL: URL = AppPaths.chatGPTCodexHomeDirectory,
            limits: CodexAppServerLimits = .production,
            siteAnalysisOnly: Bool = false,
            homeLeaseWait: TimeInterval = 5
        ) throws {
            let pauseAdmission = try GoalongGlobalPause.admit()
            self.limits = limits
            self.siteAnalysisOnly = siteAnalysisOnly
            stdoutDecoder = CodexAppServerMessageDecoder(limits: limits)
            deferredMessages = CodexAppServerDeferredMessageQueue(limits: limits)
            guard FileManager.default.isExecutableFile(atPath: executableURL.path) else {
                throw CodexAppServerError.executableUnavailable
            }
            let lease = try CodexHomeLease.acquire(for: codexHomeURL, waiting: homeLeaseWait)
            do {
                try Self.prepareCodexHome(at: codexHomeURL, siteAnalysisOnly: siteAnalysisOnly)
            } catch {
                lease.release()
                throw error
            }

            process.executableURL = executableURL
            process.arguments = ["app-server"]
            process.standardInput = inputPipe
            process.standardOutput = outputPipe
            process.standardError = errorPipe
            do {
                try CodexAppServerTimedWriter.prepareNonBlocking(
                    inputPipe.fileHandleForWriting.fileDescriptor
                )
            } catch {
                lease.release()
                throw error
            }

            process.environment = Self.codexEnvironment(
                inheriting: ProcessInfo.processInfo.environment,
                codexHomeURL: codexHomeURL
            )
            process.terminationHandler = { _ in
                try? Self.pruneEphemeralCodexArtifacts(at: codexHomeURL)
                lease.release()
            }

            errorPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
                let data = handle.availableData
                guard !data.isEmpty, let self else { return }
                self.stderrLock.lock()
                defer { self.stderrLock.unlock() }
                let remaining = max(0, self.limits.maximumStderrBytes - self.stderrData.count)
                if remaining > 0 {
                    self.stderrData.append(data.prefix(remaining))
                }
            }

            do {
                try process.run()
            } catch {
                errorPipe.fileHandleForReading.readabilityHandler = nil
                lease.release()
                throw CodexAppServerError.launchFailed(GoalongUserFacingError.message(error))
            }

            globalPauseObserver = NotificationCenter.default.addObserver(forName: .goalongGlobalPauseDidChange,
                object: nil, queue: nil) { [weak self] notification in
                if notification.object as? String == AppPaths.applicationSupportDirectory.standardizedFileURL.path,
                   GoalongGlobalPause.isPaused() { self?.close() }
            }
            do {
                try GoalongGlobalPause.revalidate(pauseAdmission)
                let initialization = try request(
                    method: "initialize",
                    params: [
                        "clientInfo": [
                            "name": "goalong_history",
                            "title": "Goalong History",
                            "version": Self.applicationVersion,
                        ],
                        "capabilities": [
                            "experimentalApi": true
                        ],
                    ],
                    timeout: 15,
                    operation: "initialisation de l’agent local"
                )
                guard let reportedHome = initialization["codexHome"] as? String else {
                    throw CodexAppServerError.malformedResponse(
                        tu("Cette version de Codex n’indique pas son dossier ; mettez à jour Codex (ligne de commande).")
                    )
                }
                let expectedHome = codexHomeURL.standardizedFileURL.resolvingSymlinksInPath()
                let actualHome = URL(fileURLWithPath: reportedHome, isDirectory: true)
                    .standardizedFileURL.resolvingSymlinksInPath()
                guard expectedHome == actualHome else {
                    throw CodexAppServerError.launchFailed(
                        "Codex n’a pas utilisé le dossier isolé de Goalong."
                    )
                }
                try send(
                    ["method": "initialized", "params": [:] as [String: Any]],
                    deadline: Date().addingTimeInterval(15),
                    operation: "confirmation de l’initialisation"
                )
            } catch {
                close()
                throw error
            }
        }

        deinit {
            if let globalPauseObserver { NotificationCenter.default.removeObserver(globalPauseObserver) }
            close()
        }

        func readAccount(refreshToken: Bool = false) throws -> CodexAccount? {
            let result = try request(
                method: "account/read",
                params: ["refreshToken": refreshToken],
                timeout: 20,
                operation: "vérification du compte ChatGPT"
            )
            guard let rawAccount = result["account"] else { return nil }
            guard !(rawAccount is NSNull), let account = rawAccount as? [String: Any] else { return nil }
            guard let type = account["type"] as? String else {
                throw CodexAppServerError.malformedResponse("le type de compte est absent.")
            }
            return CodexAccount(
                type: type,
                email: account["email"] as? String,
                planType: account["planType"] as? String
            )
        }

        func beginChatGPTLogin() throws -> CodexLoginStart {
            let result = try request(
                method: "account/login/start",
                params: [
                    "type": "chatgpt",
                    "useHostedLoginSuccessPage": true,
                    "appBrand": "chatgpt",
                ],
                timeout: 20,
                operation: "démarrage de la connexion à ChatGPT"
            )
            guard let loginID = result["loginId"] as? String, !loginID.isEmpty,
                let rawURL = result["authUrl"] as? String,
                let authorizationURL = URL(string: rawURL)
            else {
                throw CodexAppServerError.malformedResponse("l’adresse de connexion à ChatGPT est absente.")
            }
            return CodexLoginStart(loginID: loginID, authorizationURL: authorizationURL)
        }

        func waitForChatGPTLogin(loginID: String, timeout: TimeInterval = 600) throws -> CodexAccount {
            let message = try waitForMessage(
                timeout: timeout,
                operation: "attente de la connexion à ChatGPT"
            ) { message in
                guard message["method"] as? String == "account/login/completed",
                    let params = message["params"] as? [String: Any]
                else { return false }
                return params["loginId"] as? String == loginID
            }

            guard let params = message["params"] as? [String: Any] else {
                throw CodexAppServerError.malformedResponse("la fin de la connexion ne contient pas les informations attendues.")
            }
            guard params["success"] as? Bool == true else {
                throw CodexAppServerError.loginFailed(params["error"] as? String ?? "")
            }
            guard let account = try readAccount(refreshToken: false), account.isManagedChatGPT else {
                throw CodexAppServerError.loginFailed("Codex n’a pas confirmé de compte ChatGPT géré après la connexion.")
            }
            return account
        }

        func logout() throws {
            _ = try request(
                method: "account/logout",
                params: [:],
                timeout: 20,
                operation: "déconnexion de ChatGPT"
            )
        }

        /// The website flow accepts an already validated, immutable selection only.
        /// It never builds native history context or offers a tool to this thread.
        func generateSiteAnalysis(
            request selected: GoalongSiteAnalysisRequest,
            workingDirectory: URL
        ) throws -> GoalongSiteAnalysisDraft {
            try GoalongSiteAnalysisDraft.parse(generateSelectedAnalysisJSON(prompt: selected.analysisPrompt,
                schema: Self.siteAnalysisOutputSchema, workingDirectory: workingDirectory))
        }

        func generateRhythmAnalysis(request selected: GoalongContextualRhythm.Request, workingDirectory: URL) throws -> GoalongContextualRhythm.Annotation {
            try GoalongContextualRhythm.parseAnnotation(generateSelectedAnalysisJSON(prompt: selected.prompt,
                schema: Self.rhythmAnalysisOutputSchema, workingDirectory: workingDirectory, maximumResponseBytes: 256 * 1024))
        }

        func generateProfileAnalysis(request selected: GoalongProfileAnalysis.Request, workingDirectory: URL) throws -> GoalongProfileAnalysis.Result {
            let string: [String: Any] = ["type": "string"]
            let item: [String: Any] = ["type": "object", "additionalProperties": false,
                "properties": ["id": string, "module": string, "title": string, "summary": string, "status": string, "caveat": string,
                    "evidence_refs": ["type": "array", "items": string]],
                "required": ["id", "module", "title", "summary", "status", "caveat", "evidence_refs"]]
            let schema: [String: Any] = ["type": "object", "additionalProperties": false,
                "properties": ["request_id": string, "evidence_digest": string, "items": ["type": "array", "items": item]],
                "required": ["request_id", "evidence_digest", "items"]]
            return try GoalongProfileAnalysis.parseResult(generateSelectedAnalysisJSON(prompt: selected.prompt(),
                schema: schema, workingDirectory: workingDirectory, maximumResponseBytes: 256 * 1024))
        }

        /// Labels contexts against the user's work definition. The prompt was built from
        /// contexts already filtered by the current exclusions, whose revision must not change
        /// before sending.
        func generateWorkClassification(prompt: String, privacyRevision: String, selectionRevision: String? = nil,
                                        workingDirectory: URL, beforeSend: (() throws -> Void)? = nil) throws -> (response: GoalongWorkClassification.Response, tokens: Int?) {
            let (data, tokens) = try generateSelectedAnalysis(prompt: prompt,
                schema: GoalongWorkClassification.outputSchema, workingDirectory: workingDirectory,
                maximumResponseBytes: 128 * 1024, filteredForPrivacyRevision: privacyRevision,
                filteredForSelectionRevision: selectionRevision,
                model: CodexWorkClassificationContract.model, reasoningEffort: CodexWorkClassificationContract.reasoningEffort,
                baseInstructions: GoalongWorkClassification.baseInstructions, beforeSend: beforeSend)
            return (try GoalongWorkClassification.parse(data), tokens)
        }

        /// Explicit metadata read for a model picker. Does not start a thread or a turn.
        func focusDayCoachModels() throws -> [FocusDayCoachModel] {
            guard let account = try readAccount(), account.isManagedChatGPT else {
                throw CodexAppServerError.signedOut
            }
            var cursor: String?
            var seenCursors = Set<String>()
            var result: [FocusDayCoachModel] = []
            var seenModels = Set<String>()
            repeat {
                var params: [String: Any] = ["includeHidden": false, "limit": 100]
                if let cursor { params["cursor"] = cursor }
                let page = try request(method: "model/list", params: params, timeout: 20,
                                       operation: "lecture des modèles disponibles")
                guard let rows = page["data"] as? [[String: Any]], rows.count <= 100 else {
                    throw CodexAppServerError.malformedResponse("le catalogue des modèles est invalide.")
                }
                for row in rows {
                    guard let value = FocusDayCoachModel.decodeCatalogEntry(row) else { continue }
                    if seenModels.insert(value.id).inserted { result.append(value) }
                }
                cursor = page["nextCursor"] as? String
                if let cursor, !seenCursors.insert(cursor).inserted || seenCursors.count >= 10 {
                    throw CodexAppServerError.malformedResponse("le catalogue des modèles dépasse sa limite.")
                }
            } while cursor != nil
            return result
        }

        /// Independent, short coaching contract. Reuses only the reviewed tool-less transport.
        func generateFocusDayCoach(preview: FocusDayCoachPreview, workingDirectory: URL,
                                   beforeSend: @escaping () throws -> Void) throws -> (data: Data, tokens: Int?) {
            guard preview.settings.valid, preview.settings.enabled, preview.settings.provider == .chatGPT,
                  let model = preview.settings.model, let effort = preview.settings.reasoningEffort,
                  preview.characterCount <= FocusDayCoachContext.maximumCharacters else {
                throw FocusDayCoachFailure.configureModel
            }
            return try generateSelectedAnalysis(prompt: preview.prompt,
                schema: FocusDayCoachAnswer.schema(maximumCharacters: preview.settings.maximumOutputCharacters),
                workingDirectory: workingDirectory, maximumResponseBytes: 32 * 1024,
                filteredForPrivacyRevision: preview.privacyRevision,
                filteredForSelectionRevision: preview.selectionRevision, model: model, reasoningEffort: effort,
                baseInstructions: preview.instructions, threadStartTimeout: 20, turnStartTimeout: 20,
                generationTimeout: 90, beforeSend: beforeSend)
        }

        /// The account's usage windows, read without inference (`account/rateLimits/read`).
        /// nil when Codex does not answer: the caller then relies on its own daily cap.
        func readAccountLimits() -> GoalongAccountLimits? {
            guard let result = try? request(method: "account/rateLimits/read", params: [:], timeout: 20,
                                            operation: "lecture des limites du compte ChatGPT"),
                  let limits = result["rateLimits"] as? [String: Any] else { return nil }
            func percent(_ window: String) -> Int? {
                ((limits[window] as? [String: Any])?["usedPercent"] as? NSNumber).map { Int($0.doubleValue.rounded()) }
            }
            let reached = limits["rateLimitReachedType"].map { !($0 is NSNull) } ?? false
            return GoalongAccountLimits(primaryPercent: percent("primary"), weeklyPercent: percent("secondary"), reached: reached)
        }

        private func generateSelectedAnalysisJSON(prompt: String, schema: [String: Any], workingDirectory: URL,
                                                  maximumResponseBytes: Int = 32 * 1024,
                                                  filteredForPrivacyRevision: String? = nil,
                                                  filteredForSelectionRevision: String? = nil) throws -> Data {
            try generateSelectedAnalysis(prompt: prompt, schema: schema, workingDirectory: workingDirectory,
                                         maximumResponseBytes: maximumResponseBytes,
                                         filteredForPrivacyRevision: filteredForPrivacyRevision,
                                         filteredForSelectionRevision: filteredForSelectionRevision).data
        }

        /// One tool-less turn on an ephemeral thread. Returns the answer and the thread's total
        /// tokens when Codex reports them (`thread/tokenUsage/updated`), else nil.
        private func generateSelectedAnalysis(prompt: String, schema: [String: Any], workingDirectory: URL,
                                              maximumResponseBytes: Int = 32 * 1024,
                                              filteredForPrivacyRevision: String? = nil,
                                              filteredForSelectionRevision: String? = nil,
                                              model: String = CodexDailyAssessmentContract.model,
                                              reasoningEffort: String = CodexDailyAssessmentContract.reasoningEffort,
                                              baseInstructions: String? = nil,
                                              threadStartTimeout: TimeInterval = CodexDailyAssessmentContract.threadStartTimeout,
                                              turnStartTimeout: TimeInterval = CodexDailyAssessmentContract.turnStartTimeout,
                                              generationTimeout: TimeInterval = CodexDailyAssessmentContract.generationTimeout,
                                              beforeSend: (() throws -> Void)? = nil) throws -> (data: Data, tokens: Int?) {
            let pauseTicket = try GoalongGlobalPause.admit()
            let privacyRevision = GoalongPrivacyPolicy.load(in: AppPaths.applicationSupportDirectory).revision
            if let filteredForPrivacyRevision, filteredForPrivacyRevision != privacyRevision {
                throw CodexAppServerError.generationFailed("Les exclusions ont changé. L’analyse a été arrêtée avant l’envoi.")
            }
            func requireSameSelection() throws {
                guard let filteredForSelectionRevision,
                      GoalongAnalysisSelection.load().revision != filteredForSelectionRevision else { return }
                throw CodexAppServerError.generationFailed("Les choix d’analyse ont changé. Aucun contexte n’a été transmis.")
            }
            try requireSameSelection()
            guard filteredForPrivacyRevision != nil || !GoalongPrivacyPolicy.load(in: AppPaths.applicationSupportDirectory).hasExclusions else {
                throw CodexAppServerError.generationFailed(tu("Les exclusions bloquent cette analyse de texte. Retirez-les dans Réglages → Apps et sites pour la lancer."))
            }
            guard siteAnalysisOnly else {
                throw CodexAppServerError.generationFailed("L’analyse de sites exige sa connexion Codex isolée.")
            }
            guard try FileManager.default.contentsOfDirectory(atPath: workingDirectory.path).isEmpty else {
                throw CodexAppServerError.generationFailed("Le dossier de travail isolé de l’analyse doit être vide.")
            }
            guard let account = try readAccount(refreshToken: true) else {
                throw CodexAppServerError.signedOut
            }
            guard account.isManagedChatGPT else {
                throw CodexAppServerError.accountNotChatGPT(account.type)
            }
            try requireModel(model, reasoningEffort: reasoningEffort)
            var threadParams: [String: Any] = [
                    "cwd": workingDirectory.path,
                    "runtimeWorkspaceRoots": [workingDirectory.path],
                    "approvalPolicy": "never",
                    "permissions": Self.siteAnalysisPermissionProfile,
                    "ephemeral": true,
                    "environments": [] as [Any],
                    "dynamicTools": [] as [Any],
                    "personality": "pragmatic",
                    "serviceName": "goalong_history",
                    "model": model,
                    "config": ["model_reasoning_effort": reasoningEffort],
                ]
            if let baseInstructions { threadParams["baseInstructions"] = baseInstructions }
            let started = try request(
                method: "thread/start",
                params: threadParams,
                timeout: threadStartTimeout,
                operation: "démarrage de l’analyse des données choisies"
            )
            guard let thread = started["thread"] as? [String: Any],
                let threadID = thread["id"] as? String, !threadID.isEmpty
            else {
                throw CodexAppServerError.malformedResponse("l’identifiant du fil d’analyse est absent.")
            }
            guard thread["ephemeral"] as? Bool == true else {
                _ = try? request(method: "thread/delete", params: ["threadId": threadID],
                                 timeout: 15, operation: "suppression de l’analyse persistante inattendue")
                throw CodexAppServerError.generationFailed("Codex n’a pas créé de fil d’analyse temporaire.")
            }
            guard started["model"] as? String == model,
                started["reasoningEffort"] as? String == reasoningEffort,
                (started["activePermissionProfile"] as? [String: Any])?["id"] as? String
                    == Self.siteAnalysisPermissionProfile,
                let cwd = started["cwd"] as? String,
                Self.pathsMatchExactly([cwd], expected: [workingDirectory]),
                let roots = started["runtimeWorkspaceRoots"] as? [String],
                Self.workspaceRootsAreConfined(roots, to: workingDirectory)
            else {
                throw CodexAppServerError.generationFailed(tu("Codex n’a pas confirmé les réglages restreints de l’analyse. Mettez Codex à jour, puis réessayez."))
            }
            guard GoalongPrivacyPolicy.load(in: AppPaths.applicationSupportDirectory).revision == privacyRevision else {
                throw CodexAppServerError.generationFailed("Les exclusions ont changé. L’analyse a été arrêtée avant l’envoi.")
            }
            try requireSameSelection()
            try GoalongGlobalPause.revalidate(pauseTicket)
            try beforeSend?()
            let turnResponse = try request(
                method: "turn/start",
                params: [
                    "threadId": threadID,
                    "input": [["type": "text", "text": prompt]],
                    "cwd": workingDirectory.path,
                    "runtimeWorkspaceRoots": [workingDirectory.path],
                    "approvalPolicy": "never",
                    "permissions": Self.siteAnalysisPermissionProfile,
                    "environments": [] as [Any],
                    "outputSchema": schema,
                ],
                timeout: turnStartTimeout,
                operation: "envoi de la sélection vérifiée à ChatGPT"
            )
            guard let initialTurn = turnResponse["turn"] as? [String: Any],
                let turnID = initialTurn["id"] as? String, !turnID.isEmpty
            else {
                throw CodexAppServerError.malformedResponse("L’identifiant du tour d’analyse est absent.")
            }
            try Self.validateSiteAnalysisItems(in: initialTurn)
            let deadline = Date().addingTimeInterval(generationTimeout)
            var finalText: String?
            var streamedBytes = 0
            var totalTokens: Int?
            while Date() < deadline {
                let message = try nextDeferredOrMessage(deadline: deadline, operation: "analyse de la sélection vérifiée")
                let method = try CodexAppServerMessageRouter.notificationMethod(in: message)
                let params = message["params"] as? [String: Any] ?? [:]
                if let eventThread = params["threadId"] as? String, eventThread != threadID {
                    throw CodexAppServerError.malformedResponse("Un événement appartenait à un autre fil d’analyse.")
                }
                if let eventTurn = params["turnId"] as? String, eventTurn != turnID {
                    throw CodexAppServerError.malformedResponse("Un événement appartenait à un autre tour d’analyse.")
                }
                switch method {
                case "item/started", "item/completed":
                    guard let item = params["item"] as? [String: Any],
                        let type = item["type"] as? String,
                        ["agentMessage", "reasoning", "userMessage"].contains(type)
                    else {
                        throw CodexAppServerError.generationFailed("Un outil ou une activité inattendus ont été demandés. L’analyse a été arrêtée ; aucun brouillon n’a été enregistré.")
                    }
                    if method == "item/completed", type == "agentMessage",
                        let content = item["text"] as? String,
                        item["phase"] == nil || item["phase"] as? String == "final_answer"
                    {
                        guard content.utf8.count <= maximumResponseBytes else {
                            throw CodexAppServerError.protocolLimitExceeded("La réponse de l’analyse dépasse \(maximumResponseBytes / 1024) Kio.")
                        }
                        finalText = content
                    }
                case "item/agentMessage/delta":
                    streamedBytes += (params["delta"] as? String)?.utf8.count ?? 0
                    guard streamedBytes <= maximumResponseBytes * 2 else {
                        throw CodexAppServerError.protocolLimitExceeded("Le flux de l’analyse dépasse \(maximumResponseBytes * 2 / 1024) Kio.")
                    }
                case "error":
                    if params["willRetry"] as? Bool == true {
                        // Codex reconnects the stream itself and may replay the deltas.
                        streamedBytes = 0
                        continue
                    }
                    throw CodexAppServerError.generationFailed(tu("ChatGPT n’a pas pu terminer l’analyse. Vérifiez la connexion et l’usage du compte, puis réessayez."))
                case "turn/completed":
                    guard let turn = params["turn"] as? [String: Any],
                        turn["id"] as? String == turnID,
                        turn["status"] as? String == "completed", let finalText
                    else {
                        throw CodexAppServerError.generationFailed("L’analyse n’a pas produit de brouillon complet.")
                    }
                    try Self.validateSiteAnalysisItems(in: turn)
                    return (Data(finalText.utf8), totalTokens)
                case "thread/tokenUsage/updated":
                    let usage = (params["tokenUsage"] as? [String: Any])?["total"] as? [String: Any]
                    if let total = (usage?["totalTokens"] as? NSNumber)?.intValue, total >= 0 { totalTokens = total }
                default:
                    if method.hasPrefix("item/") && !method.hasPrefix("item/reasoning/") {
                        throw CodexAppServerError.generationFailed("Une capacité d’analyse inattendue a été utilisée. L’analyse a été arrêtée.")
                    }
                }
            }
            throw CodexAppServerError.timeout("analyse de la sélection vérifiée")
        }

        private static let siteAnalysisOutputSchema: [String: Any] = [
                "type": "object",
                "properties": [
                    "title": ["type": "string", "minLength": 1, "maxLength": 160],
                    "summary": ["type": "string", "maxLength": 3000],
                    "outcomes": ["type": "array", "maxItems": 12,
                                 "items": ["type": "string", "minLength": 1, "maxLength": 300]],
                ],
                "required": ["title", "summary", "outcomes"],
                "additionalProperties": false,
            ]

        private static let rhythmAnalysisOutputSchema: [String: Any] = [
            "type": "object", "additionalProperties": false,
            "required": ["request_id", "evidence_digest", "episodes", "interpretation", "interpretation_refs"],
            "properties": [
                "request_id": ["type": "string"], "evidence_digest": ["type": "string"],
                "interpretation": ["type": "string", "maxLength": 1200],
                "interpretation_refs": ["type": "array", "items": ["type": "string"]],
                "episodes": ["type": "array", "maxItems": 1500, "items": [
                    "type": "object", "additionalProperties": false,
                    "required": ["id", "relation", "subject", "explanation", "evidence_refs"],
                    "properties": [
                        "id": ["type": "string"], "relation": ["type": "string", "enum": ["project", "other", "unclassified", "unknown"]],
                        "subject": ["type": "string", "maxLength": 120], "explanation": ["type": "string", "maxLength": 400],
                        "evidence_refs": ["type": "array", "items": ["type": "string"], "maxItems": 4],
                    ],
                ]],
            ],
        ]

        private static func validateSiteAnalysisItems(in turn: [String: Any]) throws {
            guard let rawItems = turn["items"] else { return }
            guard let items = rawItems as? [[String: Any]], items.allSatisfy({
                guard let type = $0["type"] as? String else { return false }
                return ["agentMessage", "reasoning", "userMessage"].contains(type)
            }) else {
                throw CodexAppServerError.generationFailed("Un outil ou une activité inattendus ont été demandés. L’analyse a été arrêtée ; aucun brouillon n’a été enregistré.")
            }
        }

        func generateRecap(
            prompt: String,
            workingDirectory: URL,
            onDelta: ((String) -> Void)? = nil
        ) throws -> ChatGPTDailyAssessment {
            let pauseTicket = try GoalongGlobalPause.admit()
            let privacyRevision = GoalongPrivacyPolicy.load(in: AppPaths.applicationSupportDirectory).revision
            let selectionRevision = GoalongAnalysisSelection.load().revision
            guard let account = try readAccount(refreshToken: true) else {
                throw CodexAppServerError.signedOut
            }
            guard account.isManagedChatGPT else {
                throw CodexAppServerError.accountNotChatGPT(account.type)
            }

            try requireDailyAssessmentModel()

            let started = try request(
                method: "thread/start",
                params: [
                    "cwd": workingDirectory.path,
                    "runtimeWorkspaceRoots": [workingDirectory.path],
                    "approvalPolicy": "never",
                    "permissions": Self.recapPermissionProfile,
                    "ephemeral": true,
                    "environments": [] as [Any],
                    "personality": "pragmatic",
                    "serviceName": "goalong_history",
                    "model": CodexDailyAssessmentContract.model,
                    "config": [
                        "model_reasoning_effort": CodexDailyAssessmentContract.reasoningEffort,
                    ],
                ],
                timeout: CodexDailyAssessmentContract.threadStartTimeout,
                operation: "démarrage de l’agent du bilan"
            )
            guard let thread = started["thread"] as? [String: Any],
                let threadID = thread["id"] as? String,
                !threadID.isEmpty
            else {
                throw CodexAppServerError.malformedResponse("l’identifiant du fil d’analyse est absent.")
            }
            guard thread["ephemeral"] as? Bool == true else {
                _ = try? request(
                    method: "thread/delete",
                    params: ["threadId": threadID],
                    timeout: 15,
                    operation: "suppression du fil de bilan persistant inattendu"
                )
                throw CodexAppServerError.malformedResponse(
                    tu("Codex n’a pas créé de fil éphémère ; mettez à jour Codex (ligne de commande).")
                )
            }
            guard started["model"] as? String == CodexDailyAssessmentContract.model else {
                throw CodexAppServerError.generationFailed(
                    tu("Codex n’a pas démarré GPT-5.6 Luna. Goalong n’utilisera pas un autre modèle sans vous le dire.")
                )
            }
            guard started["reasoningEffort"] as? String == CodexDailyAssessmentContract.reasoningEffort else {
                throw CodexAppServerError.generationFailed(
                    tu("Codex n’a pas démarré GPT-5.6 Luna avec un raisonnement élevé. Goalong n’utilisera pas un autre niveau sans vous le dire.")
                )
            }
            guard let activeProfile = started["activePermissionProfile"] as? [String: Any],
                activeProfile["id"] as? String == Self.recapPermissionProfile
            else {
                throw CodexAppServerError.malformedResponse(
                    tu("Codex n’a pas activé le profil d’autorisations restreint de Goalong ; mettez à jour Codex (ligne de commande).")
                )
            }
            guard let startedWorkingDirectory = started["cwd"] as? String,
                Self.pathsMatchExactly([startedWorkingDirectory], expected: [workingDirectory])
            else {
                throw CodexAppServerError.malformedResponse(
                    "Codex n’a pas démarré le bilan dans le dossier de travail temporaire de Goalong."
                )
            }
            guard let roots = started["runtimeWorkspaceRoots"] as? [String],
                Self.workspaceRootsAreConfined(roots, to: workingDirectory)
            else {
                throw CodexAppServerError.malformedResponse(
                    "Codex n’a pas confiné le bilan au dossier de travail temporaire de Goalong."
                )
            }

            guard GoalongPrivacyPolicy.load(in: AppPaths.applicationSupportDirectory).revision == privacyRevision,
                  GoalongAnalysisSelection.load().revision == selectionRevision else {
                throw CodexAppServerError.generationFailed("Les choix d’analyse ont changé. Aucun contexte n’a été transmis.")
            }
            try GoalongGlobalPause.revalidate(pauseTicket)
            let startedTurn = try request(
                method: "turn/start",
                params: [
                    "threadId": threadID,
                    "input": [["type": "text", "text": prompt]],
                    "cwd": workingDirectory.path,
                    "runtimeWorkspaceRoots": [workingDirectory.path],
                    "approvalPolicy": "never",
                    "permissions": Self.recapPermissionProfile,
                    "environments": [] as [Any],
                    "summary": "concise",
                    "outputSchema": CodexDailyAssessmentContract.outputSchema,
                ],
                timeout: CodexDailyAssessmentContract.turnStartTimeout,
                operation: "démarrage du tour de bilan"
            )
            let turnID = (startedTurn["turn"] as? [String: Any])?["id"] as? String
                ?? startedTurn["turnId"] as? String

            let deadline = Date().addingTimeInterval(CodexDailyAssessmentContract.generationTimeout)
            var output = CodexRecapOutputCollector(limits: limits)
            var streamingRedactor = CodexStreamingRedactor()
            var failureMessage: String?

            while Date() < deadline {
                let message = try nextDeferredOrMessage(
                    deadline: deadline,
                    operation: "génération du bilan"
                )
                let method = try CodexAppServerMessageRouter.notificationMethod(in: message)
                let params = message["params"] as? [String: Any] ?? [:]

                switch method {
                case "item/agentMessage/delta":
                    if let delta = params["delta"] as? String, !delta.isEmpty {
                        try output.append(delta: delta)
                        let safeDelta = streamingRedactor.append(delta)
                        if !safeDelta.isEmpty { onDelta?(safeDelta) }
                    }
                case "item/completed":
                    if let item = params["item"] as? [String: Any],
                        item["type"] as? String == "agentMessage",
                        let text = item["text"] as? String,
                        !text.isEmpty
                    {
                        let phase = item["phase"] as? String
                        if phase == nil || phase == "final_answer" {
                            try output.setFinalText(text)
                        }
                    }
                case "error":
                    if params["willRetry"] as? Bool == true { break }
                    if let error = params["error"] as? [String: Any] {
                        failureMessage = (error["message"] as? String).map {
                            CodexAppServerLimits.boundedUTF8(
                                $0,
                                maximumBytes: limits.maximumErrorBytes
                            )
                        }
                    }
                case "turn/completed":
                    guard let turn = params["turn"] as? [String: Any] else {
                        throw CodexAppServerError.malformedResponse("la fin du tour d’analyse est absente.")
                    }
                    let status = turn["status"] as? String ?? "unknown"
                    if status == "completed" {
                        let safeTail = streamingRedactor.finish()
                        if !safeTail.isEmpty { onDelta?(safeTail) }
                        return try output.completedAssessment().withTransport(
                            threadID: threadID,
                            turnID: turnID
                        )
                    }
                    let error = turn["error"] as? [String: Any]
                    let message = CodexAppServerLimits.boundedUTF8(
                        error?["message"] as? String ?? failureMessage ?? "le tour s’est terminé avec l’état « \(status) ».",
                        maximumBytes: limits.maximumErrorBytes
                    )
                    throw CodexAppServerError.generationFailed(message)
                default:
                    break
                }
            }
            throw CodexAppServerError.timeout("génération du bilan")
        }

        private func requireDailyAssessmentModel() throws {
            try requireModel(CodexDailyAssessmentContract.model, reasoningEffort: CodexDailyAssessmentContract.reasoningEffort)
        }

        /// Checks through `model/list` that the account offers this model with this effort.
        private func requireModel(_ wanted: String, reasoningEffort: String) throws {
            var cursor: String?
            var pageCount = 0
            repeat {
                var params: [String: Any] = [
                    "includeHidden": false,
                    "limit": 100,
                ]
                if let cursor { params["cursor"] = cursor }
                let result = try request(
                    method: "model/list",
                    params: params,
                    timeout: 20,
                    operation: "vérification de la disponibilité du modèle choisi"
                )
                guard let models = result["data"] as? [[String: Any]] else {
                    throw CodexAppServerError.malformedResponse("la liste des modèles est absente.")
                }
                if let model = models.first(where: {
                    ($0["model"] as? String) == wanted
                }) {
                    let efforts = (model["supportedReasoningEfforts"] as? [[String: Any]]) ?? []
                    guard efforts.contains(where: {
                        ($0["reasoningEffort"] as? String) == reasoningEffort
                    }) else {
                        throw CodexAppServerError.generationFailed(
                            tu("Le modèle \(wanted) ne propose pas l’effort « \(reasoningEffort) ». Choisissez un effort du catalogue.")
                        )
                    }
                    return
                }
                cursor = result["nextCursor"] as? String
                pageCount += 1
            } while cursor != nil && pageCount < 10

            throw CodexAppServerError.generationFailed(
                "Le modèle \(wanted) n’est pas disponible pour ce compte ChatGPT. Goalong n’a pas basculé vers un autre modèle."
            )
        }

        func close() {
            closeLock.lock()
            guard !closed else {
                closeLock.unlock()
                return
            }
            closed = true
            // A reader or writer may hold a descriptor right now: accessing a closed `FileHandle` raises an
            // Objective-C exception that `try?` cannot catch. The last access in progress closes the handles;
            // the caller (often the main thread) never waits for it. Terminating Codex wakes a pending poll.
            let closeNow = activeIO == 0
            closeLock.unlock()

            errorPipe.fileHandleForReading.readabilityHandler = nil
            try? errorPipe.fileHandleForReading.close()
            if process.isRunning {
                process.terminate()
            }
            if closeNow { closeIOHandles() }
        }

        /// Runs after each poll slice, before the read (tests: holds a reader there while `close()` runs).
        var afterPollForTesting: (() -> Void)?

        /// True once the stdin and stdout handles are physically closed (tests).
        var ioHandlesClosedForTesting: Bool {
            closeLock.lock()
            defer { closeLock.unlock() }
            return handlesClosed
        }

        /// Runs `body` with the session open, or throws when it was cancelled. The handles stay open until `body` ends.
        private func withOpenPipes<T>(_ body: () throws -> T) throws -> T {
            closeLock.lock()
            guard !closed else {
                closeLock.unlock()
                throw CodexAppServerError.processExited(stderrText())
            }
            activeIO += 1
            closeLock.unlock()
            defer {
                closeLock.lock()
                activeIO -= 1
                let closeNow = closed && activeIO == 0
                closeLock.unlock()
                if closeNow { closeIOHandles() }
            }
            return try body()
        }

        private func closeIOHandles() {
            closeLock.lock()
            guard !handlesClosed else {
                closeLock.unlock()
                return
            }
            handlesClosed = true
            closeLock.unlock()
            try? inputPipe.fileHandleForWriting.close()
            try? outputPipe.fileHandleForReading.close()
        }

        private func request(
            method: String,
            params: [String: Any],
            timeout: TimeInterval,
            operation: String
        ) throws -> [String: Any] {
            let id = nextRequestID
            nextRequestID += 1
            let deadline = Date().addingTimeInterval(timeout)
            try send(
                ["method": method, "id": id, "params": params],
                deadline: deadline,
                operation: operation
            )

            while Date() < deadline {
                let message = try nextMessage(deadline: deadline, operation: operation)
                if let responseID = try CodexAppServerMessageRouter.responseID(in: message) {
                    guard responseID == id else {
                        throw CodexAppServerError.malformedResponse(
                            "une réponse JSON-RPC ne correspond à aucune demande."
                        )
                    }
                    return try responseResult(message, method: method)
                }
                _ = try CodexAppServerMessageRouter.notificationMethod(in: message)
                try deferredMessages.append(message)
            }
            throw CodexAppServerError.timeout(operation)
        }

        private func waitForMessage(
            timeout: TimeInterval,
            operation: String,
            predicate: ([String: Any]) -> Bool
        ) throws -> [String: Any] {
            if let message = deferredMessages.removeFirst(where: predicate) {
                return message
            }

            let deadline = Date().addingTimeInterval(timeout)
            while Date() < deadline {
                let message = try nextMessage(deadline: deadline, operation: operation)
                _ = try CodexAppServerMessageRouter.notificationMethod(in: message)
                if predicate(message) { return message }
                try deferredMessages.append(message)
            }
            throw CodexAppServerError.timeout(operation)
        }

        private func send(
            _ object: [String: Any],
            deadline: Date,
            operation: String
        ) throws {
            let data = try CodexAppServerWireEncoder.encode(object, limits: limits)
            try withOpenPipes {
                try CodexAppServerTimedWriter.write(
                    data,
                    to: inputPipe.fileHandleForWriting.fileDescriptor,
                    deadline: deadline,
                    operation: operation,
                    errorDetail: { [weak self] in self?.stderrText() ?? "" }
                )
            }
        }

        private func nextDeferredOrMessage(
            deadline: Date,
            operation: String
        ) throws -> [String: Any] {
            if let message = deferredMessages.removeFirst(where: { $0["method"] is String }) {
                return message
            }
            let message = try nextMessage(deadline: deadline, operation: operation)
            _ = try CodexAppServerMessageRouter.notificationMethod(in: message)
            return message
        }

        private func nextMessage(deadline: Date, operation: String) throws -> [String: Any] {
            while true {
                if let message = try stdoutDecoder.popMessage() {
                    return message
                }

                let remaining = deadline.timeIntervalSinceNow
                guard remaining > 0 else { throw CodexAppServerError.timeout(operation) }
                // Short slices: closing the pipe from another thread does not wake a blocked poll.
                let timeoutMilliseconds = Int32(min(remaining * 1_000, 200))
                // One slice holds the handle open from poll to read; a cancel closes it after the slice.
                let slice: Data? = try withOpenPipes {
                    let descriptorNumber = outputPipe.fileHandleForReading.fileDescriptor
                    var descriptor = pollfd(fd: descriptorNumber, events: Int16(POLLIN | POLLHUP | POLLERR), revents: 0)
                    let pollResult = Darwin.poll(&descriptor, 1, timeoutMilliseconds)
                    afterPollForTesting?()
                    if pollResult == 0 { return nil }
                    if pollResult < 0 {
                        if errno == EINTR { return nil }
                        throw CodexAppServerError.processExited(stderrText())
                    }
                    var bytes = [UInt8](repeating: 0, count: 65_536)
                    let count = bytes.withUnsafeMutableBytes { buffer in
                        Darwin.read(descriptorNumber, buffer.baseAddress, buffer.count)
                    }
                    if count < 0 {
                        if errno == EINTR || errno == EAGAIN { return nil }
                        throw CodexAppServerError.processExited(stderrText())
                    }
                    return count > 0 ? Data(bytes.prefix(count)) : Data()
                }
                guard let data = slice else { continue }
                if data.isEmpty {
                    if let message = try stdoutDecoder.finish() {
                        return message
                    }
                    throw CodexAppServerError.processExited(stderrText())
                }
                try stdoutDecoder.append(data)
            }
        }

        private func stderrText() -> String {
            stderrLock.lock()
            let data = stderrData
            stderrLock.unlock()
            let text = String(decoding: data, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return CodexAppServerLimits.boundedUTF8(
                text,
                maximumBytes: limits.maximumErrorBytes
            )
        }

        private func responseResult(
            _ message: [String: Any],
            method: String
        ) throws -> [String: Any] {
            if let error = message["error"] as? [String: Any] {
                let detail = CodexAppServerLimits.boundedUTF8(
                    error["message"] as? String ?? "erreur inconnue.",
                    maximumBytes: limits.maximumErrorBytes
                )
                throw CodexAppServerError.server(detail)
            }
            guard let result = message["result"] as? [String: Any] else {
                if message["result"] is NSNull { return [:] }
                throw CodexAppServerError.malformedResponse("le résultat de \(method) est absent.")
            }
            return result
        }

        static func prepareCodexHome(at directory: URL, siteAnalysisOnly: Bool = false) throws {
            try ChatGPTSecureStorage.prepareDirectory(directory)
            try pruneEphemeralCodexArtifacts(at: directory)
            let profile = siteAnalysisOnly ? Self.siteAnalysisPermissionProfile : Self.recapPermissionProfile
            let siteRestrictions = siteAnalysisOnly ? """

                [agents]
                enabled = false

                [features.code_mode]
                enabled = false
                """ : ""

            // This file is app-managed and intentionally rewritten at every launch. Authentication
            // remains in Codex-owned files inside this isolated directory; stale or user-modified
            // permissions must never silently broaden a recap agent's access.
            let configURL = directory.appendingPathComponent("config.toml", isDirectory: false)
            let config = Data(
                """
                # Goalong History owns this isolated Codex home.
                # Evidence is provided inline. Tools may read only platform-minimal files and
                # Goalong's empty per-run workspace; they cannot write or use network access.
                web_search = "disabled"
                default_permissions = "\(profile)"
                approval_policy = "never"
                allow_login_shell = false
                include_environment_context = false
                include_permissions_instructions = false
                include_apps_instructions = false
                include_collaboration_mode_instructions = false
                cli_auth_credentials_store = "file"

                [features]
                apps = false
                browser_use = false
                computer_use = false
                goals = false
                hooks = false
                image_generation = false
                memories = false
                plugins = false
                recommended_plugins = false
                remote_plugin = false
                shell_tool = false
                skill_search = false
                view_image = false
                workspace_dependencies = false

                [orchestrator.skills]
                enabled = false

                [orchestrator.mcp]
                enabled = false

                [permissions.\(profile)]
                description = "Goalong recap: minimal runtime plus read-only access to the isolated run workspace"

                [permissions.\(profile).filesystem]
                \(siteAnalysisOnly ? "\":root\" = \"deny\"" : "")
                ":minimal" = "read"
                ":workspace_roots" = "read"

                [permissions.\(profile).network]
                enabled = false
                \(siteRestrictions)
                """.utf8
            )
            try ChatGPTSecureStorage.writeFileAtomically(config, to: configURL)
        }

        static func pruneEphemeralCodexArtifacts(at directory: URL) throws {
            try ChatGPTSecureStorage.prepareDirectory(directory)
            let exactNames: Set<String> = [
                ".tmp", "cache", "history.jsonl", "plugins", "rollouts", "sessions", "skills",
                "tmp",
            ]
            let databasePrefixes = ["goals_", "logs_", "memories_", "queue_", "state_"]
            let children = try FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil,
                options: []
            )
            for child in children {
                let name = child.lastPathComponent
                guard exactNames.contains(name)
                    || databasePrefixes.contains(where: name.hasPrefix)
                else { continue }
                try FileManager.default.removeItem(at: child)
            }
        }

        static func codexEnvironment(
            inheriting inherited: [String: String],
            codexHomeURL: URL
        ) -> [String: String] {
            // Do not expose API keys, cloud credentials, proxy passwords, SSH agent sockets or
            // arbitrary app secrets to a tool-capable model. The allow-list contains only values
            // required to launch a user-installed Codex binary and basic locale/process metadata.
            let allowedKeys = ["HOME", "PATH", "TMPDIR", "USER", "LOGNAME", "LANG", "LC_ALL", "LC_CTYPE"]
            var environment: [String: String] = [:]
            for key in allowedKeys {
                if let value = inherited[key], !value.isEmpty {
                    environment[key] = value
                }
            }
            if environment["PATH"] == nil {
                environment["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
            }
            environment["NO_COLOR"] = "1"
            environment["TERM"] = "dumb"
            environment["SHELL"] = "/bin/zsh"
            environment["CODEX_HOME"] = codexHomeURL.path
            return environment
        }

        static func workspaceRootsAreConfined(_ rawPaths: [String], to workingDirectory: URL) -> Bool {
            // Empty is stricter than the requested single read-only workspace root. Codex may
            // return an empty effective root list when no filesystem tool needs materializing.
            rawPaths.isEmpty || pathsMatchExactly(rawPaths, expected: [workingDirectory])
        }

        private static func pathsMatchExactly(_ rawPaths: [String], expected: [URL]) -> Bool {
            guard rawPaths.count == expected.count else { return false }
            let actual = rawPaths.map {
                URL(fileURLWithPath: $0, isDirectory: true)
                    .standardizedFileURL
                    .resolvingSymlinksInPath()
            }
            let wanted = expected.map {
                $0.standardizedFileURL.resolvingSymlinksInPath()
            }
            return actual == wanted
        }

        private static var applicationVersion: String {
            Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        }
    }
#endif
