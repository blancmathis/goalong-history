#if os(macOS)
import Ambiance
import AppKit
import Foundation
import SwiftUI
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// R13a guards. A view change must not wait: no full scan of a period's segments each time the page reads a total,
/// and no animated transaction that holds back the page's `.task(id:)` reads. Both budgets keep a wide margin, so a
/// slow runner stays green while the former code stays red (see each test).
final class ViewSwitchBudgetTests: XCTestCase {
    /// A busy 28-day period: ~1,500 segments a day, as on a member with a context change every 40 s.
    private static func busyPeriod(days: Int = 28, perDay: Int = 1_500) -> GoalongLocalAnalytics.Period {
        let kinds: [GoalongLocalAnalytics.Kind] = [.work, .other, .unclassified, .work, .idle, .unobserved]
        let origin = Date(timeIntervalSince1970: 1_790_000_000)
        return GoalongLocalAnalytics.Period(days: (0..<days).map { day in
            let start = origin.addingTimeInterval(Double(day) * 86_400)
            let segments = (0..<perDay).map { index in
                var segment = GoalongLocalAnalytics.Segment(
                    start: start.addingTimeInterval(Double(index) * 40), end: start.addingTimeInterval(Double(index + 1) * 40),
                    kind: kinds[index % kinds.count], application: "App \(index % 9)", bundleIdentifier: "fr.exemple.app\(index % 9)",
                    host: index % 3 == 0 ? "site\(index % 5).exemple.fr" : nil)
                segment.task = index % 4 == 0 ? "Tâche \(index % 3)" : nil
                return segment
            }
            return GoalongLocalAnalytics.Day(date: start, end: start.addingTimeInterval(86_400), state: .ready,
                                             segments: segments, eventCount: perDay * 10, classifierVersions: [])
        })
    }

    /// The former code filtered every segment of the period on each read (~170 ms per round here, ~17 s for 100 rounds);
    /// the totals are now computed once with the day. Budget: 100 rounds in 1 s.
    func testPeriodTotalsDoNotRescanSegmentsOnEachRead() {
        let period = Self.busyPeriod()
        let summary = GoalongActivitySummary(period: period, previous: period, now: .distantFuture)
        // Same values as the definitions they replace.
        for day in period.days.prefix(3) {
            for kind in GoalongLocalAnalytics.Kind.allCases {
                XCTAssertEqual(day.seconds(kind), day.segments.filter { $0.kind == kind }.reduce(0) { $0 + $1.seconds })
            }
            XCTAssertEqual(day.observedSeconds, day.segments.filter { $0.kind != .unobserved }.reduce(0) { $0 + $1.seconds })
            XCTAssertEqual(day.contextChanges, zip(day.segments, day.segments.dropFirst()).filter { a, b in
                a.kind.isActive && b.kind.isActive && a.end == b.start && a.context != b.context }.count)
            XCTAssertGreaterThan(day.contextChanges, 0)
            XCTAssertFalse(day.sequences.isEmpty)
        }
        let started = ProcessInfo.processInfo.systemUptime
        var sink = 0.0
        for _ in 0..<100 {
            sink += period.activeSeconds + period.observedSeconds + period.workSeconds
            sink += Double(period.contextChanges + period.sameTaskChanges + period.daysWithObservations)
            sink += summary.averagePerDay(.work) ?? 0
        }
        let elapsed = ProcessInfo.processInfo.systemUptime - started
        XCTAssertGreaterThan(sink, 0)
        XCTAssertLessThan(elapsed, 1.0, "100 reads of a 28-day period's totals took \(Int(elapsed * 1_000)) ms")
    }

    /// The former segmented control changed its value inside `withAnimation(settle)`: Activité's `.task(id:)` read
    /// started ~300 ms after the click (the real dashboard, gallery data, a window never on screen). Now one turn.
    @MainActor func testActivityPeriodReadStartsRightAfterTheClick() throws {
        try GalleryRenderer.withPreparedApplication {
            let ctx = GalleryContext()
            try GalleryStateReset.all(home: ctx.home)
            defer { ctx.finish() }
            var options = GalleryFixtures.DashboardOptions()
            options.section = .overview
            let model = try GalleryFixtures.dashboardModel(ctx, options)
            let window = GalleryWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 790),
                                       styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: true)
            DashboardWindowController.configure(window)
            let host = DashboardWindowContent(rootView: LocalHistoryDashboardView(model: model)
                .defaultAppStorage(ctx.defaults)
                .environment(\.goalongDefaults, ctx.defaults)
                .environment(\.locale, GalleryClock.locale)
                .environment(\.timeZone, GalleryClock.timeZone)
                .environment(\.calendar, GalleryClock.calendar))
            window.contentView = host
            window.setContentSize(NSSize(width: 1180, height: 790))
            defer { window.contentView = nil; window.close() }
            let ready = ProcessInfo.processInfo.systemUptime
            while ProcessInfo.processInfo.systemUptime - ready < 10,
                  GoalongAnalyticsModel.loadsStarted == 0 || GoalongAnalyticsModel.loadsInFlight > 0 {
                spin(host)
            }
            // R14a: the old control held the read back after the click's layout (~300 ms of animation). The guard times
            // that wait alone: from the layout of the new selection (the click's own CPU work, guarded per view by
            // testEachViewSwitchStaysWithinItsBudget) to the start of the read. One quiet main-loop turn (2 ms wait,
            // layout, display) is timed first, as the runner's speed: budget = 6 turns, at least 60 ms, never above
            // 150 ms (half the old hold-back). R13c budget (whole delay < 200 ms) left 25 % margin in release.yml.
            var turns: [Double] = []
            for _ in 0..<20 {
                let turn = ProcessInfo.processInfo.systemUptime
                spin(host)
                turns.append(ProcessInfo.processInfo.systemUptime - turn)
            }
            let quietTurn = turns.sorted()[turns.count / 2]
            let budget = min(0.15, max(0.06, 6 * quietTurn))
            let button = try XCTUnwrap(ViewSwitchAX.first(in: host) {
                $0.replacingOccurrences(of: "\u{00A0}", with: " ") == "28 jours" })
            let before = GoalongAnalyticsModel.loadsStarted
            let pressed = ProcessInfo.processInfo.systemUptime
            XCTAssertEqual(ViewSwitchAX.flag(button, "accessibilityPerformPress"), true)
            // A period seen before commits after its off-main source check (R14a), then lays out once.
            while GoalongAnalyticsModel.selectionsPending > 0, ProcessInfo.processInfo.systemUptime - pressed < 2 {
                RunLoop.current.run(until: Date().addingTimeInterval(0.001))
            }
            host.layoutSubtreeIfNeeded()
            let laidOut = ProcessInfo.processInfo.systemUptime - pressed
            while GoalongAnalyticsModel.loadsStarted == before, ProcessInfo.processInfo.systemUptime - pressed < 2 { spin(host) }
            let delay = ProcessInfo.processInfo.systemUptime - pressed
            let wait = max(0, delay - laidOut)
            XCTAssertGreaterThan(GoalongAnalyticsModel.loadsStarted, before, "the 28-day read never started")
            XCTAssertLessThan(wait, budget, "the 28-day read waited \(Int(wait * 1_000)) ms after the click's layout")
            FileHandle.standardError.write(Data(("[switch-budget] 28-day read started \(Int(delay * 1_000)) ms after the click,"
                + " \(Int(wait * 1_000)) ms after its layout (budget \(Int(budget * 1_000)) ms, margin"
                + " \(Int((1 - wait / budget) * 100)) %, quiet turn \(Int(quietTurn * 1_000)) ms)\n").utf8))
        }
    }

    /// R14a: the main-thread block of each click (press + layout, the bench's « blocage »), per view, on the busy
    /// member of the bench (35 days). Never opt-in, never skipped: it runs on every `swift test`, PR CI included
    /// (and release.yml, which runs the same tests through build_app.sh).
    ///
    /// Budget = ratio × reference. The reference is timed in the same run, on the same runner, before the first pass of
    /// clicks and after each (median of the 6): each time the median of 7 rebuilds of a fixed lazy page (scroll view, lazy stack, rows of text
    /// and plain buttons), the same kind of work as a page switch. Chosen out of four candidates measured on this Mac and
    /// on PR CI (35251da): its ratios move least between the two (CI/Mac 0.5-0.76 per view); an eager 240-row stack
    /// moved ×0.35, a kept page swapped by state ×0.7 (same as lazy), a plain CPU sort ×1.4-1.7.
    /// Warm = median of passes 1-4, against the median reference. Cold = pass 0, the first click of each view on a new
    /// dashboard once the other periods are stored (R14c); for Activité and the overview, from the click to « complet »
    /// (longest block), for the other pages the block at the click; against the
    /// reference timed just before and after that pass.
    /// Warm ratios (R14a) = highest seen / 0.7 over 5 Mac runs, 1 `make check` and PR CI 35251da. Highest warm seen
    /// again at R14c (4 Mac runs, debug, test alone): 1 j 2.37 · 7 j 2.16 · 28 j 4.57 · overview 1.25 · settings 1.10 ·
    /// history 1.39 · work 0.71 · concentration 0.39 (the hub; the page « Blocages » took its place on 2026-11-10:
    /// blocking 0.73).
    /// Cold ratios (R14c) = highest seen / 0.7 over those 4 runs and 2 more (load 17-22): 1 j 2.53 · 7 j 3.30 ·
    /// 28 j 7.43 · overview 1.19. The sidebar pages other than the overview are not Activité's: their cold stays the
    /// block at the click (R14a; their own later reads are two-moded, history 20 or 37 ms), highest seen settings 0.89 ·
    /// history 0.60 · work 0.91 · blocking 0.58 (the page « Blocages »; blocking widened to keep 30 %). « Mon travail » (work) left
    /// the sidebar on 2026-11-10: it is a pane of Réglages, with no sidebar click to time. Before R14c the first Activité click waited on
    /// EventKit's permission answer (×2-3 in cold): its budgets were 9.7-20 × ref and let that wait through.
    static let switchBudgetRatios: [String: (warm: Double, cold: Double)] = [
        "activite-1j": (warm: 3.6, cold: 3.6), "activite-7j": (warm: 3.3, cold: 4.7), "activite-28j": (warm: 6.8, cold: 10.6),
        "overview": (warm: 1.9, cold: 1.7), "settings": (warm: 1.7, cold: 1.5), "history": (warm: 2.1, cold: 0.9),
        "blocking": (warm: 1.1, cold: 0.85),
    ]

    /// T-portage R16: Mathis no longer sees the former interface. Its clicks are printed, no longer judged: the pages he
    /// uses are, in `testEveryPageOfTheNewInterfaceStaysUnderItsBudget`.
    /// R14c: the reference is timed 6 times in a run (before the first pass, then after each). When the slowest of the
    /// 6 is more than `steadyReferenceSpread` × the fastest, the runner's load changed during the run.
    static let steadyReferenceSpread = 1.6

    @MainActor func testEachViewSwitchStaysWithinItsBudget() throws {
        let run = try Self.measureSwitchBudgets(attempt: 1)
        if !run.over.isEmpty { Self.budgetLog("former interface, over its budget (not judged): " + run.over.joined(separator: "; ")) }
    }

    /// A page of the new interface must be there in this time after a click, on a member with one year of data.
    static let pageBudgetMs = 100.0

    /// T-portage R16: every page of the new interface, on 35 busy days and 330 ordinary ones, a year of habits, workouts and
    /// meals. The block of a click: the change of page and its layout. Judged: the median of passes 1 to 4. The first
    /// click and the longest block until the page is complete are printed. A runner whose speed moved measures again.
    @MainActor func testEveryPageOfTheNewInterfaceStaysUnderItsBudget() throws {
        var over: [String] = []
        for attempt in 1...2 {
            let run = try Self.measureNewPages(attempt: attempt)
            over = run.over
            if over.isEmpty || !run.moved { break }
            Self.budgetLog("new pages, run \(attempt) over budget, the runner's speed moved: measured again. " + over.joined(separator: "; "))
        }
        for failure in over { XCTFail(failure) }
    }

    @MainActor private static func measureNewPages(attempt: Int) throws -> (over: [String], moved: Bool) {
        var over: [String] = [], references: [Double] = []
        try GalleryRenderer.withPreparedApplication {
            let ctx = GalleryContext()
            try GalleryStateReset.all(home: ctx.home)
            defer { ctx.finish() }
            ctx.defaults.set(true, forKey: GoalongNewInterface.key)
            GoalongNewInterface.currentOverride = true
            defer { GoalongNewInterface.currentOverride = nil }
            try installYear(ctx)
            let (model, window, host, _, days) = try ViewSwitchTimingTests.memberDashboard(ctx, days: 35, section: .home, lightDays: 330)
            defer { window.contentView = nil; window.close() }
            XCTAssertGreaterThan(days, 300, "no year of summaries")
            model.ambianceModule = AmbianceModule(settings: AmbianceSettings(defaults: ctx.defaults), supportDirectory: { FileManager.default.temporaryDirectory })
            ViewSwitchTimingTests.draw(host)
            _ = ViewSwitchTimingTests.settle(host, model: model, timeout: 60)
            if let pages = ViewSwitchTimingTests.keptPages(in: host) {
                let preheat = ProcessInfo.processInfo.systemUptime
                while pages.preheatPending > 0, ProcessInfo.processInfo.systemUptime - preheat < 60 {
                    _ = ViewSwitchTimingTests.settle(host, model: model, timeout: 0.05)
                }
            }
            // `.overview` is « Journal › Tendances » there.
            let sections: [DashboardSection] = [.history, .overview, .calendar, .goals, .habits, .blocking, .braise, .ambiance, .food, .training, .sources, .settings, .home]
            var blocks: [DashboardSection: [Double]] = [:], longest: [DashboardSection: Double] = [:]
            references.append(referenceMs())
            for _ in 0..<5 {
                for section in sections {
                    let start = ProcessInfo.processInfo.systemUptime
                    model.selectSection(section)
                    host.layoutSubtreeIfNeeded()
                    let block = (ProcessInfo.processInfo.systemUptime - start) * 1_000
                    XCTAssertEqual(model.navigationStore.selectedSection, section)
                    blocks[section, default: []].append(block)
                    ViewSwitchTimingTests.draw(host)
                    var stall = 0.0
                    _ = ViewSwitchTimingTests.settle(host, model: model, timeout: 20) { stall = max(stall, $0 * 1_000) }
                    longest[section] = max(longest[section] ?? 0, stall)
                }
                references.append(referenceMs())
            }
            for section in sections {
                let times = blocks[section] ?? [], warm = ViewSwitchTimingTests.median(Array(times.dropFirst()))
                budgetLog(String(format: "run %d new page %@ warm %.1f ms, first %.1f ms, longest block after %.1f ms (reference %.1f ms)", attempt,
                                 section.rawValue, warm, times.first ?? -1, longest[section] ?? -1, ViewSwitchTimingTests.median(references)))
                if !(warm < pageBudgetMs) { over.append("\(section.rawValue): a click blocks \(Int(warm)) ms, budget \(Int(pageBudgetMs)) ms") }
            }
            // « Blocage » and « Repas » with their own data: built whole, without the running engine of the app.
            for (name, page) in try ownDataPages() {
                var times: [Double] = []
                for _ in 0..<6 {
                    let start = ProcessInfo.processInfo.systemUptime
                    let view = NSHostingView(rootView: page())
                    view.frame = NSRect(x: 0, y: 0, width: 1_000, height: 790)
                    let other = GalleryWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: true)
                    other.isReleasedWhenClosed = false; other.contentView = view
                    view.layoutSubtreeIfNeeded()
                    times.append((ProcessInfo.processInfo.systemUptime - start) * 1_000)
                    other.contentView = nil; other.close()
                }
                let built = ViewSwitchTimingTests.median(Array(times.dropFirst()))
                budgetLog(String(format: "run %d new page %@ with a year of its data, built whole: %.1f ms, first %.1f ms", attempt, name, built, times[0]))
                if !(built < pageBudgetMs) { over.append("\(name): its page is built in \(Int(built)) ms, budget \(Int(pageBudgetMs)) ms") }
            }
        }
        return (over, (references.max() ?? 0) / max(references.min() ?? 1, 0.001) > steadyReferenceSpread)
    }

    /// One year of habits done and missed, the goals of the gallery, a workout every other day.
    @MainActor private static func installYear(_ ctx: GalleryContext) throws {
        let goals = try GalleryGoals.show(ctx), habits = HabitsCenter.current
        GalleryGoals.count(goals)
        let today = HabitDay(GalleryClock.now, calendar: GalleryClock.calendar)
        var made: [Habit] = []
        for (index, name) in ["Lire", "Marcher", "Écrire", "Étirements du soir", "Ranger", "Anglais"].enumerated() {
            let habit = Habit.simple(name, anchor: index % 2 == 0 ? "Le matin" : "", from: today - 364)
            XCTAssertTrue(habits.save(habit), name); made.append(habit)
        }
        XCTAssertTrue(habits.change { book in
            for (index, habit) in made.enumerated() { for offset in 1..<364 where (offset * 7 + index) % 5 != 0 { book.set(habit.id, on: today - offset, done: true) } }
        })
        let folder = AppPaths.applicationSupportDirectory.appendingPathComponent("Training", isDirectory: true)
        let workouts = ["Footing 5 km", "Renfo 40 min", "Sortie longue"].map { Workout(name: $0, steps: [WorkoutStep(name: "Allure facile", sets: 1, goal: .seconds(1_500), restSeconds: 0)]) }
        var book = TrainingBook(workouts: workouts), runs = TrainingRuns()
        for day in [1, 3, 5] { book.week[String(day)] = .init(workoutID: workouts[day / 2].id, since: "2026-01-01") }
        for offset in stride(from: 1, to: 364, by: 2) {
            let workout = workouts[offset % 3], date = GalleryClock.at(7, 0, dayOffset: -offset)
            runs.runs.append(.init(workoutID: workout.id, workoutName: workout.name, startedAt: date, day: GoalongSystemSourceFiles.dayKey(date),
                                   activeSeconds: 2_400, finished: true, stepsDone: 1, stepsTotal: 1))
        }
        try KeptJSONFile<TrainingBook>(url: folder.appendingPathComponent("workouts.json")).save(book)
        try KeptJSONFile<TrainingRuns>(url: folder.appendingPathComponent("runs.json")).save(runs)
        TrainingStore.shared.reload()
        ctx.cleanups.append { try? FileManager.default.removeItem(at: folder); TrainingStore.shared.reload() }
    }

    /// A big member's rules (12 lists, 1 800 sites, 365 days of use) and a year of meals.
    @MainActor private static func ownDataPages() throws -> [(String, () -> AnyView)] {
        let now = GalleryClock.now
        let lists = (0..<12).map { index -> BlockList in
            var value = BlockList(name: "Liste \(index)", mode: .block, sites: (0..<150).map { BlockSiteRule(pattern: "site\($0)-\(index).example") }, apps: [])
            value.quotaMinutesPerDay = index % 2 == 0 ? 30 : nil
            value.program = BlockProgram(ranges: [BlockProgramRange(weekdays: Set(1...7), startMinute: 480 + index * 20, endMinute: 1_200, lock: .free)])
            return value
        }
        var document = BlockingDocument(); document.lists = lists
        document.usageHistory = Dictionary(uniqueKeysWithValues: (1..<365).map { offset in
            let day = BlockingController.dayKey(GalleryClock.at(12, 0, dayOffset: -offset))
            var usage = BlockDayUsage(day: day)
            for list in lists where list.quotaMinutesPerDay != nil { usage.quotaSecondsUsed[list.id] = Double(offset * 37 % 1_800) }
            return (day, usage)
        })
        XCTAssertTrue(BlockingRules.validate(document))
        let blocking = BlockingController(document: document, clock: { now }, continuous: { now.timeIntervalSince1970 }, runningApps: GalleryFixtures.noApps)
        let journal = FoodJournal(folder: AppPaths.applicationSupportDirectory.appendingPathComponent("year-food", isDirectory: true))
        for offset in 0..<365 { for (hour, text) in [(8, "2 œufs, pain complet"), (13, "Bibimbap")] { journal.add(text, at: GalleryClock.at(hour, 0, dayOffset: -offset)) } }
        XCTAssertGreaterThan(journal.document.meals.count, 700)
        return [("blocage", { AnyView(BlocagePageNew(blocking: blocking, braise: nil, focus: nil, now: now)) }),
                ("repas", { AnyView(FoodPageContent(journal: journal, now: now)) })]
    }

    /// T-portage, lot C1: Réglages of the new interface. Its closed parts are not built: a click on it must cost less than
    /// the 30 ms seen on the former page, on the same busy member and with the same ruler.
    @MainActor func testSettingsOfTheNewInterfaceStaysWithinItsBudget() throws {
        try GalleryRenderer.withPreparedApplication {
            let ctx = GalleryContext()
            try GalleryStateReset.all(home: ctx.home)
            defer { ctx.finish() }
            ctx.defaults.set(true, forKey: GoalongNewInterface.key)
            GoalongNewInterface.currentOverride = true
            defer { GoalongNewInterface.currentOverride = nil }
            let (model, window, host, _, _) = try ViewSwitchTimingTests.memberDashboard(ctx, days: 35)
            defer { window.contentView = nil; window.close() }
            ViewSwitchTimingTests.draw(host)
            _ = ViewSwitchTimingTests.settle(host, model: model, timeout: 60)
            if let pages = ViewSwitchTimingTests.keptPages(in: host) {
                let preheat = ProcessInfo.processInfo.systemUptime
                while pages.preheatPending > 0, ProcessInfo.processInfo.systemUptime - preheat < 60 {
                    _ = ViewSwitchTimingTests.settle(host, model: model, timeout: 0.05)
                }
            }
            var clicks: [Double] = [], references = [Self.referenceMs()]
            for pass in 0..<6 {
                for section in [DashboardSection.settings, .home] {
                    let button = try XCTUnwrap(ViewSwitchTimingTests.node("home-menu-\(section.rawValue)", in: host), section.rawValue)
                    let sample = ViewSwitchTimingTests.measure(section.rawValue, pass: pass, press: button, host: host, model: model)
                    if section == .settings, let blocked = sample.firstLayoutMs { clicks.append(blocked) }
                }
                references.append(Self.referenceMs())
            }
            XCTAssertEqual(clicks.count, 6)
            let reference = ViewSwitchTimingTests.median(references), warm = ViewSwitchTimingTests.median(Array(clicks.dropFirst()))
            let budget = try XCTUnwrap(Self.switchBudgetRatios["settings"]).warm * reference
            Self.budgetLog(String(format: "new interface, settings warm %.1f ms, first %.1f ms, budget %.1f ms (%.2f × ref)", warm, clicks.first ?? -1, budget, warm / reference))
            XCTAssertLessThan(warm, budget)
        }
    }

    /// One run: a new member dashboard, 5 passes over the views, the reference timed after each pass (same load as the
    /// clicks around it; its median is used). Returns the views over budget.
    @MainActor private static func measureSwitchBudgets(attempt: Int) throws -> (over: [String], moved: Bool) {
        var over: [String] = [], moved = false
        try GalleryRenderer.withPreparedApplication {
            let ctx = GalleryContext()
            try GalleryStateReset.all(home: ctx.home)
            defer { ctx.finish() }
            let preloadBase = GoalongAnalyticsModel.preloadsStarted
            let (model, window, host, _, _) = try ViewSwitchTimingTests.memberDashboard(ctx, days: 35)
            defer { window.contentView = nil; window.close() }
            ViewSwitchTimingTests.draw(host)
            XCTAssertNotNil(ViewSwitchTimingTests.settle(host, model: model, timeout: 60), "Activité never finished its first read")
            let pages = try XCTUnwrap(ViewSwitchTimingTests.keptPages(in: host), "no kept-pages layer")
            let preheat = ProcessInfo.processInfo.systemUptime
            while pages.preheatPending > 0, ProcessInfo.processInfo.systemUptime - preheat < 60 {
                _ = ViewSwitchTimingTests.settle(host, model: model, timeout: 0.05)
            }
            XCTAssertEqual(pages.preheatPending, 0, "the main pages were never built at rest")
            _ = ViewSwitchTimingTests.settle(host, model: model, timeout: 20)
            ViewSwitchTimingTests.waitForPreloads(host, model: model, since: preloadBase)

            var samples: [ViewSwitchTimingTests.Sample] = []
            var references: [Double] = [Self.referenceMs()]
            let sections: [DashboardSection] = [.settings, .history, .blocking, .overview]
            for pass in 0..<5 {
                for period in ["7", "28", "1"] {
                    let button = try XCTUnwrap(ViewSwitchTimingTests.periodButton(period, in: host), "no period \(period)")
                    samples.append(ViewSwitchTimingTests.measure("activite-\(period)j", pass: pass, press: button, host: host, model: model))
                }
                for section in sections {
                    let button = try XCTUnwrap(ViewSwitchTimingTests.node("sidebar-\(section.rawValue)", in: host),
                                               "no sidebar entry \(section.rawValue)")
                    samples.append(ViewSwitchTimingTests.measure(section.rawValue, pass: pass, press: button, host: host, model: model))
                }
                references.append(Self.referenceMs())
            }
            let reference = ViewSwitchTimingTests.median(references)
            // The first clicks are one sample each: their reference is the one timed just before and just after them.
            let coldReference = (references[0] + references[1]) / 2
            XCTAssertTrue(reference.isFinite && reference > 0 && coldReference > 0, "the reference page was not timed")
            let spread = (references.max() ?? 0) / max(references.min() ?? 1, 0.001)
            moved = spread > Self.steadyReferenceSpread
            Self.budgetLog(String(format: "run %d reference %.2f ms, first clicks %.2f ms, spread ×%.2f (%@; before and after each pass: %@)",
                                  attempt, reference, coldReference, spread, moved ? "moved" : "steady",
                                  references.map { String(format: "%.1f", $0) }.joined(separator: " ")))
            for (view, ratio) in Self.switchBudgetRatios.sorted(by: { $0.key < $1.key }) {
                let rows = samples.filter { $0.view == view }
                XCTAssertEqual(rows.count, 5, "\(view) was not measured")
                let warm = ViewSwitchTimingTests.median(rows.filter { $0.pass > 0 }.compactMap(\.firstLayoutMs))
                // R14c: the first click is guarded from the click to « complet » (its longest main-thread block). A cold
                // period lays its content out when its data come in, after the selection's own layout: the former
                // window (press + that layout) saw 2 ms for a 28-day first click on CI (dc8d178).
                let first = rows.first { $0.pass == 0 }
                let cold = (view.hasPrefix("activite-") || view == "overview" ? first?.longestMs : first?.firstLayoutMs) ?? .infinity
                if view.hasPrefix("activite-"), rows.first(where: { $0.pass == 0 })?.fromStore != true {
                    over.append("\(view): the first click had no stored read; its cold was not measured")
                }
                let warmBudget = ratio.warm * reference, coldBudget = ratio.cold * coldReference
                Self.budgetLog(String(format: "run %d %@ warm %.1f ms / budget %.1f ms (%.2f × ref, margin %.0f %%), cold %.1f ms / budget %.1f ms (%.2f × ref, margin %.0f %%, block at the click %.1f ms%@)",
                    attempt, view, warm, warmBudget, warm / reference, (1 - warm / warmBudget) * 100,
                    cold, coldBudget, cold / coldReference, (1 - cold / coldBudget) * 100,
                    rows.first { $0.pass == 0 }?.firstLayoutMs ?? -1,
                    rows.first { $0.pass == 0 }?.fromStore == true ? ", stored read" : ""))
                if !(warm < warmBudget) { over.append("\(view): a warm click blocks \(Int(warm)) ms, budget \(Int(warmBudget)) ms") }
                if !(cold < coldBudget) { over.append("\(view): the first click blocks \(Int(cold)) ms, budget \(Int(coldBudget)) ms") }
            }
        }
        return (over, moved)
    }

    /// The calibration page: 240 rows of icon, text and a plain button in a lazy stack under a scroll view (only the
    /// rows in the window are built), rebuilt under a new identity each time as a page switch builds its page, laid
    /// out in a window never on screen. Median of 7 after 2 untimed builds.
    private struct ReferencePage: View {
        let seed: Int
        var body: some View {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(0..<240, id: \.self) { row in
                        HStack(spacing: 8) {
                            Image(systemName: row % 2 == 0 ? "clock" : "folder").frame(width: 14)
                            Text("Contexte \(row + seed) · application \(row % 9)").lineLimit(1)
                            Spacer(minLength: 8)
                            Button("\(row * 7 + seed) min") {}.buttonStyle(.plain).monospacedDigit()
                        }
                    }
                }
                .padding(20)
            }
            .id(seed)
        }
    }

    @MainActor private static func referenceMs() -> Double {
        let window = GalleryWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 700),
                                   styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: ReferencePage(seed: 0))
        window.contentView = host
        defer { window.contentView = nil; window.close() }
        host.layoutSubtreeIfNeeded()
        var times: [Double] = []
        for seed in 1...9 {
            let start = ProcessInfo.processInfo.systemUptime
            host.rootView = ReferencePage(seed: seed)
            host.layoutSubtreeIfNeeded()
            if seed > 2 { times.append((ProcessInfo.processInfo.systemUptime - start) * 1_000) }
        }
        return ViewSwitchTimingTests.median(times)
    }

    private static func budgetLog(_ text: String) { FileHandle.standardError.write(Data("[switch-budget] \(text)\n".utf8)) }

    /// R13c: with SwiftUI's default sizing (min, ideal and max size), the dashboard's hosting view measured the whole
    /// page at every animation frame (~40 ms on Activité): the period read then started 140-380 ms after the click.
    func testDashboardHostingViewDoesNotSizeTheWindowFromSwiftUI() {
        XCTAssertEqual(DashboardWindowController.hostingSizing, [])
    }

    /// Without SwiftUI sizing, the window alone keeps the root's smallest size (`.frame(minWidth: 900, minHeight: 620)`
    /// in DashboardRootView). `minSize` counts the title bar: 620 there left 592 pt and cut the page at the smallest window.
    @MainActor func testDashboardWindowKeepsTheRootSmallestContentSize() {
        let window = GalleryWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 790),
                                   styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: true)
        defer { window.close() }
        DashboardWindowController.configure(window)
        XCTAssertEqual(window.contentMinSize, DashboardWindowController.minimumContentSize)
    }

    @MainActor private func spin(_ host: NSView) {
        RunLoop.current.run(until: Date().addingTimeInterval(0.002))
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
    }
}
#endif
