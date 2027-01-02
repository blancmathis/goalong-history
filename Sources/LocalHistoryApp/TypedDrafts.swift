#if os(macOS)
import ObjectiveC
import SwiftUI

/// R10a: what is typed and not saved yet, outside a sheet. One rule for every pop-up and every page that is freed once left: the
/// text is kept while Goalong is open, and found again at the next opening. Never on disk. A search is not kept.
@MainActor final class TypedDrafts {
    /// For a place whose model is made again at each opening. Elsewhere `of(_:)`: the texts live as long as the model.
    static let shared = TypedDrafts()
    private struct Entry { let start: Any, value: Any }
    private var entries: [String: Entry] = [:]
    private static var link: UInt8 = 0

    static func of(_ owner: AnyObject) -> TypedDrafts {
        if let kept = objc_getAssociatedObject(owner, &link) as? TypedDrafts { return kept }
        let new = TypedDrafts()
        objc_setAssociatedObject(owner, &link, new, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return new
    }

    /// Nil when nothing was begun, or when what is saved changed since: a text begun never covers something newer.
    func value<V: Equatable>(_ key: String, from start: V) -> V? {
        guard let entry = entries[key], let first = entry.start as? V, first == start else { return nil }
        return entry.value as? V
    }
    func keep<V: Equatable>(_ value: V, from start: V, as key: String) {
        entries[key] = value == start ? nil : Entry(start: start, value: value)
    }
    func forget(_ key: String) { entries[key] = nil }
}

private struct KeepsTyping<V: Equatable>: ViewModifier {
    @Binding var value: V
    let key: String
    let drafts: TypedDrafts
    let start: V
    let isOpen: (V) -> Bool
    func body(content: Content) -> some View {
        content
            .onAppearWhenShown { if value == start, let begun = drafts.value(key, from: start) { value = begun } }
            .onChange(of: value) { next in if isOpen(next) { drafts.keep(next, from: start, as: key) } else { drafts.forget(key) } }
    }
}

/// A field inside a sheet says it holds something not saved: the sheet then asks before it closes.
struct GoalongUnsavedField: PreferenceKey {
    static var defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

extension View {
    /// Keeps what is typed in `value`, and gives it back at the next opening. `start`: what is there when nothing is typed.
    /// `while`: false once it is saved or over.
    func keepsTyping<V: Equatable>(_ value: Binding<V>, as key: String, in drafts: TypedDrafts, from start: V,
                                   while isOpen: @escaping (V) -> Bool = { _ in true }) -> some View {
        modifier(KeepsTyping(value: value, key: key, drafts: drafts, start: start, isOpen: isOpen))
    }
    /// For a field deep in a sheet (`goalongDismissOnOutsideClick` reads it).
    func goalongUnsaved(_ unsaved: Bool) -> some View {
        transformPreference(GoalongUnsavedField.self) { $0 = $0 || unsaved }
    }
}
#endif
