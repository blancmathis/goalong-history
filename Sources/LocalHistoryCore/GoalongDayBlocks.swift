import Foundation

/// One day read as a short list of rows: what was done, one row per stretch of the same thing, and
/// the long holes between them. Pure presentation of the measured segments: no interval is created,
/// moved or lengthened, and the rows' active seconds always add up to the day's active time.
public struct GoalongDayBlocks: Equatable, Sendable {
    public struct Limits: Equatable, Sendable {
        /// A detour up to this long stays inside its block; a longer one ends it.
        public var interruption: TimeInterval = 300
        /// A hole of this length or more gets its own row.
        public var gapRow: TimeInterval = 900
        /// Consecutive blocks shorter than this are one « Divers » row; a private stretch must be longer to be shown.
        public var short: TimeInterval = 120
        /// A hole longer than this closes the block.
        public var closingGap: TimeInterval = GoalongLocalAnalytics.maximumGap
        public init() {}
    }

    /// One window shown for a while.
    public struct Visit: Equatable, Sendable, Identifiable {
        public let start: Date
        public var end: Date
        /// Active seconds only (a short hole inside the visit is not counted).
        public var seconds: TimeInterval
        public let kind: GoalongLocalAnalytics.Kind
        public let application: String?
        public let bundleIdentifier: String?
        public let host: String?
        public let contextKey: String?
        public let task: String?
        public var id: Date { start }
        /// The application or the site it was in.
        public var place: String { (bundleIdentifier ?? application ?? "") + "|" + (host ?? "") }
    }

    /// Time spent in one application or site, inside a block.
    public struct Place: Equatable, Sendable, Identifiable {
        public let id: String
        public let application: String?
        public let bundleIdentifier: String?
        public let host: String?
        public var seconds: TimeInterval
        /// How many separate times it came up.
        public var count: Int
        public var kind: GoalongLocalAnalytics.Kind
    }

    public struct Block: Equatable, Sendable, Identifiable {
        public let start: Date
        public let end: Date
        /// Active seconds, interruptions included.
        public let seconds: TimeInterval
        public let kind: GoalongLocalAnalytics.Kind
        /// The work this block served, when it is named.
        public let task: String?
        /// Short things in a row: no single name fits.
        public let isMixed: Bool
        /// The block's own applications and sites, longest first.
        public let places: [Place]
        /// Detours too short to end the block, longest first.
        public let interruptions: [Place]
        /// Every window of the block in order, detours included.
        public let visits: [Visit]
        public var id: Date { start }
        /// The window title that lasted the longest in the block's own time.
        public let mainContextKey: String?

        /// This block with only some of its windows (a search): its hours, its time and its places are theirs. Nil without any.
        public func keeping(_ isKept: (Visit) -> Bool) -> Block? {
            let kept = visits.filter(isKept)
            guard let first = kept.first, let last = kept.last else { return nil }
            guard kept.count < visits.count else { return self }
            let task = Set(kept.map(\.task)).count == 1 ? first.task : nil
            let places = GoalongDayBlocks.places(kept)
            var contexts: [String: TimeInterval] = [:]
            for visit in kept { if let key = visit.contextKey { contexts[key, default: 0] += visit.seconds } }
            return Block(start: first.start, end: last.end, seconds: kept.reduce(0) { $0 + $1.seconds },
                         kind: GoalongDayBlocks.majority(kept.map { ($0.kind, $0.seconds) }), task: task,
                         isMixed: task == nil && places.count > 1, places: places, interruptions: [], visits: kept,
                         mainContextKey: GoalongDayBlocks.longest(contexts))
        }
    }

    public enum GapKind: String, Equatable, Sendable { case away, paused, off, hidden }
    public struct Gap: Equatable, Sendable, Identifiable {
        public let start: Date
        public let end: Date
        public let kind: GapKind
        public var id: Date { start }
        public var seconds: TimeInterval { max(0, end.timeIntervalSince(start)) }
    }

    public enum Row: Equatable, Sendable, Identifiable {
        case block(Block)
        case gap(Gap)
        public var start: Date { switch self { case let .block(value): value.start; case let .gap(value): value.start } }
        public var end: Date { switch self { case let .block(value): value.end; case let .gap(value): value.end } }
        public var id: Date { start }
        public var block: Block? { if case let .block(value) = self { value } else { nil } }
    }

    public let rows: [Row]
    /// The recording was stopped or paused after the last activity, up to the end of the day read.
    public let trailing: Gap?

    public var blocks: [Block] { rows.compactMap(\.block) }
    public var activeSeconds: TimeInterval { blocks.reduce(0) { $0 + $1.seconds } }
    public var firstActivity: Date? { blocks.first?.start }
    public var lastActivity: Date? { blocks.last?.end }

    /// `day` already carries the member's verdicts (`Day.applying`).
    public init(_ day: GoalongLocalAnalytics.Day, limits: Limits = Limits()) {
        self.init(segments: day.segments, limits: limits)
    }

    public init(segments all: [GoalongLocalAnalytics.Segment], limits: Limits = Limits()) {
        let segments = all.filter { $0.end > $0.start }
        guard let first = segments.firstIndex(where: \.kind.isActive),
              let last = segments.lastIndex(where: \.kind.isActive) else {
            rows = []
            trailing = Self.trailing(segments[...])
            return
        }
        var rows: [Row] = []
        var pending: [Block] = []
        var run: [GoalongLocalAnalytics.Segment] = []
        func flush() {
            guard !pending.isEmpty else { return }
            rows.append(.block(pending.count == 1 ? pending[0] : Self.mixed(pending)))
            pending = []
        }
        func close() {
            for block in Self.blocks(run, limits) {
                if block.end.timeIntervalSince(block.start) < limits.short { pending.append(block) }
                else { flush(); rows.append(.block(block)) }
            }
            run = []
        }
        var index = first
        while index <= last {
            if segments[index].kind.isActive {
                // Two readings that do not touch are a hole too.
                if let previous = run.last, segments[index].start.timeIntervalSince(previous.end) > limits.closingGap { close() }
                run.append(segments[index]); index += 1
                continue
            }
            var next = index
            while !segments[next].kind.isActive { next += 1 }
            let hole = segments[index..<next]
            if segments[next].start.timeIntervalSince(segments[index].start) > limits.closingGap {
                close()
                let gaps = Self.gaps(hole, limits)
                if !gaps.isEmpty { flush(); rows += gaps.map(Row.gap) }
            }
            index = next
        }
        close(); flush()
        self.rows = rows
        trailing = Self.trailing(segments[(last + 1)...])
    }

    // MARK: Blocks

    private static func blocks(_ run: [GoalongLocalAnalytics.Segment], _ limits: Limits) -> [Block] {
        var result: [Block] = []
        var index = 0
        while index < run.count {
            let key = run[index].focusKey
            var last = index
            var scan = index + 1
            while scan < run.count, run[scan].start.timeIntervalSince(run[last].end) <= limits.interruption {
                if run[scan].focusKey == key { last = scan }
                scan += 1
            }
            result.append(block(Array(run[index...last])))
            index = last + 1
        }
        return result
    }

    private static func block(_ segments: [GoalongLocalAnalytics.Segment]) -> Block {
        var byKey: [String: TimeInterval] = [:]
        for segment in segments { byKey[segment.focusKey ?? "", default: 0] += segment.seconds }
        let key = longest(byKey) ?? ""
        let own = segments.filter { ($0.focusKey ?? "") == key }
        return make(segments, own: own, detours: segments.filter { ($0.focusKey ?? "") != key },
                    task: own.first.flatMap { $0.kind == .work ? $0.task : nil }, mixed: false)
    }

    private static func mixed(_ blocks: [Block]) -> Block {
        let visits = blocks.flatMap(\.visits)
        return Block(start: blocks[0].start, end: blocks[blocks.count - 1].end, seconds: blocks.reduce(0) { $0 + $1.seconds },
                     kind: majority(visits.map { ($0.kind, $0.seconds) }), task: nil, isMixed: true,
                     places: places(visits), interruptions: [], visits: visits, mainContextKey: nil)
    }

    private static func make(_ all: [GoalongLocalAnalytics.Segment], own: [GoalongLocalAnalytics.Segment],
                             detours: [GoalongLocalAnalytics.Segment], task: String?, mixed: Bool) -> Block {
        var contexts: [String: TimeInterval] = [:]
        for segment in own { if let key = segment.contextKey { contexts[key, default: 0] += segment.seconds } }
        return Block(start: all[0].start, end: all[all.count - 1].end, seconds: all.reduce(0) { $0 + $1.seconds },
                     kind: majority(own.map { ($0.kind, $0.seconds) }), task: task, isMixed: mixed,
                     places: places(visits(own)), interruptions: places(visits(detours)), visits: visits(all),
                     mainContextKey: longest(contexts))
    }

    private static func visits(_ segments: [GoalongLocalAnalytics.Segment]) -> [Visit] {
        var result: [Visit] = []
        for segment in segments {
            if let last = result.last, last.kind == segment.kind, last.application == segment.application,
               last.bundleIdentifier == segment.bundleIdentifier, last.host == segment.host,
               last.contextKey == segment.contextKey, last.task == segment.task,
               segment.start.timeIntervalSince(last.end) <= GoalongLocalAnalytics.maximumGap {
                result[result.count - 1].end = segment.end
                result[result.count - 1].seconds += segment.seconds
            } else {
                result.append(Visit(start: segment.start, end: segment.end, seconds: segment.seconds, kind: segment.kind,
                                    application: segment.application, bundleIdentifier: segment.bundleIdentifier,
                                    host: segment.host, contextKey: segment.contextKey, task: segment.task))
            }
        }
        return result
    }

    private static func places(_ visits: [Visit]) -> [Place] {
        var order: [String] = [], found: [String: Place] = [:], kinds: [String: [(GoalongLocalAnalytics.Kind, TimeInterval)]] = [:]
        var previous: Visit?
        for visit in visits {
            kinds[visit.place, default: []].append((visit.kind, visit.seconds))
            // Two titles of one application side by side are one time in it.
            let follows = previous.map { $0.place == visit.place
                && visit.start.timeIntervalSince($0.end) <= GoalongLocalAnalytics.maximumGap } ?? false
            if found[visit.place] == nil {
                order.append(visit.place)
                found[visit.place] = Place(id: visit.place, application: visit.application, bundleIdentifier: visit.bundleIdentifier,
                                           host: visit.host, seconds: 0, count: 0, kind: visit.kind)
            }
            found[visit.place]?.seconds += visit.seconds
            if !follows { found[visit.place]?.count += 1 }
            previous = visit
        }
        return order.compactMap { id in
            var place = found[id]
            place?.kind = majority(kinds[id] ?? [])
            return place
        }
        .enumerated().sorted { ($1.element.seconds, $0.offset) < ($0.element.seconds, $1.offset) }.map(\.element)
    }

    /// The kind that lasted the longest; on a tie, work, then other.
    private static func majority(_ values: [(GoalongLocalAnalytics.Kind, TimeInterval)]) -> GoalongLocalAnalytics.Kind {
        var totals: [GoalongLocalAnalytics.Kind: TimeInterval] = [:]
        for (kind, seconds) in values { totals[kind, default: 0] += seconds }
        let order: [GoalongLocalAnalytics.Kind] = [.work, .other, .unclassified]
        let top = order.compactMap { totals[$0] }.max()
        return order.first { totals[$0] != nil && totals[$0] == top } ?? .unclassified
    }
    private static func longest(_ values: [String: TimeInterval]) -> String? {
        values.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key
    }

    // MARK: Holes

    private struct Piece { var start: Date, end: Date, kind: GapKind; var seconds: TimeInterval { end.timeIntervalSince(start) } }

    private static func pieces(_ hole: ArraySlice<GoalongLocalAnalytics.Segment>) -> [Piece] {
        joined(hole.map { Piece(start: $0.start, end: $0.end, kind: category($0)) })
    }
    private static func joined(_ pieces: [Piece]) -> [Piece] {
        var result: [Piece] = []
        for piece in pieces {
            if let last = result.last, last.kind == piece.kind { result[result.count - 1].end = piece.end } else { result.append(piece) }
        }
        return result
    }

    private static func gaps(_ hole: ArraySlice<GoalongLocalAnalytics.Segment>, _ limits: Limits) -> [Gap] {
        let all = pieces(hole)
        var result: [Gap] = [], plain: [Piece] = []
        func flush() {
            // A short piece goes with its longer neighbour: one hole does not become a string of rows.
            while plain.count > 1, let index = plain.indices.min(by: { plain[$0].seconds < plain[$1].seconds }),
                  plain[index].seconds < limits.gapRow {
                let before = index > 0 ? plain[index - 1].seconds : -1
                let after = index + 1 < plain.count ? plain[index + 1].seconds : -1
                plain[index].kind = plain[before >= after ? index - 1 : index + 1].kind
                plain = joined(plain)
            }
            result += plain.filter { $0.seconds >= limits.gapRow }.map { Gap(start: $0.start, end: $0.end, kind: $0.kind) }
            plain = []
        }
        for piece in all {
            if piece.kind == .hidden, piece.seconds > limits.short {
                flush(); result.append(Gap(start: piece.start, end: piece.end, kind: .hidden))
            } else {
                // Too short to be named: it is part of the time around it.
                plain.append(piece.kind == .hidden ? Piece(start: piece.start, end: piece.end, kind: .away) : piece)
                plain = joined(plain)
            }
        }
        flush()
        return result
    }

    private static func trailing(_ hole: ArraySlice<GoalongLocalAnalytics.Segment>) -> Gap? {
        guard let last = pieces(hole).last, last.kind == .paused || last.kind == .off else { return nil }
        return Gap(start: last.start, end: last.end, kind: last.kind)
    }

    private static func category(_ segment: GoalongLocalAnalytics.Segment) -> GapKind {
        switch segment.coverageReason {
        case .paused?: return .paused
        case .privateBrowsing?, .excludedApplication?, .excludedDomain?, .secureInput?: return .hidden
        case .recorderStopped?, .observationGap?, .accessibility?, .historyCleared?, .notRecorded?, .unreadable?,
             .purgedWithoutSummary?: return .off
        case .beforeFirstObservation?, .afterLastObservation?, .gap?, .sleep?, .locked?, .sessionUnavailable?,
             .noVisibleForeground?: return .away
        case nil: return segment.kind == .concealed ? .hidden : .away
        }
    }

    // MARK: Scale

    /// Where the band starts: 07:00, or the hour of the first activity when it is earlier.
    public static func scaleStart(day: Date, firstActivity: Date?, calendar: Calendar) -> Date {
        let morning = calendar.date(bySettingHour: 7, minute: 0, second: 0, of: day) ?? day
        guard let firstActivity, firstActivity < morning else { return morning }
        return max(calendar.startOfDay(for: day), calendar.dateInterval(of: .hour, for: firstActivity)?.start ?? firstActivity)
    }
}
