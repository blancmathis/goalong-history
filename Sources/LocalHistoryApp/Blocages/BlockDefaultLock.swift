#if os(macOS)
import AppleScreenTime
import SwiftUI

/// « Comment arrêter une nouvelle règle »: the stop level a new rule starts with, chosen once in Réglages (T-deblocage D2). It is
/// copied into the draft of a new rule only: no rule already written ever changes.
enum BlockDefaultLock {
    static let key = "goalong.blocking.defaultLock"
    /// Asked once: a new rule and the line of Réglages read the same store.
    static let store = GoalongDefaults.standard
    /// « Verrouillé » is always a choice made for one rule.
    static let choices = BlockLock.ordered.filter { $0 != .locked }

    static func read(_ raw: String?) -> BlockLock { raw.flatMap(BlockLock.init(rawValue:)).flatMap { choices.contains($0) ? $0 : nil } ?? .free }
    static func current(_ defaults: UserDefaults = store) -> BlockLock { read(defaults.string(forKey: key)) }
}

/// The line of « Blocage et surveillance ».
struct BlockDefaultLockRow: View {
    static let title = "Comment arrêter une nouvelle règle"
    static let detail = "Le choix proposé quand tu crées une règle. Les règles déjà là ne changent pas."

    let hasPassword: Bool
    var first = false
    @AppStorage(BlockDefaultLock.key, store: BlockDefaultLock.store) private var stored = BlockLock.free.rawValue

    var body: some View {
        SettingsFoldRow(title: Self.title, detail: Self.detail, first: first) {
            BlocageMenu(title: BlocageWords.level(BlockDefaultLock.read(stored)), label: Self.title) {
                ForEach(BlockDefaultLock.choices, id: \.self) { lock in
                    Toggle(BlocageWords.level(lock), isOn: Binding(get: { BlockDefaultLock.read(stored) == lock }, set: { _ in stored = lock.rawValue }))
                        .disabled(lock == .password && !hasPassword)
                }
            }
            .accessibilityIdentifier("settings-work-default-lock")
        }
    }
}
#endif
