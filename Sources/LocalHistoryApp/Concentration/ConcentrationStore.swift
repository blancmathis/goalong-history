#if os(macOS)
import Darwin
import Foundation
import LocalHistoryCore
import LocalHistoryQueryCLI

/// Owner-only, no-follow traversal and fd-relative atomic writes, like BlockingStore.
struct FocusStore {
    var directory: URL
    static var standard: Self { standard(channel: .current, base: GoalongBuildChannel.applicationSupportBase) }
    /// The channel's own Focus folder: `LocalHistory-Dev/Focus` in Goalong Dev, never the real stakes.
    static func standard(channel: GoalongBuildChannel, base: URL) -> Self {
        Self(directory: channel.dataRoot(base: base).appendingPathComponent("Focus"))
    }
    static let maximumBytes = 2 * 1024 * 1024
    /// Tests count the session day files decoded (bugs-donnees-02).
    var onSessionsRead: ((String) -> Void)? = nil
    private func openDirectory(_ area: String?, create: Bool) throws -> Int32? {
        let path = area.map { directory.appendingPathComponent($0) } ?? directory
        guard path.isFileURL, path.path.hasPrefix("/"), !path.pathComponents.contains("..") else { throw FocusFailure.storageFailed }
        var fd = open("/", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard fd >= 0 else { throw FocusFailure.storageFailed }
        do {
            for part in path.pathComponents.dropFirst() {
                var next = openat(fd, part, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                if next < 0, errno == ENOENT {
                    if !create { close(fd); return nil }
                    guard mkdirat(fd, part, 0o700) == 0 || errno == EEXIST else { throw FocusFailure.storageFailed }
                    next = openat(fd, part, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                }
                guard next >= 0 else { throw FocusFailure.storageFailed }; close(fd); fd = next
            }
            var info = stat()
            guard fstat(fd, &info) == 0, info.st_uid == getuid(), info.st_mode & 0o077 == 0 else { throw FocusFailure.storageFailed }
            return fd
        } catch { close(fd); throw error }
    }
    private func read(_ name: String, fd directoryFD: Int32) throws -> Data? {
        let fd = openat(directoryFD, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        if fd < 0, errno == ENOENT { return nil }
        guard fd >= 0 else { throw FocusFailure.storageFailed }; defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(), info.st_nlink == 1,
              info.st_mode & 0o077 == 0, info.st_size <= Self.maximumBytes else { throw FocusFailure.storageFailed }
        var data = Data(), buffer = [UInt8](repeating: 0, count: 16384)
        while true {
            let count = Darwin.read(fd, &buffer, buffer.count)
            if count < 0, errno == EINTR { continue }
            guard count >= 0 else { throw FocusFailure.storageFailed }
            if count == 0 { return data }
            data.append(contentsOf: buffer.prefix(count))
            guard data.count <= Self.maximumBytes else { throw FocusFailure.storageFailed }
        }
    }
    private func load<T: Decodable>(_ type: T.Type, area: String?, name: String) throws -> T? {
        guard let fd = try openDirectory(area, create: false) else { return nil }; defer { close(fd) }
        guard let data = try read(name, fd: fd) else { return nil }
        do { return try FocusJSON.decode(type, from: data) } catch { throw FocusFailure.storageFailed }
    }
    private func save<T: Encodable>(_ value: T, area: String?, name: String) throws {
        let data = try FocusJSON.encode(value)
        guard data.count <= Self.maximumBytes, let directoryFD = try openDirectory(area, create: true) else { throw FocusFailure.invalidArgument }
        defer { close(directoryFD) }
        var info = stat()
        let existing = fstatat(directoryFD, name, &info, AT_SYMLINK_NOFOLLOW)
        guard (existing < 0 && errno == ENOENT) || (existing == 0 && info.st_mode & S_IFMT == S_IFREG && info.st_nlink == 1 && info.st_uid == getuid() && info.st_mode & 0o077 == 0) else { throw FocusFailure.storageFailed }
        let temp = ".focus-" + UUID().uuidString
        let fd = openat(directoryFD, temp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw FocusFailure.storageFailed }; defer { close(fd); unlinkat(directoryFD, temp, 0) }
        try data.withUnsafeBytes { raw in
            var offset = 0
            while offset < raw.count {
                let n = write(fd, raw.baseAddress!.advanced(by: offset), raw.count - offset)
                if n < 0, errno == EINTR { continue }
                guard n > 0 else { throw FocusFailure.storageFailed }; offset += n
            }
        }
        guard fsync(fd) == 0, renameat(directoryFD, temp, directoryFD, name) == 0, fsync(directoryFD) == 0 else { throw FocusFailure.storageFailed }
    }
    func sessions(_ day: String) throws -> [FocusSession] {
        guard FocusValidation.day(day) else { throw FocusFailure.invalidArgument }
        onSessionsRead?(day)
        let result = try load([FocusSession].self, area: "sessions", name: day + ".json") ?? []
        guard result.count <= 200, Set(result.map(\.id)).count == result.count, result.allSatisfy(\.valid) else { throw FocusFailure.storageFailed }
        return result
    }
    func saveSessions(_ sessions: [FocusSession], day: String) throws {
        guard FocusValidation.day(day), sessions.count <= 200, Set(sessions.map(\.id)).count == sessions.count, sessions.allSatisfy(\.valid) else { throw FocusFailure.invalidArgument }
        try save(sessions, area: "sessions", name: day + ".json")
    }
    /// A stop that could not be saved with the session file. Lives in the store root, apart from the failing sessions folder.
    struct PendingStopTombstone: Codable, Equatable { var sessionID: UUID; var day: String; var end: Date; var reason: FocusSession.Event.Reason }
    func pendingStopTombstone() throws -> PendingStopTombstone? {
        guard let value = try load(PendingStopTombstone.self, area: nil, name: "pending-stop.json") else { return nil }
        guard FocusValidation.day(value.day) else { throw FocusFailure.storageFailed }; return value
    }
    func savePendingStopTombstone(_ value: PendingStopTombstone) throws { try save(value, area: nil, name: "pending-stop.json") }
    func clearPendingStopTombstone() throws {
        guard let fd = try openDirectory(nil, create: false) else { return }; defer { close(fd) }
        guard unlinkat(fd, "pending-stop.json", 0) == 0 || errno == ENOENT, fsync(fd) == 0 else { throw FocusFailure.storageFailed }
    }
    /// One-time, idempotent: day files named with a pre-Gregorian key (Buddhist, Japanese, ROC...) move to the Gregorian name.
    /// Sessions and reviews whose target already exists are left alone; a plan is merged into it. Every `toDay` is re-keyed too.
    func migrateLegacyDays(calendar: Calendar, now: Date) throws {
        guard calendar.identifier != .gregorian else { return }
        func target(_ day: String) -> String? { GoalongFocusCalendar.gregorianKey(fromLegacy: day, calendar: calendar, now: now) }
        for day in try sessionDays() {
            guard let new = target(day), try load([FocusSession].self, area: "sessions", name: new + ".json") == nil,
                  let value = try load([FocusSession].self, area: "sessions", name: day + ".json") else { continue }
            try save(value, area: "sessions", name: new + ".json"); try remove(area: "sessions", name: day + ".json")
        }
        // `toDay` may point to a day after today, so the window reaches a week ahead. Gregorian keys stay as they are.
        func retarget(_ day: String?) -> String? { day.flatMap { GoalongFocusCalendar.gregorianKey(fromLegacy: $0, calendar: calendar, now: now.addingTimeInterval(7 * 86_400)) } }
        // Every plan and review, whatever its file name: a Gregorian-named file can still hold a legacy `toDay`.
        for day in try planDays() {
            guard var value = try load(FocusPlan.self, area: "plans", name: day + ".json") else { continue }
            var changed = false
            for i in value.items.indices { if let new = retarget(value.items[i].toDay) { value.items[i].toDay = new; changed = true } }
            if changed { try save(value, area: "plans", name: day + ".json") }
        }
        for day in try days(area: "reviews") {
            guard var value = try load(FocusReview.self, area: "reviews", name: day + ".json") else { continue }
            var changed = false
            for i in value.items.indices { if let new = retarget(value.items[i].toDay) { value.items[i].toDay = new; changed = true } }
            if changed { try save(value, area: "reviews", name: day + ".json") }
        }
        for day in try planDays() {
            guard let new = target(day), var value = try load(FocusPlan.self, area: "plans", name: day + ".json") else { continue }
            if var existing = try load(FocusPlan.self, area: "plans", name: new + ".json") {
                // A legacy file left beside its Gregorian twin: bring over the items the twin lacks, then drop it.
                let known = Set(existing.items.map(\.id)), extra = value.items.filter { !known.contains($0.id) }
                existing.items += extra
                guard existing.valid else { continue }
                if !extra.isEmpty { try save(existing, area: "plans", name: new + ".json") }
            } else {
                value.day = new; try save(value, area: "plans", name: new + ".json")
            }
            try remove(area: "plans", name: day + ".json")
        }
        for day in try days(area: "reviews") {
            guard let new = target(day), try load(FocusReview.self, area: "reviews", name: new + ".json") == nil,
                  var value = try load(FocusReview.self, area: "reviews", name: day + ".json") else { continue }
            value.day = new; try save(value, area: "reviews", name: new + ".json"); try remove(area: "reviews", name: day + ".json")
        }
    }
    private func remove(area: String, name: String) throws {
        guard let fd = try openDirectory(area, create: false) else { return }; defer { close(fd) }
        guard unlinkat(fd, name, 0) == 0 || errno == ENOENT, fsync(fd) == 0 else { throw FocusFailure.storageFailed }
    }
    func sessionDays() throws -> [String] { try days(area: "sessions") }
    func planDays() throws -> [String] { try days(area: "plans") }
    private func days(area: String) throws -> [String] {
        guard let fd = try openDirectory(area, create: false) else { return [] }; defer { close(fd) }
        guard let dir = fdopendir(dup(fd)) else { throw FocusFailure.storageFailed }; defer { closedir(dir) }
        var days: [String] = []
        while let entry = readdir(dir) {
            let name = withUnsafePointer(to: &entry.pointee.d_name) { $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXNAMLEN)) { String(cString: $0) } }
            if name.hasSuffix(".json"), FocusValidation.day(String(name.dropLast(5))) { days.append(String(name.dropLast(5))) }
            guard days.count <= 4096 else { throw FocusFailure.storageFailed }
        }
        return days.sorted()
    }
    func plan(_ day: String) throws -> FocusPlan? {
        guard FocusValidation.day(day) else { throw FocusFailure.invalidArgument }
        let result = try load(FocusPlan.self, area: "plans", name: day + ".json")
        guard result.map({ $0.valid && $0.day == day }) ?? true else { throw FocusFailure.storageFailed }; return result
    }
    func review(_ day: String) throws -> FocusReview? {
        guard FocusValidation.day(day) else { throw FocusFailure.invalidArgument }
        let result = try load(FocusReview.self, area: "reviews", name: day + ".json")
        guard result.map({ $0.valid && $0.day == day }) ?? true else { throw FocusFailure.storageFailed }; return result
    }
    func settings() throws -> FocusSettings {
        let value = try load(FocusSettings.self, area: nil, name: "settings.json") ?? FocusSettings()
        guard value.valid else { throw FocusFailure.storageFailed }; return value
    }
    func saveSettings(_ value: FocusSettings) throws { guard value.valid else { throw FocusFailure.invalidArgument }; try save(value, area: nil, name: "settings.json") }
    func commitments() throws -> [FocusCommitment] {
        let values = try load([FocusCommitment].self, area: nil, name: "commitments.json") ?? []
        guard values.count <= 800, Self.validCommitments(values) else { throw FocusFailure.storageFailed }
        return values
    }
    @discardableResult func saveCommitments(_ values: [FocusCommitment]) throws -> [FocusCommitment] {
        guard Self.validCommitments(values) else { throw FocusFailure.invalidArgument }
        var retained = values
        let removeCount = max(0, retained.count - 800)
        let oldest = retained.filter { $0.result != nil }.sorted { $0.result!.settledAt < $1.result!.settledAt }.prefix(removeCount)
        guard oldest.count == removeCount else { throw FocusFailure.invalidArgument }
        let removed = Set(oldest.map(\.id)); retained.removeAll { removed.contains($0.id) }
        try save(retained, area: nil, name: "commitments.json")
        return retained
    }
    private static func validCommitments(_ values: [FocusCommitment]) -> Bool {
        Set(values.map(\.id)).count == values.count && Set(values.map(\.period)).count == values.count && values.allSatisfy(\.valid)
    }
    struct Transaction: Codable {
        var plans: [FocusPlan]
        var review: FocusReview?
        // Optional for pending changes from versions that only saved plans and reviews.
        var settings: FocusSettings? = nil
        var valid: Bool {
            plans.allSatisfy(\.valid) && Set(plans.map(\.day)).count == plans.count
                && (review?.valid ?? true) && (settings?.valid ?? true)
        }
    }
    /// Preflighted multi-day changes are replayable after interruption; app remains the only writer.
    func savePlans(_ plans: [FocusPlan], review: FocusReview? = nil, settings: FocusSettings? = nil) throws {
        let transaction = Transaction(plans: plans, review: review, settings: settings)
        guard transaction.valid else { throw FocusFailure.invalidArgument }
        try save(transaction, area: nil, name: "pending.json")
        try apply(transaction)
    }
    /// Renames the project of every linked plan item (case-insensitive, like the measure). Returns the plans changed.
    /// An unreadable day is left as it is: it must not keep every other day on the old name.
    /// An interrupted change is replayed first: saving over its pending.json would lose the days it holds.
    @discardableResult func renamePlanProject(from old: String, to new: String) throws -> [FocusPlan] {
        try renamePlanProjectReporting(from: old, to: new).changed
    }
    /// Same rename, and the unreadable days it left on the old name (T-045 L3-3): the caller can tell the owner.
    func renamePlanProjectReporting(from old: String, to new: String) throws -> (changed: [FocusPlan], skipped: [String]) {
        try recover()
        var changed: [FocusPlan] = []
        var skipped: [String] = []
        for day in try planDays() {
            guard var value = (try? plan(day)) ?? nil else { skipped.append(day); continue }
            var touched = false
            for i in value.items.indices where value.items[i].project?.localizedCaseInsensitiveCompare(old) == .orderedSame && value.items[i].project != new {
                value.items[i].project = new; touched = true
            }
            if touched {
                guard value.effectiveRevision < 1_000_000_000 else { skipped.append(day); continue }
                value.revision = value.effectiveRevision + 1
                value.changes = Array(((value.changes ?? []) + [.init(at: Date(), actor: "member", reason: "Nom du projet mis à jour", revision: value.effectiveRevision)]).suffix(64)) // wall: audit timestamp for a project rename, never a block deadline or stake decision.
                changed.append(value)
            }
        }
        if !changed.isEmpty { try savePlans(changed) }
        return (changed, skipped)
    }
    @discardableResult func recover() throws -> FocusSettings? {
        guard let value = try load(Transaction.self, area: nil, name: "pending.json") else { return nil }
        try apply(value)
        return value.settings
    }
    private func apply(_ value: Transaction) throws {
        guard value.valid else { throw FocusFailure.storageFailed }
        for plan in value.plans { try save(plan, area: "plans", name: plan.day + ".json") }
        if let review = value.review { try save(review, area: "reviews", name: review.day + ".json") }
        if let settings = value.settings { try saveSettings(settings) }
        guard let fd = try openDirectory(nil, create: false) else { return }; defer { close(fd) }
        guard unlinkat(fd, "pending.json", 0) == 0, fsync(fd) == 0 else { throw FocusFailure.storageFailed }
    }
    /// Latest launch anchor (T-044 C4-03): a relaunch in the same boot keeps the real time it proved.
    func clockAnchor() throws -> BlockingClockState? { try load(BlockingClockState.self, area: nil, name: "clock-anchor.json") }
    func saveClockAnchor(_ value: BlockingClockState) throws { try save(value, area: nil, name: "clock-anchor.json") }
    /// Latest clock set right soon after boot (T-044 C5-05): proof recorded before it is superseded.
    func clockCorrection() throws -> BlockingClockState? { try load(BlockingClockState.self, area: nil, name: "clock-correction.json") }
    func saveClockCorrection(_ value: BlockingClockState) throws { try save(value, area: nil, name: "clock-correction.json") }
    /// bugs-donnees-01: a refused file moves to `<name>.damaged-<seconds>.json` beside it, never over an older copy
    /// and never deleted. The new name is no day key, so no listing reads it again.
    func setAside(area: String?, name: String, now: Date) throws {
        guard name.hasSuffix(".json"), let fd = try openDirectory(area, create: false) else { return }; defer { close(fd) }
        let stem = String(name.dropLast(5)), stamp = Int(max(0, now.timeIntervalSince1970))
        for attempt in 0..<8 {
            let target = stem + ".damaged-\(stamp)" + (attempt == 0 ? "" : "-\(attempt)") + ".json"
            if renameatx_np(fd, name, fd, target, UInt32(RENAME_EXCL)) == 0 { guard fsync(fd) == 0 else { throw FocusFailure.storageFailed }; return }
            if errno == ENOENT { return }
            guard errno == EEXIST else { throw FocusFailure.storageFailed }
        }
        throw FocusFailure.storageFailed
    }
    func setAsideSessions(_ day: String, now: Date) throws {
        guard FocusValidation.day(day) else { throw FocusFailure.invalidArgument }
        try setAside(area: "sessions", name: day + ".json", now: now)
    }
    func prompts() throws -> FocusPromptState? { try load(FocusPromptState.self, area: nil, name: "prompts.json") }
    func savePrompts(_ value: FocusPromptState) throws { try save(value, area: nil, name: "prompts.json") }
    func marks() throws -> [FocusLimitMark] { try load([FocusLimitMark].self, area: nil, name: "limit-marks.json") ?? [] }
    func saveMarks(_ value: [FocusLimitMark]) throws { try save(Array(value.suffix(800)), area: nil, name: "limit-marks.json") }
    func appendStatus(_ data: Data, day: String) throws {
        guard FocusValidation.day(day), data.count <= 8192, let dir = try openDirectory("status", create: true) else { throw FocusFailure.invalidArgument }; defer { close(dir) }
        rotateStatus(dir, day: day, adding: data.count + 1)
        let fd = openat(dir, day + ".jsonl", O_WRONLY | O_APPEND | O_CREAT | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw FocusFailure.storageFailed }; defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(), info.st_nlink == 1, info.st_mode & 0o077 == 0, info.st_size + Int64(data.count) <= Int64(Self.maximumBytes) else { throw FocusFailure.storageFailed }
        var line = data; line.append(10)
        let result = line.withUnsafeBytes { write(fd, $0.baseAddress!, $0.count) }
        guard result == line.count, fsync(fd) == 0 else { throw FocusFailure.storageFailed }
    }
    static let previousStatus = "previous.jsonl"
    /// bugs-donnees-06: the status log keeps today's file and one previous file. A new day moves the latest older day
    /// to `previous.jsonl` and removes the rest; a full file becomes `previous.jsonl` and today starts again.
    /// Best effort: the log is a diagnostic, a failed rotation never stops a session.
    private func rotateStatus(_ dir: Int32, day: String, adding count: Int) {
        let current = day + ".jsonl"
        var info = stat()
        if fstatat(dir, current, &info, AT_SYMLINK_NOFOLLOW) == 0 {
            guard info.st_mode & S_IFMT == S_IFREG, info.st_size + Int64(count) > Int64(Self.maximumBytes) else { return }
            _ = renameat(dir, current, dir, Self.previousStatus); fsync(dir); return
        }
        guard errno == ENOENT, let handle = fdopendir(dup(dir)) else { return }
        var older: [String] = []
        while let entry = readdir(handle) {
            let name = withUnsafePointer(to: &entry.pointee.d_name) { $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXNAMLEN)) { String(cString: $0) } }
            if name.hasSuffix(".jsonl"), FocusValidation.day(String(name.dropLast(6))), name != current { older.append(name) }
        }
        closedir(handle)
        older.sort()
        guard let latest = older.popLast() else { return }
        _ = renameat(dir, latest, dir, Self.previousStatus)
        for name in older { _ = unlinkat(dir, name, 0) }
        fsync(dir)
    }
    /// R-77 (R9C-54): « Supprimer les données… » is held back when there is nothing to delete.
    /// Something to delete: any file in the folder, even one the safe reads would refuse (R-77).
    var hasData: Bool {
        !((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).isEmpty
    }

    func deleteData() throws {
        guard let fd = try openDirectory(nil, create: false) else { return }; close(fd)
        // The root is verified, and removeItem does not follow a contained symlink.
        try FileManager.default.removeItem(at: directory)
    }
}
#endif
