#if os(macOS)
import AppKit
import SwiftUI
@testable import LocalHistoryApp

/// Off screen, no window: every label, title, value and identifier of the accessibility tree of a view.
@MainActor enum BlocageAX {
    static func read(_ root: some View, width: CGFloat) -> Set<String> {
        let view = NSHostingView(rootView: root.frame(width: width).environment(\.goalongReduceMotion, true).goalongControls())
        view.frame = NSRect(x: 0, y: 0, width: width, height: 1_200)
        return read(view)
    }

    /// The same view read again later: what it shows after a change.
    static func read(_ view: NSView) -> Set<String> {
        view.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        view.layoutSubtreeIfNeeded()
        let enhanced = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let previous = NSApplication.shared.accessibilityAttributeValue(enhanced)
        NSApplication.shared.accessibilitySetValue(true, forAttribute: enhanced)
        defer { NSApplication.shared.accessibilitySetValue(previous ?? false, forAttribute: enhanced) }
        var found = Set<String>(), pending: [Any] = [view], seen = Set<ObjectIdentifier>()
        while let value = pending.popLast(), seen.count < 20_000 {
            guard let object = value as? NSObject, seen.insert(ObjectIdentifier(object)).inserted else { continue }
            for name in ["accessibilityIdentifier", "accessibilityLabel", "accessibilityTitle", "accessibilityValue"] {
                if let text = get(object, name) as? String, !text.isEmpty { found.insert(text) }
            }
            pending.append(contentsOf: get(object, "accessibilityChildren") as? [Any] ?? [])
            if let child = object as? NSView { pending.append(contentsOf: child.subviews) }
        }
        return found
    }
    /// Read again until it shows what is expected, five seconds at most: a busy Mac draws the change late.
    static func read(_ view: NSView, until expected: (Set<String>) -> Bool) -> Set<String> {
        let end = Date().addingTimeInterval(5)
        var found = read(view)
        while !expected(found), Date() < end { found = read(view) }
        return found
    }
    /// Presses the control with this identifier, as an assistive tool does. False: it is not on the screen.
    static func press(_ id: String, in window: NSWindow) -> Bool {
        guard let view = window.contentView else { return false }
        let enhanced = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let previous = NSApplication.shared.accessibilityAttributeValue(enhanced)
        NSApplication.shared.accessibilitySetValue(true, forAttribute: enhanced)
        defer { NSApplication.shared.accessibilitySetValue(previous ?? false, forAttribute: enhanced) }
        var pending: [Any] = [view], seen = Set<ObjectIdentifier>()
        while let value = pending.popLast(), seen.count < 20_000 {
            guard let object = value as? NSObject, seen.insert(ObjectIdentifier(object)).inserted else { continue }
            if get(object, "accessibilityIdentifier") as? String == id, ViewSwitchAX.flag(object, "accessibilityPerformPress") == true { return true }
            pending.append(contentsOf: get(object, "accessibilityChildren") as? [Any] ?? [])
            if let child = object as? NSView { pending.append(contentsOf: child.subviews) }
        }
        return false
    }
    private static func get(_ object: NSObject, _ name: String) -> AnyObject? {
        let selector = NSSelectorFromString(name)
        return object.responds(to: selector) ? object.perform(selector)?.takeUnretainedValue() : nil
    }
}
#endif
