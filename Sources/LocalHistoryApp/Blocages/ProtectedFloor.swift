#if os(macOS)
import Foundation
import LocalAuthentication
import LocalHistoryCore
import Security

/// T-059 lot 2: a copy of the protected rules kept outside their files, in the login keychain. Each engine writes it
/// after a save; at launch, a file that lost or weakened a protected rule (edited, replaced or deleted while Goalong was
/// closed or stopped) gets that rule back from this copy. Weakening goes through the stop in the app, never through
/// the files. Limit: the member can still delete the keychain item too; without a copy the files are taken as they are.
/// T-059 lot 3 (F5): `read` returns nil only for an absent item and throws when the store cannot answer (keychain
/// locked, access refused); `write` says whether the copy was really written.
protocol ProtectedFloorBacking: AnyObject {
    func read(_ key: String) throws -> Data?
    @discardableResult func write(_ key: String, _ data: Data?) -> Bool
}

struct ProtectedFloorUnavailable: Error {}

/// Tests and previews: nothing leaves the process. `failsReads` / `failsWrites` stand for an unavailable keychain.
final class MemoryFloorBacking: ProtectedFloorBacking {
    var items: [String: Data] = [:]
    var failsReads = false, failsWrites = false
    func read(_ key: String) throws -> Data? {
        if failsReads { throw ProtectedFloorUnavailable() }
        return items[key]
    }
    func write(_ key: String, _ data: Data?) -> Bool {
        if failsWrites { return false }
        items[key] = data; return true
    }
}

/// Generic password items of this bundle. Never any keychain UI; an unchanged copy is not written again.
final class KeychainFloorBacking: ProtectedFloorBacking {
    let service: String
    private let lock = NSLock()
    private var written: [String: Data?] = [:]

    init(service: String) { self.service = service }

    private func query(_ key: String) -> [String: Any] {
        let context = LAContext(); context.interactionNotAllowed = true
        return [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                kSecAttrAccount as String: key, kSecUseAuthenticationContext as String: context]
    }

    func read(_ key: String) throws -> Data? {
        var request = query(key)
        request[kSecReturnData as String] = true; request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw ProtectedFloorUnavailable() }
        return data
    }

    func write(_ key: String, _ data: Data?) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if let known = written[key], known == data { return true }
        let ok: Bool
        if let data {
            let update = SecItemUpdate(query(key) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
            if update == errSecItemNotFound {
                var add = query(key)
                add[kSecValueData as String] = data
                add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
                ok = SecItemAdd(add as CFDictionary, nil) == errSecSuccess
            } else { ok = update == errSecSuccess }
        } else {
            let status = SecItemDelete(query(key) as CFDictionary)
            ok = status == errSecSuccess || status == errSecItemNotFound
        }
        if ok { written[key] = .some(data) }
        return ok
    }
}

struct ProtectedFloor {
    static let blockingKey = "blocking", redScreenKey = "red-screen", jevKey = "jev"
    let backing: ProtectedFloorBacking
    /// The copy this run last read or wrote, per key: `.some(nil)` = known absent; no entry = not known.
    private let memo = Memo()
    private final class Memo { let lock = NSLock(); var known: [String: Data?] = [:]; var clockFailed = false }
    /// Serial, so a clock written late never lands after a newer copy: every other save waits for it first.
    private static let clockQueue = DispatchQueue(label: "ai.goalong.protected-floor.clock", qos: .utility)

    init(backing: ProtectedFloorBacking) { self.backing = backing }

    /// What the copy holds: absent, a value, or unavailable (the keychain did not answer, or the copy is unreadable).
    enum Copy<T> {
        case absent, value(T), unavailable
        var value: T? { if case .value(let v) = self { return v }; return nil }
    }

    /// The app's copy, per bundle (Goalong Dev keeps its own). Nil under tests: they inject a memory backing.
    static let standard: ProtectedFloor? = {
        guard NSClassFromString("XCTestCase") == nil else { return nil }
        let bundle = Bundle.main.bundleIdentifier ?? "ai.goalong.localhistory"
        return ProtectedFloor(backing: KeychainFloorBacking(service: "\(bundle).protected-floor"))
    }()

    static func memory() -> ProtectedFloor { ProtectedFloor(backing: MemoryFloorBacking()) }

    /// Reads the copy now. An absence and a failure are told apart (F5): a failure never passes for « nothing protected ».
    func read<T: Decodable>(_ type: T.Type, key: String) -> Copy<T> {
        let data: Data?
        do { data = try backing.read(key) } catch { return .unavailable }
        remember(key, data)
        guard let data else { return .absent }
        guard let value = try? JSONDecoder().decode(T.self, from: data) else { return .unavailable }
        return .value(value)
    }

    func load<T: Decodable>(_ type: T.Type, key: String) -> T? { read(type, key: key).value }

    /// The copy in place, as this run last saw it; read again when not known yet.
    func known<T: Decodable>(_ type: T.Type, key: String) -> Copy<T> {
        memo.lock.lock(); let entry = memo.known[key]; memo.lock.unlock()
        guard let entry else { return read(type, key: key) }
        guard let data = entry else { return .absent }
        return (try? JSONDecoder().decode(T.self, from: data)).map { .value($0) } ?? .unavailable
    }

    /// Nil removes the copy (nothing protected any more). False = the copy was not written (F5): the caller decides
    /// whether its file may still go ahead (`known` gives the copy still in place).
    @discardableResult func save<T: Encodable>(_ value: T?, key: String) -> Bool {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let data = value.flatMap { try? encoder.encode($0) }
        guard backing.write(key, data) else { return false }
        remember(key, data); return true
    }

    private func remember(_ key: String, _ data: Data?) {
        memo.lock.lock(); memo.known[key] = .some(data); memo.lock.unlock()
    }

    /// Every save moves the clock sample, so the keychain (50 to 225 ms on the main thread) was written every 15 to 60 s
    /// with the same rules. When nothing but the clock changed, the same write leaves the main thread. True = queued.
    /// Anything else, or a failure of the last queued write, goes through `save`, which answers now.
    func savesClockInBackground(_ value: BlockingFloor?) -> Bool {
        guard backing is KeychainFloorBacking else { return false }
        if let value, !clockWriteFailed(set: nil), case .value(let kept) = known(BlockingFloor.self, key: Self.blockingKey),
           value.onlyMovesClock(of: kept) {
            Self.clockQueue.async { _ = clockWriteFailed(set: !save(value, key: Self.blockingKey)) }
            return true
        }
        Self.clockQueue.sync { _ = clockWriteFailed(set: false) }
        return false
    }

    @discardableResult private func clockWriteFailed(set value: Bool?) -> Bool {
        memo.lock.lock(); defer { memo.lock.unlock() }
        if let value { memo.clockFailed = value }
        return memo.clockFailed
    }

    nonisolated static var restoredText: String { tu("Des règles protégées avaient été retirées ou affaiblies hors de Goalong : elles sont rétablies. Pour les affaiblir, passez par leur arrêt dans Goalong.") }
    static let unavailableText = "La copie protégée des règles (trousseau) est indisponible : Goalong n’a pas pu vérifier que les règles protégées sont intactes."
    nonisolated static var unsavedText: String { tu("Le trousseau est indisponible : ce changement n’est pas enregistré, sinon la règle protégée reviendrait au prochain lancement. Réessayez une fois la session déverrouillée.") }
    static let staleText = "La copie protégée des règles (trousseau) n’a pas pu être mise à jour : un changement fait maintenant pourrait être annulé au prochain lancement."
}

/// The protected part of the blocking document: lists with a protected range or a program lock, protected sessions,
/// the freeze, the password, the pause budgets used and the skipped program windows. Pure.
struct BlockingFloor: Codable, Equatable {
    var lists: [BlockList] = []
    var sessions: [BlockSession] = []
    var freeze: BlockFreeze?
    var password: BlockPasswordLock?
    /// T-060 L2: the password profiles, put back like the global password. Nil in a copy of an older build.
    var passwordProfiles: [BlockPasswordProfile]?
    var pauses: [UUID: PauseUsage]?
    var programSkips: [UUID: Date]?
    /// T-deblocage D1b: the protected rules « tant que », and the counters of the passes. Nil in a copy of an older build.
    var untilRules: [BlockUntilRule]?
    var passUses: [UUID: BlockPassUse]?
    /// D2: what the protected rules hold as done. A mark that is not here was not written by Goalong.
    var untilMarks: [BlockUntilMark]?
    /// T-057 L4 (blocage-04): the document's trusted-clock sample at this save. With both files lost, the load still
    /// measures « now » in the frame the ends were written in. Nil in a copy of an older build.
    var clock: BlockingClockState?

    var isEmpty: Bool { lists.isEmpty && sessions.isEmpty && freeze == nil && password == nil && (passwordProfiles ?? []).isEmpty && (untilRules ?? []).isEmpty }

    /// The same protected rules as `kept`: only the trusted-clock sample may differ.
    func onlyMovesClock(of kept: BlockingFloor) -> Bool {
        guard clock != nil, kept.clock != nil else { return false }
        var mine = self, other = kept
        mine.clock = nil; other.clock = nil
        return mine == other
    }

    static func isProtected(_ list: BlockList, now: Date) -> Bool {
        list.program.ranges.contains { $0.effectiveLock != .free } || (list.program.lockedUntil ?? .distantPast) > now
    }

    static func of(_ document: BlockingDocument, now: Date) -> BlockingFloor? {
        var floor = BlockingFloor()
        floor.sessions = document.sessions.filter { $0.lock != .free && $0.end > now }
        // F2 (lot 3): the lists a protected session blocks are kept too, whatever their own program.
        let until = (document.untilRules ?? []).compactMap(\.rule).filter { $0.lock != .free }
        floor.untilRules = until.isEmpty ? nil : until
        let used = Set(floor.sessions.flatMap(\.listIDs) + until.flatMap(\.listIDs))
        floor.lists = document.lists.filter { isProtected($0, now: now) || used.contains($0.id) }
        floor.freeze = document.freeze.flatMap { $0.end > now ? $0 : nil }
        floor.password = document.passwordLock
        floor.passwordProfiles = document.passwordProfiles.flatMap { $0.isEmpty ? nil : $0 }
        guard !floor.isEmpty else { return nil }
        floor.pauses = document.pauses
        floor.programSkips = document.programSkips
        floor.passUses = document.passUses
        if !until.isEmpty { floor.untilMarks = (document.untilMarks ?? []).filter { mark in until.contains { $0.id == mark.rule } } }
        floor.clock = document.clock
        return floor
    }

    /// `document` with every protected item of `floor` it lost or weakened put back. Hardening kept. Count = items restored.
    static func restore(_ document: BlockingDocument, floor: BlockingFloor, now: Date) -> (document: BlockingDocument, restored: Int) {
        var next = document, count = 0
        // T-057 L4 (blocage-04): a file without a clock sample (lost, reset) takes the copy's, so the ends put back
        // stay in the trusted frame they were written in.
        if next.clock == nil { next.clock = floor.clock }
        let used = Set(floor.sessions.filter { $0.end > now }.flatMap(\.listIDs) + (floor.untilRules ?? []).flatMap(\.listIDs))
        for old in floor.lists where isProtected(old, now: now) || used.contains(old.id) {
            guard let index = next.lists.firstIndex(where: { $0.id == old.id }) else { next.lists.append(old); count += 1; continue }
            let new = next.lists[index]
            let lockLost = (old.program.lockedUntil ?? .distantPast) > max(now, new.program.lockedUntil ?? .distantPast)
            // F2: the content is compared for every kept list, not only for one with a protected range of its own.
            if lockLost || BlockingController.contentWeakening(old, new, prefix: "") != nil
                || BlockingController.protectedWeakening(old, new, effectiveLock: { $0 }) != nil {
                next.lists[index] = old; count += 1
            }
        }
        for old in floor.sessions where old.end > now {
            guard let index = next.sessions.firstIndex(where: { $0.id == old.id }) else { next.sessions.append(old); count += 1; continue }
            let new = next.sessions[index]
            // F2: a later start shortens the block as much as an earlier end; a looser pause too.
            let pauseLoosened = old.pause != new.pause && PauseEngine.weakening(old.pause, new.pause) != nil
            let passwordChanged = old.lock == .password && new.lock == .password && new.passwordProfileID != old.passwordProfileID
            if new.lock.strength < old.lock.strength || new.end < old.end || new.start > old.start || pauseLoosened
                || !Set(old.listIDs).isSubset(of: new.listIDs) || passwordChanged {
                next.sessions[index] = old; count += 1
            }
        }
        for old in floor.untilRules ?? [] {
            guard let index = next.untilRules?.firstIndex(where: { $0.rule?.id == old.id }) else {
                next.untilRules = (next.untilRules ?? []) + [.rule(old)]; count += 1; continue
            }
            // A later `since` would free the window in progress, as a weaker setting would.
            if let new = next.untilRules?[index].rule, BlockUntilRule.weakening(old, new) != nil
                || (new.since ?? .distantPast) > (old.since ?? .distantPast).addingTimeInterval(1) {
                next.untilRules?[index] = .rule(old); count += 1
            }
        }
        // Nil: a copy of a build before D1b, or no pass ever taken.
        if let uses = floor.passUses, next.passUses != uses { next.passUses = uses; count += 1 }
        // Nil: a copy of a build before D2.
        if let marks = floor.untilMarks, let written = next.untilMarks {
            let held = Set((floor.untilRules ?? []).map(\.id)), kept = written.filter { !held.contains($0.rule) || marks.contains($0) }
            if kept.count < written.count { next.untilMarks = kept.isEmpty ? nil : kept; count += 1 }
        }
        if let freeze = floor.freeze, freeze.end > now, (next.freeze?.end ?? .distantPast) < freeze.end {
            next.freeze = freeze; count += 1
        }
        if let password = floor.password, let restored = restoredPassword(next.passwordLock, copy: password) {
            next.passwordLock = restored; count += 1
        }
        // T-060 L2: each profile of the copy comes back with its password, its tries and its wait.
        for old in floor.passwordProfiles ?? [] {
            guard let index = next.passwordProfiles?.firstIndex(where: { $0.id == old.id }) else {
                next.passwordProfiles = (next.passwordProfiles ?? []) + [old]; count += 1; continue
            }
            if let password = old.lock, let restored = restoredPassword(next.passwordProfiles?[index].lock, copy: password) {
                next.passwordProfiles?[index].lock = restored; count += 1
            }
        }
        // Pauses used and skipped windows only change through the app's saves: a difference was written outside it.
        if !floor.lists.isEmpty || !floor.sessions.isEmpty || !(floor.untilRules ?? []).isEmpty {
            if next.pauses != floor.pauses { next.pauses = floor.pauses; count += 1 }
            if next.programSkips != floor.programSkips { next.programSkips = floor.programSkips; count += 1 }
        }
        return (next, count)
    }

    /// A password the file lost or changed comes back from the copy. Nil = nothing to restore.
    private static func restoredPassword(_ current: BlockPasswordLock?, copy password: BlockPasswordLock) -> BlockPasswordLock? {
        guard var kept = current, kept.hash == password.hash, kept.salt == password.salt, kept.iterations == password.iterations else {
            return password
        }
        // T-063: the tries and their wait only change through the app's saves. A file with fewer wrong tries or
        // an earlier wait (edited while Goalong was closed) gets the copy's: no more tries by editing the file.
        let attempts = max(kept.failedAttempts, password.failedAttempts)
        let wait = [kept.retryAfter, password.retryAfter].compactMap { $0 }.max()
        guard attempts != kept.failedAttempts || wait != kept.retryAfter else { return nil }
        kept.failedAttempts = attempts; kept.retryAfter = wait
        return kept
    }
}
#endif
