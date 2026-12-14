import Darwin
import Foundation
import CoreFoundation

/// Temps d’écran d’un autre appareil, importé par la CLI ou par la liaison téléphone.
/// Rangement : `<root>/device-usage/<appareil>/<jour>.json` (dossiers 0700, fichiers 0600), un fichier par jour.
public struct GoalongDeviceUsageDevice: Codable, Equatable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var platform: String
    public init(id: String, name: String, platform: String) { self.id = id; self.name = name; self.platform = platform }
}
public struct GoalongDeviceUsageHour: Codable, Equatable, Sendable { public var hour: Int; public var seconds: Double }
public struct GoalongDeviceUsageApp: Codable, Equatable, Sendable {
    public var package: String; public var label: String; public var seconds: Double; public var opens: Int
}
public struct GoalongDeviceUsageSite: Codable, Equatable, Sendable { public var host: String; public var seconds: Double }
public struct GoalongDeviceUsageNotification: Codable, Equatable, Sendable { public var package: String; public var count: Int }
public struct GoalongDeviceUsageList: Codable, Equatable, Sendable { public var listId: UUID; public var seconds: Double }

/// One imported day of one device, as stored.
public struct GoalongDeviceUsageDay: Codable, Equatable, Sendable {
    public var schema = 1
    public var device: GoalongDeviceUsageDevice
    public var day: String
    public var generatedAt: String?
    public var timeZone: String?
    public var importedAt: String
    public var screenOnSeconds: Double
    public var pickups: Int
    public var hours: [GoalongDeviceUsageHour]
    public var apps: [GoalongDeviceUsageApp]
    public var sites: [GoalongDeviceUsageSite]
    public var notifications: [GoalongDeviceUsageNotification]
    public var listUsage: [GoalongDeviceUsageList]
    public var importedDate: Date? { ISO8601DateFormatter().date(from: importedAt) }
    public var notificationCount: Int { notifications.reduce(0) { $0 + $1.count } }
}

public struct GoalongDeviceUsageImport: Equatable, Sendable {
    public var device: GoalongDeviceUsageDevice
    public var days: [GoalongDeviceUsageDay]
}

/// `device-usage import` answer: `{"days":8,"device":"pixel-11","ok":true}`.
public struct GoalongDeviceUsageImportResult: Encodable, Equatable {
    public let ok: Bool
    public let device: String
    public let days: Int
    public init(ok: Bool, device: String, days: Int) { self.ok = ok; self.device = device; self.days = days }
}

public enum GoalongDeviceUsageError: Error, CustomStringConvertible, LocalizedError, Equatable {
    case invalid(String)
    case storage(String)
    public var description: String {
        switch self { case .invalid(let m): return "Fichier d’usage invalide : \(m)"; case .storage(let m): return m }
    }
    public var errorDescription: String? { description }
}

public enum GoalongDeviceUsageFile {
    public static let maximumBytes = 8 * 1024 * 1024
    public static let maximumDaySeconds: Double = 25 * 3600
    /// The Mac's own key in `usedSecondsByDevice`: never a device id.
    public static let reservedIDs: Set<String> = ["mac", "total"]

    public static func read(file: URL, importedAt: Date = Date()) throws -> GoalongDeviceUsageImport { // wall: import time, shown only
        let handle: FileHandle
        do { handle = try FileHandle(forReadingFrom: file) } catch { throw GoalongDeviceUsageError.invalid("fichier illisible.") }
        defer { try? handle.close() }
        guard let data = try handle.read(upToCount: maximumBytes + 1), data.count <= maximumBytes else {
            throw GoalongDeviceUsageError.invalid("fichier vide ou plus grand que 8 Mo.")
        }
        return try parse(data, importedAt: importedAt)
    }

    /// Validates everything before anything is written. Unknown fields are ignored; an absent field is 0 or empty.
    public static func parse(_ data: Data, importedAt: Date = Date()) throws -> GoalongDeviceUsageImport { // wall: import time, shown only
        func fail(_ message: String) -> GoalongDeviceUsageError { .invalid(message) }
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw fail("JSON attendu (un objet).") }
        guard let schema = integer(root["schema"]), schema == 1 else { throw fail("schema doit valoir 1.") }
        guard let rawDevice = root["device"] as? [String: Any], let id = rawDevice["id"] as? String, validDeviceID(id) else {
            throw fail("device.id manquant ou invalide (a-z, 0-9, . _ -, 64 caractères au plus).")
        }
        let name = try optionalText(rawDevice["name"], field: "device.name", maximum: 100) ?? id
        let platform = try optionalText(rawDevice["platform"], field: "device.platform", maximum: 20) ?? "android"
        guard platform.range(of: #"^[a-z0-9]+$"#, options: .regularExpression) != nil else { throw fail("device.platform invalide.") }
        let device = GoalongDeviceUsageDevice(id: id, name: name, platform: platform)
        let generatedAt = try optionalText(root["generatedAt"], field: "generatedAt", maximum: 64)
        let timeZone = try optionalText(root["timeZone"], field: "timeZone", maximum: 64)
        guard let rawDays = root["days"] as? [Any], (1...31).contains(rawDays.count) else { throw fail("days doit contenir de 1 à 31 jours.") }
        let stamp = ISO8601DateFormatter().string(from: importedAt)
        var days: [GoalongDeviceUsageDay] = [], seen = Set<String>()
        for raw in rawDays {
            guard let value = raw as? [String: Any], let day = value["day"] as? String, validDay(day) else { throw fail("jour invalide (AAAA-MM-JJ).") }
            guard seen.insert(day).inserted else { throw fail("jour \(day) en double.") }
            let screen = try seconds(value["screenOnSeconds"], field: "\(day) screenOnSeconds")
            let pickups = try count(value["pickups"], field: "\(day) pickups", maximum: 100_000)
            var hours: [GoalongDeviceUsageHour] = [], hourSeen = Set<Int>()
            for item in try rows(value["hours"], field: "\(day) hours", maximum: 24) {
                guard let hour = integer(item["hour"]), (0...23).contains(hour), hourSeen.insert(hour).inserted else { throw fail("\(day) : heure invalide ou en double.") }
                hours.append(.init(hour: hour, seconds: try seconds(item["seconds"], field: "\(day) heure \(hour)", maximum: 3600)))
            }
            var apps: [GoalongDeviceUsageApp] = [], packages = Set<String>()
            for item in try rows(value["apps"], field: "\(day) apps", maximum: 2000) {
                guard let package = item["package"] as? String, validPackage(package), packages.insert(package).inserted else { throw fail("\(day) : app sans package valide, ou en double.") }
                let label = try optionalText(item["label"], field: "\(day) label", maximum: 200) ?? package
                apps.append(.init(package: package, label: label, seconds: try seconds(item["seconds"], field: "\(day) \(package)"),
                                  opens: try count(item["opens"], field: "\(day) \(package) opens", maximum: 100_000)))
            }
            var sites: [GoalongDeviceUsageSite] = [], hosts = Set<String>()
            for item in try rows(value["sites"], field: "\(day) sites", maximum: 2000) {
                guard let host = item["host"] as? String, validHost(host), hosts.insert(host).inserted else { throw fail("\(day) : site invalide (hôte seul, sans chemin) ou en double.") }
                sites.append(.init(host: host, seconds: try seconds(item["seconds"], field: "\(day) \(host)")))
            }
            var notifications: [GoalongDeviceUsageNotification] = [], notified = Set<String>()
            for item in try rows(value["notifications"], field: "\(day) notifications", maximum: 2000) {
                guard let package = item["package"] as? String, validPackage(package), notified.insert(package).inserted else { throw fail("\(day) : notification sans package valide, ou en double.") }
                notifications.append(.init(package: package, count: try count(item["count"], field: "\(day) \(package) count", maximum: 1_000_000)))
            }
            var lists: [GoalongDeviceUsageList] = [], listSeen = Set<UUID>()
            for item in try rows(value["listUsage"], field: "\(day) listUsage", maximum: 500) {
                guard let raw = item["listId"] as? String, let listID = UUID(uuidString: raw), listSeen.insert(listID).inserted else { throw fail("\(day) : listId invalide ou en double.") }
                lists.append(.init(listId: listID, seconds: try seconds(item["seconds"], field: "\(day) liste \(raw)")))
            }
            days.append(.init(device: device, day: day, generatedAt: generatedAt, timeZone: timeZone, importedAt: stamp,
                              screenOnSeconds: screen, pickups: pickups, hours: hours.sorted { $0.hour < $1.hour },
                              apps: apps.sorted { ($0.seconds, $1.package) > ($1.seconds, $0.package) },
                              sites: sites.sorted { ($0.seconds, $1.host) > ($1.seconds, $0.host) },
                              notifications: notifications.sorted { ($0.count, $1.package) > ($1.count, $0.package) },
                              listUsage: lists.sorted { $0.listId.uuidString < $1.listId.uuidString }))
        }
        return GoalongDeviceUsageImport(device: device, days: days.sorted { $0.day < $1.day })
    }

    static func integer(_ value: Any?) -> Int? {
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
        let v = n.doubleValue
        guard v.isFinite, v.rounded() == v, abs(v) < 1e12 else { return nil }
        return Int(v)
    }
    static func seconds(_ value: Any?, field: String, maximum: Double = maximumDaySeconds) throws -> Double {
        guard let value, !(value is NSNull) else { return 0 }
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite,
              n.doubleValue >= 0, n.doubleValue <= maximum else { throw GoalongDeviceUsageError.invalid("\(field) : nombre de secondes entre 0 et \(Int(maximum)) attendu.") }
        return n.doubleValue
    }
    static func count(_ value: Any?, field: String, maximum: Int) throws -> Int {
        guard let value, !(value is NSNull) else { return 0 }
        guard let n = integer(value), n >= 0, n <= maximum else { throw GoalongDeviceUsageError.invalid("\(field) : entier entre 0 et \(maximum) attendu.") }
        return n
    }
    static func rows(_ value: Any?, field: String, maximum: Int) throws -> [[String: Any]] {
        guard let value, !(value is NSNull) else { return [] }
        guard let array = value as? [Any], array.count <= maximum else { throw GoalongDeviceUsageError.invalid("\(field) : liste de \(maximum) éléments au plus attendue.") }
        return try array.map { item in
            guard let object = item as? [String: Any] else { throw GoalongDeviceUsageError.invalid("\(field) : objet attendu.") }
            return object
        }
    }
    static func optionalText(_ value: Any?, field: String, maximum: Int) throws -> String? {
        guard let value, !(value is NSNull) else { return nil }
        guard let text = value as? String else { throw GoalongDeviceUsageError.invalid("\(field) : texte attendu.") }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= maximum, trimmed.rangeOfCharacter(from: .controlCharacters) == nil else {
            throw GoalongDeviceUsageError.invalid("\(field) : texte de 1 à \(maximum) caractères attendu.")
        }
        return trimmed
    }
    public static func validDeviceID(_ id: String) -> Bool {
        id.range(of: #"^[a-z0-9][a-z0-9._-]{0,63}$"#, options: .regularExpression) != nil && !reservedIDs.contains(id)
    }
    static func validPackage(_ value: String) -> Bool {
        value.range(of: #"^[A-Za-z0-9_][A-Za-z0-9_.]{0,254}$"#, options: .regularExpression) != nil
    }
    static func validHost(_ value: String) -> Bool {
        value.range(of: #"^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)*$"#, options: .regularExpression) != nil && value.count <= 253
    }
    public static func validDay(_ day: String) -> Bool {
        guard day.range(of: #"^[0-9]{4}-[0-9]{2}-[0-9]{2}$"#, options: .regularExpression) != nil else { return false }
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return false }
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        guard let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { return false }
        let back = calendar.dateComponents([.year, .month, .day], from: date)
        return back.year == parts[0] && back.month == parts[1] && back.day == parts[2]
    }
    /// `yyyy-MM-dd` of `date` in `calendar` (the local day, as the phone writes it).
    public static func dayString(_ date: Date, calendar: Calendar = .autoupdatingCurrent) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}

public enum GoalongDeviceUsageStore {
    public static let directoryName = "device-usage"

    /// Validate every destination and stage all days before replacing the first one. Each rename is atomic.
    @discardableResult
    public static func save(_ value: GoalongDeviceUsageImport, root: URL) throws -> Int {
        guard GoalongDeviceUsageFile.validDeviceID(value.device.id) else { throw GoalongDeviceUsageError.invalid("device.id invalide.") }
        let base = root.appendingPathComponent(directoryName, isDirectory: true)
        let folder = base.appendingPathComponent(value.device.id, isDirectory: true)
        try ensureDirectory(root, create: false)
        try ensureDirectory(base, create: true)
        try ensureDirectory(folder, create: true)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        var staged: [(temporary: URL, final: URL)] = []
        defer { for item in staged { unlink(item.temporary.path) } }
        for day in value.days {
            guard day.device == value.device, GoalongDeviceUsageFile.validDay(day.day) else { throw GoalongDeviceUsageError.invalid("jour invalide.") }
            let final = folder.appendingPathComponent(day.day + ".json")
            var info = stat()
            if lstat(final.path, &info) == 0 {
                guard info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(),
                      info.st_flags & UInt32(UF_IMMUTABLE | SF_IMMUTABLE | UF_APPEND | SF_APPEND) == 0 else {
                    throw GoalongDeviceUsageError.storage("Remplacement impossible de \(final.lastPathComponent). Aucun jour modifié.")
                }
            } else if errno != ENOENT {
                throw GoalongDeviceUsageError.storage("Vérification impossible de \(final.lastPathComponent). Aucun jour modifié.")
            }
            let data = try encoder.encode(day)
            guard data.count <= GoalongDeviceUsageFile.maximumBytes else {
                throw GoalongDeviceUsageError.invalid("Le jour \(day.day) dépasse la taille maximale une fois enregistré.")
            }
            let temporary = folder.appendingPathComponent(".tmp-\(UUID().uuidString)")
            let fd = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
            guard fd >= 0 else { throw GoalongDeviceUsageError.storage("Écriture impossible dans \(folder.path).") }
            staged.append((temporary, final))
            defer { close(fd) }
            let ok = data.withUnsafeBytes { bytes -> Bool in
                var offset = 0
                while offset < bytes.count {
                    let n = Darwin.write(fd, bytes.baseAddress!.advanced(by: offset), bytes.count - offset)
                    if n < 0, errno == EINTR { continue }
                    guard n > 0 else { return false }; offset += n
                }
                return true
            }
            guard ok, fsync(fd) == 0 else { throw GoalongDeviceUsageError.storage("Écriture impossible (disque plein ?) : rien n’a été modifié.") }
        }
        for item in staged where rename(item.temporary.path, item.final.path) != 0 {
            throw GoalongDeviceUsageError.storage("Remplacement impossible de \(item.final.lastPathComponent).")
        }
        staged.removeAll()
        return value.days.count
    }

    /// Every stored device, by id (folders whose name is a valid device id).
    public static func deviceIDs(root: URL) -> [String] {
        let base = root.appendingPathComponent(directoryName, isDirectory: true)
        guard (try? ensureDirectory(base, create: false)) != nil,
              let names = try? FileManager.default.contentsOfDirectory(atPath: base.path) else { return [] }
        return names.filter { id in
            GoalongDeviceUsageFile.validDeviceID(id)
                && (try? ensureDirectory(base.appendingPathComponent(id, isDirectory: true), create: false)) != nil
        }.sorted()
    }

    /// A valid import can later be damaged on disk. Check the same numeric bounds before adding
    /// counts, converting seconds to integers or using them for chart geometry and quota totals.
    private static func readDay(_ url: URL, deviceID: String, day: String) -> GoalongDeviceUsageDay? {
        guard let data = readSmall(url), let value = try? JSONDecoder().decode(GoalongDeviceUsageDay.self, from: data),
              value.schema == 1, value.device.id == deviceID, value.day == day else { return nil }
        let duration = 0...GoalongDeviceUsageFile.maximumDaySeconds
        guard duration.contains(value.screenOnSeconds), (0...100_000).contains(value.pickups),
              value.hours.count <= 24, value.hours.allSatisfy({ (0...23).contains($0.hour) && (0...3600).contains($0.seconds) }),
              value.apps.count <= 2000, value.apps.allSatisfy({ duration.contains($0.seconds) && (0...100_000).contains($0.opens) }),
              value.sites.count <= 2000, value.sites.allSatisfy({ duration.contains($0.seconds) }),
              value.notifications.count <= 2000, value.notifications.allSatisfy({ (0...1_000_000).contains($0.count) }),
              value.listUsage.count <= 500, value.listUsage.allSatisfy({ duration.contains($0.seconds) }) else { return nil }
        return value
    }

    /// The day of every stored device. An unreadable or foreign file is skipped, never trusted.
    public static func days(on day: String, root: URL) -> [GoalongDeviceUsageDay] {
        guard GoalongDeviceUsageFile.validDay(day) else { return [] }
        let base = root.appendingPathComponent(directoryName, isDirectory: true)
        return deviceIDs(root: root).compactMap { id in
            let url = base.appendingPathComponent(id, isDirectory: true).appendingPathComponent(day + ".json")
            return readDay(url, deviceID: id, day: day)
        }
    }

    /// The latest readable name of each device. A damaged day must not hide the rest of the archive.
    /// Callers that already have a day's record can avoid opening the same file a second time.
    public static func knownDevices(root: URL, excluding: Set<String> = []) -> [GoalongDeviceUsageDevice] {
        let base = root.appendingPathComponent(directoryName, isDirectory: true)
        return deviceIDs(root: root).compactMap { id in
            guard !excluding.contains(id) else { return nil }
            let folder = base.appendingPathComponent(id, isDirectory: true)
            guard let files = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return nil }
            for file in files.sorted(by: >) where file.hasSuffix(".json") {
                let day = String(file.dropLast(5))
                if GoalongDeviceUsageFile.validDay(day),
                   let record = readDay(folder.appendingPathComponent(file), deviceID: id, day: day) { return record.device }
            }
            return nil
        }
    }

    /// Seconds per quota list and device for `day`: `[deviceID: [listID: seconds]]`.
    public static func listSeconds(on day: String, root: URL) -> [String: [UUID: Double]] {
        listSeconds(days(on: day, root: root))
    }
    public static func listSeconds(_ days: [GoalongDeviceUsageDay]) -> [String: [UUID: Double]] {
        var result: [String: [UUID: Double]] = [:]
        for day in days { result[day.device.id] = Dictionary(day.listUsage.map { ($0.listId, $0.seconds) }, uniquingKeysWith: max) }
        return result
    }

    /// T-c1 G: one phone can be imported under two ids (read over adb, then by its own app; an app installed again
    /// gets a new id). Same platform and same name (letters and digits, any case) = one physical device.
    public static func physicalDeviceKey(_ device: GoalongDeviceUsageDevice) -> String {
        let name = device.name.lowercased().filter { $0.isLetter || $0.isNumber }
        return device.platform + "/" + (name.isEmpty ? device.id : name)
    }

    /// The imports of one local day, one per physical device: the last import stands for it; each quota list, and
    /// the screen time, count once, at the highest value of its imports. A shared quota only goes up within a day:
    /// the same phone added twice would stay counted twice until midnight.
    public static func onePerDevice(_ days: [GoalongDeviceUsageDay]) -> [GoalongDeviceUsageDay] {
        var order: [String] = [], groups: [String: [GoalongDeviceUsageDay]] = [:]
        for day in days {
            let key = physicalDeviceKey(day.device)
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(day)
        }
        return order.compactMap { key in
            guard let group = groups[key], var merged = group.max(by: { ($0.importedAt, $0.device.id) < ($1.importedAt, $1.device.id) }) else { return nil }
            guard group.count > 1 else { return merged }
            var lists: [UUID: Double] = [:]
            for item in group.flatMap(\.listUsage) { lists[item.listId] = max(lists[item.listId] ?? 0, item.seconds) }
            merged.listUsage = lists.map { GoalongDeviceUsageList(listId: $0.key, seconds: $0.value) }.sorted { $0.listId.uuidString < $1.listId.uuidString }
            merged.screenOnSeconds = group.map(\.screenOnSeconds).max() ?? merged.screenOnSeconds
            return merged
        }
    }

    private static func readSmall(_ url: URL) -> Data? {
        let fd = open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(),
              info.st_size > 0, info.st_size <= GoalongDeviceUsageFile.maximumBytes else { return nil }
        guard let data = try? file.read(upToCount: Int(info.st_size)), data.count == info.st_size else { return nil }
        return data
    }

    private static func ensureDirectory(_ url: URL, create: Bool) throws {
        var info = stat()
        if lstat(url.path, &info) != 0 {
            guard create, mkdir(url.path, 0o700) == 0 || errno == EEXIST else {
                throw GoalongDeviceUsageError.storage("Dossier indisponible : \(url.path).")
            }
            guard lstat(url.path, &info) == 0 else { throw GoalongDeviceUsageError.storage("Dossier indisponible : \(url.path).") }
        }
        guard info.st_mode & S_IFMT == S_IFDIR, info.st_uid == getuid() else {
            throw GoalongDeviceUsageError.storage("\(url.path) n’est pas un dossier à vous (lien refusé).")
        }
    }
}
