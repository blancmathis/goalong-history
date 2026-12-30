#if os(macOS)
import AgentActivity
import Foundation
import LocalHistoryCore
import SwiftUI

/// A slot of the calendar in the last seven days.
struct SourceSlot: Equatable, Sendable { let title: String, start: Date, end: Date }

/// The time a source saw in seven days, and what of it counts for a goal. A source without a link has none: nothing is guessed.
struct SourceUse: Equatable, Sendable {
    var goals: [UUID: TimeInterval] = [:]
    var total: TimeInterval = 0

    mutating func add(_ other: SourceUse) {
        total += other.total
        goals.merge(other.goals) { $0 + $1 }
    }

    /// The hours planned. A slot serves the goal of its task (« Compte pour », in the Journal), or the goal whose name it has (« Prévoir », in Objectifs).
    static func calendar(_ slots: [SourceSlot], meetings: TimeInterval, time: GoalTimeRules, goals: GoalRules) -> SourceUse {
        let named = Dictionary(goals.book.goals.filter { $0.status == .active }.map { (GoalTimeLink.target(task: $0.title), $0.id) }, uniquingKeysWith: { first, _ in first })
        var use = SourceUse(total: meetings)
        for slot in slots where slot.end > slot.start {
            use.total += slot.end.timeIntervalSince(slot.start)
            let shares = time.shares(.init(task: slot.title), from: slot.start, to: slot.end)
            for share in shares { use.goals[share.goal, default: 0] += share.end.timeIntervalSince(share.start) }
            if shares.isEmpty, let goal = named[GoalTimeLink.target(task: slot.title)] { use.goals[goal, default: 0] += slot.end.timeIntervalSince(slot.start) }
        }
        return use
    }

    /// The time measured in the windows of these applications, after the answers of the Journal.
    static func applications(_ identifiers: Set<String>, _ day: GoalongLocalAnalytics.Day, time: GoalTimeRules) -> SourceUse {
        var use = SourceUse()
        for segment in day.segments where segment.kind.isActive {
            guard let identifier = segment.bundleIdentifier?.lowercased(), identifiers.contains(identifier) else { continue }
            use.total += segment.end.timeIntervalSince(segment.start)
            guard segment.kind == .work else { continue }
            for share in time.shares(.init(segment), from: segment.start, to: segment.end) {
                use.goals[share.goal, default: 0] += share.end.timeIntervalSince(share.start)
            }
        }
        return use
    }
    /// T3 Code runs Claude Code and Codex in its own windows, and does nothing else.
    private static let t3 = "com.t3tools.t3code"
    /// The applications of each tool. The others live in a terminal or an editor: their time cannot be told apart.
    static func identifiers(_ tools: [AgentProvider]) -> Set<String> {
        Set(tools.flatMap { tool -> [String] in
            switch tool {
            case .claudeCode: return ["com.anthropic.claudefordesktop", Self.t3]
            case .codex: return ["com.openai.codex", Self.t3]
            case .cursor: return ["com.todesktop.230313mzl4w4u92"]
            default: return []
            }
        })
    }
}

/// What a row says of it: the goal served the most, and the part of each side.
struct SourceServed: Equatable {
    let goal: UUID
    let name: String
    /// The other goals it serves.
    let more: Int
    /// From 0 to 1.
    let time: Double, health: Double

    /// Nil without a goal or without a time: no tag and no bar.
    init?(_ use: SourceUse, rules: GoalRules) {
        let known = use.goals.compactMap { id, seconds -> (goal: Goal, seconds: TimeInterval)? in
            guard seconds > 0, let goal = rules.book.goal(id), goal.status != .dropped else { return nil }
            return (goal, seconds)
        }
        let first = known.max { $0.seconds == $1.seconds ? $0.goal.id.uuidString > $1.goal.id.uuidString : $0.seconds < $1.seconds }
        guard use.total > 0, let first else { return nil }
        func part(_ side: GoalSide) -> Double {
            min(1, known.filter { rules.side($0.goal) == side }.reduce(0) { $0 + $1.seconds } / use.total)
        }
        goal = first.goal.id; name = first.goal.title; more = known.count - 1
        time = part(.time)
        health = min(1 - time, part(.health))
    }

    /// « 60 % pour « Lancer la v2 » et 1 autre objectif »
    var spoken: String {
        let others = more == 0 ? "" : " et \(FrenchCount.count(more, "autre objectif", "autres objectifs"))"
        return "\(GoalongUIFormat.percent((time + health) * 100)) pour « \(name) »\(others)"
    }
    /// What the bar measures.
    static func measure(_ kind: SourceKind) -> String {
        kind == .calendar ? "Sur les heures de tes réunions et de tes créneaux" : "Sur le temps passé dans les apps de ces outils"
    }
}

/// Green for the goals, blue for health, grey for the rest.
struct SourceBar: View {
    let served: SourceServed

    var body: some View {
        GeometryReader { area in
            ZStack(alignment: .leading) {
                Rectangle().fill(HomeTheme.rest)
                HStack(spacing: 0) {
                    Rectangle().fill(GoalSide.time.tone).frame(width: area.size.width * served.time)
                    Rectangle().fill(GoalSide.health.tone).frame(width: area.size.width * served.health)
                }
            }
        }
        .frame(height: 4).clipShape(RoundedRectangle(cornerRadius: 2, style: .continuous)).accessibilityHidden(true)
    }
}

/// The colours of the bars on screen, and no other.
struct SourceLegend: View {
    let served: [SourceServed]

    var body: some View {
        HStack(spacing: 12) {
            if served.contains(where: { $0.time > 0 }) { key("Pour un objectif", GoalSide.time.tone) }
            if served.contains(where: { $0.health > 0 }) { key(GoalSide.health.title, GoalSide.health.tone) }
            key("Autre", HomeTheme.rest)
        }
        .accessibilityHidden(true) // each row says its part
    }
    private func key(_ title: String, _ tone: Color) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 2, style: .continuous).fill(tone).frame(width: 8, height: 8)
            Text(title).homeText(12, HomeTheme.muted).fixedSize()
        }
    }
}
#endif
