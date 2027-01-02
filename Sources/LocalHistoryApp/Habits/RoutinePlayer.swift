#if os(macOS)
import AVFoundation
import AppKit
import LocalHistoryCore
import SwiftUI

/// The routine being followed, one step after the other. It lives in the app: the window and the panel of the menu bar
/// show the same one. It is not a focus session: nothing here touches Concentration/ or Blocking/, and nothing is locked.
@MainActor final class RoutinePlayer: ObservableObject {
    static let shared = RoutinePlayer()
    static var current: RoutinePlayer {
        #if DEBUG
        if let gallery { return gallery }
        #endif
        return shared
    }
    #if DEBUG
    static var gallery: RoutinePlayer?
    #endif

    struct Ending: Equatable {
        let routine: Routine
        let run: RoutineRun
        /// The first thing of tomorrow is chosen.
        var isTomorrowReady = false
        /// Under the title. With every step passed, nothing was made ready: nothing is said.
        var words: String? { isTomorrowReady && run.done > 0 && routine.order >= RoutineRules.evening ? "Demain est prêt. Bonne nuit." : nil }
    }

    @Published private(set) var routine: Routine?
    @Published private(set) var results: [RoutineRun.Step] = []
    /// Seconds left in the step; 0, it waits for the person.
    @Published private(set) var left = 0
    @Published private(set) var isPaused = false
    /// A step has just been done: its tick is shown for a moment.
    @Published private(set) var flash: RoutineRun.By?
    @Published private(set) var ending: Ending?
    /// « Se vider la tête », in this step.
    @Published private(set) var lines: [String] = []
    /// The questions of this step.
    @Published var questions: CheckinRun?
    /// What is typed and not kept yet: a line of « Se vider la tête », or the first thing of tomorrow.
    @Published var draft = ""
    /// The steps Goalong has just passed over, already done today: said above the next one.
    @Published private(set) var already: [String] = []
    /// Their places: « Étape d’avant » does not stop on them.
    private var alone: Set<UUID> = []
    /// What a step left by « Fermer » had begun, until it is opened again that day.
    private struct Unfinished { let day: HabitDay, draft: String, questions: CheckinRun? }
    private var unfinished: [UUID: Unfinished] = [:]

    private let centers: @MainActor () -> (routines: RoutinesCenter, checkin: CheckinCenter)
    private let notes: @MainActor () -> QuickNotes
    private let uptime: () -> Double
    private let sound: @MainActor (Routine.Cue, String) -> Void
    private let flashes: Double
    private var day = HabitDay(number: 0), minute = 0
    /// Time already spent, without the pauses.
    private var spent = 0.0
    private var since: Double?
    private var end: Double?
    private var rest: Double?
    private var timer: Timer?
    private var watched: [(NotificationCenter, NSObjectProtocol)] = []

    init(centers: @escaping @MainActor () -> (routines: RoutinesCenter, checkin: CheckinCenter) = { (.current, .current) },
         notes: @escaping @MainActor () -> QuickNotes = { .current }, uptime: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime }, flashes: Double = 0.9,
         sound: @escaping @MainActor (Routine.Cue, String) -> Void = { RoutineSound.play($0, next: $1) }) {
        (self.centers, self.notes, self.uptime, self.flashes, self.sound) = (centers, notes, uptime, flashes, sound)
    }

    var step: Routine.Step? { routine.flatMap { $0.steps.indices.contains(results.count) ? $0.steps[results.count] : nil } }
    var next: Routine.Step? { routine.flatMap { $0.steps.indices.contains(results.count + 1) ? $0.steps[results.count + 1] : nil } }
    /// The day this run is for.
    var runDay: HabitDay { day }

    // MARK: Actions

    /// Goes on where the person left it today; `again`, from the first step.
    func start(_ id: UUID, again: Bool = false) {
        if routine?.id == id, ending == nil, !again { resume(); return }
        if routine != nil { close() }
        let center = centers().routines
        center.refresh()
        guard let routine = center.rules.routine(id), !routine.steps.isEmpty else { return }
        if let place = center.book.place, place.routineID != id { center.change { $0.closePlace(before: HabitDay(number: .max)) } }
        let place = again ? nil : center.rules.place(routine)
        day = center.rules.day(routine)
        minute = place?.minute ?? center.rules.minute
        spent = Double(place?.spent ?? 0)
        results = Array((place?.results ?? []).prefix(routine.steps.count - 1))
        (ending, flash, isPaused, self.routine) = (nil, nil, false, routine)
        watch(); enter()
        guard step != nil else { finish(routine); return }
        follow()
    }

    func done(_ by: RoutineRun.By = .you) { pass(by) }
    /// Passed over after « Étape d’avant », what was already answered stays done.
    func skip() { pass(step.map(isAnswered) == true ? .goalong : nil) }

    private var placeBefore: Int? { results.lastIndex { !alone.contains($0.id) } }
    var canGoBack: Bool { routine != nil && (flash != nil || placeBefore != nil) }
    /// « Étape d’avant »: a « Passer » or a « Fait » by mistake. During the tick, the step that is ending stays. From the end
    /// too: what was written of the day stays until the end comes again, so no list of « Blocage » moves.
    func back() {
        guard canGoBack else { return }
        if flash != nil { (pending, flash) = (nil, nil) } else if let place = placeBefore {
            if ending == nil { hold(); count() }
            results.removeSubrange(place...)
            ending = nil
        }
        isPaused = false
        enter(again: true)
        save(); follow()
    }
    func togglePause() { if isPaused { resume() } else { pause() } }
    func pause() {
        guard routine != nil, ending == nil, !isPaused else { return }
        count()
        rest = end.map { max(0, $0 - uptime()) }
        (since, end, isPaused) = (nil, nil, true)
        follow(); save()
    }
    private func resume() {
        guard isPaused else { return }
        isPaused = false
        since = uptime(); end = rest.map { uptime() + $0 }; rest = nil
        follow()
    }
    /// « + 1 min »: the step is not done yet.
    func addMinute() {
        guard step != nil, flash == nil else { return }
        end = uptime() + 60; left = 60
        if isPaused { rest = 60; end = nil }
    }
    /// Closes; the place is kept until the end of the day.
    func close() {
        guard routine != nil else { return }
        if ending == nil { settle(); hold(); pause() }
        shut()
    }
    private func shut() {
        (routine, results, ending, flash, questions, lines, draft, isPaused, left) = (nil, [], nil, nil, nil, [], "", false, 0)
        already = []
        (since, end, rest) = (nil, nil, nil)
        follow()
        for (center, token) in watched { center.removeObserver(token) }
        watched = []
    }

    // MARK: In a step

    /// In the Journal of the day, and in the notes of Accueil, where a line can become a slot. A long text takes several lines.
    func keep(line: String) {
        let texts = QuickNotes.pieces(line)
        guard !texts.isEmpty else { return }
        lines += texts
        saveLines()
        texts.forEach { notes().keep(once: $0) }
    }
    func removeLine(at index: Int) {
        guard lines.indices.contains(index) else { return }
        let text = lines.remove(at: index)
        saveLines()
        if !lines.contains(text) { notes().drop(text) }
    }
    /// The line being typed is kept with the others.
    func keepDraft() { keep(line: draft); draft = "" }
    /// Closed in the middle of a step: what was typed in it is not lost.
    private func hold() {
        guard let step, ending == nil else { return }
        if step.kind == .notes { keepDraft() }
        let begun = questions.flatMap { $0.index > 0 || !$0.answers.isEmpty ? $0 : nil }
        unfinished[step.id] = draft.isEmpty && begun == nil ? nil : Unfinished(day: day, draft: draft, questions: begun)
    }
    private func saveLines() { centers().checkin.keep(lines, on: day) }

    func setFirst(_ text: String) {
        // Seen again and unchanged: the plan of tomorrow does not get it twice.
        if let chosen = centers().checkin.book.first(for: day + 1), chosen == text.trimmingCharacters(in: .whitespacesAndNewlines) { done(.goalong); return }
        if centers().checkin.setFirst(text, evening: day) { done(.goalong) }
    }
    /// The step of the questions moves on by its last answer.
    func answer(_ edit: (inout CheckinRun) -> Void) {
        guard var run = questions else { return }
        edit(&run)
        questions = run
        guard run.isOver else { return }
        if run.answers.isEmpty { skip() } else if centers().checkin.finish(run, on: run.kind == .evening ? day : nil) { done(.goalong) }
    }
    /// What the first step of the work is: chosen last night, else the first slot of the day.
    var firstTask: (title: String, isChosen: Bool)? {
        if let title = centers().checkin.book.first(for: day) { return (title, true) }
        guard let plan = ConcentrationRuntime.shared.controller?.plan, plan.day == day.key,
              let slot = plan.agenda?.slots.first(where: { !$0.state.isFinished }) else { return nil }
        return (slot.title, false)
    }
    /// Its slot in the plan of today, when a session can start from it.
    var firstSlot: FocusAgendaSlot? {
        guard let task = firstTask, let plan = ConcentrationRuntime.shared.controller?.plan, plan.day == day.key else { return nil }
        return plan.agenda?.slots.first { !$0.state.isFinished && $0.itemID != nil && $0.title.compare(task.title, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
    }
    /// « Démarrer » of that step: the slot of the plan with this name, by the real session. False: no slot, nothing starts.
    func startFirstTask() -> Bool {
        guard let controller = ConcentrationRuntime.shared.controller, let slot = firstSlot, (try? controller.startAgendaSlot(slot.id)) != nil else { return false }
        done(.goalong)
        return true
    }

    // MARK: Time

    func tick() {
        guard let step, !isPaused, flash == nil, let end else { return }
        let value = max(0, Int((end - uptime()).rounded(.up)))
        if value != left { left = value }
        guard value == 0 else { return }
        self.end = nil
        if step.check == .timer { done(.timer) }
    }

    /// These questions are already answered for this day, here or elsewhere, and so is the first thing of tomorrow: nothing is asked twice.
    private func isAnswered(_ step: Routine.Step) -> Bool {
        let checkin = centers().checkin
        if step.kind == .tomorrow { return checkin.book.first(for: day + 1) != nil }
        // All taken out of the list but the first thing of tomorrow, which this routine asks itself.
        if let kind = step.questions, asked(kind).isEmpty { return true }
        guard let kind = step.questions, let record = checkin.book.record(kind, kind == .evening ? day : checkin.day(kind)) else { return false }
        // « Préparer demain » alone is not an answer to the questions of the evening.
        return record.answers.keys.contains { $0 != CheckinQuestion.first }
    }
    private func asked(_ kind: CheckinKind) -> [CheckinQuestion] {
        let apart = routine?.steps.contains { $0.kind == .tomorrow } == true
        return centers().checkin.book.questions(kind).filter { !apart || $0.id != CheckinQuestion.first }
    }
    /// `again`: back on a step, which is shown even when it is already answered, with its answers. Never one left without any question.
    private func enter(again: Bool = false) {
        already = []
        while let step, isAnswered(step), !again || step.questions.map({ asked($0).isEmpty }) == true {
            results.append(.init(id: step.id, name: step.name, by: .goalong))
            already.append(step.name); alone.insert(step.id)
        }
        draft = ""; questions = nil
        guard let step else { return }
        let kept = unfinished.removeValue(forKey: step.id).flatMap { $0.day == day ? $0 : nil }
        draft = kept?.draft ?? (again && step.kind == .tomorrow ? centers().checkin.book.first(for: day + 1) ?? "" : "")
        if step.kind == .training { TrainingStore.shared.reload() }
        lines = step.kind == .notes ? centers().checkin.lines(on: day) : []
        questions = step.questions.map { kind in
            let checkin = centers().checkin, questions = asked(kind)
            let noted = again ? checkin.book.record(kind, kind == .evening ? day : checkin.day(kind))?.noted(questions) ?? [:] : [:]
            let fresh = CheckinRun(kind, questions: questions, noted: noted)
            if let begun = kept?.questions, begun.questions == fresh.questions { return begun }
            return fresh
        }
        since = uptime()
        end = step.seconds > 0 ? uptime() + Double(step.seconds) : nil
        left = step.seconds; rest = nil
    }
    private func pass(_ by: RoutineRun.By?) {
        guard let step, flash == nil, ending == nil else { return }
        if isPaused { resume() }
        if step.kind == .notes { keepDraft() }
        count()
        guard by != nil, flashes > 0 else { settle(step, by); return }
        flash = by; left = 0; pending = (step, by)
        DispatchQueue.main.asyncAfter(deadline: .now() + flashes) { [weak self] in self?.settle() }
    }
    private var pending: (step: Routine.Step, by: RoutineRun.By?)?
    private func settle() { if let value = pending { settle(value.step, value.by) } }
    private func settle(_ step: Routine.Step, _ by: RoutineRun.By?) {
        pending = nil; flash = nil
        guard let routine else { return }
        alone.remove(step.id)
        results.append(.init(id: step.id, name: step.name, by: by))
        enter()
        guard let next = self.step else { finish(routine); return }
        save()
        sound(routine.cue, next.name)
    }
    private func finish(_ routine: Routine) {
        since = nil; end = nil; left = 0
        let run = RoutineRun(day: day, minute: minute, seconds: Int(spent), steps: results, total: routine.steps.count)
        centers().routines.finish(run, of: routine.id)
        ending = Ending(routine: routine, run: run, isTomorrowReady: centers().checkin.book.first(for: day + 1) != nil)
        follow()
        sound(routine.cue == .voice ? .chime : routine.cue, "")
    }
    private func count() {
        if let since { spent += uptime() - since }
        since = isPaused ? nil : uptime()
    }
    private func save() {
        guard let routine else { return }
        centers().routines.keep(results.isEmpty ? nil : RoutinePlace(routineID: routine.id, day: day, minute: minute, spent: Int(spent), results: results))
    }

    /// The timer runs only while a routine plays.
    private func follow() {
        let plays = routine != nil && ending == nil && !isPaused
        if plays, timer == nil {
            let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
            timer.tolerance = 0.05
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        } else if !plays { timer?.invalidate(); timer = nil }
    }
    private func watch() {
        guard watched.isEmpty else { return }
        let mac = NSWorkspace.shared.notificationCenter, app = NotificationCenter.default
        watched = [
            (mac, mac.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.pause() } }),
            (app, app.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.close() } }),
        ]
    }

    #if DEBUG
    /// Gallery: a routine frozen at a moment, without timer, sound or file.
    func show(_ routine: Routine, day: HabitDay, results: [RoutineRun.Step], left: Int, lines: [String] = [], questions: CheckinRun? = nil,
              flash: RoutineRun.By? = nil, ending: Ending? = nil) {
        (self.routine, self.day, self.results, self.left) = (routine, day, results, left)
        (self.lines, self.questions, self.flash, self.ending) = (lines, questions, flash, ending)
    }
    #endif
}

/// Between two steps: two short notes made here, or the voice of the Mac. Nothing leaves the Mac.
@MainActor enum RoutineSound {
    private static let low = NSSound(data: TrainingBeep.wave(hertz: 660, seconds: 0.16)), high = NSSound(data: TrainingBeep.wave(hertz: 880, seconds: 0.4))
    private static let voice = AVSpeechSynthesizer()

    static func play(_ cue: Routine.Cue, next: String) {
        switch cue {
        case .none: break
        case .chime:
            low?.stop(); low?.play()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { high?.stop(); high?.play() }
        case .voice:
            let words = AVSpeechUtterance(string: "Ensuite : \(next)")
            words.voice = AVSpeechSynthesisVoice(language: "fr-FR")
            voice.speak(words)
        }
    }
}
#endif
