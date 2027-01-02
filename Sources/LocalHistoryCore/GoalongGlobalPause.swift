import Foundation

public extension Notification.Name {
    static let goalongGlobalPauseDidChange = Notification.Name("goalong.global-pause.changed")
}

/// Persistent runtime pause, independent of source and sharing preferences.
public struct GoalongGlobalPause: Codable, Equatable {
    public var version = 1
    public var paused = false
    public var revision = "initial"
    public var changedAt: Date?
    public var recordingWasPaused = false
    public var invalid = false
    /// Nil (and absent from every file written before it existed) = no end: only the member resumes.
    public var endsAt: Date?
    public init() {}
    public var blocksActivity: Bool { paused || invalid }
    public static var defaultRoot: URL {
        GoalongBuildChannel.dataRoot
    }
    public static func file(in root: URL) -> URL { root.appendingPathComponent("global-pause.json", isDirectory: false) }
    private static let lock = NSLock()
    /// What tells one file from another. Nil stands for « no file ».
    private struct Stamp: Equatable { let inode: UInt64, seconds: Int, nanoseconds: Int, size: Int64 }
    private struct Entry { let stamp: Stamp?; let value: GoalongGlobalPause }
    private static var cache: [String: Entry] = [:]
    /// Answers stored since start. A read that ended after a later one never stores its older answer over it.
    private static var stored = 0
    private static let defaultFile = file(in: defaultRoot).path
    private static func path(in root: URL) -> String { root == defaultRoot ? defaultFile : file(in: root).path }
    /// Tests: called before each look at the file.
    static var beforeLook: (() -> Void)?
    /// Writes made here. A read that started before one never stores its answer over it.
    private static var writes = 0
    private static var unavailable: Self {
        var value = Self(); value.paused = true; value.invalid = true; value.revision = "invalid"; return value
    }
    public static func load(in root: URL = defaultRoot) -> Self {
        let path = path(in: root)
        // Read on every recorded event: a bare lstat costs ~1 µs, attributesOfItem ~36 µs.
        var status = stat()
        lock.lock(); let before = writes, older = stored; lock.unlock()
        beforeLook?()
        guard lstat(path, &status) == 0 else {
            let missing = errno == ENOENT
            guard missing else { lock.lock(); cache.removeValue(forKey: path); lock.unlock(); return unavailable }
            remember(Entry(stamp: nil, value: Self()), at: path, writes: before, stored: older)
            return Self()
        }
        guard status.st_mode & S_IFMT == S_IFREG, status.st_size > 0, status.st_size <= 8192 else {
            lock.lock(); cache.removeValue(forKey: path); lock.unlock()
            return unavailable
        }
        let stamp = Stamp(inode: status.st_ino, seconds: status.st_mtimespec.tv_sec, nanoseconds: status.st_mtimespec.tv_nsec, size: status.st_size)
        lock.lock()
        if let entry = cache[path], entry.stamp == stamp { lock.unlock(); return entry.value }
        // Not the remembered file: whatever follows, the old answer no longer holds.
        cache.removeValue(forKey: path)
        lock.unlock()
        // Read without the lock: a slow disk never holds back a thread that only wants the remembered answer.
        guard let handle = try? FileHandle(forReadingFrom: URL(fileURLWithPath: path)) else { return unavailable }
        defer { try? handle.close() }
        guard let bytes = try? handle.read(upToCount: 8193), bytes.count <= 8192,
              let value = try? JSONDecoder().decode(Self.self, from: bytes), value.version == 1,
              !value.revision.isEmpty else { return unavailable }
        remember(Entry(stamp: stamp, value: value), at: path, writes: before, stored: older)
        return value
    }
    /// Keeps an answer, unless a write or a later answer came since its read began.
    private static func remember(_ entry: Entry, at path: String, writes before: Int, stored older: Int) {
        lock.lock(); defer { lock.unlock() }
        guard writes == before, stored == older else { return }
        // « No file » again: nothing new.
        if entry.stamp == nil, let held = cache[path], held.stamp == nil { return }
        if cache.count > 32 { cache.removeAll() }
        cache[path] = entry; stored += 1
    }

    private static let looker = DispatchQueue(label: "Goalong.GlobalPause", qos: .userInteractive)
    private static var looking: Set<String> = []
    private final class Answer: @unchecked Sendable { var value: GoalongGlobalPause? }
    /// For the main thread (T-portage R16): `load`, but the disk is asked on another thread and waited for 2 ms at most.
    /// A disk that answers in time gives the live state, as `load` does: a pause made by another process is seen by the
    /// very next call. A disk that does not (up to 607 ms seen, in `lstat`) gives the last answer, and its own is there for
    /// the next call; what is recorded is still checked by `load` on the recorder's thread. Never read: `load`.
    public static func live(in root: URL = defaultRoot, within limit: DispatchTimeInterval = .milliseconds(2)) -> Self {
        guard Thread.isMainThread else { return load(in: root) }
        let path = path(in: root)
        lock.lock()
        let held = cache[path]?.value, busy = looking.contains(path)
        if held != nil, !busy { looking.insert(path) }
        lock.unlock()
        guard let held else { return load(in: root) }
        if busy { return held }
        let answer = Answer(), done = DispatchSemaphore(value: 0)
        looker.async {
            answer.value = load(in: root)
            lock.lock(); looking.remove(path); lock.unlock()
            done.signal()
        }
        if done.wait(timeout: .now() + limit) == .success, let value = answer.value { return value }
        lock.lock(); defer { lock.unlock() }
        return cache[path]?.value ?? held
    }
    /// For the main thread: the last answer, without touching the disk, while it is « not paused ». A pause made in
    /// Goalong is seen at once; one written by another process is found by the next `load` (each capture worker calls
    /// it before and after it reads). Paused, damaged or never read: `load`.
    public static func known(in root: URL = defaultRoot) -> Self {
        lock.lock()
        let held = cache[file(in: root).path]?.value
        lock.unlock()
        if let held, !held.blocksActivity { return held }
        return load(in: root)
    }
    public static func isPaused(in root: URL = defaultRoot) -> Bool { load(in: root).blocksActivity }
    public static func admit(in root: URL = defaultRoot) throws -> String {
        let value = load(in: root)
        guard !value.blocksActivity else { throw PauseError.active }
        return value.revision
    }
    public static func revalidate(_ revision: String, in root: URL = defaultRoot) throws {
        let current = load(in: root)
        guard !current.blocksActivity, current.revision == revision else { throw PauseError.changed }
    }
    @discardableResult public static func setPaused(_ paused: Bool, in root: URL = defaultRoot,
                                                   recordingWasPaused: Bool? = nil, endsAt: Date? = nil, now: Date = Date()) throws -> Self {
        let previous = load(in: root)
        guard !previous.invalid else { throw PauseError.unreadable }
        // Already paused: only a new end changes anything.
        if previous.paused == paused, !paused || endsAt == nil || endsAt == previous.endsAt { return previous }
        var next = previous
        next.paused = paused; next.revision = UUID().uuidString; next.changedAt = now
        next.endsAt = paused ? endsAt : nil
        if paused, !previous.paused { next.recordingWasPaused = recordingWasPaused ?? false }
        try write(next, in: root)
        NotificationCenter.default.post(name: .goalongGlobalPauseDidChange, object: root.standardizedFileURL.path)
        return next
    }
    private static func write(_ next: Self, in root: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let target = file(in: root), temporary = root.appendingPathComponent(".pause-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: temporary) }
        guard fm.createFile(atPath: temporary.path, contents: try JSONEncoder().encode(next), attributes: [.posixPermissions: 0o600]) else { throw PauseError.writeFailed }
        if fm.fileExists(atPath: target.path) { _ = try fm.replaceItemAt(target, withItemAt: temporary) }
        else { try fm.moveItem(at: temporary, to: target) }
        lock.lock(); writes += 1; cache.removeValue(forKey: target.path); lock.unlock()
        guard load(in: root) == next else { throw PauseError.writeFailed }
    }
    /// Sets an unreadable pause file aside (as `SharingRulesStore` does) and resumes with a fresh revision.
    /// A readable file is never touched: only a damaged one can be repaired.
    @discardableResult public static func repairAndResume(in root: URL = defaultRoot) throws -> Self {
        guard load(in: root).invalid else { throw PauseError.notDamaged }
        let fm = FileManager.default, target = file(in: root)
        if (try? fm.attributesOfItem(atPath: target.path)) != nil {
            let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
            var name = "global-pause.damaged-\(stamp).json", index = 1
            while (try? fm.attributesOfItem(atPath: root.appendingPathComponent(name).path)) != nil {
                name = "global-pause.damaged-\(stamp)-\(index).json"; index += 1
            }
            let aside = root.appendingPathComponent(name)
            try fm.moveItem(at: target, to: aside)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: aside.path)
            lock.lock(); writes += 1; cache.removeValue(forKey: target.path); lock.unlock()
        }
        var next = Self()
        next.revision = UUID().uuidString; next.changedAt = Date()
        try write(next, in: root)
        NotificationCenter.default.post(name: .goalongGlobalPauseDidChange, object: root.standardizedFileURL.path)
        return next
    }
    public enum PauseError: Error, LocalizedError {
        case active, changed, unreadable, notDamaged, writeFailed
        public var errorDescription: String? {
            switch self {
            case .active: return "Pause globale active : les sources et les envois sont suspendus."
            case .changed: return "La pause globale a changé. Recommencez cette action après la reprise."
            case .unreadable: return "Le réglage de pause est abîmé. Goalong reste en pause par sécurité : utilisez « Réparer et reprendre »."
            case .notDamaged: return "Le réglage de pause n’est pas abîmé : rien à réparer."
            case .writeFailed: return "Le changement de pause n’a pas pu être enregistré."
            }
        }
    }
}
