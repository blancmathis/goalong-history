#if os(macOS)
import Combine
import Foundation

/// T-mobile L3b-1: one run as the phone gives it (contract `.orchestrateur/T-mobile/contrat-v2.md` §5 bis). Figures only:
/// no position, no track, no name of a place. Everything here was measured by the phone, never by this Mac.
struct PhoneRun: Codable, Equatable, Identifiable {
    /// What is left after the last whole kilometre.
    struct Rest: Codable, Equatable { var meters: Int; var seconds: Int }

    /// The phone's own identifier, the same everywhere.
    let id: String
    var start: Date
    var end: Date
    /// The phone's offset from UTC, in seconds: its hours and its day are those of where it was.
    var startOffset: Int
    var endOffset: Int
    /// Seconds, without the pauses: the duration shown.
    var seconds: Int
    /// Seconds, without the pauses nor the stops: the pace, as on the phone.
    var moving: Int
    /// Nil: the distance is not known.
    var meters: Int?
    /// A part of the distance is missing.
    var partial: Bool
    /// Nil: the altitude was not good enough.
    var climb: Int?
    /// Seconds of each whole kilometre.
    var splits: [Int]
    var last: Rest?
    /// « goalong », or the app that measured it.
    var source: String

    static let maximumSplits = 200
    static let goalong = "goalong"

    /// The day of its start, from 04:00 to 04:00 on the phone.
    var day: HabitDay { HabitDay(number: Int(((start.timeIntervalSince1970 + Double(startOffset) - 4 * 3_600) / 86_400).rounded(.down))) }
    /// Seconds per kilometre, to the nearest one, as on the phone and on the site. Nil under 100 m, or when the distance is
    /// not known.
    var pace: Int? { meters.flatMap { $0 >= 100 && moving > 0 ? (moving * 1_000 + $0 / 2) / $0 : nil } }

    /// On the phone's clock, where it was.
    static func hour(_ date: Date, _ offset: Int) -> String {
        let seconds = Int(date.timeIntervalSince1970.rounded(.down)) + offset
        return GoalongUIFormat.time(minuteOfDay: ((seconds % 86_400) + 86_400) % 86_400 / 60)
    }

    var isValid: Bool {
        !id.isEmpty && id.count <= 100 && end >= start && moving >= 0 && seconds >= moving && meters.map { $0 >= 0 } != false && climb.map { $0 >= 0 } != false
            && splits.count <= Self.maximumSplits && splits.allSatisfy { $0 > 0 }
    }
}

/// `Runs/runs.json`: the runs, and the identifiers of those that were removed. One that comes late does not come back.
struct PhoneRunBook: PageBook {
    static let current = 1
    var version = 1
    /// Oldest first.
    var runs: [PhoneRun] = []
    var removed: [String] = []

    var isValid: Bool {
        let ids = Set(runs.map(\.id))
        return ids.count == runs.count && runs.allSatisfy(\.isValid) && ids.isDisjoint(with: removed)
    }

    func run(_ id: String) -> PhoneRun? { runs.first { $0.id == id } }
    func runs(on day: HabitDay) -> [PhoneRun] { runs.filter { $0.day == day } }

    /// Adds it, or puts it in the place of the one with its identifier.
    mutating func put(_ run: PhoneRun) {
        runs.removeAll { $0.id == run.id }
        runs.insert(run, at: runs.firstIndex { ($0.start, $0.id) > (run.start, run.id) } ?? runs.count)
    }
    mutating func remove(_ id: String) {
        runs.removeAll { $0.id == id }
        if !removed.contains(id) { removed.append(id) }
    }
}

/// The runs received from the phone. One for the whole app. Nothing here is read by the blocks, the habits or the goals:
/// a run never opens a list (contract §6, rules 4 and 7).
@MainActor final class PhoneRuns: ObservableObject {
    static let shared = PhoneRuns(store: .standard(folder: "Runs", name: "runs"))
    /// Read by the Journal and by the link: the gallery puts its own here.
    static var current: PhoneRuns {
        #if DEBUG
        if let gallery { return gallery }
        #endif
        return shared
    }
    #if DEBUG
    static var gallery: PhoneRuns?
    #endif

    enum Change { case done, already, failed }

    @Published private(set) var book = PhoneRunBook()
    /// The file was damaged, or cannot be written: said beside the runs.
    @Published private(set) var notice: String?
    @Published var undo: PageUndo?
    /// True while the file belongs to a later version, or could not be read: nothing is written.
    private(set) var isReadOnly = false
    private let store: PageFileStore<PhoneRunBook>
    /// The run that « Annuler » would put back.
    private var undone: String?

    init(store: PageFileStore<PhoneRunBook>) {
        self.store = store
        do {
            let loaded = try store.load()
            book = loaded.book
            switch loaded.origin {
            case .file, .none: break
            case .previous: notice = "Le fichier de tes courses était abîmé. Voici la copie d’avant ; l’autre est gardée à côté."
            case .lost: notice = "Le fichier de tes courses était abîmé. Il est gardé à côté ; elles sont toujours sur ton téléphone."
            }
        } catch {
            isReadOnly = true
            notice = error as? PageFileStore<PhoneRunBook>.Failure == .newer
                ? "Tes courses ont été écrites par une version plus récente de Goalong. Mets Goalong à jour pour les voir."
                : "Goalong n’a pas pu lire tes courses. Le fichier n’a pas été touché."
        }
    }

    // MARK: From the phone

    /// A run that was removed does not come back; the same one again changes nothing; another one with its identifier takes
    /// its place.
    func add(_ run: PhoneRun) -> Change {
        guard !isReadOnly else { return .failed }
        guard !book.removed.contains(run.id), book.run(run.id) != run else { return .already }
        return change { $0.put(run) } ? .done : .failed
    }
    /// The identifier is kept, also when the run never came.
    func remove(_ id: String) -> Change {
        guard !isReadOnly else { return .failed }
        let isHere = book.run(id) != nil
        guard change({ $0.remove(id) }) else { return .failed }
        if undone == id { undo = nil; undone = nil }
        return isHere ? .done : .already
    }

    // MARK: On the Mac

    /// Taken off this Mac only: the phone keeps it, and does not send it back here.
    func takeOff(_ run: PhoneRun) {
        guard change({ $0.remove(run.id) }) else { return }
        undone = run.id
        undo = PageUndo(text: "Course de \(PhoneRun.hour(run.start, run.startOffset)) retirée de ce Mac.") { [weak self] in
            guard let self, self.undone == run.id else { return }
            self.undone = nil
            self.change { book in
                book.removed.removeAll { $0 == run.id }
                book.put(run)
            }
        }
    }

    /// False: nothing was saved, and the page says it.
    @discardableResult private func change(_ edit: (inout PhoneRunBook) -> Void) -> Bool {
        guard !isReadOnly else { return false }
        var next = book
        edit(&next)
        guard next != book else { return true }
        do { try store.save(next) } catch {
            notice = Self.unsaved
            return false
        }
        if notice == Self.unsaved { notice = nil }
        book = next
        return true
    }
    private static let unsaved = "Goalong n’a pas pu enregistrer ce changement. Rien n’a été perdu ; réessaie."
}
#endif
