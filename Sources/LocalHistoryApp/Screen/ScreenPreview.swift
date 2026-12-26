#if os(macOS)
import SwiftUI

/// The small Mac of « Écran »: what the chosen levels look like. It is a drawing: it reads nothing and touches no real
/// screen. A part that is really on is not drawn again, the whole screen already shows it.
struct ScreenPreview: View {
    /// Red 0…1, brightness 0…1, keyboard maximum 0…0.25.
    let red: Double
    let brightness: Double
    let keyboard: Double
    @Environment(\.goalongReduceMotion) private var reduceMotion
    /// The drawing is always light; its edge follows the page around it.
    @Environment(\.colorScheme) private var page

    var body: some View {
        VStack(spacing: 10) {
            screen
            GeometryReader { area in keys.frame(width: area.size.width * 0.78).frame(maxWidth: .infinity) }.frame(height: 36)
        }
        .frame(maxWidth: 330)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.26), value: [red, brightness, keyboard])
        .environment(\.colorScheme, .light)
        .accessibilityElement(children: .ignore).accessibilityLabel("Aperçu des niveaux choisis")
        .accessibilityIdentifier("screen-preview")
    }

    private static func grey(_ value: UInt32) -> Color { Color(nsColor: LHTheme.rgb(value)) }

    /// The colour laid over the page in « multiply »: green and blue go down with the red level.
    static func tint(red: Double, brightness: Double) -> (red: Double, green: Double, blue: Double) {
        let light = min(1, max(0, brightness)), rest = 1 - min(1, max(0, red))
        return (light, light * rest, light * rest)
    }

    private var screen: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous), tint = Self.tint(red: red, brightness: brightness)
        return GeometryReader { area in
            HStack(spacing: 0) {
                Self.grey(0xEFEFEF).frame(width: area.size.width * 0.22)
                page(width: area.size.width * 0.78).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(Color.white)
            }
            .overlay(Rectangle().fill(Color(.sRGB, red: tint.red, green: tint.green, blue: tint.blue, opacity: 1)).blendMode(.multiply))
            .compositingGroup()
        }
        .aspectRatio(16 / 9.4, contentMode: .fit)
        .clipShape(shape).overlay(shape.strokeBorder(HomeTheme.border, lineWidth: 1).environment(\.colorScheme, page))
    }

    private func page(width: CGFloat) -> some View {
        let inner = width * 0.78, gap = inner * 0.06, half = (inner - gap) / 2
        func box() -> some View {
            RoundedRectangle(cornerRadius: 4).fill(Self.grey(0xF3F3F3))
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Self.grey(0xE6E6E6), lineWidth: 1)).frame(width: half, height: 26)
        }
        return VStack(alignment: .leading, spacing: inner * 0.07) {
            RoundedRectangle(cornerRadius: 3).fill(Self.grey(0x222222)).frame(width: inner * 0.38, height: 9)
            HStack(spacing: gap) { box(); box() }
            HStack(spacing: 0) {
                Self.grey(0xD3F35F).frame(width: inner * 0.62)
                Self.grey(0xEAEAEA)
            }
            .frame(width: inner, height: 7).clipShape(RoundedRectangle(cornerRadius: 3))
            HStack(spacing: gap) { box(); box() }
        }
        .padding(.horizontal, width * 0.11).padding(.vertical, width * 0.09)
    }

    private var keys: some View {
        let light = min(1, max(0, keyboard) * 100 / 14) * 0.78, base = Double(0x47) / 255
        let key = Color(.sRGB, white: base + (1 - base) * light, opacity: 1)
        return VStack(spacing: 3) {
            ForEach(0..<3, id: \.self) { _ in
                HStack(spacing: 3) { ForEach(0..<12, id: \.self) { _ in RoundedRectangle(cornerRadius: 1.5).fill(key).frame(height: 6) } }
            }
        }
        .padding(6).background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Self.grey(0x2A2A2A)))
    }
}
#endif
