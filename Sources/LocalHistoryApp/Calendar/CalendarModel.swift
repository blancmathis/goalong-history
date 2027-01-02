#if os(macOS)
import AppleScreenTime
import Combine
import EventKit
import Foundation
import LocalHistoryCore
import SwiftUI

/// The editor of a block, new or not.
struct CalendarDraft: Equatable {
    /// The block being changed; nil for a new one.
    var editing: CalendarBlock?
    var title = ""
    var date: Date
    var start: Int
    var end: Int
    var instructions = ""
    var reminder = FocusAgendaSlot.Reminder.inherit
    var reminderLead: Int?
    var showsWhen = false
    var showsOptions = false

    /// A new start keeps the length.
    mutating func begin(at minute: Int) {
        let length = max(15, end - start)
        start = min(minute, CalendarLayout.dayMinutes - 15)
        end = min(CalendarLayout.dayMinutes, start + length)
    }
    var isNew: Bool { editing == nil }
    /// A name is one line: a pasted one may hold several.
    var cleanTitle: String { title.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines) }
    /// What the plan keeps. Over it nothing is cut: the editor says how much to take out.
    static let nameLimit = 140, noteLimit = 1_200
    var nameOver: Int { GoalText.over(title, Self.nameLimit) }
    var noteOver: Int { GoalText.over(instructions, Self.noteLimit) }
}

/// « Rappel », in the words of the editor.
enum CalendarReminder: CaseIterable, Hashable {
    case none, onTime, before
    static let lead = 10
    var title: String {
        switch self {
        case .none: return "Aucun"
        case .onTime: return "À l’heure"
        case .before: return "\(Self.lead) min avant"
        }
    }
    /// `guided`: what a block that says nothing does that day.
    static func of(_ draft: CalendarDraft, guided: Bool) -> CalendarReminder {
        switch draft.reminder {
        case .silent: return .none
        case .notify: return draft.reminderLead == nil ? .onTime : .before
        case .inherit: return guided ? .onTime : .none
        }
    }
    func set(_ draft: inout CalendarDraft) {
        draft.reminder = self == .none ? .silent : .notify
        draft.reminderLead = self == .before ? Self.lead : nil
    }
}

/// Why nothing was written, in the words of the page.
enum CalendarRefusal: Equatable {
    case noName, past, endBeforeStart
    case taken(name: String, start: Int, end: Int, instead: Int?)
    case engine(String)

    var text: String {
        switch self {
        case .noName: return "Donne-lui un nom."
        case .past: return "Ce créneau est passé. Choisis-en un plus tard."
        case .endBeforeStart: return "La fin vient après le début."
        case .taken(let name, let start, let end, _): return "Il y a déjà \(name), \(CalendarText.hours(start, end))."
        case .engine(let text): return text
        }
    }
    /// The start proposed instead: « Prendre 13:30 ».
    var instead: Int? { if case .taken(_, _, _, let start) = self { return start }; return nil }

    static func of(_ error: Error) -> CalendarRefusal {
        switch error as? CalendarPlanWriter.Failure {
        case .running: return .engine("Ce bloc est en cours. Termine-le d’abord.")
        case .movedOn: return .engine("Ton plan a changé entre-temps. Rien n’a bougé.")
        case nil:
            switch error as? FocusFailure {
            case .conflict: return .engine("Ton plan vient de changer. Regarde-le, puis réessaie.")
            case .planFull: return .engine("Ce jour compte déjà \(FocusPlan.maximumItems) actions.")
            default: return .engine(FocusUIError.message(error))
            }
        }
    }

    /// Checks a draft against its day. A block whose time did not change is not refused for being past.
    static func check(_ draft: CalendarDraft, in day: CalendarDay, now: CalendarNow) -> CalendarRefusal? {
        if draft.cleanTitle.isEmpty { return .noName }
        if draft.nameOver > 0 { return .engine(GoalText.tooLong(draft.nameOver)) }
        if draft.noteOver > 0 { return .engine("Consigne : \(GoalText.tooLong(draft.noteOver))") }
        if draft.end <= draft.start { return .endBeforeStart }
        let unchanged = draft.editing.map { $0.day == day.key && $0.start == draft.start && $0.end == draft.end } ?? false
        if unchanged { return nil }
        if day.key < now.key || (day.key == now.key && draft.start < now.minute) { return .past }
        guard let block = CalendarLayout.clash(day.blocks, start: draft.start, end: draft.end, except: draft.editing?.id) else { return nil }
        return .taken(name: block.title, start: block.start, end: block.end,
                      instead: CalendarLayout.free(day.blocks, from: block.end, length: draft.end - draft.start, except: draft.editing?.id))
    }
}

/// The page « Calendrier »: the day plans of Concentration and the events of macOS, side by side. The events are read
/// only and stay in memory. It writes through `CalendarPlanWriter`.
@MainActor final class CalendarModel: ObservableObject {
    enum Panel: Equatable {
        case detail(String), waiting(UUID), editor
        /// Planning lives in Concentration, which is off.
        case module
    }
    enum Agenda: Equatable { case notLinked, denied, ready, failed }
    struct Done: Equatable { let id: Int; let text: String; let undoes: Bool }
    /// A block under the pointer, before it is dropped.
    struct Drag: Equatable { let block: CalendarBlock; var date: Date; var start: Int; var refused: Bool }
    /// A block being drawn in the free part of a day.
    struct Sketch: Equatable { let date: Date; let start: Int; let end: Int }

    @Published private(set) var span: CalendarSpan
    @Published private(set) var start: Date
    @Published private(set) var now: CalendarNow
    /// Nil until the first read: the page keeps its shape and says nothing false.
    @Published private(set) var days: [CalendarDay]?
    /// The days shown are not all read yet: « rien de prévu » waits.
    @Published private(set) var isReading = true
    @Published private(set) var waiting: [CalendarWaiting] = []
    /// « Journée type »: what comes back every day is shown too.
    @Published private(set) var showsTypical = false
    /// There is something for « Journée type » to show.
    @Published private(set) var hasTypical = false
    @Published private(set) var agenda = Agenda.notLinked
    @Published private(set) var canPlan = false
    @Published private(set) var panel: Panel?
    @Published var draft: CalendarDraft?
    @Published private(set) var refusal: CalendarRefusal?
    @Published private(set) var done: Done?
    @Published private(set) var drag: Drag?
    @Published private(set) var sketch: Sketch?
    /// « Ta journée »: today's actions done that had no hour, and the agents of the day.
    @Published private(set) var finished: [FocusPlanItem] = []
    @Published private(set) var agents: [FocusAgentProcess] = []
    /// Nothing was planned when these days came on screen: Otto says so, and keeps his place after the first block, so the
    /// grid does not move under the pointer.
    @Published private(set) var opensEmpty = false
    private var judged: Place?
    private struct Place: Equatable { let span: CalendarSpan; let start: Date }
    /// Grows when something outside asks for another read.
    @Published private(set) var revision = 0
    /// « Prévoir » of another page: the name of the block to add when the calendar shows.
    static var wanted: String?
    /// Reads under way (the gallery waits for them).
    private(set) static var inFlight = 0
    /// The pointer is on the line « Annuler »: it stays.
    var holdsDone = false

    #if DEBUG
    /// Test gallery only: the controller and the plan store the page reads, and what is open.
    struct Gallery {
        var concentration: ConcentrationController?
        var store: FocusStore?
        var span = CalendarSpan.week
        var showsTypical = false
        var opens: ((CalendarModel) -> Void)?
    }
    static var gallery: Gallery?
    #endif

    private var controller: ConcentrationController?
    private let storeDirectory: () -> URL
    private let agendaEnabled: () -> Bool
    private let source: GoalongCalendarSource
    private let clock: () -> Date
    private let calendar: Calendar
    private let defaults: UserDefaults?
    private var plans: [String: FocusPlan] = [:]
    /// Days without a plan of their own: they show the repeated day, and follow it.
    private var repeated: Set<String> = []
    private var unreadable: Set<String> = []
    private var events: [GoalongCalendarEvent] = []
    private var dates: [Date] = []
    private var pass = 0
    private var ignoresDrag = false
    private var undoing: CalendarPlanWriter.Change?
    private var doneCount = 0
    private var subscriptions = Set<AnyCancellable>()
    private var following: AnyCancellable?
    /// What to do once Concentration is on.
    private var afterModule: (() -> Void)?

    static func readsAgenda() -> Bool {
        GoalongCapabilityConsentStore.shared.isEnabled(.calendar) && !GoalongGlobalPause.isPaused()
            && !GoalongPrivacyPolicy.load(in: AppPaths.applicationSupportDirectory).blocked
    }

    /// `controller`: tests give theirs; nil follows the one of the app. `defaults` nil: « Journée type » is not kept.
    init(controller: ConcentrationController? = nil, directory: URL? = nil, source: GoalongCalendarSource = .shared,
         agendaEnabled: @escaping () -> Bool = CalendarModel.readsAgenda, clock: @escaping () -> Date = { GoalongToday.now },
         calendar: Calendar = .current, span: CalendarSpan = .week, defaults: @autoclosure () -> UserDefaults? = GoalongDefaults.standard) {
        self.source = source; self.agendaEnabled = agendaEnabled; self.clock = clock; self.calendar = calendar
        let now = CalendarNow(clock(), calendar: calendar)
        self.now = now
        var given = controller, folder = directory, first = span, standsAlone = controller != nil
        // The gallery says itself what is shown: the preferences are not read.
        var kept: UserDefaults?, shows = false, readsKept = true
        #if DEBUG
        if let gallery = Self.gallery { readsKept = false; given = gallery.concentration; folder = gallery.store?.directory; first = gallery.span; standsAlone = true; shows = gallery.showsTypical }
        #endif
        if readsKept { kept = defaults(); shows = kept?.bool(forKey: CalendarTypicalDay.key) ?? false }
        self.defaults = kept
        storeDirectory = { folder ?? FocusStore.standard.directory }
        self.span = first; showsTypical = shows
        start = CalendarLayout.start(first, showing: now.date, calendar: calendar)
        if standsAlone { follow(given) } else {
            ConcentrationRuntime.shared.$controller.sink { [weak self] in self?.follow($0) }.store(in: &subscriptions)
        }
        // The change is published before it is made: read just after.
        RoutinesCenter.current.$rules.dropFirst().debounce(for: .milliseconds(50), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in if self?.days != nil { self?.rebuild() } }.store(in: &subscriptions)
        NotificationCenter.default.publisher(for: .EKEventStoreChanged).debounce(for: .milliseconds(300), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.agendaChanged() }.store(in: &subscriptions)
    }

    private func follow(_ value: ConcentrationController?) {
        controller = value
        if canPlan != (value != nil) { canPlan = value != nil }
        // The change is published before it is made: read just after.
        following = value?.objectWillChange.debounce(for: .milliseconds(50), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.followPlan() }
        revision += 1
        if value != nil, let next = afterModule { afterModule = nil; next() }
    }
    /// Today's plan and the repeated day are already in memory.
    private func followPlan() {
        guard let controller, days != nil else { return }
        for key in repeated.union([now.key]) where plans[key] != nil || key == now.key {
            if let plan = try? (key == controller.plan.day ? controller.plan : controller.plan(on: key)) { plans[key] = plan }
        }
        rebuild()
    }
    private func agendaChanged() {
        Task { await source.invalidate(); revision += 1 }
    }

    // MARK: Read

    var visibleDates: [Date] { CalendarLayout.days(span, from: start, calendar: calendar) }

    private struct Reading { var plans: [String: FocusPlan] = [:]; var repeated: Set<String> = []; var unreadable: Set<String> = []
        var span = GoalongCalendarSpanEvents(status: .disabled) }

    private func read(_ dates: [Date]) async -> Reading {
        var reading = Reading()
        guard let first = dates.first, let last = dates.last else { return reading }
        // Six days more on both sides: an event of every day is known by its other days, whatever the days shown.
        let events = await source.read(from: CalendarLayout.add(-6, to: first, calendar), to: CalendarLayout.add(7, to: last, calendar), enabled: agendaEnabled(), calendar: calendar)
        reading.span = events
        guard controller != nil else { return reading }
        // The plans are files: read off the main thread. A day without a file shows the repeated day.
        let directory = storeDirectory(), keys = dates.map { FocusCalendar.dayKey($0, calendar: calendar) }
        let found = await Task.detached(priority: .userInitiated) { () -> ([String: FocusPlan], [String], Set<String>) in
            let store = FocusStore(directory: directory)
            var plans: [String: FocusPlan] = [:], missing: [String] = [], unreadable = Set<String>()
            for key in keys {
                do { if let plan = try store.plan(key) { plans[key] = plan } else { missing.append(key) } } catch { unreadable.insert(key) }
            }
            return (plans, missing, unreadable)
        }.value
        reading.plans = found.0; reading.unreadable = found.2
        // A past day without a file had no plan: nothing is invented there.
        for key in found.1 where key >= now.key {
            guard let plan = try? controller?.plan(on: key) else { continue }
            reading.plans[key] = plan; reading.repeated.insert(key)
        }
        return reading
    }
    private func build(_ dates: [Date], _ reading: Reading) -> [CalendarDay] {
        CalendarLayout.build(dates, plans: reading.plans, unreadable: reading.unreadable, events: reading.span.events, template: template,
                             today: now.key, calendar: calendar)
            .map { RoutineCalendar.adding(RoutinesCenter.current.rules, to: $0, now: now) }
    }
    private var template: [FocusAgendaSlot] { controller?.settings.agendaTemplate?.slots ?? [] }

    func load() async {
        tick()
        pass += 1
        let id = pass, wanted = visibleDates
        // Today's actions still to place are shown whatever the days on screen.
        let all = wanted.contains(now.date) ? wanted : [now.date] + wanted
        Self.inFlight += 1
        let reading = await read(all.sorted())
        Self.inFlight -= 1
        guard id == pass, !Task.isCancelled else { return }
        plans = reading.plans; repeated = reading.repeated; unreadable = reading.unreadable; events = reading.span.events; dates = wanted
        let status = Self.state(of: reading.span.status)
        if agenda != status { agenda = status }
        if isReading { isReading = false }
        rebuild()
        let place = Place(span: span, start: start)
        if judged != place || (done == nil && panel == nil) { judged = place; if opensEmpty != isEmpty { opensEmpty = isEmpty } }
        #if DEBUG
        if let gallery = Self.gallery, let opens = gallery.opens { Self.gallery?.opens = nil; opens(self) }
        #endif
    }
    static func state(of status: GoalongSystemSourceStatus) -> Agenda {
        switch status {
        case .disabled: return .notLinked
        case .permissionDenied: return .denied
        case .failed, .unsupported: return .failed
        // Linked, never asked to macOS: nothing to say here, « Sources » asks.
        case .noData, .ready, .partial: return .ready
        }
    }
    private func rebuild() {
        let all = build(dates, Reading(plans: plans, unreadable: unreadable, span: .init(status: .ready, events: events)))
        let next = showsTypical ? all : all.map(CalendarTypicalDay.hiding)
        if days != next { days = next }
        let offers = !template.isEmpty || all.contains { $0.blocks.contains(where: \.isTypical) || $0.anytime.contains(where: \.isDaily) }
            || RoutinesCenter.current.rules.book.routines.contains { $0.start != .mac && !$0.steps.isEmpty }
        if hasTypical != offers { hasTypical = offers }
        let left = CalendarLayout.waiting(plans[now.key], running: controller?.currentSession?.planItemId,
                                          hidden: showsTypical ? [] : Set(template.map(\.id)))
        if waiting != left { waiting = left }
        let plan = plans[now.key], placed = Set(plan?.agenda?.slots.compactMap(\.itemID) ?? [])
        let over = plan?.items.filter { $0.status == .done && !placed.contains($0.id) } ?? [], followed = plan?.processes ?? []
        if finished != over { finished = over }
        if agents != followed { agents = followed }
        switch panel {
        case .detail(let id) where block(id) == nil: close()
        case .waiting(let id) where !left.contains { $0.id == id }: close()
        default: break
        }
    }

    /// The minute moves; at midnight the days follow.
    func tick() {
        let next = CalendarNow(clock(), calendar: calendar)
        guard next != now else { return }
        let changedDay = next.key != now.key, followed = isAtStart
        now = next
        guard changedDay else { return }
        close(); drag = nil; sketch = nil
        // The view of today follows it; another one keeps its place.
        if followed, !isAtStart { start = CalendarLayout.start(span, showing: next.date, calendar: calendar) }
        revision += 1
    }
    func refresh() { tick(); revision += 1 }

    func block(_ id: String) -> CalendarBlock? { days?.lazy.flatMap(\.blocks).first { $0.id == id } }
    var unreadableDays: [CalendarDay] { days?.filter(\.isUnreadable) ?? [] }
    /// Nothing planned from now on in the days shown, apart from what comes back every day.
    var isEmpty: Bool {
        guard let days, !isReading, unreadableDays.isEmpty else { return false }
        return days.allSatisfy { day in day.anytime.allSatisfy(\.isDaily) && day.blocks.allSatisfy { $0.isTypical || $0.isOver(now) } } && waiting.isEmpty
    }
    /// « Journée type »: kept for the next time. Nothing is written in a plan.
    func showTypical(_ value: Bool) {
        guard value != showsTypical else { return }
        close(); showsTypical = value
        defaults?.set(value, forKey: CalendarTypicalDay.key)
        rebuild()
    }

    // MARK: Move in time

    var isAtStart: Bool { CalendarLayout.isAtStart(span, start: start, today: now.date, calendar: calendar) }
    /// The new days take their place at once, with what is already in memory; the read that follows fills them.
    private func moved() { isReading = true; dates = visibleDates; rebuild() }
    func step(_ direction: Int) {
        let next = CalendarLayout.stepped(span, from: start, by: direction, calendar: calendar)
        guard next != start else { return }
        close(); start = next; moved()
    }
    func showToday() {
        guard !isAtStart else { return }
        close(); start = CalendarLayout.start(span, showing: now.date, calendar: calendar); moved()
    }
    func show(_ value: CalendarSpan) {
        guard value != span else { return }
        // A month left at another place than today keeps that place in days: its first day.
        let place = span == .month && calendar.isDate(start, equalTo: now.date, toGranularity: .month) ? now.date : start
        close(); span = value
        start = CalendarLayout.start(value, showing: place, calendar: calendar); moved()
    }
    func showDay(_ date: Date) {
        close(); span = .day
        start = CalendarLayout.start(.day, showing: date, calendar: calendar); moved()
    }

    // MARK: Panels

    func open(_ block: CalendarBlock) { refusal = nil; setAside(); draft = nil; panel = panel == .detail(block.id) ? nil : .detail(block.id) }
    func open(_ value: CalendarWaiting) { refusal = nil; setAside(); draft = nil; panel = panel == .waiting(value.id) ? nil : .waiting(value.id) }
    func clearRefusal() { if refusal != nil { refusal = nil } }
    func close() { setAside(); if panel != nil { panel = nil }; if draft != nil { draft = nil }; if refusal != nil { refusal = nil } }

    /// R10a: the editor closed by Escape, by a click elsewhere or by another page: what was written is given back when the same
    /// block, or a new one, is opened. « Annuler » forgets it.
    private var opened: CalendarDraft?
    private var begun: (from: CalendarDraft, draft: CalendarDraft)?
    private func setAside() {
        guard let draft, let from = opened else { return }
        opened = nil
        if draft.title != from.title || draft.instructions != from.instructions { begun = (from, draft) }
        else if begun?.from.editing == from.editing { begun = nil }
    }
    /// Something was written in the editor since it opened.
    var hasUnsavedDraft: Bool { draft != nil && draft != opened }
    func abandon() { if draft != nil { opened = nil; begun = nil }; close() }
    private func resumed(_ draft: CalendarDraft) -> CalendarDraft {
        guard let begun else { return draft }
        if draft.editing != nil { return begun.from == draft ? begun.draft : draft }
        guard begun.from.editing == nil, draft.title.isEmpty else { return draft }
        // A new block keeps the hours just chosen.
        var next = draft
        next.title = begun.draft.title; next.instructions = begun.draft.instructions
        next.reminder = begun.draft.reminder; next.reminderLead = begun.draft.reminderLead; next.showsOptions = begun.draft.showsOptions
        return next
    }

    /// Runs `work` with Concentration on, or asks to turn it on first.
    private func planning(_ work: @escaping () -> Void) {
        guard controller == nil else { work(); return }
        close(); afterModule = work; panel = .module
    }
    func turnOnPlanning(_ store: GoalongModuleStore = .shared) {
        close()
        store.setEnabled(.concentration, true)
        guard controller == nil, let error = ConcentrationRuntime.shared.error else { return }
        afterModule = nil
        tell(FocusUIError.message(raw: error))
    }

    private func edit(_ draft: CalendarDraft) { setAside(); refusal = nil; opened = draft; self.draft = resumed(draft); panel = .editor }
    func add(on day: CalendarDay, at minute: Int) {
        planning { [weak self] in
            guard let self, let offer = CalendarLayout.offer(day, at: minute, now: self.now) else { return }
            self.edit(CalendarDraft(date: day.date, start: offer.start, end: offer.end))
        }
    }
    /// A click on a day of the month: its first free hour, in the day first.
    func add(on day: CalendarDay) {
        guard day.key >= now.key, !day.isUnreadable else { showDay(day.date); return }
        planning { [weak self] in
            guard let self else { return }
            let open = day.key == self.now.key ? self.now.nextQuarter : 0, blocks = day.blocks
            let hour = CalendarLayout.free(blocks, from: max(9 * 60, open), length: 60, until: 20 * 60) ?? CalendarLayout.free(blocks, from: open, length: 60)
            if let start = hour { self.edit(CalendarDraft(date: day.date, start: start, end: start + 60)) } else { self.close(); self.tell("Ce jour est plein.") }
        }
    }
    /// A drag over the free part of a day, from one minute to another.
    func sketch(on day: CalendarDay, from: Int, to: Int) {
        guard !ignoresDrag else { return }
        if panel != nil { close() }
        let next = CalendarLayout.stretch(day, from: from, to: to, now: now).map { Sketch(date: day.date, start: $0.start, end: $0.end) }
        if sketch != next { sketch = next }
    }
    /// The button goes up: the editor opens on what was drawn.
    func endSketch() {
        ignoresDrag = false
        guard let drawn = sketch else { return }
        sketch = nil
        planning { [weak self] in self?.edit(CalendarDraft(date: drawn.date, start: drawn.start, end: drawn.end)) }
    }
    /// « + Ajouter »: the first free hour, between 9 h and 20 h, in the next 14 days.
    func add() {
        if panel == .editor { close(); return }
        planning { [weak self] in Task { await self?.addAtFirstFree() } }
    }
    /// Another page asked for a block: the editor opens with its name.
    func addWanted() {
        guard let title = Self.wanted else { return }
        Self.wanted = nil
        planning { [weak self] in Task { await self?.addAtFirstFree(title: title) } }
    }
    func addAtFirstFree(title: String = "") async {
        let from = span == .day ? max(start, now.date) : now.date
        let found = await firstFree(length: 60, days: 14, startingOn: from, hours: 9...20)
        let fallback = (date: CalendarLayout.add(1, to: now.date, calendar), start: 9 * 60)
        let place = found ?? fallback
        edit(CalendarDraft(title: title, date: place.date, start: place.start, end: place.start + 60))
    }
    func modify(_ block: CalendarBlock) {
        guard block.kind != .agenda, let slot = block.slot else { return }
        edit(CalendarDraft(editing: block, title: block.title, date: block.date, start: block.start, end: block.end,
                           instructions: slot.instructions ?? "", reminder: slot.reminder, reminderLead: slot.reminderLead))
    }
    /// A block that says nothing about its reminder warns that day.
    func isGuided(_ date: Date) -> Bool { plans[key(date)]?.agenda?.guided ?? controller?.settings.agendaTemplate?.guided ?? false }
    /// No reminder of the day is shown on this Mac.
    var remindersAreOff: Bool { controller.map { !($0.settings.dayGuideSettings.enabled && $0.settings.dayGuideSettings.remindersEnabled) } ?? false }
    func turnOnReminders() {
        guard let controller else { return }
        var next = controller.settings.dayGuideSettings
        next.enabled = true; next.remindersEnabled = true
        do { try controller.updateDayGuideSettings(next); objectWillChange.send() } catch { refusal = .of(error) }
    }

    private func day(_ date: Date) async -> CalendarDay? {
        Self.inFlight += 1; defer { Self.inFlight -= 1 }
        return build([date], await read([date])).first
    }
    private func firstFree(length: Int, days count: Int, startingOn from: Date, hours: ClosedRange<Int>) async -> (date: Date, start: Int)? {
        let dates = (0..<count).map { CalendarLayout.add($0, to: from, calendar) }
        Self.inFlight += 1; defer { Self.inFlight -= 1 }
        for day in build(dates, await read(dates)) where !day.isUnreadable && day.key >= now.key {
            let open = max(hours.lowerBound * 60, day.key == now.key ? now.nextQuarter : 0)
            if let start = CalendarLayout.free(day.blocks, from: open, length: length, until: hours.upperBound * 60) { return (day.date, start) }
        }
        return nil
    }

    // MARK: Write

    private var writer: CalendarPlanWriter? { controller.map { CalendarPlanWriter(controller: $0, timeZoneID: calendar.timeZone.identifier) } }
    private func key(_ date: Date) -> String { FocusCalendar.dayKey(date, calendar: calendar) }

    func save() async {
        tick()
        guard let draft, let writer, let day = await day(draft.date), self.draft == draft else { return }
        if day.isUnreadable { refusal = .engine("Le plan de ce jour ne se lit pas : rien n’y est écrit."); return }
        if let problem = CalendarRefusal.check(draft, in: day, now: now) { refusal = problem; return }
        let note = draft.instructions.trimmingCharacters(in: .whitespacesAndNewlines)
        let fields = CalendarPlanWriter.Fields(title: draft.cleanTitle, start: draft.start, end: draft.end,
                                               instructions: note.isEmpty ? nil : note, reminder: draft.reminder, reminderLead: draft.reminderLead)
        do {
            if let block = draft.editing, let slot = block.slot {
                let change = try writer.update(slot.id, on: block.day, to: day.key, fields: fields)
                wrote(change, block.day == day.key && block.start == draft.start && block.end == draft.end
                    ? "Enregistré : « \(fields.title) »." : "Enregistré : \(CalendarText.when(draft.date, draft.start, draft.end, calendar)).")
            } else {
                wrote(try writer.add(fields, day: day.key), "« \(fields.title) » : \(CalendarText.at(draft.date, draft.start, calendar)).")
            }
        } catch { refusal = .of(error); revision += 1 }
    }
    /// « Prendre 13:30 »
    func takeInstead() async {
        guard let start = refusal?.instead else { return }
        draft?.begin(at: start); refusal = nil
        await save()
    }
    func remove(_ block: CalendarBlock) {
        guard let slot = block.slot, let writer else { return }
        attempt { wrote(try writer.remove(slot.id, on: block.day), "« \(block.title) » : supprimé.") }
    }
    /// « Trouver un créneau »: the first gap of the next three weeks.
    func find(_ value: CalendarWaiting) async {
        tick()
        guard let writer else { return }
        let today = now
        guard let place = await firstFree(length: value.length, days: 21, startingOn: today.date, hours: 9...20) else {
            close(); tell("Les 3 prochaines semaines sont pleines."); return
        }
        attempt {
            wrote(try writer.place(value, from: today.key, to: key(place.date), start: place.start, length: value.length),
                  "« \(value.title) » : \(CalendarText.at(place.date, place.start, calendar)).")
        }
    }
    func undo() {
        guard let change = undoing, let writer else { return }
        undoing = nil; done = nil
        attempt { try writer.undo(change); close(); reread(change.before.map(\.day)) }
    }

    /// The existing actions of the day plan, on today's blocks.
    func canBegin(_ block: CalendarBlock) -> Bool {
        block.slot?.state == .planned && block.day == now.key && block.start - now.minute < 15 && now.minute < block.end && controller?.currentSession == nil
    }
    func canFinish(_ block: CalendarBlock) -> Bool {
        block.day == now.key && !block.isDone && block.slot != nil && (block.isRunning || block.start <= now.minute)
    }
    func begin(_ block: CalendarBlock) {
        guard let slot = block.slot, let controller else { return }
        attempt(invalid: "Ce créneau ne tient plus avant la suite du plan. Ajuste le plan, puis réessaie.") { try controller.startAgendaSlot(slot.id); close() }
    }
    func finish(_ block: CalendarBlock) {
        guard let slot = block.slot, let controller else { return }
        attempt { try controller.finishAgendaSlot(slot.id); close(); tell("« \(block.title) » : fait.") }
    }
    func finish(_ value: CalendarWaiting) {
        guard !value.isSlot, let controller else { return }
        attempt { try controller.setItemStatus(value.id, day: now.key, status: .done); close(); tell("« \(value.title) » : fait.") }
    }
    func postpone(_ value: CalendarWaiting) {
        guard !value.isSlot, let controller else { return }
        attempt {
            try controller.movePlanItem(value.id, day: now.key, to: key(CalendarLayout.add(1, to: now.date, calendar)))
            close(); tell("« \(value.title) » : reporté à demain.")
        }
    }

    // MARK: « Ta journée »

    var today: CalendarDay? { days?.first { $0.key == now.key } }
    /// A thing to do today, without an hour. False: nothing was written, the text stays in its field.
    func addLoose(_ title: String) -> Bool {
        let name = title.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, GoalText.over(name, CalendarDraft.nameLimit) == 0 else { return false }
        guard let controller else { planning {}; return false }
        do { _ = try controller.addPlanItem(title: name, day: now.key) } catch { tell(CalendarRefusal.of(error).text); return false }
        reread([now.key])
        return true
    }
    func remove(_ value: CalendarWaiting) {
        guard let writer else { return }
        attempt { wrote(try value.isSlot ? writer.remove(value.id, on: now.key) : writer.removeItem(value.id, on: now.key), "« \(value.title) » : supprimé.") }
    }
    func reopen(_ item: FocusPlanItem) {
        guard let controller else { return }
        attempt { try controller.reopenPlanItem(item.id, day: now.key); reread([now.key]); tell("« \(item.title) » : à refaire.") }
    }
    func canExtend(_ block: CalendarBlock) -> Bool { block.isRunning && block.day == now.key && block.slot != nil }
    /// A quarter of an hour more for what runs.
    func extend(_ block: CalendarBlock) {
        guard let slot = block.slot, let controller else { return }
        attempt { try controller.shiftAgendaSlot(slot.id, minutes: 15); close(); tell("« \(block.title) » : 15 min de plus.") }
    }
    func answer(_ agent: FocusAgentProcess, _ text: String) -> Bool {
        let said = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !said.isEmpty, let controller else { return false }
        do { try controller.answerProcess(agent.id, answer: said) } catch { tell(CalendarRefusal.of(error).text); return false }
        reread([now.key]); tell("Réponse gardée. L’agent la lira à sa reprise.")
        return true
    }

    // MARK: Drag

    func canMove(_ block: CalendarBlock) -> Bool {
        block.kind == .own && !block.isDone && !block.isRunning && !block.isOver(now) && (block.day > now.key || block.start >= now.minute)
    }
    /// `dayOffset` columns and `minutes` from where the block is.
    func move(_ block: CalendarBlock, dayOffset: Int, minutes: Int) {
        guard !ignoresDrag, let days, let from = days.firstIndex(where: { $0.key == block.day }) else { return }
        let day = days[min(max(0, from + dayOffset), days.count - 1)], length = block.end - block.start
        let start = min(max(0, (block.start + minutes + 7) / 15 * 15), CalendarLayout.dayMinutes - length)
        let unmoved = day.key == block.day && start == block.start
        let taken = CalendarLayout.clash(day.blocks, start: start, end: start + length, except: block.id) != nil
        let next = Drag(block: block, date: day.date, start: start,
                        refused: !unmoved && (day.isUnreadable || taken || day.key < now.key || (day.key == now.key && start < now.minute)))
        if panel != nil { close() }
        if drag != next { drag = next }
    }
    /// Échap: the block goes back, and the rest of the gesture does nothing.
    func cancelDrag() { drag = nil; sketch = nil; ignoresDrag = true }
    func drop() {
        ignoresDrag = false
        guard let drag else { return }
        self.drag = nil
        tick()
        let block = drag.block, target = key(drag.date), end = drag.start + block.end - block.start
        guard target != block.day || drag.start != block.start, let slot = block.slot, let writer else { return }
        guard let day = days?.first(where: { $0.key == target }) else { return }
        if target < now.key || (target == now.key && drag.start < now.minute) { tell("Ce créneau est passé. Rien n’a bougé."); return }
        if let taken = CalendarLayout.clash(day.blocks, start: drag.start, end: end, except: block.id) {
            tell("Il y a déjà \(taken.title). Rien n’a bougé."); return
        }
        attempt {
            let change = try writer.update(slot.id, on: block.day, to: target, fields: .init(title: slot.title, start: drag.start, end: end,
                                                                                            instructions: slot.instructions, reminder: slot.reminder, reminderLead: slot.reminderLead))
            wrote(change, "Déplacé au \(CalendarText.shortDay(drag.date, calendar)), \(CalendarText.hours(drag.start, end)).")
        }
    }

    // MARK: Say it

    private func attempt(invalid: String? = nil, _ work: () throws -> Void) {
        do { try work() } catch {
            let said = (error as? FocusFailure) == .invalidArgument ? invalid.map(CalendarRefusal.engine) : nil
            close(); tell((said ?? .of(error)).text); revision += 1
        }
    }
    private func wrote(_ change: CalendarPlanWriter.Change, _ text: String) {
        abandon(); reread(change.before.map(\.day))
        tell(change.madeRoom ? "\(text) Ta journée type s’adapte ce jour-là." : text, undoing: change)
    }
    /// The days just written, from the controller: on the page at once. The read that follows confirms them.
    private func reread(_ keys: [String]) {
        pass += 1
        for key in keys {
            if let plan = try? controller?.plan(on: key) { plans[key] = plan; repeated.remove(key); unreadable.remove(key) }
        }
        rebuild(); revision += 1
    }
    func tell(_ text: String, undoing change: CalendarPlanWriter.Change? = nil) {
        undoing = change; doneCount += 1
        let id = doneCount
        done = Done(id: id, text: text, undoes: change != nil)
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            while let self, self.done?.id == id, self.holdsDone { try? await Task.sleep(nanoseconds: 3_000_000_000) }
            guard let self, self.done?.id == id else { return }
            self.done = nil; self.undoing = nil
        }
    }
}
#endif
