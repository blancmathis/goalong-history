#if os(macOS)
import Foundation
@testable import LocalHistoryApp
@testable import LocalHistoryCore

/// T-portage C2b: Journal › Tendances, one entry per state of the page.
extension GalleryCatalog {
    typealias JournalEntry = (_ id: String, _ widths: [Int], _ themes: [GalleryTheme], _ fixture: GalleryFixtureHome.Kind, _ hook: JournalTrendsPage.Gallery?,
                              _ paused: Bool, _ manuallyPaused: Bool, _ note: String?, _ prepare: (@MainActor () throws -> Void)?) -> [GalleryEntry]

    static func trendEntries(journal: JournalEntry) -> [GalleryEntry] {
        func trends(_ id: String, widths: [Int] = [1_240], themes: [GalleryTheme] = GalleryTheme.standard, fixture: GalleryFixtureHome.Kind = .classified,
                    choice: JournalTrendsPage.Choice = .init(), weeksAgo: Int? = nil, loading: Bool = false, failed: Bool = false, detail: Bool = false, paused: Bool = false,
                    manuallyPaused: Bool = false, note: String? = nil,
                    prepare: (@MainActor () throws -> Void)? = { try GalleryTrendsFixtures.writeWeeks() }) -> [GalleryEntry] {
            journal(id, widths, themes, fixture, .init(choice: choice, weeksAgo: weeksAgo, loading: loading, failed: failed, detail: detail), paused, manuallyPaused, note, prepare)
        }
        func work(_ grouping: GoalongTrends.Grouping = .task, _ metric: GoalongTrendMetric = .work, _ range: JournalTrendsRange = .twelve) -> JournalTrendsPage.Choice {
            .init(topic: .work, range: range, metric: metric, grouping: grouping)
        }
        return Array([
            trends("journal/tendances", widths: [900, 1_240, 1_720], note: "Douze semaines, dont une sans rien."),
            trends("journal/tendances-contraste", themes: [.lightContrast, .darkContrast], choice: work()),
            trends("journal/tendances-4-semaines", choice: .init(range: .four)),
            trends("journal/tendances-travail", widths: [900, 1_240, 1_720], choice: work()),
            trends("journal/tendances-travail-semaine", widths: [900, 1_240], choice: work(.application), weeksAgo: 3),
            trends("journal/tendances-travail-semaine-vide", choice: work(), weeksAgo: 5),
            trends("journal/tendances-seance-sites", choice: work(.website, .longest)),
            trends("journal/tendances-hors-travail-jours", choice: work(.day, .other, .four)),
            trends("journal/tendances-a-classer", fixture: .realistic, note: "Rien n’est encore classé.", prepare: nil),
            trends("journal/tendances-debut", choice: work(), note: "Quatre semaines de mesure sur douze.", prepare: nil),
            trends("journal/tendances-premiere-semaine", fixture: .recordingOn, prepare: nil),
            trends("journal/tendances-chargement", loading: true, prepare: nil),
            trends("journal/tendances-erreur", fixture: .recordingOn, failed: true, prepare: nil),
            trends("journal/tendances-illisible", prepare: { try GalleryTrendsFixtures.writeWeeks(); try GalleryHomeFixtures.damageDay(offset: 1) }),
            trends("journal/tendances-en-pause", manuallyPaused: true),
            trends("journal/tendances-detail", detail: true, note: "L’ancienne page « Activité », en attendant que chaque détail ait sa place.", prepare: nil),
            trends("journal/tendances-suspendu", paused: true, prepare: nil),
        ].joined())
    }
}

/// Twelve weeks whose length changes from one to the next, one of them without any record.
@MainActor enum GalleryTrendsFixtures {
    /// Minutes kept of each block, oldest week first.
    private static let lengths = [95, 120, 110, 140, 150, 135, 0, 160, 175, 150, 185, 215]
    static func writeWeeks() throws {
        let starts = GoalongTrends.weekStarts(count: lengths.count, now: GalleryClock.now, calendar: GalleryClock.calendar)
        for (start, length) in zip(starts, lengths) {
            for day in GoalongTrends.days(from: start, now: GalleryClock.now, calendar: GalleryClock.calendar) where day < GalleryClock.today {
                let offset = GalleryClock.calendar.dateComponents([.day], from: day, to: GalleryClock.today).day ?? 0
                let blocks = GalleryFixtureHome.blocks(day, offset: offset).map { ($0.0, min($0.1, $0.0 + length)) }.filter { $0.0 < $0.1 }
                let events = GalleryFixtureHome.workDay(day, offset: offset).filter { event in
                    let minute = Int(event.timestamp.timeIntervalSince(day) / 60)
                    return blocks.contains { $0.0 <= minute && minute < $0.1 }
                }
                if events.isEmpty {
                    let parts = GalleryClock.calendar.dateComponents([.year, .month, .day], from: day)
                    try? FileManager.default.removeItem(at: AppPaths.eventsDirectory
                        .appendingPathComponent(String(format: "%04d-%02d-%02d.jsonl", parts.year!, parts.month!, parts.day!)))
                } else { try GalleryFixtureHome.write(events, day: day) }
            }
        }
    }
}
#endif
