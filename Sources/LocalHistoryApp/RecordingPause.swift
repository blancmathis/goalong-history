#if os(macOS)
import Foundation
import LocalHistoryCore

/// How long « Suspendre l’enregistrement » lasts. The recording resumes by itself at the end, except for `.open`.
enum RecordingPauseLength: String, CaseIterable, Identifiable {
    case hour, evening, morning, open
    var id: String { rawValue }

    static let eveningHour = 18, morningHour = 7
    /// Before this hour the night is not over: the next morning is the one of the same date.
    static let nightEndHour = 4

    /// What can be chosen now: « Jusqu’à ce soir » goes once the evening has begun.
    static func choices(now: Date, calendar: Calendar = .current) -> [RecordingPauseLength] {
        allCases.filter { $0 != .evening || calendar.component(.hour, from: now) < eveningHour }
    }

    /// Nil = no end: only the member resumes. A local hour, so a change of clocks in between is followed.
    func end(from now: Date, calendar: Calendar = .current) -> Date? {
        switch self {
        case .open: return nil
        case .hour: return now.addingTimeInterval(3_600)
        case .evening: return Self.at(Self.eveningHour, daysAfter: 0, now, calendar)
        case .morning: return Self.at(Self.morningHour, daysAfter: isThisMorning(now, calendar) ? 0 : 1, now, calendar)
        }
    }
    private func isThisMorning(_ now: Date, _ calendar: Calendar) -> Bool { calendar.component(.hour, from: now) < Self.nightEndHour }
    private static func at(_ hour: Int, daysAfter days: Int, _ now: Date, _ calendar: Calendar) -> Date? {
        guard let day = calendar.date(byAdding: .day, value: days, to: calendar.startOfDay(for: now)) else { return nil }
        return calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day)
    }

    func title(now: Date, calendar: Calendar = .current) -> String {
        switch self {
        case .hour: return "1 heure"
        case .evening: return "Jusqu’à ce soir"
        case .morning: return isThisMorning(now, calendar) ? "Jusqu’à ce matin" : "Jusqu’à demain matin"
        case .open: return "Jusqu’à ce que je reprenne"
        }
    }
    /// In the menu bar, under a pause already on.
    func short(now: Date, calendar: Calendar = .current) -> String {
        switch self {
        case .hour: return "1 heure"
        case .evening: return "Ce soir"
        case .morning: return isThisMorning(now, calendar) ? "Ce matin" : "Demain matin"
        case .open: return "Jusqu’à la reprise"
        }
    }
    /// The choice a running pause comes from.
    static func current(end: Date?, now: Date, calendar: Calendar = .current) -> RecordingPauseLength {
        guard let end else { return .open }
        return [.evening, .morning].first { $0.end(from: now, calendar: calendar) == end } ?? .hour
    }
    /// « jusqu’à 15:32 » for the hour, « 07:00 » for the others.
    func hint(now: Date, calendar: Calendar = .current) -> String? {
        end(from: now, calendar: calendar).map { (self == .hour ? "jusqu’à " : "") + RecordingPauseWindow.time($0, calendar) }
    }
}

/// A pause of the recording: when it began, and its end when it has one.
struct RecordingPauseWindow: Equatable {
    var start: Date?
    var end: Date?

    func isOver(at now: Date) -> Bool { end.map { $0 <= now } ?? false }
    /// The Mac's clock went back before the start: the end moves with it, or the pause would last as much longer.
    func following(clock now: Date) -> RecordingPauseWindow {
        guard let start, let end, now < start else { return self }
        return RecordingPauseWindow(start: now, end: now.addingTimeInterval(max(0, end.timeIntervalSince(start))))
    }

    static func time(_ date: Date, _ calendar: Calendar) -> String {
        GoalongUIFormat.time(minuteOfDay: calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date))
    }
    /// « 15:32 », « demain, 07:00 ».
    static func moment(_ end: Date, now: Date, calendar: Calendar = .current) -> String {
        if calendar.isDate(end, inSameDayAs: now) { return time(end, calendar) }
        if let next = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(end, inSameDayAs: next) {
            return "demain, " + time(end, calendar)
        }
        return HomeDate.text(end, "d MMMM", calendar) + ", " + time(end, calendar)
    }
    /// « Enregistrement en pause jusqu’à 15:32 »; without an end, the title alone.
    static func title(_ title: String, end: Date?, now: Date, calendar: Calendar = .current) -> String {
        end.map { "\(title) jusqu’à \(moment($0, now: now, calendar: calendar))" } ?? title
    }
}

/// What the end of a pause asks for now. Pure: `AppDelegate` applies it at launch, on waking, when the clock changes and
/// at the end itself. A pause without an end never gives anything but `.wait`.
enum RecordingPauseStep: Equatable {
    case endEverything
    case moveEverything(end: Date)
    case endByHand
    /// `byHand`: the window to keep, when the clock moved it. `until`: the next end, if there is one.
    case wait(byHand: RecordingPauseWindow?, until: Date?)

    /// `byHand`: nil when the recording is not paused by hand, or could not resume anyway (no consent, unreadable settings).
    static func next(global: GoalongGlobalPause, byHand: RecordingPauseWindow?, now: Date) -> RecordingPauseStep {
        if global.blocksActivity {
            // A damaged pause file keeps everything stopped until it is repaired.
            guard !global.invalid, let end = global.endsAt else { return .wait(byHand: nil, until: nil) }
            let window = RecordingPauseWindow(start: global.changedAt, end: end), moved = window.following(clock: now)
            if moved.isOver(at: now) { return .endEverything }
            if moved != window, let end = moved.end { return .moveEverything(end: end) }
            return .wait(byHand: nil, until: end)
        }
        guard let byHand else { return .wait(byHand: nil, until: nil) }
        let window = byHand.following(clock: now)
        return window.isOver(at: now) ? .endByHand : .wait(byHand: window == byHand ? nil : window, until: window.end)
    }
}
#endif
