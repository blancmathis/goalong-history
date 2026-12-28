#if os(macOS)
import Darwin
import Foundation

/// T-mobile D1: one gesture of a phone (contract v2 §5), read and checked.
struct PhoneLinkAction {
    /// Made once by the phone and kept at each try. Something created takes it as its own identifier.
    let id: UUID
    let type: String
    let at: Date
    /// The print of the object the phone showed; nil when it sent none.
    let base: String?
    let args: [String: Any]

    /// Mandatory except for something added.
    func requiredBase() throws -> String {
        guard let base else { throw PhoneLinkRefusal(.badRequest, "base manquant : envoyez l’empreinte de l’objet affiché.") }
        return base
    }
    func uuid(_ key: String) throws -> UUID {
        guard let value = PhoneLinkJSON.uuid(args[key]) else { throw PhoneLinkRefusal(.badRequest, "\(key) (uuid) manquant ou invalide.") }
        return value
    }
    func day(_ key: String) throws -> HabitDay {
        guard let value = (args[key] as? String).flatMap(HabitDay.init(key:)) else { throw PhoneLinkRefusal(.badRequest, "\(key) doit être une date AAAA-MM-JJ.") }
        return value
    }
    /// A text, cleaned: nil when it is not sent, empty when it is blank or null. Too long is refused, never cut.
    @MainActor static func words(_ key: String, in args: [String: Any], maximum: Int) throws -> String? {
        guard let raw = args[key] else { return nil }
        if raw is NSNull { return "" }
        guard let text = raw as? String else { throw PhoneLinkRefusal(.badRequest, "\(key) doit être un texte.") }
        let clean = PhoneLinkService.cleanText(text, maximum: maximum + 1) ?? ""
        guard clean.count <= maximum else { throw PhoneLinkRefusal(.badRequest, "\(key) : \(maximum) caractères au plus.") }
        return clean
    }
    @MainActor func words(_ key: String, maximum: Int) throws -> String? { try Self.words(key, in: args, maximum: maximum) }
}

struct PhoneLinkActionResult {
    /// False: the state asked was already there, nothing was written.
    var applied = true
    /// The object's print after the action.
    var rev: String?
    var undoUntil: Date?
    var result: [String: Any] = [:]
    /// The pages whose tag the answer carries.
    var pages: [String] = []
}

/// One type of action. `perform` checks and applies in one go, without `await` between the two, and is without effect
/// when the state asked is already there (the Mac may stop after applying and before noting). Throws `PhoneLinkRefusal`.
struct PhoneLinkActionType {
    let name: String
    let right: PhoneLinkRight
    /// How long a phone without its Mac may keep it; nil = it is never late (60 s).
    let keeps: TimeInterval?
    let perform: @MainActor (PhoneLinkAction) async throws -> PhoneLinkActionResult

    static let day: TimeInterval = 86_400
    static let live: TimeInterval = 60
}

/// `POST /v2/actions`: each gesture is done once. The answer is noted in `PhoneLink/actions.json` and given again to
/// the same `id` with the same body.
@MainActor final class PhoneLinkActions {
    struct Entry: Codable, Equatable {
        var device: String
        var id: String
        /// SHA-256 of the body, keys in order.
        var body: String
        var at: Date
        var status: Int
        var response: Data
    }
    struct Book: Codable, Equatable { var schema = 1; var entries: [Entry] = [] }

    static let kept: TimeInterval = 8 * 86_400
    static let perDevice = 500
    /// A phone's clock may run ahead by this much.
    static let ahead: TimeInterval = 300

    let types: [String: PhoneLinkActionType]
    private let file: URL?
    private let clock: () -> Date
    private let timeZone: () -> TimeZone
    private var loaded: Book?
    private let writer = PhoneLinkActionWriter()
    private var revision = 0
    private var running: [String: (body: String, task: Task<PhoneLinkResponse, Never>)] = [:]

    init(types: [PhoneLinkActionType], journal: URL?, clock: @escaping () -> Date, timeZone: @escaping () -> TimeZone) {
        self.types = Dictionary(types.map { ($0.name, $0) }) { first, _ in first }
        file = journal; self.clock = clock; self.timeZone = timeZone
    }

    func answer(_ request: PhoneLinkRequest, device: PhoneLinkDevice, tag: @escaping @MainActor (String) async -> String?) async -> PhoneLinkResponse {
        guard let body = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any] else { return .error(.badRequest, "JSON attendu.") }
        // Never tried, never noted.
        guard !PhoneLinkJSON.holds(key: "password", in: body) else {
            return .error(.badRequest, "Aucune action ne prend de mot de passe : passez par /v1/requests.")
        }
        guard let rawID = body["id"] as? String, let id = UUID(uuidString: rawID) else { return .error(.badRequest, "id (uuid) manquant ou invalide.") }
        guard let name = body["type"] as? String else { return .error(.badRequest, "type manquant.") }
        guard let type = types[name] else { return .error(.notFound, "Action inconnue sur ce Mac : mettez Goalong à jour.") }
        guard device.shares(type.right) else { return .error(.needsMac, "Partage coupé pour ce téléphone : autorisez-le sur le Mac.") }
        guard let at = (body["at"] as? String).flatMap(PhoneLinkJSON.date) else { return .error(.badRequest, "at doit être une date ISO 8601.") }
        guard let args = body["args"] as? [String: Any] else { return .error(.badRequest, "args manquant.") }

        let print = PhoneLinkSecrets.tokenHash(String(decoding: PhoneLinkJSON.data(body), as: UTF8.self))
        let key = id.uuidString.lowercased(), place = device.id + "/" + key
        let reused = PhoneLinkResponse.error(.badRequest, "Cet id a déjà servi à une autre action.")
        // The same gesture again while the first is being done: one answer for both.
        if let twin = running[place] { return twin.body == print ? await twin.task.value : reused }
        if let old = book.entries.first(where: { $0.device == device.id && $0.id == key }) {
            return old.body == print ? PhoneLinkResponse(status: old.status, body: old.response) : reused
        }
        let now = clock()
        guard at.timeIntervalSince(now) <= Self.ahead else { return .error(.badRequest, "at est dans le futur : vérifiez l’heure du téléphone.") }
        // `at` is the phone's hour, at most 5 min ahead here: a Mac set back never holds a gesture back.
        guard at.addingTimeInterval(type.keeps ?? PhoneLinkActionType.live) >= now else {
            return .error(.expired, "Geste trop ancien : rien n’a été appliqué.")
        }
        let base = (body["base"] as? String) ?? PhoneLinkJSON.double(body["base"]).flatMap { Int(exactly: $0) }.map(String.init)
        let action = PhoneLinkAction(id: id, type: name, at: at, base: base, args: args)
        let task = Task { @MainActor in
            let response = await self.perform(type, action, rawID: rawID, tag: tag)
            if Self.isNoted(response.status) {
                await self.note(Entry(device: device.id, id: key, body: print, at: now, status: response.status, response: response.body))
            }
            return response
        }
        running[place] = (print, task)
        let response = await task.value
        running[place] = nil
        return response
    }

    private func perform(_ type: PhoneLinkActionType, _ action: PhoneLinkAction, rawID: String, tag: @MainActor (String) async -> String?) async -> PhoneLinkResponse {
        do {
            let value = try await type.perform(action)
            var tags: [String: String] = [:]
            for page in value.pages { tags[page] = await tag(page) }
            return .json(["id": rawID, "status": value.applied ? "applied" : "already", "rev": PhoneLinkJSON.orNull(value.rev), "tags": tags,
                          "undoUntil": PhoneLinkJSON.orNull(value.undoUntil.map { PhoneLinkJSON.iso($0, timeZone()) }), "result": value.result])
        } catch let refusal as PhoneLinkRefusal { return refusal.response }
        catch { return .error(.disabled, "Le Mac n’a pas pu appliquer ce geste. Réessayez.") }
    }

    /// Done, or refused for good. The rest (400, 403, 503) changed nothing and may be tried again.
    static func isNoted(_ status: Int) -> Bool { [200, 404, 409].contains(status) }

    // MARK: The journal

    var book: Book {
        if let loaded { return loaded }
        let value = load()
        loaded = value
        return value
    }

    private func note(_ entry: Entry) async {
        var next = book
        next.entries.append(entry)
        next.entries = Self.pruned(next.entries, now: clock())
        await keep(next)
    }

    /// 8 days, and the 500 latest of each device.
    static func pruned(_ entries: [Entry], now: Date) -> [Entry] {
        var count: [String: Int] = [:]
        return entries.reversed().filter { entry in
            guard now.throttleElapsed(since: entry.at) < kept else { return false }
            count[entry.device, default: 0] += 1
            return count[entry.device, default: 0] <= perDevice
        }.reversed()
    }

    /// The device was removed: its gestures go with it.
    func forget(deviceID: String) {
        let next = Book(entries: book.entries.filter { $0.device != deviceID })
        guard next != book else { return }
        Task { await keep(next) }
    }

    /// In memory first. A disk that refuses loses only the memory of the answer: every action is without effect twice.
    private func keep(_ next: Book) async {
        loaded = next
        revision += 1
        if let file { await writer.write(next, to: file, revision: revision) }
    }

    /// An unreadable journal is set aside, never erased.
    private func load() -> Book {
        guard let file else { return Book() }
        var info = stat()
        guard lstat(file.path, &info) == 0 else { return Book() }
        guard info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(), info.st_size <= 64 * 1_048_576,
              let data = FileManager.default.contents(atPath: file.path),
              let value = try? PhoneLinkStore.decoder.decode(Book.self, from: data), value.schema == 1 else {
            let aside = file.deletingLastPathComponent().appendingPathComponent("actions.damaged-\(Int(clock().timeIntervalSince1970)).json")
            _ = rename(file.path, aside.path)
            return Book()
        }
        return value
    }
}

/// Writes the journal off the main thread, the latest version last.
actor PhoneLinkActionWriter {
    private var written = 0
    func write(_ book: PhoneLinkActions.Book, to file: URL, revision: Int) {
        guard revision > written, let data = try? PhoneLinkStore.encoder.encode(book) else { return }
        written = revision
        try? PhoneLinkStore.write(data, to: file)
    }
}
#endif
