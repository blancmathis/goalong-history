#if os(macOS)
    import Darwin
    import Foundation
    import LocalHistoryCore

    struct HistoryRetentionArtifactDirectory {
        let directory: URL
        let dataClass: HistoryDataClass
        let allowedSuffixes: Set<String>

        init(directory: URL, dataClass: HistoryDataClass, allowedSuffixes: Set<String>) {
            self.directory = directory
            self.dataClass = dataClass
            self.allowedSuffixes = allowedSuffixes
        }

        func recognizes(_ fileName: String) -> Bool {
            guard fileName.count > 10 else { return false }
            let dayEnd = fileName.index(fileName.startIndex, offsetBy: 10)
            return allowedSuffixes.contains(String(fileName[dayEnd...]))
        }
    }

    struct HistoryRetentionStorage {
        let policyFile: URL
        let activationFile: URL
        let artifactDirectories: [HistoryRetentionArtifactDirectory]
        let prepare: () throws -> Void
        /// Root of the targeted-deletion journal, whose expired entries go with the data.
        var targetedDeletionJournalRoot: URL? = nil

        static var live: HistoryRetentionStorage {
            let computerHistoryDirectories = ComputerHistoryStore.retentionDirectories(
                rootDirectory: AppPaths.applicationSupportDirectory
            )
            var artifacts = [
                HistoryRetentionArtifactDirectory(
                    directory: AppPaths.eventsDirectory,
                    dataClass: .detailedEvents,
                    allowedSuffixes: [".jsonl"]
                ),
                HistoryRetentionArtifactDirectory(
                    directory: AppPaths.applicationSupportDirectory.appendingPathComponent("developer"),
                    dataClass: .detailedEvents,
                    allowedSuffixes: [".jsonl"]
                ),
                HistoryRetentionArtifactDirectory(
                    directory: AppPaths.semanticDirectory,
                    dataClass: .semanticSnapshots,
                    allowedSuffixes: [".semantic.jsonl"]
                ),
                HistoryRetentionArtifactDirectory(
                    directory: AppPaths.applicationSupportDirectory.appendingPathComponent(GoalongActivityDayStore.directoryName),
                    dataClass: .activitySummaries,
                    allowedSuffixes: GoalongActivityDayStore.summaryRetentionSuffixes
                ),
                HistoryRetentionArtifactDirectory(
                    directory: AppPaths.applicationSupportDirectory.appendingPathComponent(GoalongActivityDayStore.directoryName),
                    dataClass: .detailedEvents,
                    allowedSuffixes: [GoalongActivityCheckpointStore.suffix]
                ),
                HistoryRetentionArtifactDirectory(
                    directory: AppPaths.memoriesDirectory,
                    dataClass: .memories,
                    allowedSuffixes: [".memory.json", ".memory.md"]
                ),
                HistoryRetentionArtifactDirectory(
                    directory: ActivityAnalysisPaths.analysisDirectory,
                    dataClass: .analysisCaches,
                    allowedSuffixes: [".analysis.json", ".agent.md"]
                ),
                HistoryRetentionArtifactDirectory(
                    directory: AppPaths.sealsDirectory,
                    dataClass: .minuteSeals,
                    allowedSuffixes: [".seals.jsonl"]
                ),
                HistoryRetentionArtifactDirectory(
                    directory: AppPaths.receiptsDirectory,
                    dataClass: .anchorReceipts,
                    allowedSuffixes: [".receipts.jsonl"]
                ),
            ]
            artifacts.append(HistoryRetentionArtifactDirectory(
                directory: AppPaths.applicationSupportDirectory.appendingPathComponent("calls"),
                dataClass: .detailedEvents, allowedSuffixes: [".jsonl"]))
            artifacts.append(
                contentsOf: computerHistoryDirectories.map {
                    HistoryRetentionArtifactDirectory(
                        directory: $0,
                        dataClass: .memories,
                        allowedSuffixes: [
                            ".computer-history.json",
                            ".computer-history.md",
                            "-goalong-computer-history.md",
                        ]
                    )
                }
            )
            return HistoryRetentionStorage(
                policyFile: AppPaths.retentionPolicyFile,
                activationFile: AppPaths.retentionPolicyActivationFile,
                artifactDirectories: artifacts,
                prepare: { try AppPaths.prepare() },
                targetedDeletionJournalRoot: AppPaths.applicationSupportDirectory
            )
        }
    }

    private enum HistoryRetentionStoreError: LocalizedError, GoalongFrenchDescribable {
        case unsupportedPolicy
        case oversizedMetadata(URL)
        case unsafeMetadataPath(URL)

        var errorDescription: String? {
            switch self {
            case .unsupportedPolicy:
                return "Cette règle de conservation ne permet pas le nettoyage automatique."
            case let .oversizedMetadata(url):
                return "Le fichier des règles de conservation est anormalement volumineux (\(url.path))."
            case let .unsafeMetadataPath(url):
                return "Le fichier des règles de conservation doit être un fichier ordinaire, pas un lien ni un dossier : \(url.path)."
            }
        }

        /// Interface text: `errorDescription` keeps the path for logs, the sheet must not show it.
        var frenchDescription: String {
            switch self {
            case .unsupportedPolicy:
                return "Cette règle de conservation ne permet pas le nettoyage automatique."
            case .oversizedMetadata:
                return "Le fichier des règles de conservation est anormalement volumineux."
            case .unsafeMetadataPath:
                return "Le fichier des règles de conservation doit être un fichier ordinaire, pas un lien ni un dossier."
            }
        }
    }

    /// The sole automatic-retention authority. Migration never activates cleanup:
    /// the persisted policy and its activation record must both be valid and equal.
    final class HistoryRetentionStore {
        private static let maximumMetadataBytes: Int64 = 64 * 1_024
        private static let cleanupQueue = DispatchQueue(label: "ai.goalong.localhistory.retention-summary", qos: .utility)

        private let fileManager: FileManager
        private let storage: HistoryRetentionStorage
        private let diagnose: (String) -> Void
        private var cleanupMayRun: Bool
        private(set) var policy: HistoryRetentionPolicy

        convenience init(legacyRetentionDays: Int) {
            self.init(
                legacyRetentionDays: legacyRetentionDays,
                storage: .live,
                fileManager: .default,
                diagnostics: { Diagnostics.write($0) }
            )
        }

        init(
            legacyRetentionDays: Int,
            storage: HistoryRetentionStorage,
            fileManager: FileManager = .default,
            diagnostics: @escaping (String) -> Void = { _ in }
        ) {
            self.fileManager = fileManager
            self.storage = storage
            diagnose = diagnostics
            cleanupMayRun = false
            policy = .migratingLegacy(retentionDays: legacyRetentionDays)

            if let data = Self.readBoundedRegularFile(at: storage.policyFile),
                let decoded = try? Self.decoder.decode(
                    HistoryRetentionPolicy.self,
                    from: data
                ),
                decoded.isSupportedForAutomaticCleanup
            {
                policy = decoded
                cleanupMayRun = true
                return
            }

            // Persist a first-run migration only when neither metadata path exists.
            // A stale activation marker or an invalid/symlinked policy must not be
            // overwritten into a state that could authorize deletion on next launch.
            guard !Self.itemExists(at: storage.policyFile),
                !Self.itemExists(at: storage.activationFile)
            else {
                diagnose(
                    "Retention policy unavailable or unsupported; using an in-memory non-destructive migration with cleanup disabled"
                )
                return
            }
            do {
                try storage.prepare()
                try writeMetadata(Self.encoder.encode(policy), to: storage.policyFile)
            } catch {
                diagnose("Could not persist non-destructive retention migration: \(error)")
            }
        }

        @discardableResult
        func save(_ value: HistoryRetentionPolicy) throws -> HistoryRetentionPolicy {
            guard value.isSupportedForAutomaticCleanup else {
                throw HistoryRetentionStoreError.unsupportedPolicy
            }
            try storage.prepare()
            try invalidateMatchingActivationIfPresent()
            try writeMetadata(Self.encoder.encode(value), to: storage.policyFile)
            policy = value
            cleanupMayRun = false
            return value
        }

        /// Activation is a distinct destructive authorization, never a side effect of
        /// saving capture settings. The matching record remains the cleanup authority.
        var isAutomaticCleanupEnabled: Bool { cleanupMayRun && activationMatchesCurrentPolicy() }

        func activate(_ value: HistoryRetentionPolicy) throws {
            _ = try save(value)
            try writeMetadata(Self.encoder.encode(ActivationRecord(policy: value)), to: storage.activationFile)
            cleanupMayRun = true
        }

        /// Keeps the Settings value effective for the detailed layer. Zero,
        /// negative and otherwise invalid values conservatively mean "keep".
        func updateDetailedRetention(fromLegacyDays days: Int) throws {
            let duration = RetentionDuration(days: days)
            var updated = policy
            updated.detailedEvents = duration
            updated.semanticSnapshots = duration
            updated.analysisCaches = duration
            _ = try save(updated)

            let activation = ActivationRecord(policy: updated)
            try writeMetadata(Self.encoder.encode(activation), to: storage.activationFile)
            cleanupMayRun = true
        }

        /// In-flight derived writers must finish before expiry removes their output.
        /// Generation invalidation also prevents a pre-cleanup queued job recreating it.
        func applyCleanupAfterDrainingDerivedWriters(
            now: Date = Date(),
            barrier: DerivedHistoryWriteBarrier = .shared,
            completion: @escaping () -> Void = {}
        ) {
            guard isAutomaticCleanupEnabled else { completion(); return }
            let suspension = barrier.suspend()
            barrier.notifyWhenDrained(suspension) { [self] in
                // An independent disk-loaded snapshot avoids sharing mutable Settings state.
                // Summary generation can read an entire old journal: never do that on the UI thread.
                Self.cleanupQueue.async { [self] in
                    let worker = HistoryRetentionStore(legacyRetentionDays: 0, storage: storage,
                        fileManager: fileManager, diagnostics: diagnose)
                    worker.applyCleanup(now: now)
                    barrier.resume(suspension)
                    DispatchQueue.main.async(execute: completion)
                }
            }
        }

        func applyCleanup(now: Date = Date()) {
            guard cleanupMayRun, activationMatchesCurrentPolicy() else {
                diagnose(
                    "Retention cleanup disabled until a supported policy is explicitly saved"
                )
                return
            }

            let artifacts = storedArtifacts()
            let decisions = RetentionPlanner.decisions(
                for: artifacts,
                policy: policy,
                now: now
            )
            purgeTargetedDeletionJournal(now: now)
            let today = Calendar.current.startOfDay(for: now)
            let sealTails = Self.sealChainTailPaths(in: artifacts)
            for decision in decisions where decision.shouldDelete {
                guard decision.artifact.end < today else { continue }
                let file = URL(fileURLWithPath: decision.artifact.localPath)
                // The newest seal file holds the chain tail: removing it with a lost checkpoint
                // would restart the chain at 1 (T-057 d4-02). It always stays.
                guard !sealTails.contains(decision.artifact.localPath) else {
                    diagnose("Retention cleanup kept the newest seal file (chain tail) at \(file.path)")
                    continue
                }
                guard isManagedRegularArtifact(file) else {
                    diagnose(
                        "Retention cleanup preserved an unknown, linked, or changed artifact at \(file.path)"
                    )
                    continue
                }
                do {
                    if decision.artifact.dataClass == .detailedEvents,
                        file.deletingLastPathComponent().lastPathComponent == "events" {
                        let root = file.deletingLastPathComponent().deletingLastPathComponent()
                        // A journal with nothing to summarize, or one that stays unreadable, still
                        // expires: retention must never keep detailed data past the chosen duration.
                        if try GoalongActivityDayStore(root: root).preserveBeforePurge(day: decision.artifact.start, now: now)
                            == .unreadable {
                            diagnose("Retention cleanup expires an unreadable journal without a day summary at \(file.path)")
                        }
                    }
                    guard activationMatchesCurrentPolicy() else { return }
                    try Self.unlinkRegularFile(at: file)
                    // A finite summary policy is an explicit request to expire this derived day too.
                    if decision.artifact.dataClass == .detailedEvents,
                       file.deletingLastPathComponent().lastPathComponent == "events",
                       let cutoff = policy.activitySummaries.cutoff(relativeTo: now), decision.artifact.end < cutoff {
                        let days = file.deletingLastPathComponent().deletingLastPathComponent()
                            .appendingPathComponent(GoalongActivityDayStore.directoryName)
                        // The summary, or the marker just left in its place, expires with the journal.
                        for suffix in GoalongActivityDayStore.summaryRetentionSuffixes.sorted() {
                            let summary = days.appendingPathComponent(String(file.lastPathComponent.prefix(10)) + suffix)
                            if isManagedRegularArtifact(summary), activationMatchesCurrentPolicy() {
                                try Self.unlinkRegularFile(at: summary)
                            }
                        }
                    }
                } catch {
                    diagnose(
                        "Retention cleanup could not remove \(decision.artifact.localPath): \(error)"
                    )
                }
            }
            eraseExpiredScreenText(in: artifacts, today: today, now: now)
        }

        /// The summaries stay, but the text seen on screen that they quote goes with the original text.
        /// Only summaries that carry the expiry record are concerned: the older ones stay byte for byte.
        private func eraseExpiredScreenText(in artifacts: [HistoryStoredArtifact], today: Date, now: Date) {
            guard let cutoff = policy.semanticSnapshots.cutoff(relativeTo: now) else { return }
            let mirrorDirectories = storage.artifactDirectories
                .filter { $0.dataClass == .memories && $0.allowedSuffixes.contains(ExpiredScreenTextEraser.mirrorSuffix) }
                .map(\.directory)
            for artifact in artifacts
            where artifact.dataClass == .memories && artifact.end < cutoff && artifact.end < today {
                let file = URL(fileURLWithPath: artifact.localPath)
                guard isManagedRegularArtifact(file), ExpiredScreenTextEraser.isNewSummary(file) else { continue }
                guard activationMatchesCurrentPolicy() else { return }
                let directory = file.deletingLastPathComponent().standardizedFileURL
                do {
                    try ExpiredScreenTextEraser.erase(
                        file, day: artifact.start,
                        mirrorDirectory: mirrorDirectories.first { $0.standardizedFileURL != directory }
                    )
                } catch {
                    diagnose("Retention cleanup could not remove the screen text of \(artifact.localPath): \(error)")
                }
            }
        }

        /// The journal keeps event and snapshot identifiers with their times: an entry
        /// that reaches before the detailed or semantic cutoff expires with that data.
        private func purgeTargetedDeletionJournal(now: Date) {
            guard let root = storage.targetedDeletionJournalRoot,
                let cutoff = [
                    policy.detailedEvents.cutoff(relativeTo: now),
                    policy.semanticSnapshots.cutoff(relativeTo: now),
                ].compactMap({ $0 }).max()
            else { return }
            do {
                try TargetedHistoryDeletionJournal(rootDirectory: root).removeEntries(before: cutoff)
            } catch {
                diagnose("Retention cleanup could not purge the targeted deletion journal: \(error)")
            }
        }

        private func activationMatchesCurrentPolicy() -> Bool {
            guard let data = Self.readBoundedRegularFile(at: storage.activationFile),
                let activation = try? Self.decoder.decode(ActivationRecord.self, from: data)
            else { return false }
            return activation.schemaVersion == ActivationRecord.currentSchemaVersion
                && activation.policy.isSupportedForAutomaticCleanup
                && activation.policy == policy
        }

        private func invalidateMatchingActivationIfPresent() throws {
            guard let data = Self.readBoundedRegularFile(at: storage.activationFile),
                (try? Self.decoder.decode(ActivationRecord.self, from: data)) != nil
            else { return }
            try Self.unlinkRegularFile(at: storage.activationFile)
        }

        private func writeMetadata(_ data: Data, to destination: URL) throws {
            guard data.count <= Self.maximumMetadataBytes else {
                throw HistoryRetentionStoreError.oversizedMetadata(destination)
            }
            if Self.itemExists(at: destination),
                Self.regularFileSize(at: destination) == nil
            {
                throw HistoryRetentionStoreError.unsafeMetadataPath(destination)
            }
            try data.write(to: destination, options: .atomic)
            try? fileManager.setAttributes(
                [.posixPermissions: 0o600],
                ofItemAtPath: destination.path
            )
        }

        func storedArtifacts() -> [HistoryStoredArtifact] {
            var output: [HistoryStoredArtifact] = []
            for definition in storage.artifactDirectories {
                guard let files = try? fileManager.contentsOfDirectory(
                    at: definition.directory,
                    includingPropertiesForKeys: nil,
                    options: [.skipsHiddenFiles]
                ) else { continue }

                for file in files {
                    let name = file.lastPathComponent
                    guard definition.recognizes(name),
                        Self.regularFileSize(at: file) != nil,
                        let day = Self.day(from: name)
                    else { continue }
                    let start = Calendar.current.startOfDay(for: day)
                    guard let nextDay = Calendar.current.date(
                        byAdding: .day,
                        value: 1,
                        to: start
                    ) else { continue }
                    output.append(
                        HistoryStoredArtifact(
                            id: "\(definition.dataClass.rawValue):\(file.path)",
                            dataClass: definition.dataClass,
                            start: start,
                            end: nextDay.addingTimeInterval(-0.001),
                            localPath: file.path
                        )
                    )
                }
            }
            return output
        }

        /// Newest seal file by day name and by last write (a clock set back can make them differ).
        static func sealChainTailPaths(in artifacts: [HistoryStoredArtifact]) -> Set<String> {
            let seals = artifacts.filter { $0.dataClass == .minuteSeals }
            var paths: Set<String> = []
            if let newestByDay = seals.max(by: { ($0.start, $0.localPath) < ($1.start, $1.localPath) }) {
                paths.insert(newestByDay.localPath)
            }
            let modified = seals.compactMap { artifact -> (Date, String)? in
                guard let date = (try? FileManager.default.attributesOfItem(atPath: artifact.localPath))?[.modificationDate] as? Date
                else { return nil }
                return (date, artifact.localPath)
            }
            if let newestByWrite = modified.max(by: { $0 < $1 }) { paths.insert(newestByWrite.1) }
            return paths
        }

        private func isManagedRegularArtifact(_ file: URL) -> Bool {
            guard Self.regularFileSize(at: file) != nil else { return false }
            let parent = file.deletingLastPathComponent().standardizedFileURL
            return storage.artifactDirectories.contains { definition in
                definition.directory.standardizedFileURL == parent
                    && definition.recognizes(file.lastPathComponent)
                    && Self.day(from: file.lastPathComponent) != nil
            }
        }

        private static func day(from name: String) -> Date? {
            guard name.count > 10 else { return nil }
            let end = name.index(name.startIndex, offsetBy: 10)
            let dayString = String(name[..<end])
            guard dayString.range(
                of: #"^\d{4}-\d{2}-\d{2}$"#,
                options: .regularExpression
            ) != nil else { return nil }
            // Built with the zone in force now, not the one at launch: a time-zone change while
            // the app runs must not shift a YYYY-MM-DD artifact to another local day.
            let fields = dayString.split(separator: "-").compactMap { Int($0) }
            guard fields.count == 3 else { return nil }
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = Calendar.current.timeZone
            guard let date = calendar.date(
                from: DateComponents(year: fields[0], month: fields[1], day: fields[2])
            ) else { return nil }
            let check = calendar.dateComponents([.year, .month, .day], from: date)
            guard check.year == fields[0], check.month == fields[1], check.day == fields[2] else {
                return nil
            }
            return date
        }

        private static func itemExists(at url: URL) -> Bool {
            var info = stat()
            return url.path.withCString { lstat($0, &info) } == 0
        }

        private static func regularFileSize(at url: URL) -> Int64? {
            var info = stat()
            guard url.path.withCString({ lstat($0, &info) }) == 0,
                (info.st_mode & S_IFMT) == S_IFREG
            else { return nil }
            return info.st_size
        }

        private static func readBoundedRegularFile(at url: URL) -> Data? {
            let descriptor = url.path.withCString {
                open($0, O_RDONLY | O_CLOEXEC | O_NOFOLLOW)
            }
            guard descriptor >= 0 else { return nil }
            let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
            var info = stat()
            guard fstat(descriptor, &info) == 0,
                (info.st_mode & S_IFMT) == S_IFREG,
                info.st_size >= 0,
                info.st_size <= maximumMetadataBytes,
                let data = try? handle.read(
                    upToCount: Int(maximumMetadataBytes) + 1
                ),
                data.count <= maximumMetadataBytes
            else { return nil }
            return data
        }

        private static func unlinkRegularFile(at url: URL) throws {
            guard regularFileSize(at: url) != nil else {
                throw HistoryRetentionStoreError.unsafeMetadataPath(url)
            }
            let result = url.path.withCString { unlink($0) }
            guard result == 0 else {
                throw NSError(
                    domain: NSPOSIXErrorDomain,
                    code: Int(errno),
                    userInfo: [NSFilePathErrorKey: url.path]
                )
            }
        }

        private struct ActivationRecord: Codable {
            static let currentSchemaVersion = 1

            let schemaVersion: Int
            let policy: HistoryRetentionPolicy

            init(policy: HistoryRetentionPolicy) {
                schemaVersion = Self.currentSchemaVersion
                self.policy = policy
            }
        }

        private static let encoder: JSONEncoder = {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [
                .prettyPrinted,
                .sortedKeys,
                .withoutEscapingSlashes,
            ]
            return encoder
        }()

        private static let decoder: JSONDecoder = {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            return decoder
        }()
    }
#endif
