#if os(macOS)
import SwiftUI

/// Where Tendances leads outside the Journal. A link that is nil has no button.
@MainActor enum JournalTrendsLinks {
    /// The page « Sources », to add one while the first week is measured.
    static var sources: ((DashboardViewModel) -> Void)? = { $0.selectSection(.sources) }
}
#endif
