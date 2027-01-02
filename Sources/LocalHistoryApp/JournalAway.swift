#if os(macOS)
import Foundation
import LocalHistoryCore

/// What the person says of one time away from the screen. Said by them, measured by nobody: no total reads it.
struct JournalAwayNote: Codable, Equatable {
    var start: Date
    var end: Date
    var text: String
    /// The goal it counts for, if they want one.
    var goal: UUID?
}

/// The names of the times away: `Journal/away.json`. A Goalong that does not know it never touches it.
struct JournalAwayBook: PageBook {
    static let current = 1
    var version = Self.current
    /// The oldest first.
    var notes: [JournalAwayNote] = []

    var isValid: Bool { notes.allSatisfy { $0.end > $0.start } }

    /// A gap read again can begin or end a little elsewhere: the name stays when both share at least half of each other.
    private static func shared(_ note: JournalAwayNote, _ start: Date, _ end: Date) -> TimeInterval? {
        let common = min(note.end, end).timeIntervalSince(max(note.start, start))
        let longest = max(note.end.timeIntervalSince(note.start), end.timeIntervalSince(start))
        return common > 0 && common * 2 >= longest ? common : nil
    }
    func note(_ gap: GoalongDayBlocks.Gap) -> JournalAwayNote? {
        var best: (note: JournalAwayNote, common: TimeInterval)?
        for note in notes {
            guard let common = Self.shared(note, gap.start, gap.end), common > best?.common ?? 0 else { continue }
            best = (note, common)
        }
        return best?.note
    }
    /// One name per gap: the one before is replaced.
    mutating func put(_ note: JournalAwayNote) {
        notes.removeAll { Self.shared($0, note.start, note.end) != nil }
        notes.append(note)
        notes.sort { $0.start < $1.start }
    }
    mutating func remove(_ gap: GoalongDayBlocks.Gap) { notes.removeAll { Self.shared($0, gap.start, gap.end) != nil } }
}

/// The words, and which gaps can be named. Pure, tested.
enum JournalAway {
    static let limit = 60
    static let ask = "Nommer le temps hors écran"
    static let mine = "noté par toi"

    static func rowID(_ start: Date) -> String { "away|\(start.timeIntervalSinceReferenceDate)" }
    static func fieldID(_ start: Date) -> String { "away-field|\(start.timeIntervalSinceReferenceDate)" }

    /// One line, sixty characters at most; nil when nothing is said.
    static func clean(_ raw: String) -> String? {
        let words = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let text = String(words.prefix(limit)).trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : text
    }
    /// Away from the screen only: neither private time, nor a pause, nor a recording that was off.
    static func gaps(_ rows: [GoalongDayBlocks.Row]) -> [GoalongDayBlocks.Gap] {
        rows.compactMap { row in
            guard case let .gap(gap) = row, gap.kind == .away else { return nil }
            return gap
        }
    }
    static func unnamed(_ rows: [GoalongDayBlocks.Row], _ book: JournalAwayBook) -> [GoalongDayBlocks.Gap] {
        gaps(rows).filter { book.note($0) == nil }
    }
    /// « 2 moments à nommer »
    static func title(_ count: Int) -> String { FrenchCount.count(count, "moment", "moments") + " à nommer" }
    /// By the start of its gap, for the band.
    static func names(_ rows: [GoalongDayBlocks.Row], _ book: JournalAwayBook) -> [Date: String] {
        var names: [Date: String] = [:]
        for gap in gaps(rows) { if let note = book.note(gap) { names[gap.start] = "\(note.text) (\(mine))" } }
        return names
    }
    /// The search of the day finds a name the person wrote.
    static func matches(_ row: GoalongDayBlocks.Row, _ raw: String, _ book: JournalAwayBook) -> Bool {
        let query = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, let gap = gaps([row]).first, let note = book.note(gap) else { return false }
        return note.text.localizedStandardContains(query)
    }
}

/// What is being typed in the row of a gap.
struct JournalAwayDraft: Equatable {
    var text = ""
    var goal: UUID?
    /// The disk refused it: said under the field, nothing typed is lost.
    var refused = false
}

/// The names given to the times away, and their file. One for the whole app.
@MainActor final class JournalAwayCenter: ObservableObject {
    static let shared = JournalAwayCenter(store: .standard(folder: "Journal", name: "away"))
    /// Read by the page: the gallery puts its own here.
    static var current: JournalAwayCenter {
        #if DEBUG
        if let gallery { return gallery }
        #endif
        return shared
    }
    #if DEBUG
    static var gallery: JournalAwayCenter?
    #endif

    @Published private(set) var book = JournalAwayBook()
    /// The file was damaged, belongs to a later version, or could not be written.
    @Published private(set) var notice: String?
    /// True while the file belongs to a later version, or could not be read: nothing is written.
    private(set) var isReadOnly = false
    private let store: PageFileStore<JournalAwayBook>
    static let unsaved = "Goalong n’a pas pu enregistrer ce nom. Rien n’a changé ; réessaie."

    init(store: PageFileStore<JournalAwayBook>) {
        self.store = store
        do {
            let loaded = try store.load()
            book = loaded.book
            switch loaded.origin {
            case .file, .none: break
            case .previous: notice = "Le fichier de ton temps hors écran était abîmé. Voici la copie d’avant ; l’autre est gardée à côté."
            case .lost: notice = "Le fichier de ton temps hors écran était abîmé. Il est gardé à côté ; tes mesures sont intactes."
            }
        } catch {
            isReadOnly = true
            notice = error as? PageFileStore<JournalAwayBook>.Failure == .newer
                ? "Ton temps hors écran a été noté par une version plus récente de Goalong. Mets Goalong à jour pour le voir."
                : "Goalong n’a pas pu lire ton temps hors écran. Le fichier n’a pas été touché."
        }
    }

    /// False: nothing was saved.
    @discardableResult func name(_ gap: GoalongDayBlocks.Gap, _ raw: String, goal: UUID?) -> Bool {
        guard let text = JournalAway.clean(raw) else { return false }
        return change { $0.put(JournalAwayNote(start: gap.start, end: gap.end, text: text, goal: goal)) }
    }
    /// The name taken back, to give it again; nil when nothing was changed.
    func forget(_ gap: GoalongDayBlocks.Gap) -> JournalAwayNote? {
        guard let note = book.note(gap), change({ $0.remove(gap) }) else { return nil }
        return note
    }
    func restore(_ note: JournalAwayNote) { if !change({ $0.put(note) }) { notice = Self.unsaved } }

    private func change(_ edit: (inout JournalAwayBook) -> Void) -> Bool {
        guard !isReadOnly else { return false }
        var next = book
        edit(&next)
        guard next != book else { return true }
        do { try store.save(next) } catch { return false }
        if notice == Self.unsaved { notice = nil }
        book = next
        return true
    }
}
#endif
