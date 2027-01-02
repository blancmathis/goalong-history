#if os(macOS)
import AppKit
import Combine
import SwiftUI

/// What was being written in the fields of the goals, in a file of its own beside theirs.
struct GoalDraftBook: PageBook {
    static let current = 1
    var version = 1
    var texts: [String: String] = [:]
    var isValid: Bool { texts.count <= 5_000 && texts.values.allSatisfy { !$0.isEmpty } }
}

/// A text begun stays until it is added or saved: another page, another day, Goalong closed.
@MainActor final class GoalDrafts: ObservableObject {
    enum Place: Equatable {
        case new(under: UUID?), action(UUID), doneWhen(UUID), why(UUID)
        var key: String {
            switch self {
            case .new(let parent): return "new" + (parent.map { "-" + $0.uuidString } ?? "")
            case .action(let id): return "action-" + id.uuidString
            case .doneWhen(let id): return "when-" + id.uuidString
            case .why(let id): return "why-" + id.uuidString
            }
        }
    }

    @Published private(set) var texts: [String: String] = [:]
    private let store: PageFileStore<GoalDraftBook>
    /// Written by a later version, or unreadable: the file is left alone, the texts last as long as Goalong is open.
    private var isReadOnly = false
    private var isChanged = false
    private var waiting: Task<Void, Never>?
    private var leaving: AnyCancellable?

    init(store: PageFileStore<GoalDraftBook>) {
        self.store = store
        do { texts = try store.load().book.texts } catch { isReadOnly = true }
        let center = NotificationCenter.default
        leaving = center.publisher(for: NSApplication.willTerminateNotification).merge(with: center.publisher(for: NSApplication.willResignActiveNotification))
            .sink { [weak self] _ in self?.flush() }
    }

    func text(_ place: Place) -> String { texts[place.key] ?? "" }
    func set(_ text: String, for place: Place) {
        let next = text.isEmpty ? nil : text
        guard texts[place.key] != next else { return }
        texts[place.key] = next
        isChanged = true
        waiting?.cancel()
        // Not at each letter: a short rest first.
        waiting = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            if !Task.isCancelled { self?.flush() }
        }
    }
    func flush() {
        waiting?.cancel(); waiting = nil
        guard isChanged, !isReadOnly else { return }
        var book = GoalDraftBook()
        book.texts = texts
        do { try store.save(book); isChanged = false } catch {}
    }
}
#endif
