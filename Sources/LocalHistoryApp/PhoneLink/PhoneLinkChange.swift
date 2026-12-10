#if os(macOS)
import Foundation
import LocalHistoryCore
import LocalHistoryQueryCLI

/// T-c1 M: a list change asked from a linked phone (`POST /v1/requests`, kind `change`; contract Journal
/// 2026-12-09 22:25Z). No new power: the phone's change becomes the `block-list put` an agent would send, and takes the
/// path of `goalong block-list put --ask` (`BlockListAsk`). A change that only hardens is applied at once; a change
/// that weakens a « Mot de passe » list opens the ask window on the Mac, where the member types the password. The
/// phone never sends a password here, and a « Verrouillé » range is never weakened.
/// Requests live in memory, for the phone that made them, up to an hour after their end.
@MainActor final class PhoneLinkChangeRequests {
    enum Status: String { case pending, applied, declined, expired, failed }

    enum Change: Equatable {
        case addRange(weekdays: Set<Int>, start: Int, end: Int, lock: BlockLock)
        case removeRange(UUID)
        /// Minutes allowed per day; nil = no allowance.
        case setQuota(minutes: Int?)
    }
    struct Refusal: Error, Equatable { var message: String }

    private struct Record {
        let id: UUID
        let deviceID: String
        let listID: UUID
        var status: Status
        var message: String?
        /// While pending: when the Mac's window closes (the ask's own clock).
        var deadline: TimeInterval?
        var ended: TimeInterval?
    }

    static let keepSeconds: TimeInterval = 3_600
    static let maximumKept = 64
    static let quotaSeconds = 60...43_200

    var ask: @MainActor () -> BlockListAsk = { BlockListAsk.shared }
    /// A change was applied (now, or after « Accepter »): the pages read the lists again.
    var onChange: (() -> Void)?
    private var records: [Record] = []

    // MARK: Routes

    /// `/v1/requests/<id>` → (id, false); `/v1/requests/<id>/cancel` → (id, true).
    nonisolated static func route(_ path: String) -> (id: UUID, cancel: Bool)? {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 4 || parts.count == 5, parts[0].isEmpty, parts[1] == "v1", parts[2] == "requests",
              let id = UUID(uuidString: parts[3]) else { return nil }
        if parts.count == 5 { return parts[4] == "cancel" ? (id, true) : nil }
        return (id, false)
    }

    func post(_ body: [String: Any], device: PhoneLinkDevice, blocking: BlockingController?) -> PhoneLinkResponse {
        guard body["password"] == nil else {
            return .error(.badRequest, "Le mot de passe se tape sur le Mac : ne l’envoyez pas dans une demande de modification.")
        }
        guard let rawList = body["listId"] as? String, let listID = UUID(uuidString: rawList) else {
            return .error(.badRequest, "listId manquant ou invalide.")
        }
        let change: Change
        switch Self.parse(body["change"]) {
        case .success(let value): change = value
        case .failure(let refusal): return .error(.badRequest, refusal.message)
        }
        guard let blocking else { return .error(.disabled, "Le module Blocages est coupé sur le Mac.") }
        blocking.refresh(enforceLast: false)
        guard let current = blocking.list(listID) else { return .error(.notFound, "Liste inconnue sur le Mac.") }
        var next = current
        switch change {
        case .addRange(let weekdays, let start, let end, let lock):
            if lock == .password, !blocking.passwordAvailable(nil) {
                return .error(.badRequest, "Définissez d’abord le mot de passe de blocage sur le Mac.")
            }
            // The same range sent again (a lost answer): nothing to add.
            let same = current.program.ranges.contains {
                $0.weekdays == weekdays && $0.startMinute == start && $0.endMinute % 1_440 == end % 1_440
                    && $0.effectiveLock == lock && $0.passwordProfileID == nil
            }
            if !same { next.program.ranges.append(BlockProgramRange(weekdays: weekdays, startMinute: start, endMinute: end, lock: lock)) }
        case .removeRange(let id):
            guard let range = current.program.ranges.first(where: { $0.id == id }) else {
                return .error(.notFound, "Plage inconnue sur le Mac : relisez la liste.")
            }
            // Said here, before the shared path says it again: no request ever weakens « Verrouillé ».
            guard range.effectiveLock != .locked else {
                return .error(.locked, "Une plage « Verrouillé » ne se retire jamais par une demande. Rien n’a changé.")
            }
            next.program.ranges.removeAll { $0.id == id }
        case .setQuota(let minutes):
            if minutes == nil, current.earn != nil || current.softLimit != nil {
                return .error(.badRequest, "Cette liste a du temps gagné ou une alerte de fin de quota : retirez le quota sur le Mac.")
            }
            next.quotaMinutesPerDay = minutes
        }
        guard next != current else { return answer(add(listID: listID, device: device, status: .applied)) }
        let request: GoalongFocusRequest
        do {
            let list = try JSONSerialization.jsonObject(with: FocusJSON.encode(next))
            let file = try JSONSerialization.data(withJSONObject: ["list": list])
            request = try GoalongFocusCLI.parse(command: "block-list",
                arguments: ["put", "--if-match", GoalongBlockingConfiguration.fingerprint(current), "--file", "-"], readFile: { _ in file })
        } catch {
            return .error(.badRequest, "Le Mac ne peut pas préparer ce changement : faites-le sur le Mac.")
        }
        // A refusal of the phone's request is the phone's: the Mac's pages keep their own message.
        let shownOnMac = blocking.error
        let started: BlockListAsk.PhoneStart
        do {
            started = try ask().start(phone: device.name, request, controller: blocking) { [weak self] id, error in self?.end(id, error) }
        } catch {
            blocking.error = shownOnMac
            return refusal(error as? GoalongFocusError ?? .storageFailed, current: current, next: next, blocking: blocking)
        }
        switch started {
        case .applied:
            let record = add(listID: listID, device: device, status: .applied)
            onChange?()
            return answer(record)
        case .pending(let id, let secondsLeft):
            let record = add(id: id, listID: listID, device: device, status: .pending, deadline: ask().uptime() + Double(secondsLeft))
            return answer(record, status: 202)
        }
    }

    /// `GET /v1/requests/<id>`: the request of this phone, or 404.
    func status(_ id: UUID, device: PhoneLinkDevice) -> PhoneLinkResponse {
        ask().expire()
        prune()
        guard let record = records.first(where: { $0.id == id && $0.deviceID == device.id }) else { return Self.unknown }
        return .json(payload(record))
    }

    /// `POST /v1/requests/<id>/cancel`: a pending request ends (`expired`) and its window closes. A finished one stays.
    func cancel(_ id: UUID, device: PhoneLinkDevice) -> PhoneLinkResponse {
        ask().expire()
        prune()
        guard let index = records.firstIndex(where: { $0.id == id && $0.deviceID == device.id }) else { return Self.unknown }
        if records[index].status == .pending {
            finish(index, .expired, "Demande annulée depuis le téléphone. Rien n’a changé.")
            _ = try? ask().cancel(id)
        }
        return .json(payload(records[index]))
    }

    /// The phone was removed: its open request closes, its requests are forgotten.
    func forget(deviceID: String) {
        for record in records where record.deviceID == deviceID && record.status == .pending { _ = try? ask().cancel(record.id) }
        records.removeAll { $0.deviceID == deviceID }
    }

    private static let unknown = PhoneLinkResponse.error(.notFound, "Demande inconnue sur le Mac : relisez la liste pour connaître son état.")

    // MARK: Records

    private func add(id: UUID = UUID(), listID: UUID, device: PhoneLinkDevice, status: Status, deadline: TimeInterval? = nil) -> Record {
        prune()
        let record = Record(id: id, deviceID: device.id, listID: listID, status: status, message: nil,
                            deadline: deadline, ended: status == .pending ? nil : ask().uptime())
        records.append(record)
        // Finished requests leave first; a pending one is never dropped (one at a time at most).
        while records.count > Self.maximumKept, let oldest = records.firstIndex(where: { $0.status != .pending }) { records.remove(at: oldest) }
        return record
    }

    private func finish(_ index: Int, _ status: Status, _ message: String?) {
        records[index].status = status
        records[index].message = message
        records[index].deadline = nil
        records[index].ended = ask().uptime()
    }

    /// The ask's end, from `BlockListAsk` (nil = applied with the password typed on the Mac).
    private func end(_ id: UUID, _ error: GoalongFocusError?) {
        guard let index = records.firstIndex(where: { $0.id == id && $0.status == .pending }) else { return }
        switch error {
        case nil:
            finish(index, .applied, nil)
            onChange?()
        case .declined: finish(index, .declined, "Refusé sur le Mac. Rien n’a changé.")
        case .askTimeout: finish(index, .expired, "Pas de réponse sur le Mac à temps. Rien n’a changé.")
        case .conflict: finish(index, .failed, "La liste a changé sur le Mac pendant la demande. Rien n’a été appliqué : relisez la liste, puis redemandez.")
        case .locked: finish(index, .failed, "Un blocage a commencé ou la liste est maintenant protégée. Rien n’a été appliqué.")
        default: finish(index, .failed, "Le Mac n’a pas pu appliquer le changement. Rien n’a changé.")
        }
    }

    private func prune() {
        let now = ask().uptime()
        records.removeAll { $0.ended.map { now - $0 >= Self.keepSeconds } ?? false }
    }

    private func payload(_ record: Record) -> [String: Any] {
        var object: [String: Any] = ["requestId": record.id.uuidString, "kind": "change", "listId": record.listID.uuidString,
                                     "status": record.status.rawValue]
        if record.status == .pending, let deadline = record.deadline {
            object["secondsLeft"] = max(0, Int((deadline - ask().uptime()).rounded(.up)))
        }
        if let message = record.message { object["message"] = message }
        return object
    }

    /// The answer of `POST`: the state, the id and the time left only.
    private func answer(_ record: Record, status: Int = 200) -> PhoneLinkResponse {
        var object = payload(record)
        object["kind"] = nil; object["listId"] = nil
        return .json(object, status: status)
    }

    /// A refusal before any window: nothing changed.
    private func refusal(_ error: GoalongFocusError, current: BlockList, next: BlockList, blocking: BlockingController) -> PhoneLinkResponse {
        switch error {
        case .locked:
            // While the list blocks, the app's own words say what may still change.
            if blocking.isStricterOnly(current.id), case .refused(let reason) = blocking.editCheck(next) {
                return .error(.locked, reason + " Rien n’a changé.")
            }
            return .error(.locked, "« \(current.name) » ne s’affaiblit pas par une demande : plage « Verrouillé » ou « Difficile », blocage en cours ou programme verrouillé. Rien n’a changé.")
        case .busy, .askLimit:
            return .error(.throttled, error == .busy
                ? "Une autre demande est ouverte sur le Mac, ou une demande vient d’être refusée. Réessayez après l’attente."
                : "Trop de demandes en une heure. Réessayez après l’attente, ou faites le changement sur le Mac.",
                retryAfter: ask().secondsBeforeNextAsk)
        case .notFound: return .error(.notFound, "Liste inconnue sur le Mac.")
        case .invalidArgument: return .error(.badRequest, "Le Mac refuse ce changement : horaires, quota ou liste hors limites.")
        default: return .error(.disabled, "Le Mac n’a pas pu enregistrer le changement. Réessayez.")
        }
    }

    // MARK: Reading the phone's change

    nonisolated static func parse(_ value: Any?) -> Result<Change, Refusal> {
        func refuse(_ message: String) -> Result<Change, Refusal> { .failure(Refusal(message: message)) }
        guard let object = value as? [String: Any], let type = object["type"] as? String else {
            return refuse("change doit être un objet avec type.")
        }
        switch type {
        case "addRange":
            guard let raw = object["weekdays"] as? [Any], !raw.isEmpty, raw.count <= 7 else { return refuse("weekdays : de 1 à 7 jours.") }
            let days = raw.compactMap(integer)
            guard days.count == raw.count, Set(days).count == days.count, Set(days).isSubset(of: Set(1...7)) else {
                return refuse("weekdays : entiers de 1 (lundi) à 7 (dimanche), sans doublon.")
            }
            guard let start = (object["start"] as? String).flatMap(minute), start < 1_440 else { return refuse("start doit valoir HH:MM, de 00:00 à 23:59.") }
            guard let end = (object["end"] as? String).flatMap(minute) else { return refuse("end doit valoir HH:MM, de 00:00 à 24:00.") }
            let lock: BlockLock
            switch object["protection"] {
            case nil: lock = .free
            case let name as String where name == "none": lock = .free
            case let name as String where name == "password": lock = .password
            case let name as String where name == "locked":
                return refuse("Une plage « Verrouillé » se crée sur le Mac seulement.")
            default: return refuse("protection doit valoir none ou password.")
            }
            return .success(.addRange(weekdays: Set(days), start: start, end: end, lock: lock))
        case "removeRange":
            guard let id = (object["rangeId"] as? String).flatMap(UUID.init(uuidString:)) else { return refuse("rangeId manquant ou invalide.") }
            return .success(.removeRange(id))
        case "setQuota":
            guard let raw = object["quotaSecondsPerDay"] else { return refuse("quotaSecondsPerDay manquant (un nombre, ou null).") }
            if raw is NSNull { return .success(.setQuota(minutes: nil)) }
            guard let seconds = integer(raw), seconds % 60 == 0, quotaSeconds.contains(seconds) else {
                return refuse("quotaSecondsPerDay : un multiple de 60, de 60 à 43200, ou null.")
            }
            return .success(.setQuota(minutes: seconds / 60))
        default:
            return refuse("change.type doit valoir addRange, removeRange ou setQuota.")
        }
    }

    /// A JSON whole number (never a boolean, never 1.5).
    nonisolated static func integer(_ value: Any) -> Int? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              number.doubleValue == Double(number.intValue) else { return nil }
        return number.intValue
    }

    /// `HH:MM` → minutes since midnight, `24:00` included.
    nonisolated static func minute(_ text: String) -> Int? {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, parts.allSatisfy({ $0.count == 2 && $0.allSatisfy { $0.isASCII && $0.isNumber } }),
              let hour = Int(parts[0]), let minute = Int(parts[1]), minute < 60, hour < 24 || (hour == 24 && minute == 0) else { return nil }
        return hour * 60 + minute
    }
}
#endif
