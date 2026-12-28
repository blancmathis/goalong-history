#if os(macOS)
import AppleScreenTime
import Combine
import Foundation

/// The one thing Otto asks (T-portage D2). Computed from the plan of the day and the notes, never written by an AI: every
/// name and every hour in it was put there by the person.
struct OttoQuestion: Equatable, Identifiable {
    enum Subject: Equatable { case slotOver(UUID), notes(Int), taskLeft(UUID) }
    let subject: Subject
    /// « « Finir la RFC » était prévu de 10:15 à 11:00. »
    let line: String
    let ask: String
    /// « Pourquoi ? »
    let why: String
    let yes: String
    let no: String

    /// What is remembered for the day once it is answered or passed.
    var id: String {
        switch subject {
        case .slotOver(let id): return "slot-\(id.uuidString)"
        case .notes: return Self.notesID
        case .taskLeft(let id): return "task-\(id.uuidString)"
        }
    }
    static let notesID = "notes"
    static let evening = 18 * 60
    /// The notes are not counted: they are asked for by the person.
    static let perDay = 2

    /// The first rule that holds, else nothing.
    static func next(plan: FocusPlan, now: Date, waiting: Int, routines: Set<UUID> = [], adjustsAlone: Bool = false,
                     settled: Set<String> = [], calendar: Calendar = .current) -> OttoQuestion? {
        let zone = plan.agenda?.timeZoneID ?? calendar.timeZone.identifier
        guard FocusDayPlanner.dayKey(at: now, timeZoneID: zone) == plan.day, let minute = FocusDayPlanner.localMinute(at: now, timeZoneID: zone) else { return nil }
        let hasRoom = settled.filter { $0 != notesID }.count < perDay
        let slots = plan.agenda?.slots ?? []
        let open = Set(plan.items.filter { $0.status == .open }.map(\.id))
        if hasRoom {
            let over = slots.filter { slot in
                guard slot.state == .planned || slot.state == .active, (5...240).contains(minute - slot.endMinute) else { return false }
                if let item = slot.itemID { guard open.contains(item) else { return false } }
                else if routines.contains(slot.id) || isRest(slot.title) { return false }
                // Such a slot is about to be moved by the plan itself.
                if adjustsAlone, plan.agenda?.autoAdjust == true, !slot.fixed, slot.state == .planned { return false }
                return true
            }.sorted { $0.endMinute > $1.endMinute }
            for slot in over {
                let hours = "de \(GoalongUIFormat.time(minuteOfDay: slot.startMinute)) à \(GoalongUIFormat.time(minuteOfDay: slot.endMinute))"
                let value = OttoQuestion(subject: .slotOver(slot.id), line: "« \(short(slot.title)) » était prévu \(hours).", ask: "C’est fait ?",
                                         why: "Le créneau est passé, et rien ne dit s’il est fini.", yes: "Oui", no: "Pas encore")
                if !settled.contains(value.id) { return value }
            }
        }
        guard minute >= evening else { return nil }
        if waiting > 0, !settled.contains(notesID) {
            return OttoQuestion(subject: .notes(waiting), line: waiting == 1 ? "Une note t’attend pour ce soir." : "\(GoalongUIFormat.number(waiting)) notes t’attendent pour ce soir.",
                                ask: "On trie ?", why: "Tu les as gardées pour ce soir.", yes: "Trier", no: "Plus tard")
        }
        guard hasRoom else { return nil }
        let coming = Set(slots.filter { !$0.state.isFinished && $0.state != .unscheduled && $0.endMinute > minute }.compactMap(\.itemID))
        for item in plan.items where item.status == .open && !coming.contains(item.id) {
            let value = OttoQuestion(subject: .taskLeft(item.id), line: "« \(short(item.title)) » n’est pas fini.", ask: "Le mettre à demain ?",
                                     why: "Il est dans ton plan d’aujourd’hui, sans créneau à venir.", yes: "Demain", no: "Laisser")
            if !settled.contains(value.id) { return value }
        }
        return nil
    }

    static func short(_ title: String) -> String { title.count <= 60 ? title : title.prefix(59).trimmingCharacters(in: .whitespaces) + "…" }
    /// A meal or a rest is over when its hour is over.
    private static func isRest(_ title: String) -> Bool {
        let words = ["pause", "dejeuner", "petit-dejeuner", "petit dejeuner", "diner", "gouter", "repas", "repos", "sieste", "sommeil", "dormir", "nuit", "coucher", "lever", "reveil"]
        let plain = title.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "fr_FR")).trimmingCharacters(in: .whitespaces)
        return words.contains { plain == $0 || plain.hasPrefix($0 + " ") }
    }
}

/// What an answer changed, with its way back.
struct OttoReply: Equatable {
    enum Undo: Equatable { case plan(CalendarPlanWriter.Change), item(UUID, day: String) }
    let text: String
    let undo: Undo?
    /// The question it answers: « Annuler » asks it again.
    let question: String
    let at: Date
}

/// Accueil and the menu bar show the same question. Nothing during a session; two a day about the plan, at most.
@MainActor final class OttoQuestions: ObservableObject {
    static let shared = OttoQuestions(defaults: GoalongDefaults.standard)
    static var current: OttoQuestions {
        #if DEBUG
        if let gallery { return gallery }
        #endif
        return shared
    }
    #if DEBUG
    static var gallery: OttoQuestions?
    #endif

    @Published private(set) var question: OttoQuestion?
    @Published private(set) var reply: OttoReply?
    /// A change the plan refused, as it says it.
    @Published private(set) var problem: String?
    private let defaults: UserDefaults?
    private var memory: (day: String, ids: [String]) = ("", [])
    private weak var controller: ConcentrationController?
    private static let key = "goalong.otto.settled"
    static let replyHolds: TimeInterval = 600

    /// `defaults` nil: nothing outlives the object (tests).
    init(defaults: UserDefaults? = nil) {
        self.defaults = defaults
        if let kept = defaults?.stringArray(forKey: Self.key), let day = kept.first { memory = (day, Array(kept.dropFirst())) }
    }

    func update(_ controller: ConcentrationController?, notes: QuickNotes, now: Date) {
        self.controller = controller
        if let old = reply, now < old.at || now.throttleElapsed(since: old.at) >= Self.replyHolds { reply = nil }
        guard let controller, controller.currentSession == nil else {
            if question != nil { question = nil }
            if reply != nil { reply = nil }
            return
        }
        let settled = settled(on: controller.plan.day)
        let next = reply != nil ? nil : OttoQuestion.next(
            plan: controller.plan, now: now, waiting: notes.waiting.count, routines: Set(controller.settings.agendaTemplate?.slots.map(\.id) ?? []),
            adjustsAlone: controller.settings.dayGuideSettings.enabled, settled: settled)
        if next?.id != question?.id, problem != nil { problem = nil }
        if question != next { question = next }
    }

    // MARK: Answers

    /// `openNotes`: the notes are sorted on Accueil.
    func yes(notes: QuickNotes, now: Date, openNotes: () -> Void) {
        guard let question, let controller else { return }
        let plan = controller.plan
        do {
            switch question.subject {
            case .slotOver(let id):
                guard let slot = plan.agenda?.slots.first(where: { $0.id == id }) else { throw FocusFailure.notFound }
                try controller.finishAgendaSlot(id)
                let change = CalendarPlanWriter.Change(before: [plan], revisions: [plan.day: controller.plan.effectiveRevision])
                settle(question, OttoReply(text: "« \(OttoQuestion.short(slot.title)) » est fait.", undo: .plan(change), question: question.id, at: now))
            case .notes:
                // Asked again only if notes still wait: the sheet is the answer.
                openNotes()
                settle(question, nil)
            case .taskLeft(let id):
                guard let item = plan.items.first(where: { $0.id == id }), let date = Calendar.current.date(byAdding: .day, value: 1, to: now) else { throw FocusFailure.notFound }
                try controller.movePlanItem(id, day: plan.day, to: FocusCalendar.dayKey(date))
                settle(question, OttoReply(text: "« \(OttoQuestion.short(item.title)) » est à demain.", undo: .item(id, day: plan.day), question: question.id, at: now))
            }
        } catch { problem = FocusUIError.message(error) }
        update(controller, notes: notes, now: now)
    }
    func no(notes: QuickNotes, now: Date) {
        guard let question else { return }
        settle(question, nil)
        update(controller, notes: notes, now: now)
    }
    func undo(notes: QuickNotes, now: Date) {
        guard let old = reply, let controller, let undo = old.undo else { return }
        do {
            switch undo {
            case .plan(let change): try CalendarPlanWriter(controller: controller).undo(change)
            case .item(let id, let day): try controller.reopenPlanItem(id, day: day)
            }
            remember(memory.ids.filter { $0 != old.question }, day: memory.day)
            reply = nil; problem = nil
        } catch CalendarPlanWriter.Failure.movedOn { problem = "Le plan a changé depuis. Corrige-le dans ton plan du jour." } catch { problem = FocusUIError.message(error) }
        update(controller, notes: notes, now: now)
    }
    func close() { reply = nil; problem = nil }
    /// Answered or passed that day.
    func hasAnswered(_ id: String, on day: String) -> Bool { settled(on: day).contains(id) }

    private func settle(_ value: OttoQuestion, _ answer: OttoReply?) {
        let day = controller?.plan.day ?? memory.day
        remember(Array(settled(on: day)) + [value.id], day: day)
        problem = nil; question = nil; reply = answer
    }
    private func settled(on day: String) -> Set<String> { memory.day == day ? Set(memory.ids) : [] }
    private func remember(_ ids: [String], day: String) {
        memory = (day, ids)
        defaults?.set([day] + ids, forKey: Self.key)
    }
}
#endif
