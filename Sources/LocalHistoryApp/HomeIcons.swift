#if os(macOS)
import SwiftUI

/// The drawings of the new interface, as the mock-up writes them (SVG path data), read once.
enum HomeIcons {
    static let home = HomePathData.path("M3 10.5L12 3l9 7.5M5 9.5V20h14V9.5")
    /// Activité has no drawing in the mock-up (its page is not redone yet): bars, in the same hand.
    static let activity = HomePathData.path("M4 20V11M9.3 20V5M14.7 20v-7M20 20V8")
    static let calendar = HomePathData.path("M4 10h16M8.5 3v4M15.5 3v4", rect: CGRect(x: 4, y: 5, width: 16, height: 16))
    static let sources = HomePathData.path("M12 2.5a2.5 2.5 0 1 0 0 5a2.5 2.5 0 1 0 0 -5zM5 15.5a2.5 2.5 0 1 0 0 5a2.5 2.5 0 1 0 0 -5zM19 15.5a2.5 2.5 0 1 0 0 5a2.5 2.5 0 1 0 0 -5zM10.8 7.2L6.2 15.8M13.2 7.2L17.8 15.8")
    static let blocking = HomePathData.path("M12 3l7.5 2.8v5.7c0 4.6-3.1 8-7.5 9.5-4.4-1.5-7.5-4.9-7.5-9.5V5.8z")
    static let history = HomePathData.path("M8 3v18M11.5 8h5M11.5 12h4", rect: CGRect(x: 4, y: 3, width: 16, height: 18))
    static let sounds = HomePathData.path("M4 10v4M8 6.5v11M12 3.5v17M16 7.5v9M20 10v4")
    static let screen = HomePathData.path("M9 20h6M12 16.5V20", rect: CGRect(x: 3, y: 4.5, width: 18, height: 12))
    static let practices = HomePathData.path("M12 6.5C10.5 5.2 8.5 4.5 5 4.5v13c3.5 0 5.5.7 7 2 1.5-1.3 3.5-2 7-2v-13c-3.5 0-5.5.7-7 2zM12 6.5v13")
    static let training = HomePathData.path("M7 7v10M17 7v10M4 9.5v5M20 9.5v5M7 12h10")
    static let breathe = HomePathData.path("M3 9h11a2.6 2.6 0 1 0-2.5-3.3M3 13h15a2.6 2.6 0 1 1-2.5 3.3M3 17h8")
    static let food = HomePathData.path("M12 8c-1.6-1.3-3-1.6-4.3-1.3C5 7.3 4 9.9 4 12.3 4 16.3 6.5 21 9.2 21c1 0 1.7-.6 2.8-.6c1.1 0 1.8.6 2.8.6c2.7 0 5.2-4.7 5.2-8.7 0-2.4-1-5-3.7-5.6C15 6.4 13.6 6.7 12 8zM12 8c0-2.3 1-4 3-5")
    static let settings = HomePathData.path("M15 12a3 3 0 1 1-6 0a3 3 0 1 1 6 0zM19.4 15a1.65 1.65 0 0 0 .33 1.82l.06.06a2 2 0 1 1-2.83 2.83l-.06-.06a1.65 1.65 0 0 0-1.82-.33 1.65 1.65 0 0 0-1 1.51V21a2 2 0 1 1-4 0v-.09A1.65 1.65 0 0 0 9 19.4a1.65 1.65 0 0 0-1.82.33l-.06.06a2 2 0 1 1-2.83-2.83l.06-.06a1.65 1.65 0 0 0 .33-1.82 1.65 1.65 0 0 0-1.51-1H3a2 2 0 1 1 0-4h.09A1.65 1.65 0 0 0 4.6 9a1.65 1.65 0 0 0-.33-1.82l-.06-.06a2 2 0 1 1 2.83-2.83l.06.06a1.65 1.65 0 0 0 1.82.33H9a1.65 1.65 0 0 0 1-1.51V3a2 2 0 1 1 4 0v.09a1.65 1.65 0 0 0 1 1.51 1.65 1.65 0 0 0 1.82-.33l.06-.06a2 2 0 1 1 2.83 2.83l-.06.06a1.65 1.65 0 0 0-.33 1.82V9c.26.6.85 1 1.51 1H21a2 2 0 1 1 0 4h-.09c-.66 0-1.25.4-1.51 1z")
    static let replan = HomePathData.path("M20 11a8 8 0 1 0-2 6M20 4v7h-7")
    static let chevron = HomePathData.path("M9 6l6 6-6 6")
    static let chevronLeft = HomePathData.path("M15 6l-6 6 6 6")
    static let search = HomePathData.path("M11 4.5a6.5 6.5 0 1 0 0 13a6.5 6.5 0 1 0 0-13zM15.8 15.8L20.5 20.5")
    static let share = HomePathData.path("M12 15V3.5M8 7.5l4-4 4 4M8 10.5H5.5V20.5H18.5V10.5H16")
    static let disk = HomePathData.path("M22 12H2M5.45 5.11L2 12v6a2 2 0 0 0 2 2h16a2 2 0 0 0 2-2v-6l-3.45-6.89A2 2 0 0 0 16.76 4H7.24a2 2 0 0 0-1.79 1.11zM6 16h.1M10 16h.1")
    static let alert = HomePathData.path("M12 3.5a8.5 8.5 0 1 0 0 17a8.5 8.5 0 1 0 0-17zM12 8v4.5M12 16v.1")
    static let close = HomePathData.path("M6 6l12 12M18 6L6 18")
    static let pencil = HomePathData.path("M4 16 16 4a2.8 2.8 0 0 1 4 4L8 20l-5 1zM14 6l4 4")
    static let plus = HomePathData.path("M12 5v14M5 12h14")
    static let arrow = HomePathData.path("M5 12h14M13 6l6 6-6 6")
    static let back = HomePathData.path("M9 7l-5 5 5 5M4 12h11a5 5 0 0 1 0 10h-2")
    static let play = HomePathData.path("M6 3l13.5 9L6 21z")
    static let stop = HomePathData.path("M6 6h12v12H6z")
    static let pause = HomePathData.path("M9 5v14M15 5v14")
    /// « Rien n’est mesuré ».
    static let eyeOff = HomePathData.path("M3 4l18 16M10 6.2A9.5 9.5 0 0 1 21 12a15 15 0 0 1-2.6 3.3M6.5 7.8A14 14 0 0 0 3 12c1.7 3.3 5 6 9 6a9 9 0 0 0 3.6-.75")
    static let habits = HomePathData.path("M17 2l4 4-4 4M3 11V9a4 4 0 0 1 4-4h14M7 22l-4-4 4-4M21 13v2a4 4 0 0 1-4 4H3")
    static let goals = HomePathData.path("M12 3a9 9 0 1 0 0 18a9 9 0 1 0 0 -18zM12 8a4 4 0 1 0 0 8a4 4 0 1 0 0 -8z")
    static let check = HomePathData.path("M5 12.5l4.5 4.5L19 7.5")
    /// Otto, the ∞ mark. Its box is −30 −17 60 34, stroke 6.
    static let otto = HomePathData.path("M0 0C0.6 -1.01 1.2 -2.02 1.84 -2.86C5.47 -7.6 10.95 -10.56 16 -10.56C22.5 -10.56 26 -6 26 0C26 6 22.5 10.56 16 10.56C10.95 10.56 5.47 7.6 1.84 2.86C1.2 2.02 0.6 1.01 0 0C-0.6 -1.01 -1.2 -2.02 -1.84 -2.86C-5.47 -7.6 -10.95 -10.56 -16 -10.56C-22.5 -10.56 -26 -6 -26 0C-26 6 -22.5 10.56 -16 10.56C-10.95 10.56 -5.47 7.6 -1.84 2.86C-1.2 2.02 -0.6 1.01 0 0Z")
}

/// One drawing of a 24-point box, scaled to its frame.
struct HomeIcon: View {
    let path: Path
    var size: CGFloat = 16
    /// In points of the 24-point box, like the mock-up.
    var stroke: CGFloat = 1.6

    var body: some View {
        let scale = size / 24
        path.applying(CGAffineTransform(scaleX: scale, y: scale))
            .stroke(style: StrokeStyle(lineWidth: stroke * scale, lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// The ∞ mark, still. `width` is the width of its box (60 × 34).
struct HomeOtto: View {
    var width: CGFloat = 20

    var body: some View {
        let scale = width / 60
        HomeIcons.otto.applying(CGAffineTransform(translationX: 30, y: 17).concatenating(CGAffineTransform(scaleX: scale, y: scale)))
            .stroke(style: StrokeStyle(lineWidth: 6 * scale, lineCap: .round, lineJoin: .round))
            .frame(width: width, height: 34 * scale)
            .accessibilityHidden(true)
    }
}

/// Reads the SVG path commands used by the mock-up's icons: M L H V C A Z and their relative forms.
enum HomePathData {
    static func path(_ data: String, rect: CGRect? = nil, radius: CGFloat = 2) -> Path {
        var path = Path()
        if let rect { path.addRoundedRect(in: rect, cornerSize: CGSize(width: radius, height: radius)) }
        var reader = Reader(data)
        var current = CGPoint.zero, start = CGPoint.zero
        while let command = reader.command() {
            let relative = command.isLowercase
            func point() -> CGPoint? {
                guard let x = reader.number(), let y = reader.number() else { return nil }
                return relative ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
            }
            switch Character(command.uppercased()) {
            case "M":
                guard let first = point() else { return path }
                path.move(to: first); current = first; start = first
                while reader.hasNumber, let next = point() { path.addLine(to: next); current = next }
            case "L":
                while reader.hasNumber, let next = point() { path.addLine(to: next); current = next }
            case "H":
                while reader.hasNumber, let x = reader.number() {
                    current.x = relative ? current.x + x : x; path.addLine(to: current)
                }
            case "V":
                while reader.hasNumber, let y = reader.number() {
                    current.y = relative ? current.y + y : y; path.addLine(to: current)
                }
            case "C":
                while reader.hasNumber, let a = point(), let b = point(), let end = point() {
                    path.addCurve(to: end, control1: a, control2: b); current = end
                }
            case "A":
                while reader.hasNumber, let rx = reader.number(), let ry = reader.number(), let turn = reader.number(),
                      let large = reader.flag(), let sweep = reader.flag(), let end = point() {
                    arc(&path, from: current, to: end, rx: rx, ry: ry, rotation: turn, large: large, sweep: sweep)
                    current = end
                }
            case "Z":
                path.closeSubpath(); current = start
            default: return path
            }
        }
        return path
    }

    /// An SVG arc as Bézier curves (SVG 1.1, appendix F.6).
    private static func arc(_ path: inout Path, from: CGPoint, to: CGPoint, rx: CGFloat, ry: CGFloat, rotation: CGFloat,
                            large: Bool, sweep: Bool) {
        guard rx > 0, ry > 0, from != to else { path.addLine(to: to); return }
        let phi = rotation * .pi / 180
        let dx = (from.x - to.x) / 2, dy = (from.y - to.y) / 2
        let x1 = cos(phi) * dx + sin(phi) * dy, y1 = -sin(phi) * dx + cos(phi) * dy
        var a = rx, b = ry
        let grow = x1 * x1 / (a * a) + y1 * y1 / (b * b)
        if grow > 1 { a *= grow.squareRoot(); b *= grow.squareRoot() }
        let top = a * a * b * b - a * a * y1 * y1 - b * b * x1 * x1
        let factor = (max(0, top / (a * a * y1 * y1 + b * b * x1 * x1))).squareRoot() * (large == sweep ? -1 : 1)
        let cx1 = factor * a * y1 / b, cy1 = -factor * b * x1 / a
        let cx = cos(phi) * cx1 - sin(phi) * cy1 + (from.x + to.x) / 2
        let cy = sin(phi) * cx1 + cos(phi) * cy1 + (from.y + to.y) / 2
        let begin = atan2((y1 - cy1) / b, (x1 - cx1) / a)
        var delta = atan2((-y1 - cy1) / b, (-x1 - cx1) / a) - begin
        if sweep, delta < 0 { delta += 2 * .pi }
        if !sweep, delta > 0 { delta -= 2 * .pi }
        let count = max(1, Int((abs(delta) / (.pi / 2)).rounded(.up)))
        let step = delta / CGFloat(count), handle = 4 / 3 * tan(step / 4)
        func place(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: cx + cos(phi) * a * x - sin(phi) * b * y, y: cy + sin(phi) * a * x + cos(phi) * b * y)
        }
        for index in 0..<count {
            let t1 = begin + CGFloat(index) * step, t2 = t1 + step
            path.addCurve(to: index == count - 1 ? to : place(cos(t2), sin(t2)),
                          control1: place(cos(t1) - handle * sin(t1), sin(t1) + handle * cos(t1)),
                          control2: place(cos(t2) + handle * sin(t2), sin(t2) - handle * cos(t2)))
        }
    }

    private struct Reader {
        private let text: [Character]
        private var index = 0
        init(_ data: String) { text = Array(data) }

        private mutating func skip() { while index < text.count, text[index] == " " || text[index] == "," { index += 1 } }
        var hasNumber: Bool {
            var copy = self
            copy.skip()
            return copy.index < copy.text.count && (copy.text[copy.index].isNumber || "-.".contains(copy.text[copy.index]))
        }
        mutating func command() -> Character? {
            skip()
            guard index < text.count, text[index].isLetter else { return nil }
            defer { index += 1 }
            return text[index]
        }
        mutating func number() -> CGFloat? {
            skip()
            let begin = index
            if index < text.count, text[index] == "-" { index += 1 }
            var point = false
            while index < text.count, text[index].isNumber || (text[index] == "." && !point) {
                if text[index] == "." { point = true }
                index += 1
            }
            return Double(String(text[begin..<index])).map { CGFloat($0) }
        }
        /// Arc flags may be written without a space after them.
        mutating func flag() -> Bool? {
            skip()
            guard index < text.count, text[index] == "0" || text[index] == "1" else { return nil }
            defer { index += 1 }
            return text[index] == "1"
        }
    }
}
#endif
