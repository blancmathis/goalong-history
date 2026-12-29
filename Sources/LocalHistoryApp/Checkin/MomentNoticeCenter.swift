#if os(macOS)
import AppKit
import Combine
import Darwin
import LocalHistoryCore

/// What the center needs from its banner. Tests give their own: nothing on screen.
@MainActor protocol MomentNoticePresenting: AnyObject {
    func show(_ notice: MomentNotice, canWait: Bool, act: @escaping (MomentNoticeAnswer) -> Void)
    func close()
}
enum MomentNoticeAnswer { case start, later, gone }

/// Says that it is the hour of a routine or of questions. Twice at most for one moment, never one hour late. What is
/// shown is written first: a file that cannot be written shows nothing.
@MainActor final class MomentNoticeCenter: ObservableObject {
    static let shared = MomentNoticeCenter(store: .standard(folder: "Habits", name: "notices"))
    /// Read by the views: the gallery puts its own here.
    static var current: MomentNoticeCenter {
        #if DEBUG
        if let gallery { return gallery }
        #endif
        return shared
    }
    #if DEBUG
    static var gallery: MomentNoticeCenter?
    #endif

    typealias Source = @MainActor (Date, [String: MomentNoticeBook.Opening]) -> [MomentNotice]

    @Published private(set) var book = MomentNoticeBook()
    private(set) var isReadOnly = false
    private(set) var showing: MomentNotice?
    /// Opens Goalong on what the person starts.
    var onStart: (MomentNotice.What) -> Void = { _ in }
    private let store: PageFileStore<MomentNoticeBook>
    private let clock: () -> Date
    private let calendar: () -> Calendar
    private let source: Source
    private let isHeld: @MainActor () -> Bool
    private let isOn: @MainActor () -> Bool
    private var presenter: MomentNoticePresenting?
    /// The moment of the last look, and what was waiting then: an hour chosen after it is past says nothing.
    private var last: Date?
    private var known: Set<String> = []
    private var isLocked = false
    private var timer: Timer?
    private var watched: [(NotificationCenter, NSObjectProtocol)] = []
    private var links: Set<AnyCancellable> = []

    init(store: PageFileStore<MomentNoticeBook>, clock: @escaping () -> Date = { GoalongToday.now }, calendar: @escaping () -> Calendar = { .current },
         presenter: MomentNoticePresenting? = nil, isOn: @escaping @MainActor () -> Bool = { GoalongNewInterface.current },
         isHeld: @escaping @MainActor () -> Bool = MomentNoticeCenter.somethingElse, source: Source? = nil) {
        (self.store, self.clock, self.calendar, self.presenter, self.isOn, self.isHeld) = (store, clock, calendar, presenter, isOn, isHeld)
        self.source = source ?? { MomentNoticeCenter.live($0, calendar(), $1) }
        do { book = try store.load().book } catch { isReadOnly = true }
    }

    // MARK: The setting

    func notifies(_ id: String) -> Bool { !book.silent.contains(id) }
    @discardableResult func set(_ id: String, notifies: Bool) -> Bool {
        // What is already past when it is turned on is not said late.
        let now = clock(), past = notifies ? source(now, book.opened).filter { $0.id == id && $0.due <= now } : []
        return change { book in
            book.silent.removeAll { $0 == id }
            if !notifies { book.silent.append(id) }
            for value in past { book.shown[value.key, default: .init()].closed = true }
        }
    }

    @discardableResult private func change(_ edit: (inout MomentNoticeBook) -> Void) -> Bool {
        guard !isReadOnly else { return false }
        var next = book
        edit(&next); next.prune()
        guard next != book else { return true }
        guard (try? store.save(next)) != nil else { return false }
        book = next
        return true
    }

    // MARK: What there is to say

    /// Everything Goalong knows with an hour.
    static func live(_ now: Date, _ calendar: Calendar, _ opened: [String: MomentNoticeBook.Opening]) -> [MomentNotice] {
        let routines = RoutinesCenter.current, checkin = CheckinCenter.current, sets = QuestionSetCenter.current
        return MomentNoticeRules.all(at: now, calendar: calendar, routines: routines.rules, checkin: checkin.isReadOnly ? nil : checkin.book, opened: opened,
                                      sets: sets.isReadOnly ? nil : sets.book, session: QuestionSetCenter.lastSession()) { day in
            guard let plan = ConcentrationRuntime.shared.controller?.plan, plan.day == day.key else { return nil }
            return plan.agenda?.slots.filter { $0.state != .skipped && $0.state != .unscheduled }.map(\.endMinute).max()
        } + ClosingNotices.all(BlockingRuntime.shared.controller?.lists ?? [], at: now, calendar: calendar)
            + LessCenter.current.notices(at: now, calendar: calendar)
    }
    /// A focus session, the screen of a block, or something that already takes the window.
    static func somethingElse() -> Bool {
        ConcentrationRuntime.shared.controller?.currentSession != nil || BlockingRuntime.shared.controller?.showsScreen == true
            || MomentStage.shared.moment != nil || RoutinePlayer.current.routine != nil || TrainingLive.shared.player != nil
    }

    func look() {
        guard isOn(), !isReadOnly else { hide(); return }
        let now = clock(), before = last
        last = now
        let values = source(now, book.opened).filter { !book.silent.contains($0.id) }, held = isLocked || isHeld()
        if let showing, held || !values.contains(where: { $0.key == showing.key }) { hide() }
        let live = values.filter { now >= $0.due && now < $0.end && book.shown[$0.key]?.closed != true }
        // Passed before Goalong was told of it (a new routine, another hour, the setting turned on): not said late.
        let late = live.filter { value in value.session == nil && book.shown[value.key] == nil && !known.contains(value.key) && before.map { value.due <= $0 } == true }
        if !late.isEmpty { change { book in for value in late { book.shown[value.key] = .init(closed: true) } } }
        let ready = live.filter { !late.contains($0) }
        known = Set(ready.map(\.key))
        guard showing == nil, !held, let presenter, let next = MomentNoticeRules.next(ready, book, now: now) else { return }
        let value = next.notice, canWait = MomentNoticeRules.canWait(value, book, now: now)
        guard change({ book in
            book.shown[value.key] = .init(times: (book.shown[value.key]?.times ?? 0) + 1)
            for other in next.dropped { book.shown[other.key, default: .init()].closed = true }
        }) else { return }
        showing = value
        presenter.show(value, canWait: canWait) { [weak self] in self?.answer($0, to: value) }
    }

    private func answer(_ answer: MomentNoticeAnswer, to value: MomentNotice) {
        guard showing?.key == value.key else { return }
        hide()
        switch answer {
        case .gone: break
        case .later:
            let again = clock().addingTimeInterval(MomentNoticeRules.later)
            if again < value.end { change { $0.shown[value.key]?.again = again } }
        case .start:
            change { $0.shown[value.key]?.closed = true }
            onStart(value.what)
        }
    }
    private func hide() {
        guard showing != nil else { return }
        showing = nil
        presenter?.close()
    }

    /// Started by hand, or from the menu bar: there is nothing left to say, even if it is closed at once.
    func began(_ what: MomentNotice.What, day: HabitDay, session: UUID? = nil) {
        let key = MomentNotice.key(MomentNotice.id(what), day, session: session)
        change { $0.shown[key, default: .init()].closed = true }
        if showing?.key == key { hide() }
    }

    // MARK: The Mac

    /// The Mac is opened. The first time after 5 h is the start of the day.
    func opens(isLaunch: Bool = false, boot: Date? = nil) {
        let now = clock(), calendar = calendar(), day = HabitDay(now, calendar: calendar), dawn = MomentNoticeRules.date(day, MomentNoticeRules.dawn, calendar)
        isLocked = false
        if now >= dawn, book.opened[day.key] == nil {
            // Goalong itself was opened later: only a Mac just started says when its day began.
            let at = isLaunch ? boot.flatMap { $0 >= dawn && $0 <= now ? $0 : nil } : now
            change { $0.opened[day.key] = .init(at: at) }
        }
        look()
    }
    func locks() { isLocked = true; hide() }

    func start(presenter: MomentNoticePresenting, onStart: @escaping (MomentNotice.What) -> Void) {
        guard timer == nil else { return }
        self.presenter = presenter; self.onStart = onStart
        if ForegroundSessionAvailability.isAvailable() { opens(isLaunch: true, boot: Self.boot()) } else { isLocked = true }
        let mac = DistributedNotificationCenter.default(), work = NSWorkspace.shared.notificationCenter
        watch(mac, .init("com.apple.screenIsLocked")) { $0.locks() }
        watch(mac, .init("com.apple.screenIsUnlocked")) { $0.opens() }
        watch(work, NSWorkspace.sessionDidResignActiveNotification) { $0.locks() }
        watch(work, NSWorkspace.screensDidSleepNotification) { $0.locks() }
        // Without a password the screen only lights up.
        for name in [NSWorkspace.sessionDidBecomeActiveNotification, NSWorkspace.screensDidWakeNotification] {
            watch(work, name) { if ForegroundSessionAvailability.isAvailable() { $0.opens() } }
        }
        watch(.default, .goalongFocusSessionDidChange) { $0.look() }
        watch(.default, .NSSystemClockDidChange) { $0.look() }
        watch(.default, .NSSystemTimeZoneDidChange) { $0.look() }
        RoutinePlayer.current.$routine.map { $0?.id }.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] id in
            if let id { self?.began(.routine(id), day: RoutinePlayer.current.runDay) } else { self?.look() }
        }.store(in: &links)
        MomentStage.shared.$moment.receive(on: DispatchQueue.main).sink { [weak self] moment in
            switch moment {
            case .questions(let kind)?: self?.began(.questions(kind), day: CheckinCenter.current.day(kind))
            case .set(let id)?:
                let sets = QuestionSetCenter.current
                if let set = sets.set(id) { self?.began(.set(id), day: sets.day(set), session: sets.about(set)) }
            case .routine?, .week?, nil: self?.look()
            }
        }.store(in: &links)
        let timer = Timer(timeInterval: 20, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.look() } }
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
    private func watch(_ center: NotificationCenter, _ name: Notification.Name, _ act: @escaping @MainActor (MomentNoticeCenter) -> Void) {
        watched.append((center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self { act(self) } }
        }))
    }
    private static func boot() -> Date? {
        var time = timeval(), size = MemoryLayout<timeval>.stride
        guard sysctlbyname("kern.boottime", &time, &size, nil, 0) == 0, time.tv_sec > 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(time.tv_sec))
    }
}
#endif
