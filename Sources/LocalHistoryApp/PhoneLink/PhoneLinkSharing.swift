#if os(macOS)
import Foundation

/// T-mobile D1: what one linked phone may read beyond v1 (contract `.orchestrateur/T-mobile/contrat-v2.md` §7).
/// Each page and each action of the v2 names the right it needs.
enum PhoneLinkRight: String, CaseIterable {
    /// Plan, goals, habits, blocking rules, sessions: comes with « Autoriser l’app complète ».
    case app
    /// Time per app, site and task, and the blocks of the journal.
    case journal
    /// Answers of the morning and the evening, and the quick notes.
    case checkins
    /// Sleep, steps, imported workouts. Off at first.
    case health
}

/// The member's choice for one phone, kept on the Mac beside its token hash. Absent (every phone linked before the v2)
/// = nothing of the v2 leaves for it.
struct PhoneLinkSharing: Codable, Equatable {
    var allowedAt: Date
    var journal = true
    var checkins = true
    var health = false

    func allows(_ right: PhoneLinkRight) -> Bool {
        switch right {
        case .app: return true
        case .journal: return journal
        case .checkins: return checkins
        case .health: return health
        }
    }
}

extension PhoneLinkDevice {
    /// A browser keeps its token in `localStorage`: it stays on the v1, whatever the file says.
    var speaksV2: Bool { platform != "web" }
    func shares(_ right: PhoneLinkRight) -> Bool { speaksV2 && sharing?.allows(right) == true }
}
#endif
