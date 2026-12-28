#if os(macOS)
import CryptoKit
import Foundation
import LocalHistoryQueryCLI

/// Agent configuration goes through the same native validation, persistence and locks as the UI.
/// No password, stop grant, session, clock or enforcement-state field is exposed by this API.
/// T-060: `--password-stdin` brings the blocking password (never in argv, output or logs). It passes the same stop as
/// the page, through `verifyProfilePassword` (same PBKDF2, tries and waits), once per distinct password of the list.
@MainActor enum GoalongBlockingConfiguration {
    static func fingerprint(_ list: BlockList) throws -> String {
        var object = try JSONSerialization.jsonObject(with: FocusJSON.encode(list)) as! [String: Any]
        if var program = object["program"] as? [String: Any], var ranges = program["ranges"] as? [[String: Any]] {
            // Set<Int> has no stable encoding order across launches.
            for index in ranges.indices {
                if let days = ranges[index]["weekdays"] as? [Int] { ranges[index]["weekdays"] = days.sorted() }
            }
            program["ranges"] = ranges; object["program"] = program
        }
        let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
    static func payload(_ list: BlockList, controller: BlockingController) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "schema": 1,
            "fingerprint": fingerprint(list),
            "list": JSONSerialization.jsonObject(with: FocusJSON.encode(list)),
            "locked": controller.isStricterOnly(list.id),
            "hasPassword": controller.hasPassword,
        ], options: [.sortedKeys])
    }
    /// `probe` (T-cli-ask): runs the `--password-stdin` path up to its password check, then throws
    /// `BlockListAskProbe.needsPassword` instead of trying a password; it never writes.
    static func handle(_ input: GoalongFocusRequest, controller: BlockingController, probe: Bool = false) throws -> Data {
        var request = try input.validated()
        defer { request.wipeSecret() }
        controller.refresh(enforceLast: false)
        if request.command == "block-list show" {
            guard let id = request.options["id"].flatMap(UUID.init(uuidString:)), let list = controller.list(id) else { throw GoalongFocusError.notFound }
            return try payload(list, controller: controller)
        }
        if let ask = try askRoute(request, controller: controller, probe: probe) { return ask }
        let password = probe ? "" : request.secret.flatMap { String(data: $0, encoding: .utf8) }
        if request.command == "block-list apply" { return try BlockListPlan.handle(request, controller: controller, probe: probe) }
        if request.command == "block-list delete" { return try delete(request, password: password, controller: controller, probe: probe) }
        guard request.command == "block-list put", let body = request.body,
              let expected = request.options["--if-match"] else { throw GoalongFocusError.invalidArgument }
        try GoalongFocusCLI.validateBlockListInput(body)
        struct Envelope: Decodable { var list: BlockList }
        let given: BlockList
        do { given = try FocusJSON.decode(Envelope.self, from: body).list }
        catch { throw GoalongFocusError.invalidArgument }
        // A range given without its passes keeps them (T-deblocage D1b).
        let value = controller.keepingPasses([given])[0]
        let need = try putNeed(value, expected: expected, controller: controller)
        let current = controller.list(value.id)
        // Remote configuration cannot borrow a prior UI password grant or open an authentication dialog: it uses its
        // own grant, passed here by `--password-stdin` only.
        var grant: RuleStopGrant?
        if let need {
            // A weakening that needs a native stop remains a native user action without `--password-stdin`.
            guard let password else { throw GoalongFocusError.locked }
            grant = try passwordGrant(password, keys: need, controller: controller, probe: probe)
        }
        if probe { throw GoalongFocusError.locked }
        let previous = controller.stopGrant
        if let grant { controller.stopGrant = grant }
        defer { controller.stopGrant = previous; grant?.revoke() }
        if case .refused = controller.editCheck(value) {
            throw current.map { controller.isStricterOnly($0.id) } == true || grant != nil ? GoalongFocusError.locked : .invalidArgument
        }
        if controller.save(value) != nil { throw GoalongFocusError.invalidArgument }
        guard let saved = controller.list(value.id) else { throw GoalongFocusError.storageFailed }
        return try payload(saved, controller: controller)
    }
    /// What a `put` of `value` needs, alone: nil = nothing protects what it changes; else the passwords that allow it.
    /// Throws every refusal no password lifts. Nothing is tried nor written. `block-list apply` reads each of its
    /// changes through this same check.
    static func putNeed(_ value: BlockList, expected: String, controller: BlockingController) throws -> Set<UUID?>? {
        // Validate numbers before coverage arithmetic, pause arithmetic or a native edit check.
        // UI fields already bound these values; a JSON caller has no such protection.
        guard BlockingRules.validate(BlockingDocument(lists: [value])),
              value.program.ranges.count <= 128,
              value.program.ranges.allSatisfy({ validPause($0.pause) }) else { throw GoalongFocusError.invalidArgument }
        let current = controller.list(value.id)
        if expected == "new" {
            guard current == nil else { throw GoalongFocusError.conflict }
        } else {
            guard let current, try fingerprint(current) == expected else { throw GoalongFocusError.conflict }
        }
        var candidate = controller.snapshot
        candidate.lists.removeAll { $0.id == value.id }; candidate.lists.append(value)
        guard BlockingRules.validate(candidate) else { throw GoalongFocusError.invalidArgument }
        // The other lists of the same rule this change writes too: each keeps its own refusals.
        let carried = BlockListGroup.carried(value, lists: controller.lists)
        for other in carried where controller.isStricterOnly(other.id) {
            if case .refused = controller.editCheck(other) { throw GoalongFocusError.locked }
        }
        return try stopNeed(value, carried: carried, controller: controller)
    }
    /// The stop part of `putNeed`: `value` over the list it replaces, with the lists it carries.
    static func stopNeed(_ value: BlockList, carried: [BlockList], controller: BlockingController) throws -> Set<UUID?>? {
        guard let current = controller.list(value.id) else { return nil }
        let protectedList = controller.isStricterOnly(current.id)
        // A replacement UUID, or a moved original plus a replacement, can reset a pause pool.
        // Without the password, remote edits keep each protected range's identity and civil geometry. Extra
        // coverage is added as a new range; reshaping/stopping protected rules remains a native action.
        let geometryKept = current.program.ranges.filter { protectedList || $0.effectiveLock != .free }.allSatisfy { old in
            value.program.ranges.contains { $0.id == old.id && $0.weekdays == old.weekdays
                && $0.startMinute == old.startMinute && $0.endMinute == old.endMinute }
        }
        let own = !geometryKept || controller.ownWeakeningStop(value) != nil
        let stops = (own ? [current] : []) + carried.filter { controller.ownWeakeningStop($0) != nil }.compactMap { controller.list($0.id) }
        guard !stops.isEmpty else { return nil }
        // T-060: the page's stop for a list that does not run. Only a « Mot de passe » stop takes a password;
        // the password of every « Mot de passe » range of the list is checked (several: each must pass).
        guard !protectedList, stops.allSatisfy({ controller.deletionStop($0.id) == .password && passwordAloneStops($0) }) else { throw GoalongFocusError.locked }
        return stops.reduce(into: Set<UUID?>()) { $0.formUnion(controller.deletionKeys($1.id)) }
    }
    /// T-060 L5: delete through the same controller as the page, minus every dialog. Without a password, a protected
    /// list (locked now, a non-free range, a scheduled non-free session, the running focus session) is refused.
    /// With `--password-stdin` (T-060), the password passes the « Supprimer » stop of a list whose strongest stop is
    /// « Mot de passe », and first ends its running « Mot de passe » windows like « Arrêter avec le mot de passe… ».
    /// Still refused: Difficile/Verrouillé (even beside a « Mot de passe » range), a program lock, a running block other than this list's own password
    /// windows, a scheduled non-free session, the running focus session.
    private static func delete(_ request: GoalongFocusRequest, password: String?, controller: BlockingController, probe: Bool = false) throws -> Data {
        guard let id = request.options["id"].flatMap(UUID.init(uuidString:)), let expected = request.options["--if-match"] else { throw GoalongFocusError.invalidArgument }
        guard let need = try deleteNeed(id, expected: expected, controller: controller) else {
            guard !probe else { throw GoalongFocusError.locked }
            return try remove(id, controller: controller)
        }
        guard let password else { throw GoalongFocusError.locked }
        let running = need.running, keys = need.keys
        let grant = try passwordGrant(password, keys: keys, controller: controller, probe: probe)
        defer { grant.revoke() }
        for block in running {
            let answer = controller.stopWithPassword(block.id, password: password)
            guard answer == .ok else { throw failure(answer) }
        }
        controller.refresh(enforceLast: false)
        let previous = controller.stopGrant
        controller.stopGrant = grant
        defer { controller.stopGrant = previous }
        return try remove(id, controller: controller)
    }
    /// What deleting `id` needs, alone: nil = nothing protects it; else its passwords and its own running « Mot de passe »
    /// windows to stop first. Throws every refusal no password lifts. Nothing is tried nor written.
    static func deleteNeed(_ id: UUID, expected: String, controller: BlockingController) throws -> (keys: Set<UUID?>, running: [BlockingActiveBlock])? {
        guard let list = controller.list(id) else { throw GoalongFocusError.notFound }
        guard try fingerprint(list) == expected else { throw GoalongFocusError.conflict }
        let now = controller.now
        guard !controller.focusSessionUsesList(id),
              !controller.snapshot.sessions.contains(where: { $0.start > now && $0.lock != .free && $0.listIDs.contains(id) })
        else { throw GoalongFocusError.locked }
        let need = controller.deletionStop(id)
        guard need != nil || controller.isStricterOnly(id) else { return nil }
        let ranges = Set(list.program.ranges.map(\.id))
        let running = controller.activeBlocks.filter { $0.lock != .free && $0.listIDs.contains(id) }
        let ownPasswordWindows = running.allSatisfy { block in
            guard block.lock == .password, block.listIDs == [id], case .program(let range) = block.origin else { return false }
            return ranges.contains(range)
        }
        guard !list.program.isLocked(at: now), ownPasswordWindows, need == nil || need == .password, passwordAloneStops(list) else { throw GoalongFocusError.locked }
        var keys = need == nil ? [] : controller.deletionKeys(id)
        keys.formUnion(running.map(\.passwordProfileID))
        return (keys, running)
    }
    /// T-c1 R: the password stands for a list's stop only when « Mot de passe » is its one protection. A list that
    /// also has a « Difficile » range keeps that stop too: its text is retyped in the app, never sent by an agent
    /// (`--password-stdin`) nor accepted in the ask window (`--ask`, a phone's request). « Verrouillé » is refused
    /// before, by the strongest stop.
    private static func passwordAloneStops(_ list: BlockList) -> Bool {
        !list.program.ranges.contains { $0.effectiveLock == .typing }
    }
    private static func remove(_ id: UUID, controller: BlockingController) throws -> Data {
        controller.delete(id)
        guard controller.list(id) == nil else { throw GoalongFocusError.storageFailed }
        return try JSONSerialization.data(withJSONObject: ["schema": 1, "deleted": id.uuidString], options: [.sortedKeys])
    }
    /// A grant of « Mot de passe » for `keys` (nil = the global password), each checked once, global first, through
    /// the controller's own check. The first refusal stops: nothing was written but that password's try.
    private static func passwordGrant(_ password: String, keys: Set<UUID?>, controller: BlockingController, probe: Bool = false) throws -> RuleStopGrant {
        if probe { throw BlockListAskProbe.needsPassword(keys.isEmpty ? [nil] : keys) }
        var answer = BlockingPasswordResult.ok
        let grant = RuleStopGrant(verifyPassword: { answer = controller.verifyProfilePassword($0, profile: nil); return answer },
                                  verifyProfile: { answer = controller.verifyProfilePassword($0, profile: $1); return answer })
        for key in (keys.isEmpty ? [nil] : keys).sorted(by: { ($0?.uuidString ?? "") < ($1?.uuidString ?? "") }) {
            guard grant.pass(.password, proof: .password(password), key: key) == nil else { throw failure(answer) }
        }
        return grant
    }
    /// T-cli-ask: `--ask` and its two polling routes. Nil = not an ask route.
    private static func askRoute(_ request: GoalongFocusRequest, controller: BlockingController, probe: Bool) throws -> Data? {
        let ask = request.flags.contains("--ask")
        let poll = request.command == "block-list ask-status" || request.command == "block-list ask-cancel"
        guard ask || poll else { return nil }
        guard !probe else { throw GoalongFocusError.invalidArgument }
        if ask { return try BlockListAsk.shared.start(request, controller: controller) }
        guard let id = request.options["id"].flatMap(UUID.init(uuidString:)) else { throw GoalongFocusError.invalidArgument }
        return request.command == "block-list ask-status" ? try BlockListAsk.shared.status(id) : try BlockListAsk.shared.cancel(id)
    }
    private static func failure(_ answer: BlockingPasswordResult) -> GoalongFocusError {
        switch answer {
        case .wrong: return .wrongPassword
        case .wait: return .passwordWait
        case .ok, .refused: return .locked
        }
    }
    private static func validPause(_ value: PausePolicy?) -> Bool {
        guard let value else { return true }
        guard PausePolicy.budgetRange.contains(value.budgetMinutes),
              value.maxPauseMinutes.map({ (1...1440).contains($0) }) ?? true,
              value.maxPauses.map({ (1...1440).contains($0) }) ?? true,
              value.extraPerPeriod.map({ PausePolicy.extraRange.contains($0) }) ?? true else { return false }
        if case .wait(let minutes) = value.gate { return PausePolicy.waitRange.contains(minutes) }
        return true
    }
}
#endif
