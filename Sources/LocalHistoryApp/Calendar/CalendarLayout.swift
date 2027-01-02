#if os(macOS)
import Foundation

/// T-portage C4, page « Calendrier » : what the page draws, as plain values, and the arithmetic of the mock-up.
/// Nothing here reads a file, the agenda or the clock.
enum CalendarSpan: String, CaseIterable, Identifiable {
    case day, week, month
    var id: String { rawValue }
    var title: String {
        switch self {
        case .day: return "Jour"
        case .week: return "Semaine"
        case .month: return "Mois"
        }
    }
}

/// One moment, as a day and a minute of that day.
struct CalendarNow: Equatable {
    let date: Date
    let key: String
    let minute: Int
    init(_ now: Date, calendar: Calendar = .current) {
        date = calendar.startOfDay(for: now); key = FocusCalendar.dayKey(now, calendar: calendar)
        let parts = calendar.dateComponents([.hour, .minute], from: now)
        minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }
    /// The next quarter of an hour, never before now.
    var nextQuarter: Int { CalendarLayout.ceilQuarter(minute) }
}

struct CalendarBlock: Identifiable, Equatable {
    /// `own`: a slot of the day plan. `routine`: a slot of the repeated day. `agenda`: an event of macOS, read only.
    enum Kind: Equatable { case own, routine, agenda }
    let id: String
    let day: String
    let date: Date
    var start: Int
    var end: Int
    let title: String
    let kind: Kind
    var isDone = false
    var isRunning = false
    /// An event marked « Libre » in macOS: shown, never in the way.
    var isFree = false
    var slot: FocusAgendaSlot?
    var project: String?
    var calendarName: String?
    /// A routine of « Habitudes », not a slot of the plan.
    var routine: UUID?
    /// An event of macOS repeated every day, or nearly.
    var isDaily = false

    /// Comes back every day: hidden until « Journée type » is on.
    var isTypical: Bool { kind == .routine || isDaily }
    /// Takes its time: another block cannot be placed there.
    var occupies: Bool { !isTypical && !isFree && !isDone }
    func isOver(_ now: CalendarNow) -> Bool { day < now.key || (day == now.key && end <= now.minute) }
    static func id(slot: UUID, day: String) -> String { "\(day)|\(slot.uuidString)" }
}

/// All-day events: a line, no hour.
struct CalendarAnytime: Identifiable, Equatable {
    let id: String
    let title: String
    let calendarName: String?
    var isDaily = false
}

struct CalendarDay: Identifiable, Equatable {
    let key: String
    let date: Date
    var blocks: [CalendarBlock] = []
    var anytime: [CalendarAnytime] = []
    /// The plan of this day exists and cannot be read: said on the page, never written over.
    var isUnreadable = false
    /// How many blocks and lines « Journée type » would show.
    var hidden = 0
    var id: String { key }
}

/// « Pas encore prévu »: an action of today without its time, or a slot to place again.
struct CalendarWaiting: Identifiable, Equatable {
    let id: UUID
    let title: String
    /// What is left to place, in minutes. Nil: no duration was given.
    let minutes: Int?
    let isSlot: Bool
    var project: String?
    var contextURL: String?
    var note: String? {
        [project, isSlot ? "À replacer" : minutes.map { "Encore \(BlockingFormat.duration(minutes: $0))" }].compactMap { $0 }
            .joined(separator: " · ").nonEmptyCalendarText
    }
    var length: Int { min(240, max(15, minutes ?? 60)) }
}
private extension String {
    var nonEmptyCalendarText: String? { isEmpty ? nil : self }
}

enum CalendarLayout {
    static let hourHeight: CGFloat = 40
    static let dayMinutes = 1_440

    // MARK: Days

    static func add(_ days: Int, to date: Date, _ calendar: Calendar) -> Date {
        calendar.startOfDay(for: calendar.date(byAdding: .day, value: days, to: date) ?? date)
    }
    static func monthStart(_ date: Date, _ calendar: Calendar) -> Date { calendar.dateInterval(of: .month, for: date)?.start ?? date }

    /// Where a view that shows `date` starts: that day, or the first of its month. The past is there too, to be read only.
    static func start(_ span: CalendarSpan, showing date: Date, calendar: Calendar = .current) -> Date {
        let day = calendar.startOfDay(for: date)
        return span == .month ? monthStart(day, calendar) : day
    }
    static func stepped(_ span: CalendarSpan, from start: Date, by step: Int, calendar: Calendar = .current) -> Date {
        let next: Date
        switch span {
        case .day: next = add(step, to: start, calendar)
        case .week: next = add(7 * step, to: start, calendar)
        case .month: next = calendar.date(byAdding: .month, value: step, to: start) ?? start
        }
        return self.start(span, showing: next, calendar: calendar)
    }
    /// The view is at its place of now: from today, or the month of today.
    static func isAtStart(_ span: CalendarSpan, start: Date, today: Date, calendar: Calendar = .current) -> Bool {
        start == self.start(span, showing: today, calendar: calendar)
    }

    /// The days drawn: one, seven from `start`, or the whole weeks (Monday first) of a month.
    static func days(_ span: CalendarSpan, from start: Date, calendar: Calendar = .current) -> [Date] {
        switch span {
        case .day: return [start]
        case .week: return (0..<7).map { add($0, to: start, calendar) }
        case .month:
            let first = monthStart(start, calendar)
            let lead = (calendar.component(.weekday, from: first) + 5) % 7
            let count = calendar.range(of: .day, in: .month, for: first)?.count ?? 30
            return (0..<((lead + count + 6) / 7 * 7)).map { add($0 - lead, to: first, calendar) }
        }
    }

    // MARK: Build

    /// The days of the page from the plans, the slots of the repeated day and the events already read. To know the events that
    /// come back every day, `events` goes six days further than `dates` on both sides. `today`: its key.
    static func build(_ dates: [Date], plans: [String: FocusPlan], unreadable: Set<String> = [], events: [GoalongCalendarEvent],
                      template: [FocusAgendaSlot] = [], today: String? = nil, calendar: Calendar = .current) -> [CalendarDay] {
        let daily = CalendarTypicalDay.daily(events, calendar: calendar)
        return dates.map { date in
            let key = FocusCalendar.dayKey(date, calendar: calendar), next = add(1, to: date, calendar)
            var day = CalendarDay(key: key, date: date, isUnreadable: unreadable.contains(key))
            let agenda = plans[key]?.agenda, hasBegun = today.map { key <= $0 } ?? false
            for slot in agenda?.slots ?? [] where slot.state != .skipped && slot.state != .unscheduled {
                let isTypical = agenda.map { CalendarTypicalDay.isTypical(slot, in: $0, template: template, hasBegun: hasBegun) } ?? false
                let item = plans[key]?.items.first { $0.id == slot.itemID }
                day.blocks.append(CalendarBlock(id: CalendarBlock.id(slot: slot.id, day: key), day: key, date: date, start: slot.startMinute,
                                                end: slot.endMinute, title: slot.title, kind: isTypical ? .routine : .own,
                                                isDone: slot.state == .done, isRunning: slot.state == .active, slot: slot, project: item?.project))
            }
            for event in events where event.start < next && event.end > date {
                let title = event.title.isEmpty ? "Sans titre" : event.title
                let name = event.calendarName.isEmpty ? nil : event.calendarName
                let isDaily = daily.contains(.init(id: event.id, start: event.start))
                if event.allDay {
                    // Two calendars of public holidays give the same day twice.
                    let said = CalendarTypicalDay.name(event.title)
                    if !said.isEmpty, day.anytime.contains(where: { CalendarTypicalDay.name($0.title) == said }) { continue }
                    day.anytime.append(CalendarAnytime(id: "\(key)|\(event.id)", title: title, calendarName: name, isDaily: isDaily)); continue
                }
                let start = event.start <= date ? 0 : minute(event.start, calendar)
                let end = event.end >= next ? dayMinutes : minute(event.end, calendar)
                // The hour that repeats when the clocks go back can end « before » it starts.
                day.blocks.append(CalendarBlock(id: "\(key)|\(event.id)|\(start)", day: key, date: date, start: start, end: max(end, start + 1),
                                                title: title, kind: .agenda, isFree: !event.isPlannedBusy, calendarName: name, isDaily: isDaily))
            }
            day.blocks.sort { ($0.start, $0.end, $0.id) < ($1.start, $1.end, $1.id) }
            return day
        }
    }
    private static func minute(_ date: Date, _ calendar: Calendar) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    /// Today's open actions with time still to place, then the slots to place again. `hidden`: the slots of the repeated day,
    /// when it is not shown.
    static func waiting(_ plan: FocusPlan?, running: UUID? = nil, hidden: Set<UUID> = []) -> [CalendarWaiting] {
        guard let plan else { return [] }
        let slots = plan.agenda?.slots ?? []
        let items: [CalendarWaiting] = plan.items.filter { $0.status == .open && $0.id != running }.compactMap { item in
            let mine = slots.filter { $0.itemID == item.id && $0.state != .skipped }
            if mine.contains(where: { $0.state == .unscheduled }) { return nil }
            let placed = mine.reduce(0) { $0 + $1.durationMinutes }
            if let estimate = item.estimateMinutes, placed > 0, estimate - placed < 15 { return nil }
            if item.estimateMinutes == nil, placed > 0 { return nil }
            return CalendarWaiting(id: item.id, title: item.title, minutes: item.estimateMinutes.map { $0 - placed }, isSlot: false,
                                   project: item.project, contextURL: item.contextURL)
        }
        let again = slots.filter { $0.state == .unscheduled && ($0.itemID != nil || !hidden.contains($0.id)) }.map { slot in
            CalendarWaiting(id: slot.id, title: slot.title, minutes: slot.durationMinutes, isSlot: true, contextURL: slot.contextURL)
        }
        return items + again
    }

    // MARK: Grid

    /// 7 h to 23 h, wider when a block asks for it.
    static func hours(_ days: [CalendarDay], also draft: (start: Int, end: Int)? = nil) -> ClosedRange<Int> {
        var low = 7, high = 23
        for block in days.flatMap(\.blocks) { low = min(low, block.start / 60); high = max(high, (block.end + 59) / 60) }
        if let draft { low = min(low, draft.start / 60); high = max(high, (draft.end + 59) / 60) }
        return low...min(24, high)
    }
    static func y(_ minute: Int, from firstHour: Int) -> CGFloat { CGFloat(minute - firstHour * 60) * hourHeight / 60 }
    /// The minute and the half-hour under the pointer.
    static func minute(at y: CGFloat, from firstHour: Int) -> Int { firstHour * 60 + Int((y * 60 / hourHeight).rounded()) }
    static func half(at y: CGFloat, from firstHour: Int) -> Int { firstHour * 60 + max(0, Int(y / (hourHeight / 2))) * 30 }
    static func height(_ start: Int, _ end: Int) -> CGFloat { max(18, CGFloat(end - start) * hourHeight / 60 - 2) }
    /// How far under the top of a block the line of the hour passes. Nil: it does not cross this block.
    static func line(_ minute: Int, from start: Int, height: CGFloat) -> CGFloat? {
        let line = CGFloat(minute - start) * hourHeight / 60
        return line > 0 && line < height ? line : nil
    }
    /// The lines the name may take in a block of this height, the hour under it.
    static func nameLines(_ height: CGFloat) -> Int { max(1, Int((height - 15 - 7) / 15)) }
    /// Under this height, the name alone, on one line.
    static let shortHeight: CGFloat = 34

    /// What a block shows in its column. `word`: its longest word, `hours`: « 14:00–16:00 », both as drawn.
    struct Face: Equatable { let dot, hours: Bool; let lines: Int }
    /// The name comes first: the dot, then the hour leave when they do not fit. A word is never cut onto a second line.
    static func face(word: CGFloat, hours: CGFloat, width: CGFloat, height: CGFloat) -> Face {
        let room = width - 14, showsHours = height >= shortHeight && hours <= room
        return Face(dot: word + 11 <= room, hours: showsHours,
                    lines: height < shortHeight || word > room ? 1 : showsHours ? nameLines(height) : max(1, Int((height - 7) / 15)))
    }

    struct Lane: Equatable { let index, count: Int }
    /// Blocks that share a moment sit side by side. A block is drawn at least 18 pt high: it counts for half an hour.
    static func lanes(_ blocks: [CalendarBlock]) -> [String: Lane] {
        func end(_ block: CalendarBlock) -> Int { max(block.end, block.start + 30) }
        var result: [String: Lane] = [:], group: [(CalendarBlock, Int)] = [], ends: [Int] = [], groupEnd = -1
        func close() {
            for (block, lane) in group { result[block.id] = Lane(index: lane, count: ends.count) }
            group = []; ends = []; groupEnd = -1
        }
        for block in blocks.sorted(by: { ($0.start, -$0.end, $0.id) < ($1.start, -$1.end, $1.id) }) {
            if block.start >= groupEnd { close() }
            let lane = ends.firstIndex { $0 <= block.start } ?? ends.count
            if lane == ends.count { ends.append(end(block)) } else { ends[lane] = end(block) }
            group.append((block, lane)); groupEnd = max(groupEnd, end(block))
        }
        close()
        return result
    }

    // MARK: Free time

    static func ceilQuarter(_ minute: Int) -> Int { (minute + 14) / 15 * 15 }

    /// The block already there. What comes back every day and « Libre » events leave their time.
    static func clash(_ blocks: [CalendarBlock], start: Int, end: Int, except id: String? = nil) -> CalendarBlock? {
        blocks.filter { $0.occupies && $0.id != id && $0.start < end && $0.end > start }.min { $0.start < $1.start }
    }
    /// The first gap of `length` minutes, on a quarter of an hour.
    static func free(_ blocks: [CalendarBlock], from: Int, length: Int, until: Int = dayMinutes, except id: String? = nil) -> Int? {
        var cursor = ceilQuarter(from)
        while cursor + length <= until {
            guard let taken = clash(blocks, start: cursor, end: cursor + length, except: id) else { return cursor }
            cursor = max(cursor + 15, ceilQuarter(taken.end))
        }
        return nil
    }
    /// What a click on a free half-hour offers: an hour, less when something follows, never before now. Nil: nothing free there.
    static func offer(_ day: CalendarDay, at minute: Int, now: CalendarNow) -> (start: Int, end: Int)? {
        guard day.key >= now.key, !day.isUnreadable, (0..<dayMinutes).contains(minute) else { return nil }
        let half = minute / 30 * 30
        let start = day.key == now.key ? max(half, now.nextQuarter) : half
        guard start < half + 30, clash(day.blocks, start: start, end: start + 15) == nil else { return nil }
        let next = day.blocks.filter { $0.occupies && $0.start >= start + 15 }.map(\.start).min() ?? dayMinutes
        return (start, min(start + 60, next, dayMinutes))
    }

    /// What a drag over the free part of a day draws, on quarters of an hour: never before now nor over a block, a quarter at
    /// least. `from`: the minute where the button went down. Nil: that place is not free.
    static func stretch(_ day: CalendarDay, from: Int, to: Int, now: CalendarNow) -> (start: Int, end: Int)? {
        guard day.key >= now.key, !day.isUnreadable else { return nil }
        func quarter(_ minute: Int) -> Int { min(dayMinutes, max(0, (minute + 7) / 15 * 15)) }
        let anchor = quarter(from), other = quarter(to), taken = day.blocks.filter(\.occupies)
        guard !taken.contains(where: { $0.start <= from && from < $0.end || $0.start < anchor && anchor < $0.end }) else { return nil }
        let open = day.key == now.key ? now.nextQuarter : 0
        guard max(anchor, other) >= open else { return nil }
        let low = max(open, taken.filter { $0.end <= anchor }.map(\.end).max() ?? 0)
        let high = taken.filter { $0.start >= anchor }.map(\.start).min() ?? dayMinutes
        guard high - low >= 15 else { return nil }
        var start = max(low, min(anchor, other)), end = min(high, max(anchor, other))
        if end - start < 15 {
            if other < anchor, end - 15 >= low { start = end - 15 } else if start + 15 <= high { end = start + 15 } else { start = end - 15 }
        }
        return start >= low && end <= high ? (start, end) : nil
    }

    // MARK: Month

    /// Three lines fit in a cell: over three, two and « +N de plus ». What comes back every day never takes the line of the rest.
    static func monthItems(_ day: CalendarDay) -> (shown: [CalendarBlock], more: Int) {
        let all = day.blocks.filter { !$0.isTypical } + day.blocks.filter(\.isTypical)
        return all.count > 3 ? (Array(all.prefix(2)), all.count - 2) : (all, 0)
    }
}

/// The words of the page about days and hours.
enum CalendarText {
    static func hours(_ start: Int, _ end: Int) -> String {
        "\(GoalongUIFormat.time(minuteOfDay: start))–\(GoalongUIFormat.time(minuteOfDay: end))"
    }
    static func shortDay(_ date: Date, _ calendar: Calendar = .current) -> String { HomeDate.text(date, "EEE d MMM", calendar) }
    /// « ven. 18 juil. · 17:00–18:00 »
    static func when(_ date: Date, _ start: Int, _ end: Int, _ calendar: Calendar = .current) -> String {
        "\(shortDay(date, calendar)) · \(hours(start, end))"
    }
    /// « lun. 21 juil. à 14:00 »
    static func at(_ date: Date, _ start: Int, _ calendar: Calendar = .current) -> String {
        "\(shortDay(date, calendar)) à \(GoalongUIFormat.time(minuteOfDay: start))"
    }
    /// « 18 – 24 juillet », « 28 juillet – 3 août », « Aujourd’hui, 18 juillet », « juillet 2026 ».
    static func range(_ span: CalendarSpan, start: Date, today: Date, calendar: Calendar = .current) -> String {
        func year(_ date: Date) -> String {
            calendar.component(.year, from: date) == calendar.component(.year, from: today) ? "" : HomeDate.text(date, " yyyy", calendar)
        }
        switch span {
        case .day:
            let date = HomeDate.text(start, "d MMMM", calendar) + year(start)
            if calendar.isDate(start, inSameDayAs: today) { return "Aujourd’hui, \(date)" }
            if calendar.isDate(start, inSameDayAs: CalendarLayout.add(1, to: today, calendar)) { return "Demain, \(date)" }
            return HomeDate.text(start, "EEEE d MMMM", calendar) + year(start)
        case .week:
            let end = CalendarLayout.add(6, to: start, calendar)
            let first = calendar.isDate(start, equalTo: end, toGranularity: .month) ? HomeDate.text(start, "d", calendar)
                : HomeDate.text(start, "d MMMM", calendar)
            return "\(first) – \(HomeDate.text(end, "d MMMM", calendar))\(year(end))"
        case .month: return HomeDate.text(start, "MMMM yyyy", calendar)
        }
    }
    /// VoiceOver: the whole block in one sentence.
    static func spoken(_ block: CalendarBlock, now: CalendarNow, _ calendar: Calendar = .current) -> String {
        var parts = [block.title, HomeDate.text(block.date, "EEEE d MMMM", calendar), hours(block.start, block.end)]
        if block.isDone { parts.append("fait") } else if block.isRunning { parts.append("en cours") } else if block.isOver(now) { parts.append("passé") }
        switch block.kind {
        case .agenda: parts.append("vient de ton calendrier")
        case .routine: parts.append(block.routine == nil ? "journée type" : "routine")
        case .own: break
        }
        return parts.joined(separator: ", ")
    }
}
#endif
