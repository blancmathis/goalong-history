#if os(macOS)
import AppKit
import BraiseCore
import Combine
import Foundation
import LocalHistoryQueryCLI
import ServiceManagement

/// A command that takes red away (T-048 B2). Outside a range it acts at once; during a range it is
/// a weakening and follows the rule of an active block (docs/BLOCKING.md « Range lock »).
enum RedScreenWeakening: Equatable {
    case manualOff, pause, emergency
    case intensity(Double)
}

enum RedScreenGuardResult: Equatable {
    case applied
    /// A protected range runs: the page asks for the text or the password, then applies the command.
    case needsStop(lock: BlockLock, end: Date)
    /// « Verrouillé »: nothing stops it before `until`.
    case locked(until: Date)
}

enum RedScreenStopResult: Equatable {
    case stopped
    case wrongText
    case password(BlockingPasswordResult)
    case locked(until: Date)
}

/// A range change refused while a protected range runs, or an invalid range.
struct RedScreenRefusal: LocalizedError, Equatable {
    var message: String
    var isLock: Bool
    var errorDescription: String? { message }
}

@MainActor final class BraiseController: ObservableObject {
    @Published private(set) var preferences: Preferences
    @Published private(set) var ranges: RedScreenProgram
    /// The range windows in progress (scheduled or held), minus the ones stopped for today.
    @Published private(set) var windows: [RedScreenWindow] = []
    @Published private(set) var active = false
    /// What is on screen: the strongest of the manual red and the ranges in progress.
    @Published private(set) var appliedIntensity = 0.0
    /// The command waiting for a stop (text or password) on the page.
    @Published private(set) var pendingStop: RedScreenWeakening?
    /// Shown next to the sliders when a protected range stopped them at its intensity (« … : 80 % au moins »).
    @Published private(set) var sliderNotice: String?
    @Published private(set) var displayCount = 0
    @Published private(set) var nextEvent = ""
    @Published private(set) var errorMessage: String?
    /// P3 (T-059): the proof of a protected range's stop, read before any weakening write.
    var stopGrant: RuleStopGrant = .shared
    /// Asks the member for a stop (the app sets a modal alert; nil in tests = refuse without asking).
    var askStop: ((BlockLock) -> Bool)?
    /// T-060 L2b: same, for a « Mot de passe » stop that names profiles (each password asked in turn).
    var askProfileStop: ((BlockLock, Set<UUID?>) -> Bool)?
    /// Set once when unreadable settings were reset at start.
    @Published private(set) var recoveryNotice: String?
    @Published var shortcutAvailable = false
    @Published private(set) var loginEnabled = false
    @Published private(set) var loginApprovalRequired = false
    /// « Verrou de luminosité » (T-048 D2): the screens as the driver sees them, read at start and on screen changes.
    @Published private(set) var brightnessDisplays: [BrightnessDisplay] = []
    /// The hardware brightness held now (manual lock and ranges in progress, darkest wins), nil = not held.
    @Published private(set) var brightnessTarget: Double?
    /// The brightness change waiting for the stop of a protected lock (text or password) on the page.
    @Published private(set) var pendingBrightness: BrightnessLockChange?
    /// Shown next to the brightness slider when the protection stopped it at its level.
    @Published private(set) var brightnessNotice: String?
    /// What the editor's sliders show on screen while they move (T-050 A2), nil = the real state.
    @Published private(set) var preview: Preview?
    /// Said under the slider when what runs keeps the preview from where the slider is.
    @Published private(set) var previewNotice: String?
    var stateChanged: (() -> Void)?
    /// A protected range needs the page (Garde-fous › Écran rouge) to be stopped.
    var onStopRequired: (() -> Void)?
    private let store: BraiseStore
    private let gamma: BraiseGammaDriving
    private let brightnessDriver: DisplayBrightnessDriving
    private let enforcer: BrightnessEnforcer
    private let clock: () -> Date
    /// The clock of the blocks (`BlockingClock`): counts during sleep, ignores wall clock changes.
    private let continuous: () -> Double
    private let bootID: () -> String
    private let calendar: Calendar
    private let runsTimers: Bool
    /// New interface (« Limite de luminosité »): a free lock and a free range are a ceiling, a darker screen stays darker.
    /// A protection stamped `limit` is one too; every other protected brightness keeps its exact level until its end.
    private let limitsBrightness: () -> Bool
    private let globalPasswordAvailable: @MainActor () -> Bool
    private let checkGlobalPassword: @MainActor (String) -> BlockingPasswordResult
    private let profileAvailable: @MainActor (UUID) -> Bool
    private let checkProfilePassword: @MainActor (String, UUID) -> BlockingPasswordResult
    private var running = true
    private var boundaryTimer: Timer?
    private var maintenanceTimer: Timer?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var saveTask: DispatchWorkItem?
    /// The preview ends by itself at this time; nil while the slider is held.
    private(set) var previewUntil: Date?
    private var previewTimer: Timer?
    /// The screens' hardware levels before the first brightness preview, also in `preview-brightness.json` for a crash.
    private var previewBrightnessBefore: [UInt32: Double]?
    /// The evenings whose colours and light come back (« Petit à petit »): when each began, and how long it takes.
    private var returns: [UUID: (began: Date, seconds: TimeInterval)] = [:]
    /// The level the return last gave each screen, -1 = the person moved it, so it is left alone.
    private var returned: [UInt32: Double] = [:]
    /// The returns that could not finish: another rule still holds the light lower, or a screen is not plugged in.
    private var waiting: [UUID: (held: Bool, missing: Set<String>)] = [:]

    init(store: BraiseStore, gamma: BraiseGammaDriving, runsTimers: Bool = true,
         clock: @escaping () -> Date = Date.init, calendar: Calendar = .autoupdatingCurrent,
         continuous: @escaping () -> Double = BlockingClock.continuous, boot: @escaping () -> String = BlockingClock.bootID,
         brightness: DisplayBrightnessDriving = NoDisplayBrightness(),
         limitsBrightness: @escaping () -> Bool = { GoalongNewInterface.current },
         hasPassword: @escaping @MainActor () -> Bool = { BlockingRuntime.shared.controller?.hasPassword ?? false },
         verifyPassword: @escaping @MainActor (String) -> BlockingPasswordResult = {
             BlockingRuntime.shared.controller?.verifyRedScreenPassword($0)
                 ?? .refused(reason: "Les blocages sont arrêtés : aucun mot de passe n’est disponible.")
         },
         profileAvailable: @escaping @MainActor (UUID) -> Bool = { BlockingRuntime.shared.controller?.passwordAvailable($0) ?? false },
         verifyProfilePassword: @escaping @MainActor (String, UUID) -> BlockingPasswordResult = {
             BlockingRuntime.shared.controller?.verifyProfilePassword($0, profile: $1)
                 ?? .refused(reason: "Les blocages sont arrêtés : aucun mot de passe n’est disponible.")
         }) throws {
        self.store = store; self.gamma = gamma; self.runsTimers = runsTimers
        self.clock = clock; self.calendar = calendar; self.continuous = continuous; self.bootID = boot
        self.limitsBrightness = limitsBrightness
        self.globalPasswordAvailable = hasPassword; self.checkGlobalPassword = verifyPassword
        self.profileAvailable = profileAvailable; self.checkProfilePassword = verifyProfilePassword
        self.brightnessDriver = brightness; self.enforcer = BrightnessEnforcer(driver: brightness, runsTimer: runsTimers)
        let loaded = try store.loadRecovering()
        preferences = loaded.preferences
        let loadedRanges = try store.loadRanges(migratingFrom: loaded.preferences)
        ranges = loadedRanges.ranges
        let notices = [loaded.notice, loadedRanges.notice].compactMap { $0 }
        recoveryNotice = notices.isEmpty ? nil : notices.joined(separator: " ")
        gamma.onError = { [weak self] message in
            guard let self, self.running else { return }
            // A technical fault always gives the colors back now, protected ranges included.
            self.preferences.mode = .off; self.preferences.pauseUntil = nil; self.active = false
            for window in self.windows { self.ranges.skips[window.rangeID] = window.end; self.ranges.holds[window.rangeID] = nil }
            self.ranges.raise = nil
            self.errorMessage = message; self.saveNow(); self.evaluate()
        }
        gamma.onDisplays = { [weak self] count in self?.displayCount = count }
        // A crashed run's tables come back before anything else (its guardian restored them too).
        gamma.recoverPending()
        displayCount = gamma.onlineDisplayCount()
        brightnessDisplays = brightness.displays()
        // A crashed run's brightness preview comes back too, unless something holds the screens.
        let crashed = store.loadPreviewBrightness()
        if !crashed.isEmpty {
            if BrightnessLockRules.target(manual: ranges.brightnessLock, windows: []) == nil {
                for (id, level) in crashed { _ = brightness.setBrightness(level, of: id) }
            }
            store.savePreviewBrightness(nil)
        }
        if migrateLegacy() { saveRangesNow() }
        if runsTimers {
            refreshLoginStatus()
            observe(NotificationCenter.default, names: [NSApplication.didChangeScreenParametersNotification,
                .NSSystemTimeZoneDidChange, .NSCalendarDayChanged, Notification.Name("NSSystemClockDidChangeNotification")])
            observe(NSWorkspace.shared.notificationCenter, names: [NSWorkspace.didWakeNotification,
                NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification])
            let timer = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.evaluate(); self?.gamma.checkAfterSystemChange() }
            }
            timer.tolerance = 4; RunLoop.main.add(timer, forMode: .common); maintenanceTimer = timer
        }
        evaluate()
    }

    private func observe(_ center: NotificationCenter, names: [Notification.Name]) {
        for name in names {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                // The default calendar follows the system zone; drop the cached zone first so evaluate() sees the new one.
                if name == .NSSystemTimeZoneDidChange { NSTimeZone.resetSystemTimeZone() }
                MainActor.assumeIsolated {
                    guard let self, self.running else { return }
                    self.handleSystemChange()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                        guard let self, self.running else { return }; self.gamma.checkAfterSystemChange()
                    }
                }
            }
            observers.append((center, token))
        }
    }

    /// A screen plugged or unplugged, a wake, a clock change: red on reaches every screen; red off touches none.
    func handleSystemChange() {
        guard running else { return }
        let screens = brightnessDriver.displays()
        if screens != brightnessDisplays { brightnessDisplays = screens }
        evaluate(); gamma.checkAfterSystemChange()
    }

    /// Comfort settings (brightness) and the manual intensity outside a range. Weakening commands go through `guardWeakening`.
    func update(_ change: (inout Preferences) -> Void) {
        guard running else { return }
        change(&preferences); preferences.sanitize(); errorMessage = nil
        evaluate(); saveSoon()
    }
    var hasBlockingPassword: Bool { globalPasswordAvailable() }
    /// T-060 L2b: one password by key (nil = the global one). A missing or unreadable profile is not available.
    func passwordAvailable(_ key: UUID? = nil) -> Bool { key.map { profileAvailable($0) } ?? globalPasswordAvailable() }
    private func checkPassword(_ password: String, key: UUID? = nil) -> BlockingPasswordResult {
        key.map { checkProfilePassword(password, $0) } ?? checkGlobalPassword(password)
    }
    private var passwords: RedScreenRules.Passwords { { [unowned self] in passwordAvailable($0) } }
    /// T-060 L2b: the passwords that stop the « Mot de passe » protections in progress (brightness lock: the global one).
    var passwordKeys: Set<UUID?> {
        var keys = Set(windows.filter { $0.lock == .password }.map(\.passwordProfileID))
        if brightnessProtection?.lock == .password { keys.insert(nil) }
        return keys
    }
    /// T-060 L2b: the passwords the ranges in progress `ids` need to stop.
    func passwordKeys(of ids: Set<UUID>) -> Set<UUID?> {
        Set(brought(clock()).windows.filter { ids.contains($0.rangeID) && $0.lock == .password }.map(\.passwordProfileID))
    }
    nonisolated static var severalPasswordsText: String { tu("Plusieurs mots de passe protègent ces plages : arrêtez-les une par une.") }
    func refreshLoginStatus() {
        let status = SMAppService.mainApp.status
        loginEnabled = status == .enabled
        loginApprovalRequired = status == .requiresApproval
    }
    func setLogin(_ enabled: Bool) throws {
        // Same path as Settings and onboarding: consent, preference and lock bookkeeping change together.
        let manager = LaunchAtLoginManager()
        let ok = manager.setUserPreference(enabled, surface: .settings)
        errorMessage = manager.message
        refreshLoginStatus()
        if !ok { throw GoalongFocusError.storageFailed }
    }

    // MARK: Manual red and the B1 commands

    /// The manual switch. On: red at the manual intensity. Off: never drops the ranges; during a range it is a weakening.
    @discardableResult func setManual(_ on: Bool) -> RedScreenGuardResult {
        guard on else { return guardWeakening(.manualOff) }
        update { $0.mode = .on; $0.pauseUntil = nil }; return .applied
    }
    /// T-050 A3, once at start. « Suivre mes horaires » is gone: ranges that were not followed come back paused (their
    /// holds did not run and are dropped), so no red starts by surprise. A brightness lock with no protection in progress
    /// becomes a rule « Toujours » at its level; a protected one stays as it is: « En cours »
    /// shows it with its stop, and the first start after its protection converts it. True = the ranges changed.
    private func migrateLegacy() -> Bool {
        var changed = false
        if !ranges.follows {
            let known = Set(ranges.program.ranges.map(\.id))
            ranges.disabled.formUnion(known)
            ranges.holds = ranges.holds.filter { !known.contains($0.key) }
            ranges.follows = true; changed = true
        }
        // A red range of 00:00 → 24:00 saved before T-050 was unusable (shown « En pause »): now it would start by surprise.
        // Once, before the brightness lock below adds its own « Toujours » range.
        if ranges.fullDayPaused != true {
            for range in ranges.program.ranges where range.startMinute == 0 && range.endMinute == 1_440 { ranges.disabled.insert(range.id) }
            ranges.fullDayPaused = true; changed = true
        }
        // The new interface has its own switch for the lock: it stays what it is, on or off, at every start.
        guard !limitsBrightness() else { return changed }
        // Only a lock that was never protected moves: a protected one (even past its wall end, the continuous clock
        // decides) stays in « En cours » with its stop, and moves at a later launch once it is free.
        if let lock = ranges.brightnessLock, lock.effectiveLock == .free || lock.end == nil,
           ranges.program.ranges.count < RedScreenProgram.maximumRanges {
            let range = BlockProgramRange(weekdays: Set(1...7), startMinute: 0, endMinute: 1_440)
            ranges.program.ranges.append(range)
            ranges.intensities[range.id] = 0
            var levels = ranges.brightness ?? [:]; levels[range.id] = BrightnessLockRules.clamp(lock.level)
            ranges.brightness = levels
            ranges.brightnessLock = nil; changed = true
        }
        return changed
    }
    /// ⌃⌥⌘R, « Rétablir les couleurs ».
    @discardableResult func emergencyOff() -> RedScreenGuardResult { guardWeakening(.emergency) }
    @discardableResult func pause() -> RedScreenGuardResult { guardWeakening(.pause) }
    /// ⌃⌥⌘R. New interface: the colors come back at once and the red starts again 15 minutes later. A protected range
    /// refuses it as before.
    @discardableResult func shortcutPressed() -> RedScreenGuardResult {
        guard limitsBrightness() else { return emergencyOff() }
        refreshWindows(clock()); dropReturningRed()
        // Nothing to pause: the colors are only put back.
        guard preferences.mode == .on || !windows.isEmpty else { gamma.restore(); evaluate(); return .applied }
        let result = guardWeakening(.pause)
        if result == .applied { gamma.restore(); saveNow() }
        return result
    }
    func resume() { update { $0.pauseUntil = nil } }
    /// The intensity command (CLI). During a range, below the range's intensity is a weakening; at or above it the range is
    /// strengthened until its end.
    @discardableResult func setIntensity(_ value: Double) -> RedScreenGuardResult {
        guardWeakening(.intensity(min(1, max(0, value.isFinite ? value : 1))))
    }
    /// Reading of the continuous clock the holds follow (`BlockingClock.continuous` by default: sleep counts).
    var continuousNow: Double { continuous() }
    /// The sliders (menu, panel, page) send one value per notch. During a protected range they never open the page or a
    /// sheet: they stop at the range's intensity and say so in place; going lower is « Arrêter la plage… » on the page.
    @discardableResult func slideIntensity(_ value: Double) -> RedScreenGuardResult {
        guard running else { return .applied }
        var wanted = min(1, max(0, value.isFinite ? value : 1))
        refreshWindows(clock())
        var notice: String?
        if let strong = protectedWindow, let floor = windows.filter(\.isProtected).map(\.intensity).max(), wanted < floor - 0.0001 {
            wanted = floor
            notice = "Plage protégée jusqu’à \(Self.clockText(strong.end)) : \(GoalongUIFormat.percent(floor * 100)) au moins"
        }
        if sliderNotice != notice { sliderNotice = notice }
        // Held at the floor, the value on screen may not change: redraw so the page's thumb goes back to it.
        if notice != nil { objectWillChange.send() }
        return guardWeakening(.intensity(wanted))
    }

    /// Outside a range: at once. Free ranges only: they stop for today, then the command applies.
    /// A protected range: « Verrouillé » refuses with its end; « Difficile » and « Mot de passe » open the page.
    func guardWeakening(_ action: RedScreenWeakening) -> RedScreenGuardResult {
        guard running else { return .applied }
        let now = clock()
        refreshWindows(now)
        var relevant = windows
        switch action {
        case .intensity(let value): relevant = relevant.filter { $0.intensity > value + 0.0001 }
        case .pause: relevant = relevant.filter(\.isProtected)
        // New interface: the red switch does not stop a free rule that only limits the brightness.
        case .manualOff where limitsBrightness(): relevant = relevant.filter { $0.isProtected || $0.intensity > 0 }
        default: break
        }
        if let strong = RedScreenRules.strongest(relevant) {
            if strong.lock == .locked {
                errorMessage = Self.lockedText(until: strong.end, now: now); stateChanged?()
                return .locked(until: strong.end)
            }
            pendingStop = action; errorMessage = nil; stateChanged?(); onStopRequired?()
            return .needsStop(lock: strong.lock, end: strong.end)
        }
        if !relevant.isEmpty { skip(relevant); saveRangesNow() }
        apply(action)
        return .applied
    }

    /// The page's stop: text or password per the strongest protected range in progress, then the waiting command.
    func stopActiveRanges(typed: String? = nil, challenge: String? = nil, password: String? = nil) -> RedScreenStopResult {
        guard running else { return .stopped }
        let now = clock()
        refreshWindows(now)
        if let strong = RedScreenRules.strongest(windows) {
            switch strong.lock {
            case .locked:
                errorMessage = Self.lockedText(until: strong.end, now: now); stateChanged?()
                return .locked(until: strong.end)
            case .typing:
                guard let typed, let challenge, !challenge.isEmpty, typed == challenge else { return .wrongText }
            case .password:
                let keys = Set(windows.filter { $0.lock == .password }.map(\.passwordProfileID))
                guard keys.count <= 1 else { errorMessage = Self.severalPasswordsText; stateChanged?(); return .password(.refused(reason: Self.severalPasswordsText)) }
                let result = checkPassword(password ?? "", key: keys.first ?? nil)
                guard result == .ok else { return .password(result) }
            case .free: break
            }
        }
        var targets = windows
        if case .intensity(let value)? = pendingStop { targets = targets.filter { $0.intensity > value + 0.0001 } }
        skip(targets); saveRangesNow()
        if let action = pendingStop { pendingStop = nil; apply(action) } else { evaluate() }
        return .stopped
    }
    func cancelStop() { pendingStop = nil; stateChanged?() }

    /// Ends the window in progress of one range once its stop is passed (Mathis, 2026-11-21: a « Mot de passe » range
    /// ends when the blocking password is entered). Other ranges in progress keep running; « Verrouillé » refuses.
    func stopRange(_ id: UUID, password: String) -> RedScreenStopResult {
        guard running else { return .stopped }
        refreshWindows(clock())
        let mine = windows.filter { $0.rangeID == id }
        if let strong = RedScreenRules.strongest(mine) {
            switch strong.lock {
            case .locked: return .locked(until: strong.end)
            case .typing: return .wrongText
            case .password:
                let result = checkPassword(password, key: strong.passwordProfileID)
                guard result == .ok else { return .password(result) }
            case .free: break
            }
        }
        guard !mine.isEmpty else { return .stopped }
        skip(mine); saveRangesNow(); evaluate()
        return .stopped
    }

    /// The ranges of this change whose window in progress refuses it and ends with the blocking password (Mathis,
    /// 2026-11-21): deleting or weakening a running « Mot de passe » rule asks the password, stops it, then writes.
    /// Empty = no such window (nothing runs, the change is no weakening, or a stronger window refuses it anyway).
    func runningPasswordRanges(_ writes: [RangeWrite], deleting removed: Set<UUID> = []) -> Set<UUID> {
        guard running, let next = try? staged(writes, deleting: removed), runningRefusal(for: next) != nil else { return [] }
        let windows = brought(clock()).windows
        let touched = removed.union(writes.map(\.range.id))
        let mine = windows.filter { touched.contains($0.rangeID) }
        // Another protected window keeps refusing: stopping these alone would not let the change through.
        guard RedScreenRules.strongest(mine)?.lock == .password,
              RedScreenRules.strongest(windows.filter { !touched.contains($0.rangeID) }) == nil else { return [] }
        return Set(mine.map(\.rangeID))
    }

    private func skip(_ list: [RedScreenWindow]) {
        for window in list {
            ranges.skips[window.rangeID] = max(window.end, ranges.skips[window.rangeID] ?? window.end)
            ranges.holds[window.rangeID] = nil
        }
    }

    /// A command about the red ends the red that was still going away after a gradual rule.
    private func dropReturningRed() {
        for id in returns.keys { ranges.evenings?[id]?.red = 0 }
    }

    private func apply(_ action: RedScreenWeakening) {
        dropReturningRed()
        switch action {
        case .manualOff: update { $0.mode = .off; $0.pauseUntil = nil }
        case .pause: update { $0.pauseUntil = clock().addingTimeInterval(15 * 60) }
        case .emergency: gamma.restore(); update { $0.mode = .off; $0.pauseUntil = nil }; saveNow()
        case .intensity(let value):
            // Read after the skips above: a range just stopped is no longer in progress.
            refreshWindows(clock())
            if let until = windows.map(\.end).max() {
                // During a range the slider strengthens the ranges in progress until their end only; the manual red
                // (switch and its intensity) is left as it was, so nothing stays red after the range.
                ranges.raise = RedScreenProgram.Raise(intensity: value, until: until); saveRangesNow()
                if preferences.mode == .on { update { $0.intensity = value } } else { errorMessage = nil; evaluate() }
            } else {
                if ranges.raise != nil { ranges.raise = nil; saveRangesNow() }
                update { $0.intensity = value }
            }
        }
    }

    // MARK: Preview (T-050 A2)

    /// The editor's sliders, on screen while they move. Never weaker than what runs: the red never below the effect in
    /// progress, the brightness never above a held level.
    struct Preview: Equatable {
        var red: Double?
        var brightness: Double?
    }
    /// How long the preview stays after the slider is let go.
    static let previewHold: TimeInterval = 2

    /// `holding`: the slider is held, the preview stays until the next call. Let go: it ends `previewHold` later.
    func showPreview(red: Double? = nil, brightness: Double? = nil, holding: Bool) {
        guard running else { return }
        let value = Preview(red: red.map { min(1, max(0, $0.isFinite ? $0 : 1)) },
                            brightness: canControlBrightness ? brightness.map(BrightnessLockRules.clamp) : nil)
        if value.brightness != nil, previewBrightnessBefore == nil {
            var levels: [UInt32: Double] = [:]
            for display in brightnessDisplays where display.controllable { levels[display.id] = brightnessDriver.brightness(of: display.id) }
            previewBrightnessBefore = levels
            // Written before the screens move: a crash during the preview finds them at the next start.
            store.savePreviewBrightness(levels)
        }
        if preview != value { preview = value }
        previewTimer?.invalidate(); previewTimer = nil
        previewUntil = holding ? nil : clock().addingTimeInterval(Self.previewHold)
        if runsTimers, !holding {
            let timer = Timer(timeInterval: Self.previewHold + 0.05, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.evaluate() }
            }
            RunLoop.main.add(timer, forMode: .common); previewTimer = timer
        }
        evaluate()
    }

    /// The real state comes back now: the editor closes, « Annuler », another « Quand ».
    func endPreview() {
        guard running, preview != nil || previewBrightnessBefore != nil else { return }
        dropPreview(); evaluate()
    }

    private func dropPreview() {
        previewTimer?.invalidate(); previewTimer = nil
        previewUntil = nil
        if preview != nil { preview = nil }
        if previewNotice != nil { previewNotice = nil }
    }

    /// What the screens show with the preview: the strongest red and the darkest brightness of the real state and the
    /// preview. Sets `previewNotice` when the real state wins over the slider.
    private func previewed(target: Double?) -> (active: Bool, intensity: Double, brightness: Double?) {
        guard let preview else { return (active, appliedIntensity, target) }
        var notices: [String] = []
        var shownActive = active, shownIntensity = appliedIntensity, shownBrightness = target
        if let red = preview.red {
            if active, appliedIntensity > red + 0.0001 {
                notices.append("L’écran rouge est déjà à \(GoalongUIFormat.percent(appliedIntensity * 100)) : l’aperçu ne descend pas plus bas.")
            }
            shownIntensity = max(active ? appliedIntensity : 0, red); shownActive = true
        }
        if let level = preview.brightness {
            if let target, level > target + BrightnessLockRules.tolerance {
                notices.append("La luminosité est bloquée à \(GoalongUIFormat.percent(target * 100)) : l’aperçu ne monte pas plus haut.")
            }
            // A ceiling never brightens the screen, so its preview does not either.
            let before = limitsBrightness() ? previewBrightnessBefore?.values.max() ?? 1 : 1
            shownBrightness = min(target ?? level, level, before)
        }
        let notice = notices.isEmpty ? nil : notices.joined(separator: " ")
        if previewNotice != notice { previewNotice = notice }
        return (shownActive, shownIntensity, shownBrightness)
    }

    // MARK: Brightness lock (T-048 D2)

    /// Turns the lock on or changes it (`nil` = off). While protected, only stricter changes apply at once; a weaker one
    /// follows the stop rule (« Verrouillé » refuses, « Difficile » and « Mot de passe » open the page).
    @discardableResult func setBrightnessLock(_ wanted: BrightnessLockState?) throws -> RedScreenGuardResult {
        guard running else { return .applied }
        let now = clock()
        var next = wanted
        if var value = next {
            value.level = BrightnessLockRules.clamp(value.level)
            if value.effectiveLock == .free { value.lock = nil; value.end = nil }
            if value.end != nil, value.end == ranges.brightnessLock?.end {
                // Same protection kept (level lowered): its continuous deadline stays.
                value.deadline = ranges.brightnessLock?.deadline; value.boot = ranges.brightnessLock?.boot
            } else { value.deadline = nil; value.boot = nil }
            if ranges.brightnessLock == nil || value.effectiveLock != .free {
                guard canControlBrightness else {
                    throw RedScreenRefusal(message: "Goalong ne peut régler la luminosité d’aucun écran de ce Mac.", isLock: false)
                }
            }
            if value.effectiveLock != .free {
                guard let end = value.end, end > now.addingTimeInterval(59) else {
                    throw RedScreenRefusal(message: tu("Choisissez une fin de protection à venir."), isLock: false)
                }
                guard end <= now.addingTimeInterval(BrightnessLockRules.maximumProtection) else {
                    throw RedScreenRefusal(message: "24 h de protection au maximum.", isLock: false)
                }
                if value.effectiveLock == .password, !passwordAvailable(nil), ranges.brightnessLock?.effectiveLock != .password {
                    throw RedScreenRefusal(message: tu("Créez d’abord un mot de passe de blocage (\(GoalongPageName.blocking) › Protection)."), isLock: false)
                }
            }
            next = value
        }
        refreshWindows(now)
        if BrightnessLockRules.weakening(from: ranges.brightnessLock, to: next, now: now, hasPassword: passwordAvailable(nil)) != nil,
           let held = brightnessProtection {
            if held.lock == .locked {
                errorMessage = Self.lockedText(until: held.end, now: now); stateChanged?()
                return .locked(until: held.end)
            }
            pendingBrightness = next.map { .set($0) } ?? .off; errorMessage = nil; stateChanged?(); onStopRequired?()
            return .needsStop(lock: held.lock, end: held.end)
        }
        applyBrightness(next)
        return .applied
    }

    /// The slider: lowering is free; raising during a protection stops at the locked level and says so in place.
    @discardableResult func slideBrightnessLock(_ value: Double) -> RedScreenGuardResult {
        guard running, var lock = ranges.brightnessLock else { return .applied }
        var wanted = BrightnessLockRules.clamp(value)
        var notice: String?
        if let held = brightnessProtection, wanted > lock.level + BrightnessLockRules.tolerance {
            wanted = lock.level
            notice = "Verrou protégé jusqu’à \(Self.clockText(held.end)) : \(GoalongUIFormat.percent(lock.level * 100)) au plus"
        }
        if brightnessNotice != notice { brightnessNotice = notice }
        if notice != nil { objectWillChange.send(); return .applied }
        let old = lock.level
        lock.level = wanted
        let result = (try? setBrightnessLock(lock)) ?? .applied
        if limitsBrightness(), result == .applied, wanted > old, preview?.brightness == nil { followLimit(from: old) }
        return result
    }

    /// The ceiling went up: a screen that was held at the old one follows it, a darker one stays where it is.
    private func followLimit(from old: Double) {
        guard let target = brightnessTarget, target > old else { return }
        for display in brightnessDisplays where display.controllable {
            guard let level = brightnessDriver.brightness(of: display.id), abs(level - old) <= 0.02 else { continue }
            _ = brightnessDriver.setBrightness(target, of: display.id)
        }
    }

    /// The page's stop of a protected brightness lock: text or password, then the waiting change (or the protection ends).
    func stopBrightnessLock(typed: String? = nil, challenge: String? = nil, password: String? = nil) -> RedScreenStopResult {
        guard running else { return .stopped }
        let now = clock()
        refreshWindows(now)
        if let held = brightnessProtection {
            switch held.lock {
            case .locked:
                errorMessage = Self.lockedText(until: held.end, now: now); stateChanged?()
                return .locked(until: held.end)
            case .typing:
                guard let typed, let challenge, !challenge.isEmpty, typed == challenge else { return .wrongText }
            case .password:
                let result = checkPassword(password ?? "", key: nil)
                guard result == .ok else { return .password(result) }
            case .free: break
            }
        }
        let change = pendingBrightness; pendingBrightness = nil
        switch change {
        case .off?: applyBrightness(nil)
        case .set(let value)?: applyBrightness(value)
        case nil:
            var value = ranges.brightnessLock
            value?.lock = nil; value?.end = nil; value?.deadline = nil; value?.boot = nil
            applyBrightness(value)
        }
        return .stopped
    }
    func cancelBrightnessStop() { pendingBrightness = nil; stateChanged?() }

    private func applyBrightness(_ value: BrightnessLockState?) {
        var next = ranges; next.brightnessLock = value
        ranges.brightnessLock = RedScreenRules.snappingBrightness(next, from: ranges).brightnessLock; errorMessage = nil; brightnessNotice = nil
        saveRangesNow(); evaluate()
    }

    /// The current hardware level of the first controllable screen (the lock's starting point), nil when none.
    func currentHardwareBrightness() -> Double? {
        brightnessDisplays.first(where: \.controllable).flatMap { brightnessDriver.brightness(of: $0.id) }
    }

    // MARK: Ranges

    /// Adds or replaces a range. While a protected range runs, only stricter changes pass (docs/BLOCKING.md).
    func saveRange(_ range: BlockProgramRange, intensity: Double, enabled: Bool = true, brightness: Double?? = .none, asking: Bool = true) throws {
        try saveRanges([RangeWrite(range: range, intensity: intensity, enabled: enabled, brightness: brightness)], asking: asking)
    }

    /// One range to add or replace. `brightness`: `.none` keeps the range's level, `.some(nil)` removes it.
    struct RangeWrite {
        var range: BlockProgramRange
        var intensity: Double
        var enabled = true
        var brightness: Double?? = .none
        /// « Petit à petit »: `.none` keeps the range's ramp, `.some(nil)` applies the levels at once.
        var ramp: ScreenRamp?? = .none
    }

    /// Several ranges at once (a rule of the page « Blocages »): every range is checked, then the whole change
    /// against the protected range in progress, then one write. All pass or nothing is written.
    func saveRanges(_ writes: [RangeWrite], deleting removed: Set<UUID> = [], asking: Bool = true) throws {
        try commitRanges(try staged(writes, deleting: removed), asking: asking)
    }

    /// The refusal `saveRanges` would give, without writing (the page checks every engine before the first write).
    func checkRanges(_ writes: [RangeWrite], deleting removed: Set<UUID> = []) throws {
        guard running else { throw Self.stopped }
        let next = try staged(writes, deleting: removed)
        if let message = refusal(for: next) { throw RedScreenRefusal(message: message, isLock: true) }
    }

    private static var stopped: RedScreenRefusal { .init(message: tu("L’écran rouge est arrêté. Relancez Goalong pour modifier ses plages."), isLock: false) }

    /// The ranges after `writes` and `removed`, from the live state: holds, skips and the other ranges stay as they are.
    private func staged(_ writes: [RangeWrite], deleting removed: Set<UUID>) throws -> RedScreenProgram {
        var next = ranges
        for id in removed {
            next.program.ranges.removeAll { $0.id == id }; next.intensities[id] = nil; next.disabled.remove(id); next.brightness?[id] = nil
            next.ramps?[id] = nil
            // A hold of no range is a one-time window: a deleted range never leaves one behind.
            next.holds[id] = nil; next.skips[id] = nil
        }
        for write in writes {
            let range = write.range
            guard RedScreenProgram.isUsable(range) else { throw RedScreenRefusal(message: tu("Choisissez au moins un jour et deux heures différentes."), isLock: false) }
            let old = ranges.program.ranges.first(where: { $0.id == range.id })
            if range.effectiveLock == .password, !passwordAvailable(range.passwordProfileID),
               old?.effectiveLock != .password || old?.passwordProfileID != range.passwordProfileID {
                throw RedScreenRefusal(message: range.passwordProfileID == nil ? tu("Créez d’abord un mot de passe de blocage (\(GoalongPageName.blocking) › Protection).")
                                       : "Ce mot de passe n’existe plus ou n’est pas défini.", isLock: false)
            }
            if let i = next.program.ranges.firstIndex(where: { $0.id == range.id }) { next.program.ranges[i] = range }
            else {
                guard next.program.ranges.count < RedScreenProgram.maximumRanges else {
                    throw RedScreenRefusal(message: "32 plages au maximum.", isLock: false)
                }
                next.program.ranges.append(range)
            }
            next.intensities[range.id] = min(1, max(0, write.intensity.isFinite ? write.intensity : 1))
            if case .some(let level) = write.brightness {
                if level != nil, next.brightness(of: range.id) == nil, !canControlBrightness {
                    throw RedScreenRefusal(message: "Goalong ne peut régler la luminosité d’aucun écran de ce Mac.", isLock: false)
                }
                var levels = next.brightness ?? [:]; levels[range.id] = level.map(BrightnessLockRules.clamp)
                next.brightness = levels.isEmpty ? nil : levels
            }
            if case .some(let ramp) = write.ramp { var ramps = next.ramps ?? [:]; ramps[range.id] = ramp; next.ramps = ramps }
            // In the range's own hours, as `sanitize` stores it: an unchanged rule compares equal.
            if let ramp = next.ramps?[range.id] { next.ramps?[range.id] = ramp.fitted(range.durationMinutes) }
            if next.ramps?.isEmpty == true { next.ramps = nil }
            if write.enabled { next.disabled.remove(range.id) } else { next.disabled.insert(range.id) }
        }
        return next
    }

    // MARK: One-time window (page « Blocages », « Maintenant »)

    /// The longest one-time window: « Jusqu’à… » means the next occurrence of a time of day.
    static let maximumHoldSeconds: TimeInterval = 24 * 3_600

    /// Red (and a brightness ceiling) from now to `end`, with a block's stop rule. It is a hold of no range: the
    /// file format stays, « Suivre mes horaires » is not touched, and the guard, « Quitter », the slider, the pause,
    /// ⌃⌥⌘R, the stop and a technical fault all follow the ranges' path. Its end is on the continuous clock at once.
    @discardableResult
    func holdNow(intensity: Double, brightness: Double? = nil, until end: Date, lock: BlockLock,
                 passwordProfileID: UUID? = nil) throws -> UUID {
        if let refusal = holdRefusal(intensity: intensity, brightness: brightness, until: end, lock: lock,
                                     passwordProfileID: passwordProfileID) { throw refusal }
        let now = clock()
        let length = end.timeIntervalSince(now)
        refreshWindows(now)
        let id = UUID()
        ranges.holds[id] = RedScreenProgram.Hold(end: end, lock: lock, intensity: min(1, max(0, intensity.isFinite ? intensity : 1)),
                                                 deadline: continuous() + length, boot: bootID(),
                                                 brightness: brightness.map(BrightnessLockRules.clamp),
                                                 passwordProfileID: lock == .password ? passwordProfileID : nil,
                                                 limit: limitsBrightness() ? true : nil)
        errorMessage = nil; saveRangesNow(); evaluate()
        return id
    }

    /// The weakest red a one-time window may hold when it locks no brightness: below it the window changes nothing.
    static let minimumHoldIntensity = 0.05

    /// Why `holdNow` would refuse, read without writing: « Maintenant » checks its red part before it starts the lists.
    /// It covers every refusal of `holdNow`: a plan of two engines never writes one half.
    func holdRefusal(intensity: Double = 1, brightness: Double? = nil, until end: Date, lock: BlockLock,
                     passwordProfileID: UUID? = nil) -> RedScreenRefusal? {
        guard running else { return Self.stopped }
        let now = clock()
        let length = end.timeIntervalSince(now)
        guard brightness != nil || (intensity.isFinite && intensity >= Self.minimumHoldIntensity) else {
            return RedScreenRefusal(message: tu("Choisissez un rouge ou une luminosité."), isLock: false)
        }
        guard length >= 60 else { return RedScreenRefusal(message: tu("Choisissez une fin dans au moins une minute."), isLock: false) }
        guard length <= Self.maximumHoldSeconds else { return RedScreenRefusal(message: "Une fenêtre ponctuelle dure 24 h au plus.", isLock: false) }
        if lock == .password, let key = passwordProfileID, !passwordAvailable(key) {
            return RedScreenRefusal(message: "Ce mot de passe n’existe plus ou n’est pas défini.", isLock: false)
        }
        if lock == .password, passwordProfileID == nil, !passwordAvailable(nil) {
            return RedScreenRefusal(message: tu("Créez d’abord un mot de passe de blocage (\(GoalongPageName.blocking) › Protection)."), isLock: false)
        }
        if brightness != nil, !canControlBrightness {
            return RedScreenRefusal(message: "Goalong ne peut régler la luminosité d’aucun écran de ce Mac.", isLock: false)
        }
        // Counted on the state brought to now, without a write: a window that has just ended frees its place.
        let known = Set(ranges.program.ranges.map(\.id))
        guard brought(now).value.holds.keys.filter({ !known.contains($0) }).count < Self.maximumOneTimeWindows else {
            return RedScreenRefusal(message: "\(Self.maximumOneTimeWindows) fenêtres ponctuelles au plus en même temps.", isLock: false)
        }
        return nil
    }

    /// The one-time windows in progress: holds that belong to no range.
    var oneTimeWindows: [RedScreenWindow] {
        let known = Set(ranges.program.ranges.map(\.id))
        return windows.filter { !known.contains($0.rangeID) }
    }
    static let maximumOneTimeWindows = 8

    /// `asking: false` = never show the stop's alert (the command line, or a caller that passed the stop itself).
    func deleteRange(_ id: UUID, asking: Bool = true) throws {
        var next = ranges
        next.program.ranges.removeAll { $0.id == id }; next.intensities[id] = nil; next.disabled.remove(id); next.brightness?[id] = nil
        next.ramps?[id] = nil; next.holds[id] = nil; next.skips[id] = nil
        try commitRanges(next, asking: asking)
    }
    func setRangeEnabled(_ id: UUID, _ enabled: Bool, asking: Bool = true) throws {
        guard let range = ranges.program.ranges.first(where: { $0.id == id }) else { throw RedScreenRefusal(message: "Plage introuvable.", isLock: false) }
        if enabled, !RedScreenProgram.isUsable(range) { throw RedScreenRefusal(message: "Cette plage n’a pas de jour ou dure zéro minute.", isLock: false) }
        var next = ranges
        if enabled { next.disabled.remove(id) } else { next.disabled.insert(id) }
        try commitRanges(next, asking: asking)
    }
    /// The refusal text of a change, nil when allowed (the editor shows it before saving).
    /// Read-only: the editor asks it from its body, where publishing or writing ranges.json is not allowed.
    func refusal(for next: RedScreenProgram) -> String? {
        if let reason = runningRefusal(for: next) { return reason }
        if let need = weakeningStop(for: next), !stopGrant.covers(need, keys: weakeningKeys(for: next)) { return RuleStopGrant.needText(need) }
        return nil
    }

    /// The refusal no stop can pass now: a protected window in progress, or a « Verrouillé » range weakened.
    /// The editor disables « Enregistrer » on it; a weakening a stop can pass asks that stop on save.
    func lockedRefusal(for next: RedScreenProgram) -> String? {
        if let reason = runningRefusal(for: next) { return reason }
        return weakeningStop(for: next) == .locked ? RuleStopGrant.lockedText : nil
    }

    private func runningRefusal(for next: RedScreenProgram) -> String? {
        let now = clock()
        let current = brought(now)
        guard let strong = RedScreenRules.strongest(current.windows),
              let reason = RedScreenRules.weakening(from: current.value, to: next, passwords: passwords) else { return nil }
        return "Plage protégée en cours (\(strong.lock.title.lowercased())) : \(reason) \(Self.lockedText(until: strong.end, now: now))"
    }

    /// P3 (T-059): the stop `next` needs while no protected window runs (a running one refuses outright). Nil = free.
    func weakeningStop(for next: RedScreenProgram) -> BlockLock? {
        let current = brought(clock())
        if RedScreenRules.strongest(current.windows) != nil, RedScreenRules.weakening(from: current.value, to: next, passwords: passwords) != nil {
            return nil
        }
        return RedScreenRules.weakeningStop(from: current.value, to: next, passwords: passwords)
    }
    /// T-060 L2b: the passwords a « Mot de passe » stop of `next` names: those of the protected ranges it changes or
    /// removes. [nil] (the global one) when none names a profile.
    func weakeningKeys(for next: RedScreenProgram) -> Set<UUID?> {
        let current = brought(clock()).value
        let keys = current.program.ranges.filter { range in
            RedScreenRules.rangeLock(range, passwords) == .password
                && (next.program.ranges.first { $0.id == range.id } != range || next.intensity(of: range.id) != current.intensity(of: range.id)
                    || next.brightness(of: range.id) != current.brightness(of: range.id) || next.ramp(of: range.id) != current.ramp(of: range.id)
                    || next.disabled.contains(range.id) != current.disabled.contains(range.id))
        }.map(\.passwordProfileID)
        return keys.isEmpty ? [nil] : Set(keys)
    }
    func weakeningKeys(_ writes: [RangeWrite], deleting removed: Set<UUID> = []) -> Set<UUID?> {
        guard let next = try? staged(writes, deleting: removed) else { return [nil] }
        return weakeningKeys(for: next)
    }

    /// The stop `saveRanges(writes, deleting:)` would need (the page « Blocages » asks it once for every engine).
    func weakeningStop(_ writes: [RangeWrite], deleting removed: Set<UUID> = []) -> BlockLock? {
        guard let next = try? staged(writes, deleting: removed) else { return nil }
        return weakeningStop(for: next)
    }

    /// The stop `writes` needs once the windows in progress are ended, read before ending any (T-057 L4, blocage-05:
    /// the page « Blocages » refuses a stronger stop before it stops a running « Mot de passe » window). Throws the
    /// refusal of an unusable range.
    func idleWeakeningStop(_ writes: [RangeWrite], deleting removed: Set<UUID> = []) throws -> BlockLock? {
        let next = try staged(writes, deleting: removed)
        return RedScreenRules.weakeningStop(from: brought(clock()).value, to: next, passwords: passwords)
    }

    private func commitRanges(_ next: RedScreenProgram, asking: Bool = true) throws {
        // A stopped engine says so: a silent no-op would let the page show a rule that was never written.
        guard running else { throw Self.stopped }
        var asked = false
        let keys = weakeningKeys(for: next)
        if asking, runningRefusal(for: next) == nil, let need = weakeningStop(for: next), need != .locked, !stopGrant.covers(need, keys: keys) {
            if need == .password, keys != [nil] {
                if let askProfileStop { asked = askProfileStop(need, keys) && stopGrant.covers(need, keys: keys) }
            } else if let askStop { asked = askStop(need) && stopGrant.covers(need) }
        }
        defer { if asked { stopGrant.revoke() } }
        if let message = refusal(for: next) { throw RedScreenRefusal(message: message, isLock: true) }
        var value = RedScreenRules.snappingBrightness(next, from: ranges); value.sanitize()
        let before = ranges
        ranges = value; errorMessage = nil; saveRangesNow()
        // F5: the keychain refused the copy of a change the launch would undo: nothing is kept, the page says why.
        if errorMessage == ProtectedFloor.unsavedText { ranges = before; throw RedScreenRefusal(message: ProtectedFloor.unsavedText, isLock: false) }
        evaluate()
    }

    // MARK: Evaluation

    /// The ranges brought to `now`, without touching any state: each hold ends on the continuous clock of the blocks
    /// (`BlockingClock`, counts during sleep, ignores clock changes) within its boot, and on the wall clock after a reboot
    /// (the blocks' rule without a sample of this boot); stale skips and raise dropped; protected windows held.
    private func brought(_ now: Date) -> (value: RedScreenProgram, windows: [RedScreenWindow]) {
        let up = continuous(), boot = bootID()
        var value = ranges
        for (id, hold) in value.holds {
            if hold.boot == boot, let deadline = hold.deadline {
                let remaining = deadline - up
                if remaining <= 0 { value.holds[id] = nil }
                // The end shown follows the continuous clock: a clock set forward or back moves it, the time left stays.
                else if abs(hold.end.timeIntervalSince(now) - remaining) > 1 { value.holds[id]?.end = now.addingTimeInterval(remaining) }
            } else if hold.end <= now { value.holds[id] = nil }
        }
        for (id, date) in value.skips where date <= now { value.skips[id] = nil }
        if let raise = value.raise, raise.until <= now { value.raise = nil }
        if var lock = value.brightnessLock, let end = lock.end {
            // Same clock as a range hold: continuous within the boot, wall after a reboot.
            var over = false
            if lock.boot == boot, let deadline = lock.deadline {
                let remaining = deadline - up
                if remaining <= 0 { over = true }
                else if abs(end.timeIntervalSince(now) - remaining) > 1 { lock.end = now.addingTimeInterval(remaining) }
            } else if end <= now { over = true }
            else if lock.effectiveLock != .free { lock.boot = boot; lock.deadline = up + end.timeIntervalSince(now) }
            // The protection is over: the lock stays on at its level, « Libre ».
            if over { lock.lock = nil; lock.end = nil; lock.deadline = nil; lock.boot = nil }
            value.brightnessLock = lock
        }
        let windows = RedScreenRules.activeWindows(value, at: now, calendar: calendar, passwords: passwords)
        for window in windows where window.isProtected {
            let held = value.holds[window.rangeID]
            var merged = held ?? RedScreenProgram.Hold(end: window.end, lock: window.lock, intensity: window.intensity, brightness: window.brightness,
                                                       passwordProfileID: window.passwordProfileID,
                                                       limit: limitsBrightness() || window.ramp != nil ? true : nil)
            let ahead = held.map { $0.ramp?.run(end: $0.end) } ?? window.ramp
            // A held « Mot de passe » keeps its password; a window that hardens to it brings its own.
            if window.lock == .password, merged.lock != .password { merged.passwordProfileID = window.passwordProfileID }
            merged.lock = [window.lock, merged.lock].max { $0.strength < $1.strength }!
            if merged.lock != .password { merged.passwordProfileID = nil }
            merged.intensity = max(window.intensity, merged.intensity)
            merged.brightness = [window.brightness, merged.brightness].compactMap { $0 }.min()
            if held?.boot != boot || held?.deadline == nil || window.end > merged.end.addingTimeInterval(1) {
                merged.end = max(merged.end, window.end)
                merged.boot = boot; merged.deadline = up + merged.end.timeIntervalSince(now)
            }
            // Rewritten only when it moves: the file is not written at each step.
            let ramp = ScreenRamp.Run.strictest(ahead, window.ramp)
            if held == nil || ramp == nil || merged.end != held?.end || ramp.flatMap({ next in ahead.map { $0.isBehind(next, by: 1.5) } }) == true {
                merged.ramp = ramp.map { ScreenRamp.Lead($0, end: merged.end) }
            }
            if held != merged { value.holds[window.rangeID] = merged }
        }
        bringEvenings(&value, windows, now)
        let screen = windows.contains { $0.ramp != nil && value.evenings?[$0.rangeID]?.light == nil } ? screenLevel() : nil
        return (value, RedScreenRules.instant(windows, value, at: now, screen: screen))
    }

    /// The evening of each gradual window (`windows` carry the final levels). It keeps the light the window began from,
    /// and stays after the window's own end for the return. A window stopped before its end leaves none.
    private func bringEvenings(_ value: inout RedScreenProgram, _ windows: [RedScreenWindow], _ now: Date) {
        guard value.evenings != nil || windows.contains(where: { $0.ramp != nil }) else { return }
        var evenings = value.evenings ?? [:]
        let running = Dictionary(windows.map { ($0.rangeID, $0) }, uniquingKeysWith: { a, _ in a })
        for (id, evening) in evenings where running[id]?.ramp == nil {
            if running[id] != nil || evening.until > now.addingTimeInterval(Self.endSlack) || now >= evening.until.addingTimeInterval(Self.longestReturn) { evenings[id] = nil }
        }
        for window in windows {
            guard let run = window.ramp else { continue }
            var evening = evenings[window.rangeID] ?? ScreenRamp.Evening(until: window.end, red: window.intensity, brightness: window.brightness)
            // An evening of another day: this one begins from the screen as it is.
            if evening.until <= window.start { evening.light = nil; evening.screens = nil }
            if abs(evening.until.timeIntervalSince(window.end)) > 1 { evening.until = window.end }
            evening.red = window.intensity; evening.brightness = window.brightness
            if evening.light == nil, window.brightness != nil, now >= run.lightStart {
                let levels = screenLevels()
                evening.light = levels.values.max()
                evening.screens = levels.isEmpty ? nil : Dictionary(uniqueKeysWithValues: levels.map { (String($0.key), $0.value) })
            }
            evenings[window.rangeID] = evening
        }
        value.evenings = evenings.isEmpty ? nil : evenings
    }
    /// After this time the light is the person's: a Mac opened the next evening is not brightened.
    private static let longestReturn: TimeInterval = 12 * 3_600
    /// A window's end and its evening's may differ by a second (the hold follows the continuous clock).
    private static let endSlack: TimeInterval = 2

    /// The brightest screen Goalong can drive, before any preview: a ramp begins there, so no screen jumps.
    private func screenLevel() -> Double? { screenLevels().values.max() }
    private func screenLevels() -> [UInt32: Double] {
        if let before = previewBrightnessBefore, !before.isEmpty { return before }
        var levels: [UInt32: Double] = [:]
        for display in brightnessDisplays where display.controllable { levels[display.id] = brightnessDriver.brightness(of: display.id) }
        return levels
    }

    /// The red still on screen after the gradual rules that ended, and what is left to come back (1…0). Read again at each step.
    private func returningRed(_ now: Date) -> (level: Double, left: Double)? {
        returns.compactMap { id, step -> (Double, Double)? in
            guard step.seconds == ScreenRamp.returnSeconds, let evening = ranges.evenings?[id], evening.red > 0 else { return nil }
            let left = 1 - min(1, max(0, now.timeIntervalSince(step.began) / step.seconds))
            return left > 0 ? (evening.red * left, left) : nil
        }.max { $0.0 < $1.0 }
    }

    /// Begins the return of the gradual windows that ended. Seen late (the Mac was asleep): the light takes a few
    /// seconds, and the colours are already the day's.
    private func beginReturns(_ now: Date) {
        for (id, evening) in ranges.evenings ?? [:] where returns[id] == nil && !windows.contains(where: { $0.rangeID == id }) && evening.until <= now.addingTimeInterval(Self.endSlack) {
            if returns.isEmpty { returned = [:] }
            returns[id] = now < evening.until.addingTimeInterval(ScreenRamp.returnSeconds) ? (evening.until, ScreenRamp.returnSeconds) : (now, 6)
        }
        for id in returns.keys where ranges.evenings?[id] == nil || windows.contains(where: { $0.rangeID == id }) { returns[id] = nil }
        for id in waiting.keys where returns[id] == nil { waiting[id] = nil }
    }

    /// Each screen's light goes back up to where its evening began, under what is still held. A screen the person moved
    /// stays. While another rule holds the light lower, the rest of the way waits for that rule's end.
    /// `rule` = the lowest final level of the rules in progress, whatever a gradual one gives now.
    private func bringLightBack(_ now: Date, cap: Double?, rule: Double?) {
        var ended = false
        let screens = brightnessDisplays.filter(\.controllable), present = Set(screens.map { String($0.id) })
        let limit = [cap, rule].compactMap { $0 }.min()
        for (id, began) in returns {
            guard var evening = ranges.evenings?[id] else { continue }
            var step = began
            let rises = evening.light.flatMap { base in evening.brightness.map { base > $0 } } ?? false
            let blocked = rises && (rule.map { $0 < (evening.light ?? 0) - BrightnessLockRules.tolerance } ?? false)
            let missing = rises ? Set((evening.screens ?? [:]).keys).subtracting(present) : []
            if let wait = waiting[id] {
                guard (wait.held && !blocked) || !wait.missing.isSubset(of: missing) else {
                    if blocked { followRule(cap, evening) }
                    continue
                }
                // The way is free: the rest comes back slowly, from the light of now. The red was back already.
                waiting[id] = nil
                let held = evening.brightness ?? 1
                var lowest = held
                for display in screens {
                    guard let current = brightnessDriver.brightness(of: display.id) else { continue }
                    if abs(current - (returned[display.id] ?? held)) > 0.02 { returned[display.id] = -1 } else { returned[display.id] = current; lowest = min(lowest, current) }
                }
                evening.brightness = lowest
                evening.red = 0
                ranges.evenings?[id] = evening
                step = (now, ScreenRamp.returnSeconds); returns[id] = step; ended = true
            }
            if blocked { followRule(cap, evening) }
            let part = min(1, max(0, now.timeIntervalSince(step.began) / step.seconds))
            if let brightest = evening.light, let held = evening.brightness {
                for display in screens {
                    let base = evening.screens?[String(display.id)] ?? brightest
                    guard base > held else { continue }
                    let level = min(limit ?? 1, held + (base - held) * part)
                    guard let current = brightnessDriver.brightness(of: display.id) else { continue }
                    let last = returned[display.id] ?? held
                    if abs(current - last) > 0.02 { returned[display.id] = -1; continue }
                    if level > current + BrightnessLockRules.tolerance, brightnessDriver.setBrightness(level, of: display.id) { returned[display.id] = level }
                }
            }
            if part >= 1 {
                if blocked || !missing.isEmpty { waiting[id] = (blocked, missing) }
                else { returns[id] = nil; ranges.evenings?[id] = nil; ended = true }
            }
        }
        if ended { if ranges.evenings?.isEmpty == true { ranges.evenings = nil }; saveRangesNow() }
    }
    /// A screen that another rule lowered was not moved by the person: its light may still come back after that rule.
    private func followRule(_ cap: Double?, _ evening: ScreenRamp.Evening) {
        guard let cap, let held = evening.brightness else { return }
        for display in brightnessDisplays where display.controllable {
            guard let current = brightnessDriver.brightness(of: display.id), current < returned[display.id] ?? held, current >= cap - 0.02 else { continue }
            returned[display.id] = current
        }
    }

    /// Applies `brought(now)`: ranges.json is written when a hold, skip or raise changed.
    private func refreshWindows(_ now: Date) {
        let current = brought(now)
        if current.value != ranges { ranges = current.value; saveRangesNow() }
        // Published only when it changes: an equal value set again would ask every view for a new body.
        if current.windows != windows { windows = current.windows }
    }

    var isPaused: Bool { preferences.pauseUntil.map { $0 > clock() } ?? false }
    var stateLabel: String { isPaused ? "En pause" : active ? "Filtre actif" : "Couleurs naturelles" }
    /// The protected range in progress, if any.
    var protectedWindow: RedScreenWindow? { RedScreenRules.strongest(windows) }
    /// End of the latest protected range in progress (wall frame; a hold's end follows the continuous clock).
    /// Until then Goalong's guard is armed exactly as for a severe block (T-048 B4).
    var guardUntil: Date? { (windows.filter(\.isProtected).map(\.end) + [brightnessProtection?.end].compactMap { $0 }).max() }
    /// The strongest stop rule among the protected ranges and the brightness lock (the guard and « Quitter » read it).
    var guardLock: BlockLock {
        ([protectedWindow?.lock, brightnessProtection?.lock].compactMap { $0 }).max { $0.strength < $1.strength } ?? .free
    }
    /// The brightness lock's protection in progress (stop rule, end), nil when off or « Libre ».
    var brightnessProtection: (lock: BlockLock, end: Date)? {
        BrightnessLockRules.protection(ranges.brightnessLock, now: clock(), hasPassword: passwordAvailable(nil))
    }
    var brightnessLock: BrightnessLockState? { ranges.brightnessLock }
    /// The controller's clock (the page's countdowns; the gallery freezes it).
    var now: Date { clock() }
    /// The driver loaded and at least one screen can be set.
    var canControlBrightness: Bool { brightnessDriver.isAvailable && brightnessDisplays.contains(where: \.controllable) }
    /// Corrections made by the lock since start (diagnostics, tests).
    var brightnessCorrections: Int { enforcer.corrections }
    /// One pass of the lock now (tests: the timer does not run without `runsTimers`).
    func enforceBrightnessNow() { enforcer.tick() }

    /// What the red screen shows at `at` for these ranges and windows: `evaluate()` applies it, `braise evaluate` reports it.
    struct Verdict {
        var paused: Bool
        var manual: Bool
        /// The windows that tint: a pause hides the free ones, never a protected one.
        var shown: [RedScreenWindow]
        var rangeIntensity: Double?
        /// Hardware brightness ceiling, 0.05…1, nil = none.
        var brightness: Double?
        var active: Bool { manual || rangeIntensity != nil }
        var intensity: Double
    }
    /// Whether the held brightness is a ceiling. A protected one that began before the new interface stays exact.
    func brightnessIsLimit(_ value: RedScreenProgram, shown: [RedScreenWindow]) -> Bool {
        let holding = shown.filter { $0.brightness != nil }
        // A gradual light never brightens the screen, whatever the interface.
        if value.brightnessLock == nil, !holding.isEmpty, holding.allSatisfy({ $0.ramp != nil }) { return true }
        return limitsBrightness() && brightnessProtection == nil
            && !holding.contains { $0.isProtected && value.holds[$0.rangeID]?.limit != true }
    }
    func verdict(_ value: RedScreenProgram, windows: [RedScreenWindow], at now: Date) -> Verdict {
        let paused = preferences.pauseUntil.map { $0 > now } ?? false
        let manual = preferences.mode == .on && !paused
        // A pause hides the manual red and the free ranges, never a protected range.
        let shown = windows.filter { !paused || $0.isProtected }
        var rangeIntensity = shown.map(\.intensity).max()
        // The slider's raise strengthens the ranges in progress only (point 4 of review B2).
        if let raise = value.raise, raise.until > now, let level = rangeIntensity { rangeIntensity = max(level, raise.intensity) }
        return Verdict(paused: paused, manual: manual, shown: shown, rangeIntensity: rangeIntensity,
                       brightness: BrightnessLockRules.target(manual: value.brightnessLock, windows: shown),
                       intensity: max(manual ? preferences.intensity : 0, rangeIntensity ?? 0))
    }
    /// T-060 L5: `braise evaluate [--at HH:mm]`, read-only. Now: the live windows. Another time today: the ranges
    /// brought to now (holds, skips), read at that time. Nothing is written or applied.
    func evaluation(at date: Date?) -> [String: Any] {
        let now = clock(), at = date ?? now
        let current = brought(now)
        let windows = date == nil ? current.windows
            : RedScreenRules.instant(RedScreenRules.activeWindows(current.value, at: at, calendar: calendar, passwords: passwords),
                                     current.value, at: at, screen: screenLevel())
        let verdict = verdict(current.value, windows: windows, at: at)
        let format = ISO8601DateFormatter()
        let strongest = RedScreenRules.strongest(verdict.shown)
        return [
            "schema": 1, "at": format.string(from: at), "running": running,
            "red": verdict.active, "intensity": Int((verdict.intensity * 100).rounded()),
            "manual": verdict.manual, "paused": verdict.paused,
            "brightnessCeiling": verdict.brightness.map { Int(($0 * 100).rounded()) } as Any? ?? NSNull(),
            "lock": (strongest?.lock ?? .free).rawValue,
            "ranges": verdict.shown.map { window -> [String: Any] in
                ["id": window.rangeID.uuidString, "start": format.string(from: window.start), "end": format.string(from: window.end),
                 "lock": window.lock.rawValue, "intensity": Int((window.intensity * 100).rounded()),
                 "brightness": window.brightness.map { Int(($0 * 100).rounded()) } as Any? ?? NSNull()]
            },
        ]
    }
    var civilCalendar: Calendar { calendar }

    func evaluate() {
        guard running else { return }
        let now = clock()
        if let end = preferences.pauseUntil, end <= now { preferences.pauseUntil = nil; saveSoon() }
        if let end = previewUntil, end <= now { dropPreview() }
        refreshWindows(now)
        beginReturns(now)
        var verdict = verdict(ranges, windows: windows, at: now)
        let manual = verdict.manual
        /// The red the gradual rules give now, going up or coming back, and its share of their final red.
        var gradual = verdict.shown.filter { $0.ramp != nil }.map { ($0.intensity, ($0.fullIntensity ?? 0) > 0 ? $0.intensity / $0.fullIntensity! : 0) }
            .max { $0.0 < $1.0 }
        if !verdict.paused, let back = returningRed(now) {
            verdict.rangeIntensity = max(verdict.rangeIntensity ?? 0, back.level); verdict.intensity = max(verdict.intensity, back.level)
            if back.level > gradual?.0 ?? 0 { gradual = back }
        }
        /// The gradual red alone decides what is on screen: no manual red, no stronger rule, no slider.
        let leads = !manual && preview == nil && (gradual.map { $0.0 >= verdict.intensity - 0.0001 } ?? false)
        if protectedWindow == nil, sliderNotice != nil { sliderNotice = nil }
        if brightnessProtection == nil, brightnessNotice != nil { brightnessNotice = nil }
        let target = verdict.brightness
        let light = verdict.shown.filter { $0.ramp != nil }.compactMap(\.brightness).min()
        // Goalong or the Mac opened in the middle: the light goes to the level of the hour in a few seconds.
        let gentle = light != nil && light == target && (brightnessTarget ?? 1) - (target ?? 1) > 0.03
        if brightnessTarget != target { brightnessTarget = target }
        let rise = verdict.intensity - appliedIntensity
        active = verdict.active
        appliedIntensity = verdict.intensity
        let screen = previewed(target: target)
        let ceiling = preview?.brightness == nil && brightnessIsLimit(ranges, shown: verdict.shown)
        if ceiling, let target = screen.brightness, let before = previewBrightnessBefore {
            // The preview may have darkened a screen that the ceiling leaves alone.
            for (id, level) in before { _ = brightnessDriver.setBrightness(min(level, target), of: id) }
        }
        enforcer.update(target: screen.brightness, displays: brightnessDisplays.filter(\.controllable).map(\.id), ceiling: ceiling,
                        gentle: gentle && ceiling)
        if screen.brightness == nil, preview?.brightness == nil, let before = previewBrightnessBefore {
            // Nothing holds the screens after the preview: they go back to where they were.
            for (id, level) in before { _ = brightnessDriver.setBrightness(level, of: id) }
        }
        if preview?.brightness == nil, previewBrightnessBefore != nil { previewBrightnessBefore = nil; store.savePreviewBrightness(nil) }
        if preview == nil, !returns.isEmpty {
            bringLightBack(now, cap: target, rule: verdict.shown.compactMap { $0.fullBrightness ?? $0.brightness }.min())
        }
        // A rule that holds the brightness alone (red at 0) tints nothing: the filter's own dimming must not run for it
        // (T-050 lot A2). The manual red and any real red keep the filter.
        let tints = screen.active && (manual || screen.intensity > 0)
        // The filter's own dimming comes with the red of a gradual rule, not at its first step.
        let share = leads ? min(1, gradual?.1 ?? 1) : 1
        let comfort = share < 1 ? 1 - (1 - preferences.brightness) * share : preferences.brightness
        let animated = preview == nil && runsTimers && !GoalongMotionPreference.reduced()
        gamma.set(active: tints, intensity: tints ? screen.intensity : preferences.intensity, brightness: tints ? comfort : preferences.brightness,
                  over: !animated ? 0 : !leads || rise < -0.03 ? 0.38 : rise > 0.03 ? 4 : nil)
        boundaryTimer?.invalidate(); boundaryTimer = nil
        var events: [Date] = []
        if let end = preferences.pauseUntil { events.append(end) }
        if let next = RedScreenRules.nextBoundary(ranges, after: now, calendar: calendar) { events.append(next) }
        if let end = brightnessProtection?.end { events.append(end) }
        if let step = nextStep(after: now, shown: verdict.shown) { events.append(step) }
        if runsTimers, let nearest = events.min() {
            let timer = Timer(fire: nearest, interval: 0, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.evaluate() } }
            timer.tolerance = 0.1; RunLoop.main.add(timer, forMode: .common); boundaryTimer = timer
        }
        nextEvent = eventText(now: now, paused: verdict.paused, manual: manual)
        stateChanged?()
    }

    /// The gradual rules live on the 30 s of `maintenanceTimer`: a step more in between only while they move fast, one a
    /// second during the return, none when nothing moves.
    private func nextStep(after now: Date, shown: [RedScreenWindow]) -> Date? {
        if returns.keys.contains(where: { waiting[$0] == nil }) { return now.addingTimeInterval(1) }
        let soon = now.addingTimeInterval(30)
        let fast = shown.contains { window in
            guard let run = window.ramp else { return false }
            if let full = window.fullIntensity, run.red(full: full, at: soon) - window.intensity > 0.01 { return true }
            guard let full = window.fullBrightness, let light = window.brightness, let base = ranges.evenings?[window.rangeID]?.light else { return false }
            return light - (run.light(base: base, full: full, at: soon) ?? light) > 0.01
        }
        return fast ? now.addingTimeInterval(20) : nil
    }

    private func eventText(now: Date, paused: Bool, manual: Bool) -> String {
        if let strong = protectedWindow { return "Plage protégée jusqu’à \(Self.clockText(strong.end))" }
        if paused, let end = preferences.pauseUntil { return "En pause jusqu’à \(Self.clockText(end))" }
        if let window = windows.max(by: { $0.end < $1.end }) { return "Plage en cours jusqu’à \(Self.clockText(window.end))" }
        if manual { return "Activé manuellement, sans horaire de fin" }
        let next = BlockingSchedule.windows(of: ranges.enabledProgram, at: now, calendar: calendar, endPolicy: .last)
            .filter { $0.start > now }.map(\.start).min()
        if let next { return "Prochaine plage \(Self.when(next))" }
        return "Aucune plage prévue"
    }

    /// « Verrouillé jusqu’à 07:00 (encore 2 h 05). »
    nonisolated static func lockedText(until end: Date, now: Date) -> String {
        "Verrouillé jusqu’à \(GoalongUIFormat.time(end)) (encore \(remainingText(end.timeIntervalSince(now))))."
    }
    nonisolated static func remainingText(_ seconds: TimeInterval) -> String {
        let minutes = max(1, Int((seconds / 60).rounded(.up)))
        return minutes < 60 ? "\(minutes) min" : String(format: "%d h %02d", minutes / 60, minutes % 60)
    }
    static func clockText(_ date: Date) -> String { GoalongUIFormat.time(date) }
    private static func when(_ date: Date) -> String { whenText(date, now: GoalongToday.now) }
    /// The weekday alone is clear for the next six days. A week away it is today's weekday again: add the date.
    nonisolated static func whenText(_ date: Date, now: Date) -> String {
        let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: now),
                                                   to: Calendar.current.startOfDay(for: date)).day ?? 0
        let f = DateFormatter(); f.locale = Locale(identifier: "fr_FR")
        f.dateFormat = days >= 7 ? "EEEE d MMMM" : "EEEE"; return "\(f.string(from: date)) à \(GoalongUIFormat.time(date))"
    }
    private func saveSoon() {
        saveTask?.cancel()
        let task = DispatchWorkItem { [weak self] in self?.saveNow() }; saveTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: task)
    }
    func saveNow() {
        saveTask?.cancel(); saveTask = nil
        do { try store.save(preferences) } catch { errorMessage = tu("Réglages non enregistrés. Vérifiez l’espace et l’accès au dossier Braise.") }
        saveRangesNow()
    }
    private func saveRangesNow() {
        do { if try !store.saveRanges(ranges) { errorMessage = ProtectedFloor.staleText } }
        catch is ProtectedFloorUnavailable { errorMessage = ProtectedFloor.unsavedText }
        catch { errorMessage = tu("Plages non enregistrées. Vérifiez l’espace et l’accès au dossier Braise.") }
    }
    func persistCommand() throws {
        saveNow(); if errorMessage != nil { throw GoalongFocusError.storageFailed }
    }
    func probe() -> [[String: Any]] { gamma.probe() }
    var status: [String: Any] {
        let gains = ChannelGains(intensity: appliedIntensity, brightness: preferences.brightness)
        let guardWindow = protectedWindow
        return ["schema": 1, "module": "braise", "enabled": true, "mode": preferences.mode.rawValue,
                "follows": ranges.follows, "ranges": ranges.program.ranges.count, "rangesActive": windows.count,
                "protectedLock": guardWindow?.lock.rawValue ?? "", "protectedUntil": guardWindow.map { ISO8601DateFormatter().string(from: $0.end) } ?? "",
                "appliedIntensity": appliedIntensity,
                "active": active, "paused": isPaused, "intensity": preferences.intensity,
                "brightness": preferences.brightness, "displayCount": displayCount, "nextEvent": nextEvent,
                "shortcutAvailable": shortcutAvailable, "error": errorMessage ?? "",
                "loginEnabled": loginEnabled, "loginApprovalRequired": loginApprovalRequired,
                "brightnessLock": ranges.brightnessLock?.level ?? -1, "brightnessTarget": brightnessTarget ?? -1,
                "brightnessLockProtectedUntil": brightnessProtection.map { ISO8601DateFormatter().string(from: $0.end) } ?? "",
                "brightnessControllableDisplays": brightnessDisplays.filter(\.controllable).count,
                "softwareGains": ["red": active ? gains.red : 1, "green": active ? gains.green : 1, "blue": active ? gains.blue : 1]]
    }
    func shutdown() {
        guard running else { return }
        running = false; boundaryTimer?.invalidate(); boundaryTimer = nil
        maintenanceTimer?.invalidate(); maintenanceTimer = nil
        for (center, token) in observers { center.removeObserver(token) }; observers = []
        dropPreview()
        if let before = previewBrightnessBefore {
            let ceiling = brightnessIsLimit(ranges, shown: windows)
            for (id, level) in before {
                _ = brightnessDriver.setBrightness(brightnessTarget.map { ceiling ? min($0, level) : $0 } ?? level, of: id)
            }
            previewBrightnessBefore = nil; store.savePreviewBrightness(nil)
        }
        enforcer.stop(); saveNow(); gamma.restore(); active = false; gamma.onError = nil; gamma.onDisplays = nil; stateChanged = nil
    }
}
#endif
