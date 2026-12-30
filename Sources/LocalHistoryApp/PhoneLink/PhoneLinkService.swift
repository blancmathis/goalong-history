#if os(macOS)
import Foundation
import LocalHistoryCore
import LocalHistoryQueryCLI

/// T-c1: answers the phone's requests (contract `.orchestrateur/T-c1-liaison-contrat.md`). No network here: the server
/// hands it parsed requests, tests call it directly. Pairing, tokens and devices live here; data comes from the running
/// controllers, read the same way as the pages and the CLI.
@MainActor final class PhoneLinkService {
    static let linkVersion = 1

    struct Environment {
        /// Wall time: pairing expiry, `lastSeen`, `now`. Blocking dates come from the controller's own clock.
        var wallClock: () -> Date = Date.init // wall: shown times and the code's 10 min, never a block
        var timeZone: () -> TimeZone = { TimeZone.autoupdatingCurrent }
        var macName: () -> String = { PhoneLinkService.defaultMacName }
        var goalongVersion: String = ProductIdentity.shortVersion ?? "dev"
        var blocking: @MainActor () -> BlockingController? = { BlockingRuntime.shared.controller }
        /// Where `device-usage/<appareil>/<jour>.json` lives (same folder as `goalong device-usage import`).
        var usageRoot: URL = AppPaths.applicationSupportDirectory
        /// Writes one upload (tests watch the thread, or make it fail). Called off the main thread.
        var storeUsage: @Sendable (GoalongDeviceUsageImport, URL) throws -> Void = { try GoalongDeviceUsageStore.save($0, root: $1) }
        /// The day's plan (`goalong plan show`), nil when Concentration is off.
        var plan: @MainActor (String) throws -> FocusPlan? = { day in
            guard GoalongModuleStore.shared.isEnabled(.concentration), let controller = ConcentrationRuntime.shared.controller else { return nil }
            return try controller.plan(on: day)
        }
        // v2 (T-mobile D1).
        var goals: @MainActor () -> GoalsCenter = { GoalsCenter.current }
        var now = PhoneLinkNowSources()
        var habits: @MainActor () -> HabitsCenter = { HabitsCenter.current }
        /// The rules of the page « Blocage », at this hour of the wall clock.
        var rules: @MainActor (BlockingController?, Date) -> [BlockRule] = { blocking, now in
            let surveillance = JevSurveillanceStore.shared
            return BlockRules.current(blocking: blocking, braise: BraiseRuntime.shared.controller,
                                      jev: surveillance.error == nil ? surveillance.document.ranges : [], now: now)
        }
        var settings = PhoneLinkSettingsSources()
        /// « Sur plusieurs jours ».
        var rounds: @MainActor () -> RoundsCenter = { RoundsCenter.current }
        /// The measures of the habits, asked for by whichever page looks first.
        let habitsAsk = PhoneLinkHabitsAsk()
        /// The runs received from the phone.
        var runs: @MainActor () -> PhoneRuns = { PhoneRuns.current }
        /// What a phone can take back for ten minutes.
        let undos = PhoneLinkUndos()
        var measures = PhoneLinkMeasureSources()
        var pages: @MainActor (Environment) -> [any PhoneLinkV2Page] = PhoneLinkV2.standardPages
    }

    private(set) var state: PhoneLinkState
    private(set) var pairing: PhoneLinkPairingCode?
    /// Any change the page shows: a device linked, removed or seen, the code used or cancelled.
    var onChange: (() -> Void)?
    var environment: Environment
    private let store: PhoneLinkStore?
    /// `lastSeen` is written at most once a minute per device (kept in memory meanwhile).
    private var lastSavedSeen: [String: Date] = [:]
    /// True while a « Retirer » is not on disk (disk full, folder not writable): the device is already refused, but
    /// a new Goalong process would read it back. Any later successful write clears it.
    private(set) var unsavedRemoval = false
    /// Review T-c1 D, 11: wrong passwords sent by one linked device, beside the password's own counter (shared with
    /// the Mac). A lost phone, or its app in a loop, gets 5 tries a day, then waits: it cannot keep the Mac's own
    /// password entry waiting for ever. In memory; linking the phone again (on the Mac) clears it.
    static let maximumWrongPasswordsPerDevice = 5
    static let wrongPasswordWindow: TimeInterval = 24 * 3600
    /// Upload days accepted around today (the phone's zone may be a day ahead of the Mac's).
    static let usageDaysBack = 62
    static let usageDaysAhead = 1
    private var wrongPasswords: [String: [Date]] = [:]
    /// The last wait the password check answered: the same wait again is not a new try.
    private var lastPasswordWait: Date?
    private let usageWriter = PhoneLinkUsageWriter()
    /// T-c1 M: list changes asked from a phone and accepted on the Mac.
    let changes = PhoneLinkChangeRequests()
    /// The routes `/v2/`, made at their first use.
    private(set) lazy var v2 = PhoneLinkV2(environment: environment, journal: store?.directory.appendingPathComponent("actions.json"))

    init(environment: Environment = Environment(), store: PhoneLinkStore? = .standard) {
        self.environment = environment
        self.store = store
        state = store?.load(now: environment.wallClock()) ?? .fresh()
        changes.onChange = { [weak self] in self?.onChange?() }
    }

    nonisolated static var defaultMacName: String {
        let name = Host.current().localizedName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? "Mac" : String(name.prefix(100))
    }

    var devices: [PhoneLinkDevice] { state.devices }

    // MARK: Pairing (Mac side)

    /// « Relier un téléphone »: a new single-use code for 10 min. Replaces any code still shown.
    /// `sharing`: what the screen of this code says will leave (v2). Nil: the phone gets nothing of the v2 before a click.
    @discardableResult
    func startPairing(sharing: PhoneLinkSharing? = nil) -> PhoneLinkPairingCode? {
        guard let code = PhoneLinkSecrets.newCode() else { return nil }
        pairing = PhoneLinkPairingCode(code: code, expires: environment.wallClock().addingTimeInterval(PhoneLinkPairingCode.lifetime), sharing: sharing)
        onChange?()
        return pairing
    }

    func cancelPairing() {
        guard pairing != nil else { return }
        pairing = nil
        onChange?()
    }

    /// The code still valid now, or nil (none, expired).
    var currentPairing: PhoneLinkPairingCode? {
        guard let pairing, pairing.expires > environment.wallClock() else { return nil }
        return pairing
    }

    enum RemoveOutcome: Equatable { case removed, notFound, notSaved }

    /// « Retirer »: its token stops working at once (401), whatever the disk says. `notSaved`: the file still names
    /// the device (see `unsavedRemoval`); the caller tells the member and tries again (`retrySave`).
    @discardableResult
    func removeDevice(_ id: String) -> RemoveOutcome {
        guard state.devices.contains(where: { $0.id == id }) else { return .notFound }
        state.devices.removeAll { $0.id == id }
        lastSavedSeen[id] = nil
        wrongPasswords[id] = nil
        changes.forget(deviceID: id)
        v2.actions.forget(deviceID: id)
        let saved = save(state)
        if !saved { unsavedRemoval = true }
        onChange?()
        return saved ? .removed : .notSaved
    }

    /// « Autoriser l’app complète », its switches, or nil to stop sharing (v2). Effective at once. False: not on disk; more
    /// rights are then not given, fewer rights hold anyway and are written again later (`retrySave`).
    @discardableResult
    func setSharing(_ sharing: PhoneLinkSharing?, for id: String) -> Bool {
        guard let index = state.devices.firstIndex(where: { $0.id == id }), sharing == nil || state.devices[index].speaksV2 else { return false }
        let old = state.devices[index].sharing
        var next = state
        next.devices[index].sharing = sharing
        let saved = save(next)
        if !saved {
            // Only what both allow.
            next.devices[index].sharing = old.flatMap { old in
                sharing.map { PhoneLinkSharing(allowedAt: old.allowedAt, journal: old.journal && $0.journal,
                                               checkins: old.checkins && $0.checkins, health: old.health && $0.health) }
            }
            if next != state { unsavedRemoval = true }
        }
        state = next
        onChange?()
        return saved
    }

    /// Writes again a removal that did not reach the disk. True when nothing is left to write.
    @discardableResult
    func retrySave() -> Bool {
        guard unsavedRemoval else { return true }
        guard save(state) else { return false }
        onChange?()
        return true
    }

    /// The pairing link the QR code holds.
    /// T-c1 P: `fingerprint` (Wi-Fi listener) adds `tls=<SHA-256 of the certificate>`, the pin the phone keeps.
    func pairingURL(host: String, port: UInt16, fingerprint: String? = nil) -> String? {
        guard let pairing = currentPairing else { return nil }
        var components = URLComponents()
        components.scheme = "goalong-link"; components.host = "pair"
        components.queryItems = [
            .init(name: "v", value: "\(Self.linkVersion)"), .init(name: "host", value: host), .init(name: "port", value: "\(port)"),
            .init(name: "code", value: pairing.code), .init(name: "mac", value: environment.macName()),
        ]
        if let fingerprint { components.queryItems?.append(.init(name: "tls", value: fingerprint)) }
        return components.string
    }

    #if DEBUG
    /// Gallery only: a fixed code and fixed devices, so the picture is the same at every run.
    func showForGallery(code: String, expires: Date, devices: [PhoneLinkDevice]) {
        pairing = PhoneLinkPairingCode(code: code, expires: expires)
        state.devices = devices
    }
    #endif

    // MARK: Requests

    func handle(_ request: PhoneLinkRequest) async -> PhoneLinkResponse {
        // Waited too long for the main thread: nothing is done (no pause applied behind the phone's back, no try
        // counted) and the phone reads `timedOut`. The server may have said so already (`fate`).
        if let deadline = request.deadline, ContinuousClock.now >= deadline {
            _ = request.fate?.expire()
            return .timedOut
        }
        if let fate = request.fate, !fate.begin() { return .timedOut }
        // The web page and its files: no data in them, no token asked.
        if let file = PhoneLinkWeb.response(request) { return file }
        switch (request.method, request.path) {
        case ("POST", "/v1/pair"): return pair(request)
        case (_, "/v1/pair"): return .error(.notFound, "Route inconnue.")
        default: break
        }
        guard let device = authenticate(request) else {
            return .error(.unauthorized, "Téléphone non relié, ou retiré sur le Mac : reliez-le de nouveau.")
        }
        if request.path.hasPrefix("/v2/") {
            return await v2.answer(request, device: device) { [weak self] in
                self?.state.devices.first { $0.id == device.id && $0.tokenHash == device.tokenHash }
            }
        }
        switch (request.method, request.path) {
        case ("GET", "/v1/status"): return status(device)
        case ("GET", "/v1/today"): return today(request)
        case ("GET", "/v1/block-lists"): return blockLists()
        case ("POST", "/v1/device-usage"): return await deviceUsage(request, device: device)
        case ("POST", "/v1/requests"): return await release(request, device: device)
        case ("GET", "/v1/plan"): return plan(request)
        case ("GET", "/v1/passwords"): return passwords(device)
        case ("POST", "/v1/unpair"): return unpair(device)
        default:
            // A change request by its id: read it, or cancel it.
            if let route = PhoneLinkChangeRequests.route(request.path) {
                if request.method == "GET", !route.cancel { return changes.status(route.id, device: device) }
                if request.method == "POST", route.cancel { return changes.cancel(route.id, device: device) }
            }
            return .error(.notFound, "Route inconnue.")
        }
    }

    private func pair(_ request: PhoneLinkRequest) -> PhoneLinkResponse {
        guard let body = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any] else {
            return .error(.badRequest, "JSON attendu.")
        }
        guard var pairing = currentPairing else {
            self.pairing = nil
            return .error(.notPaired, "Aucun code en cours : sur le Mac, ouvrez Téléphone › Relier un téléphone.")
        }
        guard let typed = body["code"] as? String, let code = PhoneLinkSecrets.normalizedCode(typed),
              PhoneLinkSecrets.constantTimeEqual(code, pairing.code) else {
            pairing.failures += 1
            if pairing.failures >= PhoneLinkPairingCode.maximumFailures {
                self.pairing = nil
                onChange?()
                return .error(.notPaired, "Code faux 5 fois : ce code est annulé. Créez-en un nouveau sur le Mac.")
            }
            self.pairing = pairing
            return .error(.notPaired, "Code faux.", extra: ["remainingAttempts": PhoneLinkPairingCode.maximumFailures - pairing.failures])
        }
        guard let rawID = body["deviceId"] as? String, let uuid = UUID(uuidString: rawID) else {
            return .error(.badRequest, "deviceId (uuid) manquant ou invalide.")
        }
        guard let platform = body["platform"] as? String, PhoneLinkDevice.platforms.contains(platform) else {
            return .error(.badRequest, "platform doit valoir android, ios ou web.")
        }
        let name = Self.cleanText(body["deviceName"] as? String, maximum: 100) ?? Self.defaultName(platform)
        let appVersion = Self.cleanText(body["appVersion"] as? String, maximum: 40)
        let id = uuid.uuidString.lowercased()
        guard state.devices.contains(where: { $0.id == id }) || state.devices.count < PhoneLinkState.maximumDevices else {
            return .error(.badRequest, "Déjà \(PhoneLinkState.maximumDevices) appareils reliés : retirez-en un sur le Mac.")
        }
        guard let token = PhoneLinkSecrets.newToken() else { return .error(.disabled, "Le Mac n’a pas pu créer de jeton. Réessayez.") }
        let now = environment.wallClock()
        let device = PhoneLinkDevice(id: id, name: name, platform: platform, appVersion: appVersion,
                                     tokenHash: PhoneLinkSecrets.tokenHash(token), pairedAt: now, lastSeen: now,
                                     sharing: platform == "web" ? nil : pairing.sharing)
        var next = state
        next.devices.removeAll { $0.id == id }   // the same phone linked again: its old token stops working
        next.devices.append(device)
        // Single use: the code is gone whatever happens next.
        self.pairing = nil
        guard save(next) else {
            onChange?()
            return .error(.disabled, "Le Mac n’a pas pu enregistrer l’appareil. Créez un nouveau code.")
        }
        state = next
        lastSavedSeen[id] = now
        wrongPasswords[id] = nil
        onChange?()
        return .json(["deviceToken": token, "macId": state.macId, "macName": environment.macName(),
                      "goalongVersion": environment.goalongVersion, "linkVersion": Self.linkVersion]
            .merging(v2.versions(platform: platform)) { old, _ in old })
    }

    /// « Retirer la liaison » on the phone: the device removes itself, and only itself. Same effect as « Retirer » on
    /// the Mac: its token stops working at once, whatever the disk says (`unsavedRemoval`).
    private func unpair(_ device: PhoneLinkDevice) -> PhoneLinkResponse {
        removeDevice(device.id)
        return .json(["status": "removed"])
    }

    /// The device whose token this is (constant-time on the hash), and its `lastSeen` moved to now.
    private func authenticate(_ request: PhoneLinkRequest) -> PhoneLinkDevice? {
        guard let token = request.bearerToken, token.count <= 128 else { return nil }
        let hash = PhoneLinkSecrets.tokenHash(token)
        var found: Int?
        for (index, device) in state.devices.enumerated() where PhoneLinkSecrets.constantTimeEqual(device.tokenHash, hash) { found = index }
        guard let index = found else { return nil }
        let now = environment.wallClock()
        state.devices[index].lastSeen = now
        let id = state.devices[index].id
        if lastSavedSeen[id].map({ now.throttleElapsed(since: $0) >= 60 }) ?? true {
            lastSavedSeen[id] = now
            persist()
            onChange?()
        }
        return state.devices[index]
    }

    // MARK: Routes

    private func status(_ device: PhoneLinkDevice) -> PhoneLinkResponse {
        let zone = environment.timeZone()
        return .json([
            "macName": environment.macName(), "goalongVersion": environment.goalongVersion, "linkVersion": Self.linkVersion,
            "now": iso(environment.wallClock()), "timeZone": zone.identifier,
            "device": ["id": device.id, "name": device.name, "lastSeen": device.lastSeen.map(iso) ?? NSNull()] as [String: Any],
        ].merging(v2.versions(platform: device.platform)) { old, _ in old })
    }

    private func today(_ request: PhoneLinkRequest) -> PhoneLinkResponse {
        let blocking = environment.blocking()
        blocking?.refresh(enforceLast: false)
        let todayKey = blocking?.todayUsage().day ?? GoalongDeviceUsageFile.dayString(environment.wallClock(), calendar: calendar)
        guard let day = Self.day(request.query["day"], today: todayKey) else {
            return .error(.badRequest, "day doit être une date AAAA-MM-JJ.")
        }
        // One row per phone, even when it is imported under two ids (adb, then its own app).
        let stored = GoalongDeviceUsageStore.onePerDevice(GoalongDeviceUsageStore.days(on: day, root: environment.usageRoot))
        let devices = stored.map { value -> [String: Any] in
            ["id": value.device.id, "name": value.device.name, "platform": value.device.platform,
             "activeSeconds": Int(value.screenOnSeconds.rounded()), "asOf": value.generatedAt ?? value.importedAt]
        }
        let total = devices.reduce(0) { $0 + ($1["activeSeconds"] as? Int ?? 0) }
        var lists: [[String: Any]] = []
        if let blocking, day == todayKey { lists = blocking.lists.map { todayRow($0, blocking: blocking) } }
        return .json(["day": day, "devices": devices, "totalActiveSeconds": total, "lists": lists])
    }

    /// One list as it stands now: running, until when, next range, quota, pause.
    private func todayRow(_ list: BlockList, blocking: BlockingController) -> [String: Any] {
        let now = blocking.now, usage = blocking.todayUsage()
        let over = blocking.activeBlocks.filter { $0.listIDs.contains(list.id) }
        let windows = BlockingSchedule.windows(of: list.program, at: now, calendar: blocking.civilCalendar)
        let next = windows.first { $0.start > now }
        var row: [String: Any] = ["id": list.id.uuidString, "name": list.name, "mode": list.mode.rawValue,
                                  "activeNow": !over.isEmpty]
        let lock: BlockLock? = over.isEmpty
            ? (next.flatMap { window in list.program.ranges.first { $0.id == window.rangeID }?.effectiveLock } ?? Self.strongestLock(list))
            : over.map(\.lock).max { $0.strength < $1.strength }
        row["protection"] = Self.protection(lock)
        // Lot R: what the Mac knows beside the three levels. New keys only: an older phone ignores them.
        row["lock"] = Self.lock(lock)
        // Lot MP: which password lifts it (the running block's, else the next range's), and every password of its ranges.
        row["passwordIds"] = Self.passwordIDs(list)
        if lock == .password {
            let keys = over.isEmpty
                ? Set(next.flatMap { window in list.program.ranges.first { $0.id == window.rangeID } }.map { [$0.passwordProfileID] } ?? [])
                : Set(over.filter { $0.lock == .password }.map(\.passwordProfileID))
            if keys.count == 1, let key = keys.first { row.merge(Self.passwordFields(key, blocking: blocking)) { $1 } }
        }
        row["cover"] = list.effectiveAction == .cover
        let stopped = blocking.stoppedProgramRangeEnds
        if let end = list.program.ranges.compactMap({ stopped[$0.id] }).max() { row["stoppedUntil"] = iso(blocking.wallFrame(end)) }
        if var soft = Self.softLimit(list) {
            soft["warnedToday"] = usage.softWarned?.contains(list.id) == true
            soft["graceUsedToday"] = usage.graceStarts?[list.id] != nil
            // Not while a rule « tant que » closes the list: the grace opens nothing then, on the phone either.
            if let end = blocking.graceRunningEnd(listID: list.id) { soft["graceUntil"] = iso(end) }
            row["softLimit"] = soft
        }
        if let end = over.map(\.end).max() { row["activeUntil"] = iso(blocking.wallFrame(end)) }
        if let next { row["nextRange"] = ["start": iso(blocking.wallFrame(next.start)), "end": iso(blocking.wallFrame(next.end))] }
        if let limit = BlockingRules.effectiveQuotaSeconds(list, usage: usage) {
            let used = BlockingRules.quotaSecondsUsedTotal(list.id, usage: usage)
            row["quota"] = ["limitSeconds": Int(limit.rounded()), "usedSecondsTotal": Int(used.rounded()),
                            "remainingSeconds": max(0, Int((limit - used).rounded()))]
        }
        if let pause = blocking.pauseEnd(of: list.id, at: now) { row["pausedUntil"] = iso(blocking.wallFrame(pause)) }
        return row
    }

    private func blockLists() -> PhoneLinkResponse {
        guard let blocking = environment.blocking() else { return .json(["lists": [[String: Any]]()]) }
        let stopped = blocking.stoppedProgramRangeEnds
        let lists = blocking.lists.map { list -> [String: Any] in
            var row: [String: Any] = [
                "id": list.id.uuidString, "name": list.name, "mode": list.mode.rawValue,
                "protection": Self.protection(Self.strongestLock(list)),
                "ranges": list.program.ranges.map { range -> [String: Any] in
                    var row: [String: Any] = [
                        "id": range.id.uuidString, "weekdays": range.weekdays.sorted(), "start": Self.clock(range.startMinute),
                        "end": Self.clock(range.endMinute), "protection": Self.protection(range.effectiveLock),
                        "lock": Self.lock(range.effectiveLock)]
                    // Stopped for this time: the range does not block until the end of this occurrence.
                    if let end = stopped[range.id] { row["stoppedUntil"] = iso(blocking.wallFrame(end)) }
                    // Lot MP: the password that lifts a « Mot de passe » range (its named one, else the general one).
                    if range.effectiveLock == .password { row.merge(Self.passwordFields(range.passwordProfileID, blocking: blocking)) { $1 } }
                    return row
                },
                "apps": list.apps.map(\.bundleIdentifier).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } },
                "sites": list.sites.map(\.pattern),
                "androidPackages": PhoneLinkAndroidPackages.packages(list),
                // Lot R, new keys only (an older phone ignores them).
                "lock": Self.lock(Self.strongestLock(list)),
                "cover": list.effectiveAction == .cover,
                // An exception lets a site through a blocking list only; in « autoriser seulement » the sites are the allowed ones.
                "exceptions": list.mode == .block ? (list.exceptions ?? []).map(\.pattern) : [],
                "androidParts": PhoneLinkAndroidPackages.parts(list).map { ["package": $0.package, "part": $0.part] },
                "passwordIds": Self.passwordIDs(list),
            ]
            if let minutes = list.quotaMinutesPerDay { row["quotaSecondsPerDay"] = minutes * 60 }
            if var soft = Self.softLimit(list) {
                soft["graceSites"] = list.softLimit?.graceSites.map(\.pattern) ?? []
                row["softLimit"] = soft
            }
            return row
        }
        return .json(["lists": lists])
    }

    /// The phone's day(s), stored as `goalong device-usage import` would; then the shared quota (r59 contract 3).
    /// The JSON (2 Mo at most) is read and the days are written (one `fsync` each) off the main thread, which also
    /// draws the block screen. Messages never carry a path of this Mac.
    private func deviceUsage(_ request: PhoneLinkRequest, device: PhoneLinkDevice) async -> PhoneLinkResponse {
        let value: GoalongDeviceUsageImport
        let today = environment.blocking()?.todayUsage().day ?? GoalongDeviceUsageFile.dayString(environment.wallClock(), calendar: calendar)
        switch await usageWriter.store(request.body, deviceID: device.id, importedAt: environment.wallClock(), today: today,
                                       root: environment.usageRoot, save: environment.storeUsage) {
        case .stored(let stored): value = stored
        case .invalid(let message): return .error(.badRequest, "Fichier d’usage invalide : \(message)")
        // A phone writes only its own days: never another device's file.
        case .foreignDevice: return .error(.badRequest, "device.id doit être l’identifiant de ce téléphone (\(device.id)).")
        case .storage: return .error(.disabled, "Le Mac n’a pas pu enregistrer l’usage du téléphone. Réessayez plus tard.")
        }
        // Back on the main thread. Removed on the Mac while the days were written: no answer about the quotas.
        guard state.devices.contains(where: { $0.id == device.id && $0.tokenHash == device.tokenHash }) else {
            return .error(.unauthorized, "Téléphone non relié, ou retiré sur le Mac : reliez-le de nouveau.")
        }
        let blocking = environment.blocking()
        blocking?.refreshOtherDevices()
        var quotas: [[String: Any]] = []
        if let blocking {
            let usage = blocking.todayUsage()
            let own = value.days.first { $0.day == usage.day }
            let asOf = iso(environment.wallClock())
            for list in blocking.lists where list.quotaMinutesPerDay != nil {
                let mine = own?.listUsage.first { $0.listId == list.id }?.seconds ?? 0
                let others = max(0, BlockingRules.quotaSecondsUsedTotal(list.id, usage: usage) - mine)
                quotas.append(["listId": list.id.uuidString, "otherDevicesUsedSeconds": Int(others.rounded()), "asOf": asOf])
            }
        }
        onChange?()
        return .json(["accepted": true, "quotas": quotas])
    }

    /// « Pause 5/15 min » or « Arrêter cette fois » from the phone: the block screen's « Saisir le code… »
    /// (`releaseWithPasswordPrepared`), same tries and waits, « Mot de passe » lists only, never « Verrouillé ».
    private func release(_ request: PhoneLinkRequest, device: PhoneLinkDevice) async -> PhoneLinkResponse {
        guard let body = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any] else {
            return .error(.badRequest, "JSON attendu.")
        }
        // T-c1 M: a list change takes its own path (no password from the phone, the Mac asks in its window).
        if body["kind"] as? String == "change" { return changes.post(body, device: device, blocking: environment.blocking()) }
        guard let rawList = body["listId"] as? String, let listID = UUID(uuidString: rawList) else {
            return .error(.badRequest, "listId manquant ou invalide.")
        }
        guard let password = body["password"] as? String, !password.isEmpty, password.utf8.count <= 4_096 else {
            return .error(.badRequest, "Mot de passe manquant.")
        }
        let what: BlockingController.CodeRelease
        switch body["kind"] as? String {
        case "pause":
            guard let minutes = (body["minutes"] as? NSNumber).flatMap({ CFGetTypeID($0) == CFBooleanGetTypeID() ? nil : $0.intValue }),
                  BlockingController.codeReleaseMinutes.contains(minutes), (body["minutes"] as? NSNumber)?.doubleValue == Double(minutes) else {
                return .error(.badRequest, "minutes doit valoir 5 ou 15.")
            }
            what = .minutes(minutes)
        case "stopOnce": what = .stop
        default: return .error(.badRequest, "kind doit valoir pause, stopOnce ou change.")
        }
        guard let blocking = environment.blocking() else { return .error(.disabled, "Le module Blocages est coupé sur le Mac.") }
        blocking.refresh(enforceLast: false)
        guard let list = blocking.list(listID) else { return .error(.notFound, "Liste inconnue sur le Mac.") }
        guard blocking.activeBlocks.contains(where: { $0.listIDs.contains(listID) }) else {
            return .error(.badRequest, "« \(list.name) » ne bloque pas en ce moment : rien à lever.")
        }
        // Lot MP: the phone has one field; running « Mot de passe » blocks under two different passwords cannot share it.
        let running = blocking.activeBlocks.filter { $0.listIDs.contains(listID) }
        if running.allSatisfy({ $0.lock == .password }), Set(running.map(\.passwordProfileID)).count > 1 {
            return .error(.locked, "« \(list.name) » est bloquée par deux mots de passe différents : levez-la sur le Mac.")
        }
        guard blocking.offersCodeRelease(listID: listID) else {
            return .error(.locked, "« \(list.name) » ne se lève pas avec le mot de passe (plage « Verrouillé », « Difficile » ou engagement).")
        }
        // This phone's own budget of wrong passwords, before any try on the shared counter.
        let now = environment.wallClock()
        let strikes = (wrongPasswords[device.id] ?? []).filter { now.throttleElapsed(since: $0) < Self.wrongPasswordWindow }
        wrongPasswords[device.id] = strikes.isEmpty ? nil : strikes
        if strikes.count >= Self.maximumWrongPasswordsPerDevice, let oldest = strikes.first {
            let seconds = max(1, Int((Self.wrongPasswordWindow - now.throttleElapsed(since: oldest)).rounded(.up)))
            return .error(.throttled, "Trop de mots de passe faux depuis ce téléphone. Saisissez le mot de passe sur le Mac, ou réessayez plus tard.", retryAfter: seconds)
        }
        // Lot MP: the password of the block (named one, else the general one) is named in the answers.
        let profileName = running.first?.passwordProfileID.flatMap { blocking.passwordProfileName($0) }
        let named = profileName.map { "Mot de passe « \($0) »" } ?? "Mot de passe"
        // A refusal of the phone's try is the phone's: the Mac's pages keep their own message.
        let shownOnMac = blocking.error
        let result = await blocking.releaseWithPasswordPrepared(password, listID: listID, what)
        if case .ok = result { wrongPasswords[device.id] = nil } else { blocking.error = shownOnMac }
        switch result {
        case .wrong: wrongPasswords[device.id, default: []].append(now)
        case .wait(let until) where until != lastPasswordWait: wrongPasswords[device.id, default: []].append(now)
        default: break
        }
        if case .wait(let until) = result { lastPasswordWait = until }
        switch result {
        case .ok:
            var answer: [String: Any] = ["status": "applied"]
            if case .minutes = what, let end = blocking.pauseEnd(of: listID, at: blocking.now) { answer["pausedUntil"] = iso(blocking.wallFrame(end)) }
            onChange?()
            return .json(answer)
        case .wrong(let remaining):
            let next = remaining > 0 ? "Encore \(FrenchCount.count(remaining, "essai", "essais")) avant une attente." : "Prochain essai après une attente."
            return .error(.wrongPassword, "\(named) faux. Attention aux majuscules. " + next, extra: ["remainingAttempts": remaining])
        case .wait(let until):
            let seconds = max(1, Int(until.timeIntervalSince(blocking.now).rounded(.up)))
            let text = profileName.map { "Trop d’essais pour le mot de passe « \($0) » : attendez avant de réessayer." }
            return .error(.throttled, text ?? "Trop d’essais : attendez avant de réessayer.", retryAfter: seconds)
        case .refused(let reason):
            return .error(.locked, reason)
        }
    }

    /// Lot MP: `GET /v1/passwords`, the verifiers the Mac keeps, so the phone asks the same password as the Mac.
    /// Never to a browser (`web`): a page cannot keep them safe. Never the password, the attempts or the waits.
    private func passwords(_ device: PhoneLinkDevice) -> PhoneLinkResponse {
        guard device.platform != "web" else {
            return .error(.locked, "Un navigateur ne reçoit pas les mots de passe : utilisez l’app Goalong du téléphone.")
        }
        guard let blocking = environment.blocking() else { return .error(.disabled, "Le module Blocages est coupé sur le Mac.") }
        let verifiers = blocking.passwordVerifiers()
        let profiles = verifiers.profiles.map { profile -> [String: Any] in
            var row: [String: Any] = ["id": profile.id.uuidString, "name": profile.name]
            if let lock = profile.lock { row.merge(verifier(lock)) { $1 } }
            return row
        }
        return .json(["general": verifiers.general.map(verifier) ?? NSNull(), "profiles": profiles])
    }

    private func verifier(_ lock: BlockPasswordLock) -> [String: Any] {
        ["alg": "pbkdf2-sha256", "iterations": lock.iterations, "salt": lock.salt.base64EncodedString(),
         "hash": lock.hash.base64EncodedString(), "changedAt": iso(lock.createdAt)]
    }

    /// Lot MP: `passwordId` (`general` or the profile's uuid) and, for a named password, `passwordName`.
    static func passwordFields(_ key: UUID?, blocking: BlockingController) -> [String: Any] {
        guard let key else { return ["passwordId": "general"] }
        var fields: [String: Any] = ["passwordId": key.uuidString]
        if let name = blocking.passwordProfileName(key) { fields["passwordName"] = name }
        return fields
    }

    /// Lot MP: the distinct passwords of a list's « Mot de passe » ranges, in range order (`[]` when none).
    static func passwordIDs(_ list: BlockList) -> [String] {
        list.program.ranges.filter { $0.effectiveLock == .password }.map { $0.passwordProfileID?.uuidString ?? "general" }
            .reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
    }

    /// The day's things to do: items, agenda, agent processes (`goalong plan show`, without links or instructions).
    private func plan(_ request: PhoneLinkRequest) -> PhoneLinkResponse {
        let todayKey = environment.blocking()?.todayUsage().day ?? GoalongDeviceUsageFile.dayString(environment.wallClock(), calendar: calendar)
        guard let day = Self.day(request.query["day"], today: todayKey) else {
            return .error(.badRequest, "day doit être une date AAAA-MM-JJ.")
        }
        let plan: FocusPlan?
        do { plan = try environment.plan(day) } catch { return .error(.notFound, "Le plan de ce jour est illisible sur le Mac.") }
        guard let plan, !(plan.items.isEmpty && (plan.agenda?.slots ?? []).isEmpty && (plan.processes ?? []).isEmpty) else {
            return .error(.notFound, "Pas de plan pour ce jour.")
        }
        return .json(Self.planPayload(plan))
    }

    static func planPayload(_ plan: FocusPlan) -> [String: Any] {
        var object: [String: Any] = ["day": plan.day, "revision": plan.effectiveRevision]
        if let intention = plan.intention, !intention.isEmpty { object["intention"] = intention }
        object["items"] = plan.items.map { item -> [String: Any] in
            var row: [String: Any] = ["id": item.id.uuidString, "title": item.title, "status": item.status.rawValue]
            if let project = item.project { row["project"] = project }
            if let estimate = item.estimateMinutes { row["estimateMinutes"] = estimate }
            if let next = item.nextAction { row["nextAction"] = next }
            if let done = item.doneWhen { row["doneWhen"] = done }
            return row
        }
        object["agenda"] = (plan.agenda?.slots ?? []).sorted { ($0.startMinute, $0.endMinute) < ($1.startMinute, $1.endMinute) }.map { slot -> [String: Any] in
            var row: [String: Any] = ["id": slot.id.uuidString, "title": slot.title, "start": clock(slot.startMinute),
                                      "end": clock(slot.endMinute), "state": slot.state.rawValue, "fixed": slot.fixed]
            if let item = slot.itemID { row["itemId"] = item.uuidString }
            return row
        }
        object["processes"] = (plan.processes ?? []).map { process -> [String: Any] in
            var row: [String: Any] = ["id": process.id.uuidString, "title": process.title, "status": process.status.rawValue]
            if let project = process.project { row["project"] = project }
            if process.status == .waitingForYou, let question = process.question { row["question"] = question }
            return row
        }
        return object
    }

    // MARK: Helpers

    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian); value.timeZone = environment.timeZone()
        return value
    }

    private func iso(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = environment.timeZone()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    /// Days from `today` to `day` (negative = past), both `YYYY-MM-DD`; nil when one is not a date.
    nonisolated static func dayDistance(_ day: String, from today: String) -> Int? {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        func date(_ text: String) -> Date? {
            guard GoalongDeviceUsageFile.validDay(text) else { return nil }
            let parts = text.split(separator: "-").compactMap { Int($0) }
            return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
        }
        guard let from = date(today), let to = date(day) else { return nil }
        return calendar.dateComponents([.day], from: from, to: to).day
    }

    /// Absent = today; else `YYYY-MM-DD`.
    static func day(_ raw: String?, today: String) -> String? {
        guard let raw, !raw.isEmpty else { return today }
        return GoalongDeviceUsageFile.validDay(raw) ? raw : nil
    }

    static func clock(_ minute: Int) -> String { String(format: "%02d:%02d", minute / 60, minute % 60) }

    /// The contract's three levels: « Libre » and « Difficile » are `none` (the phone cannot stop them anyway).
    static func protection(_ lock: BlockLock?) -> String {
        switch lock {
        case .password: return "password"
        case .locked: return "locked"
        default: return "none"
        }
    }

    /// Lot R: the exact stop (« Libre », « Difficile », « Mot de passe », « Verrouillé »), beside `protection`.
    static func lock(_ lock: BlockLock?) -> String { (lock ?? .free).rawValue }

    /// Lot R: the times of a quota list's soft limit, in seconds. Nil = none (no quota, or neither time is set).
    static func softLimit(_ list: BlockList) -> [String: Any]? {
        guard list.quotaMinutesPerDay != nil, let soft = list.softLimit, soft.warnMinutes != nil || soft.graceMinutes != nil else { return nil }
        var value: [String: Any] = [:]
        if let warn = soft.warnMinutes { value["warnSeconds"] = warn * 60 }
        if let grace = soft.graceMinutes { value["graceSeconds"] = grace * 60 }
        return value
    }

    static func strongestLock(_ list: BlockList) -> BlockLock? {
        list.program.ranges.map(\.effectiveLock).max { $0.strength < $1.strength }
    }

    static func defaultName(_ platform: String) -> String {
        switch platform { case "android": return "Android"; case "ios": return "iPhone"; default: return "Navigateur" }
    }

    static func cleanText(_ value: String?, maximum: Int) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines).filter { !$0.isNewline }
        let clean = String(trimmed.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }.map(Character.init))
        return clean.isEmpty ? nil : String(clean.prefix(maximum))
    }

    private func persist() { _ = save(state) }

    /// Every caller writes a state without the removed devices: a success also ends `unsavedRemoval`.
    private func save(_ value: PhoneLinkState) -> Bool {
        guard let store else { unsavedRemoval = false; return true }
        do { try store.save(value); unsavedRemoval = false; return true } catch { return false }
    }
}

/// T-c1: reads and stores a phone's upload off the main thread, one upload at a time (an actor): 31 days are
/// 31 `fsync`, and two uploads of the same phone never interleave.
actor PhoneLinkUsageWriter {
    enum Outcome: Sendable {
        case stored(GoalongDeviceUsageImport)
        /// What is wrong in the file, in French, without any path.
        case invalid(String)
        case foreignDevice
        case storage
    }

    func store(_ body: Data, deviceID: String, importedAt: Date, today: String, root: URL,
               save: @Sendable (GoalongDeviceUsageImport, URL) throws -> Void) -> Outcome {
        let value: GoalongDeviceUsageImport
        do { value = try GoalongDeviceUsageFile.parse(body, importedAt: importedAt) }
        catch GoalongDeviceUsageError.invalid(let message) { return .invalid(message) }
        catch { return .storage }
        guard value.device.id == deviceID else { return .foreignDevice }
        // Review T-c1 D, 8: any valid date (year 0000 to 9999) made a file; 31 a request, without end.
        let window = -PhoneLinkService.usageDaysBack...PhoneLinkService.usageDaysAhead
        guard value.days.allSatisfy({ PhoneLinkService.dayDistance($0.day, from: today).map(window.contains) ?? false }) else {
            return .invalid("jours acceptés : des \(PhoneLinkService.usageDaysBack) derniers jours à demain.")
        }
        do { try save(value, root) } catch { return .storage }
        return .stored(value)
    }
}
#endif
