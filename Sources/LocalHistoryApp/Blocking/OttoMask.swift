#if os(macOS)
import QuartzCore
import SwiftUI

/// Otto as the mock-up draws him on a blocked screen (T-juice/pages/mask.js and moves.js): one line that bends into a
/// face, and once per block into a lock. Everything is a function of time: no timer, no state, nothing about the block
/// itself. Units: the box of the logo, 60 wide, the crossing at zero.
struct OttoFrame {
    typealias Point = SIMD2<Double>
    /// `2 × half + 1` points at an even speed: the right loop from the crossing and back, then the left one.
    var points: [Point]
    var line = 6.0
    /// The part of the line that is done, 0…1, from the crossing.
    var done: Double?
    var bursts: [Burst] = []
    struct Burst: Equatable { let from: Point; let to: Point; let width: Double }

    static let half = 170

    var path: Path {
        Path { path in path.addLines(points.dropLast().map { CGPoint(x: $0.x, y: $0.y) }); path.closeSubpath() }
    }

    /// The light inside the line. Its round ends stay inside the part that is done.
    func light(width: Double) -> Path? {
        guard let done, done > 0.002 else { return nil }
        if done >= 0.999 { return path }
        var length = [0.0]
        for index in 1..<points.count { length.append(length[index - 1] + OttoMask.distance(points[index], points[index - 1])) }
        // The place of `done` counts by loop, like the mock-up: a half is one loop.
        let end = done * Double(2 * Self.half), low = min(Int(end), points.count - 2)
        let total = length[low] + (length[low + 1] - length[low]) * (end - Double(low)), inset = min(width / 2, total / 2)
        func place(_ wanted: Double) -> Point {
            let index = max(0, min(points.count - 2, (length.firstIndex { $0 > wanted } ?? points.count - 1) - 1))
            let step = length[index + 1] - length[index]
            return OttoMask.mix(points[index], points[index + 1], step > 0 ? (wanted - length[index]) / step : 0)
        }
        let from = inset, to = max(inset + 0.01, total - inset)
        let inner = points.indices.filter { length[$0] > from && length[$0] < to }.map { points[$0] }
        return Path { path in path.addLines(([place(from)] + inner + [place(to)]).map { CGPoint(x: $0.x, y: $0.y) }) }
    }
}

enum OttoMask {
    typealias Point = OttoFrame.Point
    enum Mood: Equatable {
        /// « Non » : he shakes his head, then keeps a heavy brow.
        case stop
        /// The time of the day is used up: his lids fall.
        case tired
        /// He reads, and his line shows how much of the block is behind.
        case focus(done: Double)
        case idle

        /// The best still picture, for people who asked for less motion.
        var still: Double {
            switch self {
            case .stop: 2.2
            case .tired: 1.15
            case .focus: 2.9
            case .idle: 0
            }
        }
        /// After that he holds the pose: a screen can stay for hours, and nobody looks at it for hours.
        var rests: Double {
            switch self {
            case .stop: 5
            case .tired: 8.3
            case .focus: 10.75
            case .idle: 0
            }
        }
    }

    // MARK: The faces

    /// One loop: four nodes (centre, top, end, bottom), each with an angle and two handles, in the order of `Key`.
    private enum Key: Int, CaseIterable { case a1, h1, tx, ty, ta, tl, tr, ex, ey, ea, eu, ed, bx, by, ba, br, bl, a2, h2 }
    struct Face {
        let side: [Double]
        var middle = 0.0, drop = 0.0, weight = 5.0

        static let calm = Face(side: [62, 7.225, 16, -10.56, 0, 6, 6.5, 26, 0, 90, 6, 6, 16, 10.56, 0, 6.5, 6, 62, 7.225])
        static let stop = Face(side: [14, 8, 20, -8.8, -20, 7, 3.4, 26.3, -5, 90, 3, 8.5, 14.5, 11, 0, 7.5, 6, 54, 7], middle: 1, weight: 5.9)
        static let tired = Face(side: [30, 4, 9, -3.6, 11, 3.4, 7, 26, 4.6, 90, 3.2, 4, 16.5, 11.4, 0, 5.6, 6.5, 50, 7], middle: -1, drop: 1, weight: 4.8)
        static let shut = Face(side: [14, 6, 14, -3, 0, 5, 7, 26, 1.2, 90, 2.6, 2.8, 14, 5.4, 0, 7, 5, 24, 6])
        static let wide = Face(side: [68, 10, 15, -17, 0, 6.6, 6.6, 25, 0, 90, 9.6, 9.6, 15, 17, 0, 6.6, 6.6, 68, 10], weight: 4.7)
        static let focus = Face(side: [12, 8, 19, -5.6, -12, 8, 4, 26.3, -1.8, 90, 2.8, 7, 15, 10.6, 0, 7.4, 6, 54, 7], middle: 0.6)
    }
    /// The lids lead, the ends and the lower lids follow a few hundredths of a second later.
    private static let lag = [0, 0, 0.01, 0.01, 0.01, 0.01, 0.02, 0.04, 0.045, 0.04, 0.03, 0.05, 0.05, 0.055, 0.05, 0.055, 0.045, 0.03, 0.03]

    /// Where the mask is and looks: turn and nod are -1…1, lid = both loops closed.
    struct Pose {
        var right = Face.calm.side, left = Face.calm.side
        var middle = 0.0, x = 0.0, y = 0.0, angle = 0.0, wide = 1.0, high = 1.0, turn = 0.0, nod = 0.0, weight = 5.0, lid = 0.0
        var done: Double?

        mutating func squash(_ amount: Double) { high *= 1 - amount; wide *= 1 + amount * 0.55; y += amount * 11 }
        mutating func alive(_ t: Double, _ amount: Double = 1) {
            y += sin(t * 2.1) * 0.28 * amount; angle += sin(t * 1.3 + 1) * 0.5 * amount; turn += sin(t * 0.9 + 2) * 0.035 * amount
        }
    }

    // MARK: Motion

    /// A spring that leaves 0 for 1: speed in hertz, damping (1 = no bounce).
    static func step(_ u: Double, _ speed: Double, _ damping: Double) -> Double {
        guard u > 0 else { return 0 }
        let w = 2 * .pi * speed
        if damping >= 1 { return 1 - exp(-w * u) * (1 + w * u) }
        let d = w * (1 - damping * damping).squareRoot()
        return 1 - exp(-damping * w * u) * (cos(d * u) + damping * w / d * sin(d * u))
    }
    /// A spring that receives a knock.
    static func hit(_ u: Double, _ speed: Double, _ damping: Double) -> Double {
        u <= 0 ? 0 : exp(-damping * 2 * .pi * speed * u) * sin(2 * .pi * speed * (1 - damping * damping).squareRoot() * u)
    }
    static func clamp(_ value: Double) -> Double { min(1, max(0, value)) }
    static func mix(_ a: Double, _ b: Double, _ u: Double) -> Double { a + (b - a) * u }
    static func mix(_ a: Point, _ b: Point, _ u: Double) -> Point { a + (b - a) * u }
    static func distance(_ a: Point, _ b: Point) -> Double { let d = a - b; return (d.x * d.x + d.y * d.y).squareRoot() }
    private static func smooth(_ value: Double) -> Double { let u = clamp(value); return u * u * u * (u * (u * 6 - 15) + 10) }
    private static func ramp(_ t: Double, _ from: Double, _ to: Double) -> Double { smooth((t - from) / (to - from)) }

    private struct Beat { let at, to: Double; var speed = 3.0, damping = 0.62
        init(_ at: Double, _ to: Double, _ speed: Double = 3, _ damping: Double = 0.62) { (self.at, self.to, self.speed, self.damping) = (at, to, speed, damping) }
    }
    private static func track(_ t: Double, _ start: Double, _ beats: Beat...) -> Double {
        var value = start, from = start
        for beat in beats { value += (beat.to - from) * step(t - beat.at, beat.speed, beat.damping); from = beat.to }
        return value
    }
    private struct Turn { let at: Double; let face: Face; let speed, damping: Double
        init(_ at: Double, _ face: Face, _ speed: Double, _ damping: Double) { (self.at, self.face, self.speed, self.damping) = (at, face, speed, damping) }
    }
    /// From face to face, node by node. The left loop is three hundredths late.
    private static func faces(_ t: Double, _ first: Face, _ turns: [Turn]) -> Pose {
        func side(_ late: Double) -> [Double] {
            Key.allCases.map { key in
                let node = key.rawValue
                var value = first.side[node], from = value
                for turn in turns {
                    let to = turn.face.side[node]
                    value += (to - from) * step(t - turn.at - lag[node] * min(1.4, 3 / turn.speed) - late, turn.speed, turn.damping); from = to
                }
                return value
            }
        }
        func whole(_ value: KeyPath<Face, Double>) -> Double {
            var result = first[keyPath: value], from = result
            for turn in turns { result += (turn.face[keyPath: value] - from) * step(t - turn.at, turn.speed, turn.damping); from = turn.face[keyPath: value] }
            return result
        }
        return Pose(right: side(0), left: side(0.03), middle: whole(\.middle), y: whole(\.drop), weight: whole(\.weight))
    }
    private static func lid(_ t: Double, _ blinks: Double...) -> Double {
        blinks.reduce(0) { closed, at in
            let u = t - at
            guard u > 0, u < 0.3 else { return closed }
            return max(closed, u < 0.075 ? smooth(u / 0.075) : u < 0.1 ? 1 : 1 - smooth((u - 0.1) / 0.2))
        }
    }
    private static func jump(_ t: Double, _ at: Double, _ lasts: Double, _ height: Double) -> Double {
        let u = (t - at) / lasts
        return u <= 0 || u >= 1 ? 0 : height * 4 * u * (1 - u)
    }

    // MARK: The moods

    static func pose(_ mood: Mood, at t: Double) -> Pose {
        switch mood {
        case .idle:
            var pose = faces(t, .calm, [])
            let u = t.truncatingRemainder(dividingBy: 7), breath = sin(t * 2 * .pi / 3.5)
            pose.turn = track(u, 0, Beat(0.9, 0.55, 4.4, 0.75), Beat(2.1, 0, 3.2, 0.8), Beat(4.3, -0.45, 4.4, 0.75), Beat(5.4, 0, 3.2, 0.8))
            pose.nod = track(u, 0, Beat(4.3, 0.3, 4, 0.8), Beat(5.4, 0, 3.2, 0.8))
            pose.lid = lid(u, 0.86, 2.08, 3.7, 5.37)
            pose.high = 1 + breath * 0.014; pose.wide = 1 - breath * 0.006; pose.y = -breath * 0.35
            return pose
        case .stop:
            var pose = faces(t, .calm, [Turn(0, .wide, 4.6, 0.8), Turn(0.2, .stop, 3.6, 0.5)])
            pose.y += track(t, 0, Beat(0, -2.4, 4, 0.8), Beat(0.18, 0.9, 4.2, 0.45))
            pose.squash(track(t, 0, Beat(0, -0.06, 4, 0.8), Beat(0.19, 0, 3.6, 0.35)))
            let shake = clamp((t - 0.52) / 0.12) * (1 - ramp(t, 1.25, 1.95)), wave = { (u: Double) in sin(2 * .pi * 1.95 * u) }
            pose.turn = -0.72 * wave(t - 0.52) * shake; pose.x = -3.4 * wave(t - 0.575) * shake; pose.angle += -1.6 * wave(t - 0.62) * shake
            pose.nod = track(t, 0, Beat(0.2, 0.22, 3, 0.6))
            pose.lid = t > 2 ? lid((t - 2).truncatingRemainder(dividingBy: 3.4), 0.2) : 0
            pose.alive(t, 0.5 * step(t - 2, 1, 1))
            return pose
        case .tired:
            // The lids fall, the head goes down, he wakes with a start, looks around and it begins again.
            let round = (max(0, t) / 4.4).rounded(.down), u = t - round * 4.4
            var pose = faces(u, round > 0 ? .tired : .calm, [Turn(0.1, .tired, 1.5, 0.85), Turn(1.35, .shut, 1.15, 1), Turn(2.2, .wide, 4.6, 0.5), Turn(2.75, .tired, 1.5, 0.85)])
            pose.y += track(u, 0, Beat(0.9, 3.8, 0.85, 1), Beat(2.2, -2.6, 4.6, 0.5), Beat(2.6, 0, 2, 0.7))
            pose.angle += track(u, 0, Beat(0.9, 7.5, 0.8, 1), Beat(2.2, -1.5, 4.4, 0.5), Beat(2.6, 0, 2.2, 0.7))
            pose.nod = track(u, round > 0 ? 0.2 : 0, Beat(0.3, 0.2, 1.6, 0.9), Beat(0.9, 0.8, 0.8, 1), Beat(2.2, -0.1, 4.6, 0.6), Beat(2.9, 0.2, 1.6, 0.9))
            pose.turn = track(u, 0, Beat(2.32, 0.5, 4.4, 0.75), Beat(2.68, -0.4, 4, 0.8), Beat(3.1, 0, 2.4, 0.85))
            pose.lid = lid(u, 0.62, 2.66)
            return pose
        case .focus(let done):
            // Small jumps of the look along each line, then back.
            var pose = faces(t, .calm, [Turn(0.14, .focus, 2.8, 0.58)])
            let u = max(0, t - 0.45), line = (u / 1.5).rounded(.down), v = u - line * 1.5, on = step(t - 0.4, 3, 0.9)
            let look = track(v, line > 0 ? 0.5 : 0, Beat(0, -0.5, 4.6, 0.85), Beat(0.42, -0.16, 6.5, 0.85), Beat(0.72, 0.18, 6.5, 0.85), Beat(1.02, 0.5, 6.5, 0.85))
            pose.turn = look * on; pose.nod = (0.34 + 0.06 * look) * on
            pose.squash(track(t, 0, Beat(0, -0.05, 4, 0.8), Beat(0.14, 0.03, 3, 0.6)))
            pose.lid = line.truncatingRemainder(dividingBy: 2) == 1 ? lid(v, 0.03) : 0
            pose.done = clamp(done); pose.alive(t, 0.6)
            return pose
        }
    }

    /// From one mood to another without a jump: both keep moving while a spring goes from the old one to the new one.
    private static func blend(_ a: Pose, _ b: Pose, _ u: Double) -> Pose {
        var pose = b
        pose.right = zip(a.right, b.right).map { mix($0, $1, u) }; pose.left = zip(a.left, b.left).map { mix($0, $1, u) }
        let parts: [WritableKeyPath<Pose, Double>] = [\.middle, \.x, \.y, \.angle, \.wide, \.high, \.turn, \.nod, \.weight, \.lid]
        for part in parts { pose[keyPath: part] = mix(a[keyPath: part], b[keyPath: part], u) }
        return pose
    }

    // MARK: The line

    /// The mask lies on a round head: a look to one side brings one loop closer and sends the other one away.
    private static func curves(_ pose: Pose) -> [[Point]] {
        let yaw = pose.turn * 0.36, pitch = pose.nod * 0.3, radius = 33.0, flat = 1 - abs(pitch) * 0.12
        func node(_ x: Double, _ y: Double, _ angle: Double, _ before: Double, _ after: Double, _ side: Double) -> [Point] {
            let x = x * side, a = x / radius, near = cos(a), far = cos(a + yaw), k = far / near
            let bend = (-sin(a + yaw) * near + far * sin(a)) / (near * near) / radius
            let place = Point(pose.wide * (x + radius * (sin(a + yaw) - sin(a)) * 0.62), pose.high * (y * k * flat + pitch * 9 - pitch * (a * a) * 9))
            let xx = pose.wide * (1 + (far - near) * 0.62), yx = pose.high * (y * bend * flat - pitch * 18 * a / radius), yy = pose.high * k * flat
            func handle(_ length: Double) -> Point {
                let dx = length * cos(angle * .pi / 180) * side, dy = length * sin(angle * .pi / 180)
                return Point(place.x + xx * dx, place.y + yx * dx + yy * dy)
            }
            return [handle(before), place, handle(after)]
        }
        func loop(_ open: [Double], _ side: Double) -> [[Point]] {
            let q = pose.lid > 0 ? zip(open, Face.shut.side).map { mix($0, $1, pose.lid) } : open
            func v(_ key: Key) -> Double { q[key.rawValue] }
            let out = node(0, pose.middle, -v(.a1), 0, v(.h1), side), top = node(v(.tx), v(.ty), v(.ta), -v(.tl), v(.tr), side)
            let end = node(v(.ex), v(.ey), v(.ea), -v(.eu), v(.ed), side), low = node(v(.bx), v(.by), v(.ba), v(.br), -v(.bl), side)
            let back = node(0, pose.middle, v(.a2), v(.h2), 0, side)
            return [[out[1], out[2], top[0], top[1]], [top[1], top[2], end[0], end[1]], [end[1], end[2], low[0], low[1]], [low[1], low[2], back[0], back[1]]]
        }
        return loop(pose.right, 1) + loop(pose.left, -1)
    }
    private static func cut(_ b: [Point], _ u: Double) -> (first: [Point], last: [Point]) {
        let a = mix(b[0], b[1], u), c = mix(b[1], b[2], u), d = mix(b[2], b[3], u), e = mix(a, c, u), g = mix(c, d, u), h = mix(e, g, u)
        return ([b[0], a, e, h], [h, g, d, b[3]])
    }
    /// Where two loops with different faces meet, the crossing would be a small corner: each strand turns there over 3.4 units.
    private static func flow(_ z: [[Point]]) -> [[Point]] {
        let turn = 3.4, bend = turn * 0.62
        func trimmed(_ b: [Point]) -> [Point] {
            var low = 0.0, high = 1.0
            for _ in 0..<14 { let m = (low + high) / 2; if distance(cut(b, m).first[3], b[0]) < turn { low = m } else { high = m } }
            return cut(b, low).last
        }
        func beyond(_ from: Point, _ to: Point) -> Point { let l = distance(from, to); return from - (to - from) / (l > 0 ? l : 1) * bend }
        var lines = z, halves: [(first: [Point], last: [Point])] = []
        for (i, j) in [(3, 4), (7, 0)] {
            let a = trimmed(z[i].reversed()), b = trimmed(z[j])
            lines[i] = a.reversed(); lines[j] = b
            halves.append(cut([a[0], beyond(a[0], a[1]), beyond(b[0], b[1]), b[0]], 0.5))
        }
        var all: [[Point]] = [halves[1].last]
        all.append(contentsOf: lines[0..<4]); all.append(halves[0].first); all.append(halves[0].last)
        all.append(contentsOf: lines[4..<8]); all.append(halves[1].first)
        return all
    }
    /// The points of the line, at an even speed in each loop.
    static func points(_ pose: Pose) -> [Point] {
        let parts = 16
        var raw: [Point] = [], length = [0.0]
        for (index, b) in flow(curves(pose)).enumerated() {
            for i in (index == 0 ? 0 : 1)...parts {
                let u = Double(i) / Double(parts), v = 1 - u
                raw.append(b[0] * (v * v * v) + b[1] * (3 * v * v * u) + b[2] * (3 * v * u * u) + b[3] * (u * u * u))
            }
        }
        for index in 1..<raw.count { length.append(length[index - 1] + distance(raw[index], raw[index - 1])) }
        let middle = length[6 * parts], all = length[length.count - 1], angle = pose.angle * .pi / 180, c = cos(angle), s = sin(angle)
        var low = 0
        return (0...(2 * OttoFrame.half)).map { index in
            let place = index == 2 * OttoFrame.half ? 0.99999 : Double(index) / Double(2 * OttoFrame.half)
            let wanted = place < 0.5 ? place * 2 * middle : middle + (place - 0.5) * 2 * (all - middle)
            while low < length.count - 2, length[low + 1] <= wanted { low += 1 }
            let step = length[low + 1] - length[low], p = mix(raw[low], raw[low + 1], step > 0 ? (wanted - length[low]) / step : 0)
            return Point(p.x * c - p.y * s + pose.x, p.x * s + p.y * c + pose.y)
        }
    }

    // MARK: The lock

    /// The heavy lock: the right loop is its body, the left one its shackle. He lies on the side.
    private static let lock: [Point] = {
        enum Part { case line(Double, Double), curve(Double, Double, Double, Double, Double, Double) }
        func loop(_ parts: [Part]) -> [Point] {
            var raw = [Point(0, 0)], length = [0.0]
            for part in parts {
                let from = raw[raw.count - 1]
                switch part {
                case .line(let x, let y): for i in 1...12 { raw.append(mix(from, Point(x, y), Double(i) / 12)) }
                case .curve(let ax, let ay, let bx, let by, let x, let y):
                    for i in 1...40 {
                        let u = Double(i) / 40, v = 1 - u
                        raw.append(from * (v * v * v) + Point(ax, ay) * (3 * v * v * u) + Point(bx, by) * (3 * v * u * u) + Point(x, y) * (u * u * u))
                    }
                }
            }
            for index in 1..<raw.count { length.append(length[index - 1] + distance(raw[index], raw[index - 1])) }
            var low = 0
            return (0...OttoFrame.half).map { index in
                let wanted = length[length.count - 1] * Double(index) / Double(OttoFrame.half)
                while low < length.count - 2, length[low + 1] < wanted { low += 1 }
                let step = length[low + 1] - length[low]
                return mix(raw[low], raw[low + 1], step > 0 ? (wanted - length[low]) / step : 0)
            }
        }
        let body = loop([.line(0, -11), .curve(0, -15.4, 2, -17.4, 6.4, -17.4), .line(17, -17.4), .curve(21.4, -17.4, 23.4, -15.4, 23.4, -11), .line(23.4, 11),
                         .curve(23.4, 15.4, 21.4, 17.4, 17, 17.4), .line(6.4, 17.4), .curve(2, 17.4, 0, 15.4, 0, 11), .line(0, 0)])
        return body + loop([.line(0, -9), .line(-5, -9), .curve(-19, -9, -19, 9, -5, 9), .line(0, 9), .line(0, 0)]).dropFirst()
    }()

    /// Distance from the crossing, 0…1: the crossing leaves first, the ends follow.
    private static func far(_ index: Int) -> Double {
        1 - abs(2 * Double(index % OttoFrame.half) / Double(OttoFrame.half) - 1)
    }
    private static func visit(_ t: Double, _ from: Double, _ to: Double, _ speed: Double, _ damping: Double, _ backSpeed: Double, _ backDamping: Double) -> Double {
        step(t - from, speed, damping) - step(t - to, backSpeed, backDamping)
    }

    /// He crouches, jumps and falls as a heavy lock. Somebody pulls twice: it does not open. Then he is his line again.
    private static func locking(_ t: Double) -> OttoFrame {
        let starts = 0.5, lands = 1.12, ends = 3.7
        var pose = faces(t, .calm, [Turn(0.05, .stop, 3.6, 0.6)])
        pose.angle = 0; pose.middle = 0
        pose.squash(0.3 * visit(t, 0.12, starts, 3.6, 0.85, 6, 0.7))
        let tug = visit(t, 1.98, 2.22, 4.2, 0.8, 5, 0.3) * 0.62 + visit(t, 2.55, 2.98, 3.4, 0.85, 5, 0.24)
        let stretch = track(t, 0.62, Beat(lands - 0.06, 0, 7, 0.5)) + tug * 0.5
        let swell = 0.13 * hit(t - lands, 2.7, 0.17) - 0.1 * hit(t - 3.02, 2.8, 0.2)
        let shape = lock.enumerated().map { index, p -> Point in
            if index <= OttoFrame.half {
                let u = (p.x - 11.7) / 11.7, v = p.y / 17.4
                return Point(11.7 + 11.7 * u * (1 + swell * 0.55 * (1 - v * v)), 17.4 * v * (1 + swell * (1 - u * u)))
            }
            let y = p.y * (1 - 0.24 * min(1.2, max(-0.4, stretch))), wall = -6.4 * swell * (1 - (y / 17.4) * (y / 17.4))
            return Point(wall + (p.x < -0.01 ? p.x * (1 + stretch) : p.x), y)
        }
        let turned = track(t, 0, Beat(starts - 0.02, 90, 2.3, 0.74), Beat(ends, 0, 2.8, 0.6))
        let up = jump(t, starts - 0.02, lands - starts + 0.02, 8), fall = (t - starts) / (lands - starts)
        let land = 0.3 * hit(t - lands, 3, 0.2) + 0.13 * hit(t - 3.02, 3.2, 0.24) - 0.13 * tug - 0.12 * sin(.pi * clamp(fall))
        let sx = 1 + land * 0.5, sy = 1 - land
        let angle = (turned + tug * 4 * sin(t * 2 * .pi * (t < 3.1 ? 5 : 11))) * .pi / 180
        let y = -up - 6 * step(t - starts, 2.4, 0.8) * (1 - step(t - ends, 2.4, 0.8)) + 17 * (1 - sy) - 3.5 * tug
        // On its side the lock is squashed along its own height.
        let wide = turned > 45 ? sy : sx, high = turned > 45 ? sx : sy, c = cos(angle), s = sin(angle)
        let points = zip(points(pose), shape).enumerated().map { index, pair -> Point in
            let late = far(index), k = step(t - starts - 0.1 * late, 2.3, 0.7) - step(t - ends - 0.1 * (1 - late) * 0.6, 2.4, 0.62)
            let p = mix(pair.0, pair.1, k), q = Point(p.x * wide, p.y * high)
            return Point(q.x * c - q.y * s, q.x * s + q.y * c + y)
        }
        return OttoFrame(points: points, bursts: burst(Point(0, 17), [180, 205, 335, 0], (t - lands) / 0.42, from: 21, to: 30, length: 8)
            + burst(Point(0, -24), [215, 250, 290, 325], (t - lands - 0.04) / 0.36, from: 6, to: 12, length: 6))
    }
    /// Small marks around a hit: they shoot out, then they shrink.
    private static func burst(_ middle: Point, _ angles: [Double], _ u: Double, from: Double, to: Double, length: Double) -> [OttoFrame.Burst] {
        guard u > 0, u < 1 else { return [] }
        let r = mix(from, to, 1 - pow(1 - u, 3)), q = length * min(1, u * 6) * (1 - u), width = 2.8 * min(1, (1 - u) * 2.4)
        return angles.map { angle in
            let way = Point(cos(angle * .pi / 180), sin(angle * .pi / 180))
            return OttoFrame.Burst(from: middle + way * r, to: middle + way * (r + q), width: width)
        }
    }

    // MARK: One picture

    /// The gesture starts at 0.6 on the logo at rest and is the logo again at 5.1; the mood takes over at 6.15.
    static let gestureStart = 0.6, gestureEnd = 5.1, moodAfterGesture = 6.15

    /// How long he moves, the gesture included.
    static func lasts(_ mood: Mood, gesture: Bool) -> Double { mood.rests + (gesture ? moodAfterGesture : 0) }

    static func still(_ mood: Mood) -> OttoFrame { frame(pose(mood, at: mood.still)) }

    static func frame(_ mood: Mood, gesture: Bool, at time: Double) -> OttoFrame {
        let t = min(max(0, time), lasts(mood, gesture: gesture))
        guard gesture else { return frame(pose(mood, at: t)) }
        let calm = { (t: Double) in pose(.idle, at: t < gestureStart + 1 ? t : t - gestureEnd + 5.5) }
        if t >= moodAfterGesture {
            let u = t - moodAfterGesture, next = pose(mood, at: u)
            return frame(u < 0.9 ? blend(calm(t), next, step(u, 3.2, 1)) : next)
        }
        if t < gestureStart { return frame(calm(t)) }
        if t < gestureStart + 1 { return melt(frame(calm(t)), locking(t - gestureStart), t - gestureStart) }
        if t < gestureEnd { return locking(t - gestureStart) }
        let rest = frame(calm(t))
        return t < gestureEnd + 1 ? melt(locking(t - gestureStart), rest, t - gestureEnd) : rest
    }
    private static func frame(_ pose: Pose) -> OttoFrame { OttoFrame(points: points(pose), line: pose.weight + 1, done: pose.done) }
    /// One card becomes the next one, the crossing first.
    private static func melt(_ a: OttoFrame, _ b: OttoFrame, _ u: Double) -> OttoFrame {
        var frame = b
        frame.points = zip(a.points, b.points).enumerated().map { index, pair in mix(pair.0, pair.1, step(u - 0.07 * far(index), 2.9, 0.74)) }
        frame.line = mix(a.line, b.line, step(u, 2.9, 0.74))
        return frame
    }
}

// MARK: - The view

/// One picture of him. The box is the one of the mock-up (68 × 48); the marks of the gesture go past it.
struct OttoMaskDrawing: View {
    let frame: OttoFrame
    var width: CGFloat = 148
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Color.clear.frame(width: width, height: width * 48 / 68)
            .overlay {
                Canvas { context, area in
                    context.translateBy(x: area.width / 2, y: area.height / 2); context.scaleBy(x: width / 68, y: width / 68)
                    let round = { (width: Double) in StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round) }
                    context.stroke(frame.path, with: .color(HomeTheme.ink), style: round(frame.line))
                    let core = frame.line * (scheme == .dark ? 0.72 : 0.58)
                    if let light = frame.light(width: core) { context.stroke(light, with: .color(HomeTheme.lime), style: round(core)) }
                    for burst in frame.bursts where burst.width > 0.05 {
                        let mark = Path { $0.move(to: CGPoint(x: burst.from.x, y: burst.from.y)); $0.addLine(to: CGPoint(x: burst.to.x, y: burst.to.y)) }
                        context.stroke(mark, with: .color(HomeTheme.ink), style: round(burst.width))
                    }
                }
                .frame(width: width * 128 / 68, height: width * 116 / 68)
            }
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// The blocks whose lock was already seen: the gesture is for the first screen of a block, not for each visit.
@MainActor final class OttoGestures {
    static let shared = OttoGestures()
    private var seen: [String: Double] = [:]

    /// When the gesture of this block starts, or nil when it was seen before. Two screens at once play it together.
    func start(_ block: String, now: Double) -> Double? {
        if let start = seen[block] { return now - start < 1 ? start : nil }
        if seen.count > 200 { seen.removeAll() }
        seen[block] = now
        return now
    }
}

/// Otto over the title of a blocked screen. He moves for a few seconds, then he holds the pose and costs nothing.
struct OttoCoverMark: View {
    let mood: OttoMask.Mood
    /// The block this screen speaks of. Nil: no gesture (a preview, or a mood that shows progress).
    var block: String?
    @State private var since: Double?
    @State private var gesture = false
    @State private var rests = false
    @Environment(\.goalongReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: reduceMotion || rests)) { _ in
            OttoMaskDrawing(frame: reduceMotion ? OttoMask.still(mood)
                            : OttoMask.frame(mood, gesture: gesture, at: rests ? .infinity : since.map { CACurrentMediaTime() - $0 } ?? 0))
        }
        .taskWhenShown(id: reduceMotion) {
            guard !reduceMotion, !rests else { return }
            let now = CACurrentMediaTime()
            if since == nil {
                let start = block.flatMap { OttoGestures.shared.start($0, now: now) }
                gesture = start != nil; since = start ?? now
            }
            let left = OttoMask.lasts(mood, gesture: gesture) - (now - (since ?? now))
            try? await Task.sleep(nanoseconds: UInt64(max(0, left) * 1_000_000_000))
            if !Task.isCancelled { rests = true }
        }
        .accessibilityHidden(true)
    }
}
#endif
