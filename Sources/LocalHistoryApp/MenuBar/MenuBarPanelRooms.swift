#if os(macOS)
import Ambiance
import Foundation
import LocalHistoryCore
import SwiftUI

/// The rooms of the panel in the new interface (T-portage C7): the main one, and what a click opens in its place.
enum MenuBarRoom: Equatable { case main, session, sounds, light, today, note, ask, routine }

/// What the main room says when no session runs: one thing to do, and its button.
struct MenuBarFace: Equatable {
    enum Act: Equatable { case start, startRoutine, finishRoutine, recap, modules }
    var eyebrow: String
    var title: String
    /// The first concrete step of the task, written by the member.
    var step: String?
    var act: Act

    var button: String {
        switch act {
        case .start: return "Se concentrer"
        case .startRoutine: return "Commencer"
        case .finishRoutine: return "C’est fait"
        case .recap: return "Bilan"
        case .modules: return "Activer les séances"
        }
    }
}

/// The one calm line under the button: something is wrong, or suspended, or ready.
struct MenuBarCalm: Equatable {
    enum Kind: Equatable { case access, paused, update }
    enum Act: Equatable { case fix(MenuBarPanelModel.PanelFix), togglePause, update }
    var kind: Kind
    var title: String
    var detail: String
    var button: String?
    var act: Act?
    /// The other lengths of a pause already on.
    var lengths: [RecordingPauseLength] = []
}

extension MenuBarPanelModel {
    static let question = "Qu’est-ce que tu veux faire avancer ?"

    /// « Samedi après-midi ».
    static func partOfDay(_ date: Date, calendar: Calendar) -> String {
        let days = ["Dimanche", "Lundi", "Mardi", "Mercredi", "Jeudi", "Vendredi", "Samedi"]
        let hour = calendar.component(.hour, from: date)
        let day = days[(calendar.component(.weekday, from: date) - 1 + 7) % 7]
        return "\(day) \(hour < 12 ? "matin" : hour < 18 ? "après-midi" : "soir")"
    }

    private var isPaused: Bool { if case .paused = tracking { return true }; return false }

    var face: MenuBarFace {
        let part = isPaused ? "L’enregistrement est suspendu" : Self.partOfDay(now, calendar: calendar)
        guard concentrationEnabled else { return MenuBarFace(eyebrow: part, title: Self.question, act: .modules) }
        if let action = dayAction {
            let act: MenuBarFace.Act = !action.isRoutine ? .start : action.active ? .finishRoutine : .startRoutine
            return MenuBarFace(eyebrow: isPaused ? part : hourLine(action), title: action.title,
                               step: FocusDayUI.clean(action.nextAction), act: act)
        }
        if dayPlanEvening, dayPlanSummary != nil {
            let work = workKnown ? DayPlanDigest.workText(seconds: workSeconds) : nil
            return MenuBarFace(eyebrow: part, title: work.map { "\($0) de travail aujourd’hui." } ?? "C’est fini pour aujourd’hui.", act: .recap)
        }
        return MenuBarFace(eyebrow: part, title: Self.question, act: .start)
    }

    /// « Maintenant, encore 48 min », « Ensuite, à 14:00 », « À suivre » for a task without an hour.
    private func hourLine(_ action: DayAction) -> String {
        guard let hours = slotHours else { return action.time.map { "Ensuite, à \($0)" } ?? "À suivre" }
        if now < hours.start, !action.active { return action.time.map { "Ensuite, à \($0)" } ?? "À suivre" }
        let left = hours.end.timeIntervalSince(now)
        return left > 0 ? "Maintenant, encore \(GoalongUIFormat.timerLength(left))" : "Maintenant"
    }

    func performMain(_ act: MenuBarFace.Act) {
        switch act {
        case .start, .startRoutine, .finishRoutine: startFocus()
        case .recap: openRecap()
        case .modules: openModulesSettings()
        }
    }

    /// « Pomodoro, 25 min », « Séance libre »: what the black button starts.
    var sessionLine: String {
        focusKind == .free ? "Séance libre" : "Pomodoro, \(BlockingFormat.duration(minutes: focusMinutes))"
    }

    // MARK: The running session

    func eyebrow(of run: FocusRun) -> String {
        if case .lists(_, let until)? = sessionControls?.resting { return "En pause jusqu’à \(GoalongUIFormat.time(until))" }
        if let locked = run.lockedUntil { return "En séance jusqu’à \(GoalongUIFormat.time(locked))" }
        if run.phaseTitle.hasPrefix("Repos") { return run.phaseTitle }
        if run.cycle == nil, let left = run.remaining { return "En séance jusqu’à \(GoalongUIFormat.time(now.addingTimeInterval(left)))" }
        return "En séance"
    }

    /// « Cycle 2 sur 4, repos à 10:00 ». Nil when the timer already says everything.
    func cycleLine(of run: FocusRun) -> String? {
        guard let cycle = run.cycle, let cycles = run.cycles else { return nil }
        let rest = run.nextBreak.map { ", \(cycle == cycles ? "fin" : "repos") à \(GoalongUIFormat.time($0))" }
            ?? run.remaining.map { ", reprise à \(GoalongUIFormat.time(now.addingTimeInterval($0)))" } ?? ""
        return "Cycle \(cycle) sur \(cycles)\(rest)"
    }

    // MARK: The calm line

    var calm: MenuBarCalm? {
        switch tracking {
        case .attention(let title):
            if consentOff { return MenuBarCalm(kind: .access, title: title, detail: tu(trackingDetail), button: "Activer…", act: .togglePause) }
            let lacksAccess = attentionFix == .permissions && title != CaptureHealthState.inputTapUnavailable.frenchTitle
            return MenuBarCalm(kind: .access, title: lacksAccess ? "Il manque un accès à Goalong" : title, detail: tu(trackingDetail),
                               button: attentionFix?.label, act: attentionFix.map { .fix($0) })
        case .paused:
            return globalPaused
                ? MenuBarCalm(kind: .paused, title: RecordingPauseWindow.title("Tout est suspendu", end: pauseEnd, now: now, calendar: calendar), detail: tu(trackingDetail), button: "Reprendre…", act: .togglePause)
                : MenuBarCalm(kind: .paused, title: pauseEnd == nil ? "Suspendu jusqu’à la reprise" : RecordingPauseWindow.title("Suspendu", end: pauseEnd, now: now, calendar: calendar),
                              detail: "Tes règles restent actives.", button: "Reprendre", act: .togglePause,
                              lengths: RecordingPauseLength.choices(now: now, calendar: calendar)
                                  .filter { $0 != .current(end: pauseEnd, now: now, calendar: calendar) })
        case .active:
            return updateReady.map { MenuBarCalm(kind: .update, title: "Mise à jour prête", detail: "Version \($0)", button: "Voir", act: .update) }
        }
    }

    func perform(_ act: MenuBarCalm.Act) {
        switch act {
        case .fix(let fix): perform(fix)
        case .togglePause: togglePause()
        case .update: onShowUpdate()
        }
    }

    /// « 1 question · 2 à relire ». Nil when no agent waits.
    var inboxLine: String? {
        var parts: [String] = []
        if waitingProcessCount > 0 { parts.append(waitingProcessCount == 1 ? "1 question" : "\(waitingProcessCount) questions") }
        if reviewProcessCount > 0 { parts.append("\(reviewProcessCount) à relire") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// What is blocked now, in one line: the main room says it, its buttons are in « Aujourd’hui ». One block gives its own
    /// name; several give their number, and the last hour when every one of them has one.
    var blocksNow: (title: String, detail: String)? {
        let running = live.filter(\.blocks)
        guard let first = running.first else { return nil }
        guard running.count > 1 else { return (first.title, first.detail) }
        let ends = running.compactMap(\.end)
        let last = ends.count == running.count ? ends.max() : nil
        return ("\(running.count) blocages en cours", last.map { "Jusqu’à \(BlockingFormat.endTime($0)) au plus tard" } ?? "Voir jusqu’à quand")
    }

    // MARK: Moving in the panel

    func show(_ next: MenuBarRoom) {
        menuOpen = false
        guard next != room else { return }
        turn = next == .main ? -14 : 14
        room = next
        if next == .light { refreshLight() }
    }

    // MARK: Otto’s question

    /// Silent while the recording is suspended: his hours would be wrong.
    var question: OttoQuestion? {
        guard focusRun == nil, case .active = tracking else { return nil }
        return OttoQuestions.current.question
    }
    func answerNo() { OttoQuestions.current.no(notes: .current, now: now); leaveAsk() }
    func undoAnswer() { OttoQuestions.current.undo(notes: .current, now: now); refreshAfterAnswer() }
    private func leaveAsk() { if OttoQuestions.current.question == nil { show(.main) } }

    /// The panel opens on its main room, without motion.
    func resetRooms() {
        if menuOpen { menuOpen = false }
        if turn != 0 { turn = 0 }
        if room != .main { room = .main }
    }

    /// Esc: closes the menu, else goes back to the main room. False: the panel closes, as before.
    func stepBack() -> Bool {
        guard GoalongNewInterface.current else { return false }
        if menuOpen { menuOpen = false; return true }
        guard review == nil, room != .main else { return false }
        show(.main)
        return true
    }

    // MARK: Sounds

    static func previousSource(in sources: [AmbianceSource], before current: AmbianceSource?) -> AmbianceSource? {
        nextSource(in: sources.reversed(), after: current)
    }
    var canSkipSound: Bool {
        guard let current = ambianceCurrent else { return false }
        return ambianceSources.filter { $0.kind == current.kind && $0.isAvailable }.count > 1
    }
    func playPrevious() {
        if let source = Self.previousSource(in: ambianceSources, before: ambianceCurrent) { play(source) }
    }

    // MARK: Light

    var hasLight: Bool { hasRedScreen || light != nil }
    func refreshLight() {
        let next = light?.lamps
        if lamps != next { lamps = next }
    }
    func setLamp(_ lamp: MenuBarLampKind, _ value: Double) {
        guard value.isFinite else { return }
        let level = min(1, max(0, value))
        switch lamp {
        case .screen: if lamps?.screen.enabled == true { light?.setScreen(level) }
        case .keys: if lamps?.keys.enabled == true { light?.setKeys(level) }
        case .red: setRedLamp(level)
        }
        refreshLight()
    }
    /// The bottom of the lamp is off. A protected range holds its floor: off is never asked by a drag.
    private func setRedLamp(_ level: Double) {
        if level < 0.02 {
            if redScreen.isProtected { setRedScreenIntensity(level) } else if redScreen.on { setRedScreen(false) }
            return
        }
        setRedScreenIntensity(level)
        if !redScreen.on { setRedScreen(true) }
    }

    /// Something here can be brought back to normal by one click (a protected level never is).
    var lightIsChanged: Bool {
        (redScreen.on && !redScreen.isProtected) || [lamps?.screen, lamps?.keys].contains { $0?.limited == true && $0?.enabled == true }
    }
    /// « Lumière du soir » and « Revenir à la normale ».
    func toggleEveningLight() {
        let back = lightIsChanged
        if lamps?.screen.enabled == true { light?.setScreen(back ? 1 : 0.7) }
        if lamps?.keys.enabled == true { light?.setKeys(back ? 1 : 0.1) }
        if hasRedScreen, !redScreen.isProtected { setRedLamp(back ? 0 : 0.8) }
        refreshLight()
    }
}
#endif
