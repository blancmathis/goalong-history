#if os(macOS)
import Combine
import LocalHistoryCore
import XCTest
@testable import LocalHistoryApp

/// R6 (audit 2027-01-02, n° 1): the normal use of Goalong asks nothing slow on the main thread, and a lock, a pause or
/// the start of a block are never seen later than before. `[R6]` lines give the figures before and after.
final class MainThreadReadsTests: XCTestCase {
    private final class Clock { var now: TimeInterval = 100 }

    /// Counts the calls and the time each thread spends in a slow system call.
    private final class SlowSystem {
        private let lock = NSLock()
        private var open = true
        private(set) var mainCalls = 0, otherCalls = 0
        let delay: TimeInterval
        init(delay: TimeInterval) { self.delay = delay }
        func set(open value: Bool) { lock.lock(); open = value; lock.unlock() }
        func call() -> Bool {
            if delay > 0 { Thread.sleep(forTimeInterval: delay) }
            lock.lock(); defer { lock.unlock() }
            if Thread.isMainThread { mainCalls += 1 } else { otherCalls += 1 }
            return open
        }
    }

    private func seconds(_ work: () throws -> Void) rethrows -> TimeInterval {
        let start = ProcessInfo.processInfo.systemUptime
        try work()
        return ProcessInfo.processInfo.systemUptime - start
    }
    private func report(_ what: String, _ before: (Int, TimeInterval), _ after: (Int, TimeInterval)) {
        print(String(format: "[R6] %@ : avant %d lectures, %.1f ms ; après %d lectures, %.1f ms (fil principal)",
                     what, before.0, before.1 * 1_000, after.0, after.1 * 1_000))
    }
    private func root() throws -> URL {
        let base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path
        let url = URL(fileURLWithPath: base.hasPrefix("/var/") ? "/private" + base : base, isDirectory: true)
            .appendingPathComponent("r6-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    // MARK: Session

    private func cache(_ system: SlowSystem, _ clock: Clock, queue: DispatchQueue, closed: @escaping () -> Void = {}) -> ForegroundSessionCache {
        ForegroundSessionCache(read: system.call, uptime: { clock.now }, worker: { queue.async(execute: $0) }, onFoundClosed: closed)
    }

    func testAMinuteOfPollsAsksTheSessionOnceOnTheMainThread() {
        let polls = 80, system = SlowSystem(delay: 0.005), clock = Clock(), queue = DispatchQueue(label: "r6.session")
        let before = seconds { for _ in 0..<polls { _ = system.call() } }
        XCTAssertEqual(system.mainCalls, polls)
        let value = cache(system, clock, queue: queue)
        var after: TimeInterval = 0
        for _ in 0..<polls {
            after += seconds { XCTAssertTrue(value.isAvailable()) }
            queue.sync {}
            clock.now += 0.75
        }
        XCTAssertEqual(system.mainCalls - polls, 1, "only the first answer is read on the main thread")
        XCTAssertGreaterThan(system.otherCalls, 20, "the answer is still checked about every second")
        XCTAssertLessThan(after, before / 4)
        report("état de la session, 80 sondages", (polls, before), (system.mainCalls - polls, after))
    }

    func testALockIsSeenAtOnce() {
        let system = SlowSystem(delay: 0), clock = Clock(), queue = DispatchQueue(label: "r6.lock")
        let value = cache(system, clock, queue: queue)
        XCTAssertTrue(value.isAvailable())
        // The notification comes, the system already says closed: no time passes.
        system.set(open: false); value.forget()
        XCTAssertFalse(value.isAvailable())
        // A closed session is never remembered: the return is seen at once, without a notification.
        system.set(open: true)
        XCTAssertTrue(value.isAvailable())
        // The notification comes before the system says closed: every answer stays live for a while.
        value.forget()
        XCTAssertTrue(value.isAvailable())
        clock.now += 0.1; system.set(open: false)
        XCTAssertFalse(value.isAvailable())
    }

    func testALockWithoutNotificationNeverLetsACaptureThrough() {
        let system = SlowSystem(delay: 0), clock = Clock(), queue = DispatchQueue(label: "r6.silent")
        var found = 0
        let value = cache(system, clock, queue: queue) { found += 1 }
        XCTAssertTrue(value.isAvailable())
        system.set(open: false)
        // The capture worker asks live, whatever the main thread remembers, and corrects it.
        XCTAssertFalse(queue.sync { () -> Bool in
            let done = DispatchSemaphore(value: 0); var answer = true
            DispatchQueue.global().async { answer = value.isAvailable(); done.signal() }
            done.wait(); return answer
        })
        XCTAssertEqual(found, 1, "the monitor is told once")
        XCTAssertFalse(value.isAvailable())
        // Without any capture, the check that each answer starts finds it too.
        system.set(open: true); XCTAssertTrue(value.isAvailable())
        system.set(open: false); clock.now += 2
        _ = value.isAvailable(); queue.sync {}
        XCTAssertEqual(found, 2)
        XCTAssertFalse(value.isAvailable())
    }

    /// A check that started before the lock must not put « open » back after it.
    func testAnAnswerOlderThanTheLockIsForgotten() {
        var value: ForegroundSessionCache!
        var open = true, lockDuringRead = false
        let clock = Clock()
        value = ForegroundSessionCache(read: {
            let answer = open
            if lockDuringRead { lockDuringRead = false; open = false; value.forget() }
            return answer
        }, uptime: { clock.now }, isMain: { true }, worker: { $0() }, onFoundClosed: {})
        XCTAssertTrue(value.isAvailable())
        clock.now += 2; lockDuringRead = true
        _ = value.isAvailable()
        clock.now += 60
        XCTAssertFalse(value.isAvailable())
    }

    // MARK: Running applications

    func testTheCatalogueNeverReadsApplicationsOnTheMainThread() {
        final class Source: RunningApplicationSource {
            let lock = NSLock()
            var pids: [pid_t] = [], mainCalls = 0, onChange: (() -> Void)?
            func count() { Thread.sleep(forTimeInterval: 0.005); if Thread.isMainThread { lock.lock(); mainCalls += 1; lock.unlock() } }
            func currentProcessIdentifiers() -> [pid_t] { count(); lock.lock(); defer { lock.unlock() }; return pids }
            func application(for pid: pid_t) -> ForegroundAXApplication? {
                count()
                return ForegroundAXApplication(pid: pid, name: "app\(pid)", bundleIdentifier: "test.app\(pid)", instanceStartedAt: nil)
            }
            func startObserving(onChange: @escaping () -> Void, onActivate: @escaping (pid_t) -> Void) { self.onChange = onChange }
            func launch(_ pid: pid_t) { lock.lock(); pids.append(pid); lock.unlock(); onChange?() }
        }
        func run(_ source: Source, _ catalogue: RunningApplicationCatalog, settle: () -> Void) -> TimeInterval {
            var total: TimeInterval = 0
            for pid in 1...20 {
                source.launch(pid_t(pid))
                let front = ForegroundAXApplication(pid: 99, name: "front", bundleIdentifier: "test.front", instanceStartedAt: nil)
                total += seconds { XCTAssertNotNil(catalogue.snapshot(frontmost: front)[99], "the frontmost application is always there") }
                settle()
                XCTAssertNotNil(catalogue.snapshot(frontmost: front)[pid_t(pid)])
            }
            return total
        }
        let old = Source(), new = Source(), queue = DispatchQueue(label: "r6.catalogue")
        let before = run(old, RunningApplicationCatalog(source: old)) {}
        let after = run(new, RunningApplicationCatalog(source: new, worker: { queue.async(execute: $0) })) { queue.sync {} }
        XCTAssertGreaterThan(old.mainCalls, 20)
        XCTAssertEqual(new.mainCalls, 0)
        XCTAssertLessThan(after, before / 4)
        report("applications ouvertes, 20 ouvertures", (old.mainCalls, before), (new.mainCalls, after))
    }

    // MARK: Pause and exclusions

    func testAPauseIsSeenAtOnce() throws {
        let root = try root()
        XCTAssertFalse(GoalongGlobalPause.known(in: root).blocksActivity)
        try GoalongGlobalPause.setPaused(true, in: root)
        XCTAssertTrue(GoalongGlobalPause.known(in: root).blocksActivity, "no delay after a pause made in Goalong")
        try GoalongGlobalPause.setPaused(false, in: root)
        let open = GoalongGlobalPause.known(in: root)
        XCTAssertFalse(open.blocksActivity)

        // Written by another process: the capture worker's live check refuses, then the main thread knows too.
        var other = open; other.paused = true; other.revision = "other"
        try JSONEncoder().encode(other).write(to: GoalongGlobalPause.file(in: root))
        XCTAssertThrowsError(try GoalongGlobalPause.revalidate(open.revision, in: root))
        XCTAssertTrue(GoalongGlobalPause.known(in: root).blocksActivity)
        try GoalongGlobalPause.setPaused(false, in: root)
        XCTAssertFalse(GoalongGlobalPause.known(in: root).blocksActivity)
        // Damaged: closed.
        try Data("{".utf8).write(to: GoalongGlobalPause.file(in: root))
        XCTAssertTrue(GoalongGlobalPause.load(in: root).blocksActivity)
        XCTAssertTrue(GoalongGlobalPause.known(in: root).blocksActivity)
    }

    func testAnExclusionIsSeenAtOnce() throws {
        let root = try root()
        XCTAssertFalse(GoalongPrivacyPolicyCache.known(in: root).hasExclusions)
        var policy = GoalongPrivacyPolicy(); policy.applications = ["test.private": "Private"]
        try policy.save(in: root)
        XCTAssertEqual(GoalongPrivacyPolicyCache.known(in: root), GoalongPrivacyPolicyCache.read(in: root))
        XCTAssertTrue(GoalongPrivacyPolicyCache.known(in: root).excludes(appID: "test.private"))
        try Data("{".utf8).write(to: GoalongPrivacyPolicy.file(in: root))
        XCTAssertTrue(GoalongPrivacyPolicyCache.read(in: root).blocked)
        XCTAssertTrue(GoalongPrivacyPolicyCache.known(in: root).blocked)
    }

    // MARK: Blocking

    private func document() -> BlockingDocument {
        BlockingDocument(lists: (0..<12).map { list in
            BlockList(name: "Liste \(list)", sites: (0..<80).map { .init(pattern: "site\($0)-\(list).example") })
        })
    }

    func testARefreshReadsTheBlockingFileOnlyWhenItChanged() throws {
        let store = BlockingStore(directory: try root().appendingPathComponent("Blocking", isDirectory: true))
        let value = document(), file = store.directory.appendingPathComponent("blocking.json")
        try store.save(value)
        let start = store.fileReads
        let before = try seconds { for _ in 0..<100 { _ = try store.load() } }
        let old = store.fileReads - start
        let after = try seconds { for _ in 0..<100 { try store.verify() } }
        let new = store.fileReads - start - old
        XCTAssertEqual(old, 100); XCTAssertEqual(new, 0)
        XCTAssertEqual(try store.load().lists.count, 12)
        report("fichier des règles, 100 rafraîchissements", (old, before), (new, after))

        // Written by Goalong: known without a read.
        try store.save(value)
        let reads = store.fileReads
        try store.verify()
        XCTAssertEqual(store.fileReads, reads)

        // Same size, same inode, dates put back: still seen.
        let bytes = try Data(contentsOf: file)
        let dates = try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date
        let handle = try FileHandle(forWritingTo: file)
        try handle.write(contentsOf: Data(repeating: 0x20, count: bytes.count)); try handle.close()
        try FileManager.default.setAttributes([.modificationDate: try XCTUnwrap(dates)], ofItemAtPath: file.path)
        XCTAssertThrowsError(try store.verify())
        XCTAssertThrowsError(try store.verify(), "a damaged file is never remembered as good")
        // Rights opened to others, or the folder's: refused as in `load`.
        try store.replaceDamaged(with: value)
        try store.verify()
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        XCTAssertThrowsError(try store.verify())
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        try store.verify()
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: store.directory.path)
        XCTAssertThrowsError(try store.verify())
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: store.directory.path)
    }

    @MainActor func testABlockStartsAtOnceAndADamagedFileIsPutBackAtTheNextRefresh() throws {
        let store = BlockingStore(directory: try root().appendingPathComponent("Blocking", isDirectory: true))
        try store.save(document())
        let controller = BlockingController(store: store, runsTimers: false); defer { controller.shutdown() }
        controller.refresh()
        let list = try XCTUnwrap(controller.lists.first)
        XCTAssertTrue(controller.activeBlocks.isEmpty)
        XCTAssertTrue(controller.start(listIDs: [list.id], until: controller.now.addingTimeInterval(3_600), lock: .free))
        XCTAssertFalse(controller.activeBlocks.isEmpty, "active in the same turn")
        XCTAssertEqual(try store.load().sessions.count, 1, "and on the disk")

        // Emptied under a running block: the next refresh puts the running state back.
        try JSONEncoder().encode(BlockingDocument()).dropLast().write(to: store.directory.appendingPathComponent("blocking.json"))
        controller.refresh()
        XCTAssertEqual(try store.load().sessions.count, 1)
        XCTAssertFalse(controller.activeBlocks.isEmpty)
    }

    // MARK: Accueil

    @MainActor func testTodayIsShownBeforeTheWeek() async throws {
        let now = Date(timeIntervalSince1970: 1_798_800_000)
        let model = GoalongAnalyticsModel(reader: GoalongAnalyticsReader(root: try root(), now: { now }))
        model.readsTodayFirst = true
        var order: [String] = [], subscriptions = Set<AnyCancellable>()
        model.$firstDay.compactMap { $0 }.sink { order.append("jour \($0.current.days.count)") }.store(in: &subscriptions)
        model.$payload.compactMap { $0 }.first().sink { order.append("semaine \($0.current.days.count)") }.store(in: &subscriptions)
        await model.load(day: now, count: 7)
        XCTAssertEqual(order, ["jour 1", "semaine 7"])
        XCTAssertNil(model.firstDay, "gone once the week is there")
        // Already on screen: the week is read again alone.
        await model.load(day: now, count: 7)
        XCTAssertEqual(order.count, 2)
    }
}
#endif
