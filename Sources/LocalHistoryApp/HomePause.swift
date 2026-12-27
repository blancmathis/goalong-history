#if os(macOS)
import Foundation
import SwiftUI

/// Since when nothing is measured, read from the end of the event journal: the pause has no date of its own elsewhere.
enum HomePause {
    /// What the recorder writes while it measures nothing: Goalong opened or closed, the Mac asleep or locked.
    private static let silent: Set<String> = ["recorderStarted", "recorderStopped", "recorderHealth", "permissionStatus", "diagnostic",
                                              "systemSleep", "systemWake", "sessionLocked", "sessionUnlocked", "agentArtifactCaptured"]
    static let maximumDays = 31
    static let tailBytes: UInt64 = 64 * 1_024
    private struct Line: Decodable { let kind: String; let timestamp: String }

    /// The pause that follows the last thing measured. Nil when the end of the journal does not say it surely.
    /// Off the main thread; only the last 64 KB of the last days are read.
    static func since(in directory: URL) -> Date? {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [])
            .filter { $0.range(of: #"^\d{4}-\d{2}-\d{2}\.jsonl$"#, options: .regularExpression) != nil }.sorted(by: >)
        var found: Date?
        for name in names.prefix(maximumDays) {
            guard let tail = tail(directory.appendingPathComponent(name)) else { return found }
            for text in tail.lines.reversed() {
                guard let line = try? JSONDecoder().decode(Line.self, from: Data(text)) else { return found }
                if line.kind == "recordingPaused" {
                    guard let date = date(line.timestamp) else { return found }
                    found = date
                } else if !silent.contains(line.kind) { return found }
            }
            if !tail.whole { return found }
        }
        return found
    }

    private static func tail(_ url: URL) -> (lines: [Data.SubSequence], whole: Bool)? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd() else { return nil }
        let start = size > tailBytes ? size - tailBytes : 0
        guard (try? handle.seek(toOffset: start)) != nil, let data = try? handle.readToEnd() ?? Data() else { return nil }
        var lines = data.split(separator: 0x0A)
        // The first piece of a cut file is the end of a line.
        if start > 0, !lines.isEmpty { lines.removeFirst() }
        return (lines, start == 0)
    }
    private static func date(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: text)
    }

    /// « Rien n’est enregistré depuis le 13 décembre. », then « Reprise à 15:32. » when the pause has an end.
    static func sentence(since date: Date?, until end: Date? = nil, now: Date, calendar: Calendar = .current) -> String {
        let back = end.map { end -> String in
            let moment = RecordingPauseWindow.moment(end, now: now, calendar: calendar)
            return calendar.isDate(end, inSameDayAs: now) ? " Reprise à \(moment)." : " Reprise \(moment)."
        } ?? ""
        return since(date, now, calendar) + back
    }
    private static func since(_ date: Date?, _ now: Date, _ calendar: Calendar) -> String {
        guard let date, date <= now else { return "Rien n’est enregistré pour l’instant." }
        let when: String
        if calendar.isDate(date, inSameDayAs: now) { when = time(date, calendar) }
        else if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            when = "hier, " + time(date, calendar)
        } else {
            let day = calendar.component(.day, from: date), sameYear = calendar.isDate(date, equalTo: now, toGranularity: .year)
            when = "le \(day == 1 ? "1er" : "\(day)") " + HomeDate.text(date, sameYear ? "MMMM" : "MMMM yyyy", calendar)
        }
        return "Rien n’est enregistré depuis \(when)."
    }
    private static func time(_ date: Date, _ calendar: Calendar) -> String {
        GoalongUIFormat.time(minuteOfDay: calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date))
    }
}

/// The recording is paused by hand: since when, until when if it has an end, and the one button.
struct HomePauseRow: View {
    /// Nil while the journal is being read.
    let text: String?
    let onResume: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            HomeIcon(path: HomeIcons.eyeOff, size: 20).foregroundStyle(HomeTheme.muted)
            VStack(alignment: .leading, spacing: 3) {
                Text("Enregistrement en pause").homeText(13, .semibold, HomeTheme.ink)
                Text(text ?? " ").homeText(13, HomeTheme.soft)
            }.lineLimit(1).accessibilityElement(children: .combine)
            Spacer(minLength: 12)
            Button("Reprendre", action: onResume).buttonStyle(HomeMainButtonStyle()).fixedSize()
                .help("Reprendre l’enregistrement").accessibilityIdentifier("home-resume")
        }
        .padding(.horizontal, 24).frame(height: 84).frame(maxWidth: .infinity).homeCard(shadow: true)
        .accessibilityElement(children: .contain).accessibilityIdentifier("home-paused")
    }
}
#endif
