#if os(macOS)
import Combine
import Foundation
import LocalHistoryCore

/// One line kept for tonight (T-portage D2). The person sorts it: tomorrow, later, or dropped.
struct QuickNote: Codable, Equatable, Identifiable {
    enum Place: String, Codable { case tomorrow, later, dropped }
    var id = UUID()
    var text: String
    var at: Date
    /// Nil: it waits for tonight.
    var place: Place?
    /// « Demain »: the day it goes to, and its slot in that day's plan. Without a slot, the note comes back that day.
    var day: String?
    var minute: Int?
    var slotID: UUID?

    func waits(on today: String) -> Bool {
        place == nil || (place == .tomorrow && slotID == nil && day.map { $0 <= today } == true)
    }
}

struct QuickNotesDocument: Codable, Equatable {
    var version = 1
    var notes: [QuickNote] = []
}

/// `LocalHistory/Notes/notes.json`. Every change is written at once; one that cannot be written is not shown as done.
@MainActor final class QuickNotes: ObservableObject {
    static let shared = QuickNotes()
    /// Read by every view: the gallery puts its own here.
    static var current: QuickNotes {
        #if DEBUG
        if let gallery { return gallery }
        #endif
        return shared
    }
    #if DEBUG
    static var gallery: QuickNotes?
    #endif

    @Published private(set) var document = QuickNotesDocument()
    /// Said beside the field until the next change that works.
    @Published var problem: String?
    /// Text typed in the menu bar and not kept yet: closing the panel does not lose it.
    @Published var draft = ""
    /// « Pour ce soir » is open over Accueil (the menu bar can ask it).
    @Published var sheetIsOpen = false
    private let file: KeptJSONFile<QuickNotesDocument>
    private let clock: () -> Date

    nonisolated static let longest = 120
    static let damaged = "Tes notes n’étaient plus lisibles. La copie d’avant est reprise, et le fichier abîmé est gardé à part."
    static let lost = "Tes notes ne sont plus lisibles. Le fichier est gardé à part dès que tu en ajoutes une."
    static let unsaved = "La note n’a pas pu être enregistrée. Vérifie l’espace libre de ton Mac, puis réessaie."

    init(folder: URL = AppPaths.applicationSupportDirectory.appendingPathComponent("Notes", isDirectory: true),
         clock: @escaping () -> Date = { GoalongToday.now }) {
        file = KeptJSONFile(url: folder.appendingPathComponent("notes.json"))
        self.clock = clock
        switch file.load() {
        case .missing: break
        case .value(let kept): document = kept
        case .damaged(let previous?): document = previous; problem = Self.damaged
        case .damaged(nil): problem = Self.lost
        }
    }

    // MARK: Reading

    /// « Notes du jour »: what the person wrote that day, oldest first, without what they dropped.
    func texts(on date: Date) -> [String] {
        let day = FocusCalendar.dayKey(date)
        return document.notes.filter { $0.place != .dropped && FocusCalendar.dayKey($0.at) == day }.sorted { $0.at < $1.at }.map(\.text)
    }
    var now: Date { clock() }
    /// What waits for an answer, oldest first.
    var waiting: [QuickNote] {
        let today = FocusCalendar.dayKey(clock())
        return document.notes.filter { $0.waits(on: today) }.sorted { $0.at < $1.at }
    }
    var later: [QuickNote] { document.notes.filter { $0.place == .later }.sorted { $0.at < $1.at } }
    func note(_ id: UUID) -> QuickNote? { document.notes.first { $0.id == id } }

    // MARK: Writing

    /// One line, no control character. Nil: nothing to keep.
    nonisolated static func clean(_ text: String) -> String? {
        let words = text.components(separatedBy: CharacterSet.whitespacesAndNewlines.union(.controlCharacters)).filter { !$0.isEmpty }
        let line = String(words.joined(separator: " ").prefix(longest)).trimmingCharacters(in: .whitespaces)
        return line.isEmpty ? nil : line
    }

    /// `id` and `at`: a note written on the phone keeps its own.
    @discardableResult func add(_ text: String, id: UUID = UUID(), at: Date? = nil) -> Bool {
        guard let text = Self.clean(text) else { return false }
        // The file keeps whole seconds.
        let at = Date(timeIntervalSince1970: (at ?? clock()).timeIntervalSince1970.rounded(.down))
        return change { $0.notes.append(QuickNote(id: id, text: text, at: at)) }
    }

    /// The same text in lines of `longest` letters, cut between two words: nothing is lost.
    nonisolated static func pieces(_ text: String) -> [String] {
        var lines: [String] = []
        for word in text.components(separatedBy: CharacterSet.whitespacesAndNewlines.union(.controlCharacters)) where !word.isEmpty {
            var rest = Substring(word)
            if let last = lines.last, last.count + 1 + rest.count <= longest { lines[lines.count - 1] = last + " " + rest; continue }
            while !rest.isEmpty { lines.append(String(rest.prefix(longest))); rest = rest.dropFirst(longest) }
        }
        return lines
    }
    /// A line of « Se vider la tête »: kept for tonight, unless it waits already.
    @discardableResult func keep(once text: String) -> Bool { waiting.contains { $0.text == text } || add(text) }
    /// Taken out of « Se vider la tête »: its note is dropped too, when it was not sorted yet.
    @discardableResult func drop(_ text: String) -> Bool {
        guard let note = document.notes.last(where: { $0.text == text && $0.place == nil }) else { return true }
        return put(note.id, .dropped)
    }

    @discardableResult func put(_ id: UUID, _ place: QuickNote.Place?, day: String? = nil, minute: Int? = nil, slotID: UUID? = nil) -> Bool {
        guard note(id) != nil else { return false }
        return change { document in
            for index in document.notes.indices where document.notes[index].id == id {
                document.notes[index].place = place; document.notes[index].day = day
                document.notes[index].minute = minute; document.notes[index].slotID = slotID
            }
        }
    }

    private func change(_ edit: (inout QuickNotesDocument) -> Void) -> Bool {
        var next = document
        edit(&next)
        guard next != document else { return true }
        do { try file.save(next) } catch { problem = Self.unsaved; return false }
        document = next; problem = nil
        return true
    }
}

// MARK: - « Demain »: a real place in the plan

extension QuickNotes {
    static let first = 10 * 60, last = 22 * 60, length = 30

    /// The first free half hour of a day from 10:00 to 22:00. Nil: that day is full.
    nonisolated static func freeStart(in plan: FocusPlan) -> Int? {
        let taken = (plan.agenda?.slots ?? []).filter { $0.state != .unscheduled && $0.state != .skipped }
        let from = 10 * 60, to = 22 * 60, length = 30
        return stride(from: from, through: to - length, by: length).first { start in
            !taken.contains { $0.startMinute < start + length && start < $0.endMinute }
        }
    }

    /// A slot tomorrow when Concentration keeps a plan and the day has room; else the note comes back tomorrow evening.
    @discardableResult func sendToTomorrow(_ id: UUID, plan controller: ConcentrationController?) -> Bool {
        guard let note = note(id), let date = Calendar.current.date(byAdding: .day, value: 1, to: clock()) else { return false }
        let day = FocusCalendar.dayKey(date)
        guard let controller, let plan = try? controller.plan(on: day), let start = Self.freeStart(in: plan) else {
            return put(id, .tomorrow, day: day)
        }
        let writer = CalendarPlanWriter(controller: controller), known = Set((plan.agenda?.slots ?? []).map(\.id))
        do {
            _ = try writer.add(.init(title: note.text, start: start, end: start + Self.length), day: day)
            let slot = try controller.plan(on: day).agenda?.slots.first { !known.contains($0.id) && $0.title == note.text }
            if put(id, .tomorrow, day: day, minute: start, slotID: slot?.id) { return true }
            if let slot { _ = try? writer.remove(slot.id, on: day) }
            return false
        } catch {
            problem = "Le plan de demain n’a pas pu changer. La note attend toujours ici."
            return false
        }
    }

    /// « Annuler »: the note waits again, and its slot leaves the plan. A slot that is gone or running stays as it is.
    @discardableResult func putBack(_ id: UUID, plan controller: ConcentrationController?, to place: QuickNote.Place? = nil) -> Bool {
        guard let note = note(id) else { return false }
        if note.place == .tomorrow, let slot = note.slotID, let day = note.day {
            guard let controller else { problem = "Ton plan n’est pas lisible pour l’instant. Réessaie dans un moment."; return false }
            do { _ = try CalendarPlanWriter(controller: controller).remove(slot, on: day) } catch FocusFailure.notFound {} catch {
                problem = "Le créneau de cette note ne peut pas être retiré maintenant."
                return false
            }
        }
        return put(id, place)
    }

    /// « Demain, 10:00 », « Demain soir », « Plus tard », « Abandonnée ».
    static func state(of note: QuickNote) -> String {
        switch note.place {
        case .tomorrow: return note.minute.map { "Demain, \(GoalongUIFormat.time(minuteOfDay: $0))" } ?? "Demain soir"
        case .later: return "Plus tard"
        case .dropped: return "Abandonnée"
        case nil: return ""
        }
    }
    /// « 15:05 » today, « mar. 21 juil. » before.
    static func hour(of note: QuickNote, now: Date) -> String {
        Calendar.current.isDate(note.at, inSameDayAs: now) ? GoalongUIFormat.time(note.at) : HomeDate.text(note.at, "EEE d MMM")
    }
    static func count(_ count: Int) -> String { "\(FrenchCount.count(count, "note", "notes")) pour ce soir" }
}
#endif
