#if os(macOS)
import AppleScreenTime
import BraiseCore
import Foundation

enum MenuBarLampKind: String { case screen, keys, red }

/// One lamp of the room « Lumière »: how full it is, and what its line says.
struct MenuBarLamp: Equatable {
    /// 1 = no limit.
    var level: Double = 1
    var shown = "Sans limite"
    /// False: a rule or a protection holds it, or this Mac has nothing to set.
    var enabled = true
    var limited = false
}
struct MenuBarLamps: Equatable {
    var screen = MenuBarLamp()
    var keys = MenuBarLamp()
}

/// The screen and keyboard limits of the page « Écran », for the panel. The red light has its own (RedScreenControlling).
@MainActor protocol MenuBarLightControlling: AnyObject {
    var lamps: MenuBarLamps { get }
    /// 0…1 of the lamp; 1 removes the limit.
    func setScreen(_ level: Double)
    func setKeys(_ level: Double)
}

/// The same objects and the same calls as the page « Écran ». Reading starts no engine. A protected level never moves
/// from here: its stop is asked in the page.
@MainActor final class MenuBarLight: MenuBarLightControlling {
    typealias Keyboard = KeyboardBacklightLimit
    private let braise: @MainActor () -> BraiseController?
    private let prepare: @MainActor () -> BraiseController?
    private let defaults: UserDefaults
    private let keyboardAvailable: @MainActor () -> Bool?

    init(braise: @escaping @MainActor () -> BraiseController? = { BraiseRuntime.shared.controller },
         prepare: @escaping @MainActor () -> BraiseController? = { BraiseRuntime.shared.prepareScreen() },
         defaults: UserDefaults = GoalongDefaults.standard,
         keyboardAvailable: @escaping @MainActor () -> Bool? = { KeyboardBacklightLimiter.running?.isAvailable }) {
        self.braise = braise; self.prepare = prepare; self.defaults = defaults; self.keyboardAvailable = keyboardAvailable
    }

    static let top = 0.995

    var lamps: MenuBarLamps { MenuBarLamps(screen: screen, keys: keys) }

    private var screen: MenuBarLamp {
        let controller = braise(), row = ScreenPageContent.BrightnessRow(controller, stored: 1)
        guard row.on else {
            return row.unavailable == nil ? MenuBarLamp() : MenuBarLamp(shown: "Indisponible", enabled: false)
        }
        var lamp = MenuBarLamp(level: row.level, shown: ScreenRuleAction.brightness.percent(row.level), limited: true)
        if let held = controller?.brightnessProtection {
            lamp.enabled = false; lamp.shown = "Jusqu’à \(BlocageWords.end(held.end))"
        } else if row.window?.isProtected == true {
            lamp.enabled = false; lamp.shown = row.window.map { "Jusqu’à \(GoalongUIFormat.time($0.end))" } ?? lamp.shown
        } else if row.lock == nil {
            lamp.enabled = false; lamp.shown = "Suit sa règle"
        }
        return lamp
    }

    private var keys: MenuBarLamp {
        if keyboardAvailable() == false { return MenuBarLamp(shown: "Indisponible", enabled: false) }
        let limit = Keyboard(defaults: defaults), level = limit.maximum / Keyboard.range.upperBound
        if limit.scheduled { return MenuBarLamp(level: limit.enabled ? level : 1, shown: "Suit sa règle", enabled: false, limited: limit.enabled) }
        guard limit.enabled else { return MenuBarLamp() }
        return MenuBarLamp(level: level, shown: limit.maximum <= 0 ? "Éteint" : ScreenRuleAction.keyboard.percent(limit.maximum), limited: true)
    }

    func setScreen(_ level: Double) {
        guard screen.enabled else { return }
        if level >= Self.top {
            guard let controller = braise(), let lock = controller.brightnessLock else { return }
            defaults.set(lock.level, forKey: ScreenPageContent.brightnessLevelKey)
            _ = try? controller.setBrightnessLock(nil)
            return
        }
        guard let controller = prepare() else { return }
        let wanted = BrightnessLockRules.clamp(level)
        if controller.brightnessLock != nil { controller.slideBrightnessLock(wanted) }
        else { _ = try? controller.setBrightnessLock(BrightnessLockState(level: wanted)) }
        if let kept = controller.brightnessLock?.level { defaults.set(kept, forKey: ScreenPageContent.brightnessLevelKey) }
    }

    func setKeys(_ level: Double) {
        guard keys.enabled else { return }
        guard level < Self.top else { defaults.set(false, forKey: Keyboard.enabledKey); return }
        let maximum = (level * Keyboard.range.upperBound / Keyboard.step).rounded() * Keyboard.step
        defaults.set(Keyboard.clampedMaximum(maximum), forKey: Keyboard.maximumKey)
        defaults.set(true, forKey: Keyboard.enabledKey)
    }
}
#endif
