#if os(macOS)
import Foundation

/// T-portage C4: what « Sources » opens in the pages of the other lots. A link left at nil has no button on the page.
struct SourcesLinks {
    /// « Objectifs »: the goals a source counts for. Nil: no tag, no bar and no « Utilisé par ».
    var openGoal: ((UUID) -> Void)?
    /// « Entraînement »: imports the file of Strava. Nil: Strava stays in « Prochainement ».
    var importStrava: (() -> Void)?
}
#endif
