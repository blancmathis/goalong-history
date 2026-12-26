#if os(macOS)
import AppKit
import SwiftUI

/// Colours of the new interface (Accueil and its menu), taken from the mock-up: light, dark, and a stronger pair under
/// Increase Contrast. `LHTheme` keeps the pages that are not redone yet.
enum HomeTheme {
    /// Increase Contrast uses `highLight` / `highDark` when given, else the normal pair.
    private static func color(_ light: UInt32, _ dark: UInt32, high: (light: UInt32, dark: UInt32)? = nil) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let style = LHTheme.style(of: appearance)
            if style.high, let high { return LHTheme.rgb(style.dark ? high.dark : high.light) }
            return LHTheme.rgb(style.dark ? dark : light)
        })
    }
    private static func white(_ light: CGFloat, _ dark: CGFloat) -> Color {
        Color(nsColor: NSColor(name: nil) { NSColor(white: 1, alpha: LHTheme.style(of: $0).dark ? dark : light) })
    }
    private static func black(_ light: CGFloat, _ dark: CGFloat) -> Color {
        Color(nsColor: NSColor(name: nil) { NSColor(white: 0, alpha: LHTheme.style(of: $0).dark ? dark : light) })
    }

    // Grounds
    static let canvas = color(0xFAFAFA, 0x121212)
    static let card = color(0xFFFFFF, 0x1B1B1B)
    static let sidebar = color(0xF2F2F2, 0x0D0D0D)
    static let chip = color(0xF4F4F4, 0x282828)
    static let well = color(0xFAFAFA, 0x232323)
    static let hover = color(0xEBEBEB, 0x2F2F2F)
    static let navOn = color(0xFFFFFF, 0x242424)
    static let navHover = white(0.55, 0.05)
    static let thumb = color(0xFFFFFF, 0x3C3C3C)

    // Ink
    static let strong = color(0x111111, 0xFAFAFA, high: (0x000000, 0xFFFFFF))
    static let ink = color(0x171717, 0xF0F0F0, high: (0x000000, 0xFFFFFF))
    static let active = color(0x222222, 0xF0F0F0, high: (0x000000, 0xFFFFFF))
    static let body = color(0x333333, 0xD2D2D2, high: (0x111111, 0xF4F4F4))
    static let soft = color(0x5C5C5C, 0xA8A8A8, high: (0x2E2E2E, 0xDADADA))
    static let muted = color(0x6E6E6E, 0x979797, high: (0x3A3A3A, 0xCFCFCF))
    static let faint = color(0x8A8A8A, 0x7A7A7A, high: (0x4A4A4A, 0xBDBDBD))
    static let inkHover = color(0x2D2D2D, 0xD6D6D6)
    static let inkPress = color(0x000000, 0xFFFFFF)
    static let onInk = color(0xFFFFFF, 0x141414)

    // Lines
    static let border = color(0xE8E8E8, 0x2D2D2D, high: (0x7A7A7A, 0x8E8E8E))
    static let hairline = color(0xEEEEEE, 0x282828, high: (0x9A9A9A, 0x707070))
    static let subtle = color(0xF3F3F3, 0x242424, high: (0xB0B0B0, 0x606060))
    static let lineStrong = color(0xCFCFCF, 0x484848, high: (0x4A4A4A, 0xBDBDBD))
    static let lineMark = color(0xAAAAAA, 0x6A6A6A, high: (0x4A4A4A, 0xBDBDBD))

    // Data. Lime is work and nothing else; blue stays free (health, later).
    static let lime = color(0xD3F35F, 0xC3E64F, high: (0x9CC400, 0xD3F35F))
    static let limeBand = color(0xD5F475, 0xC3E64F)
    static let track = color(0xF0F0F0, 0x2A2A2A, high: (0xDADADA, 0x3A3A3A))
    static let rest = color(0xD8D8D8, 0x4D4D4D, high: (0x8A8A8A, 0x9A9A9A))
    static let unclassified = color(0xA6A6A6, 0x858585, high: (0x5A5A5A, 0xCFCFCF))
    static let brand = Color(nsColor: LHTheme.rgb(0xD3F35F))
    static let onBrand = Color(nsColor: LHTheme.rgb(0x111111))

    static let error = color(0xC9443E, 0xF08880, high: (0x9C1F1A, 0xFFB3AD))
    static let errorGround = color(0xFDF4F3, 0x2C1B1A)
    static let errorBorder = color(0xEFC8C6, 0x5E3532)

    static let shadow = black(0.05, 0.30)
    static let navShadow = black(0.04, 0.30)
    static let cardShadow = black(0.04, 0.30)

    static let cardRadius: CGFloat = 10
}

extension View {
    /// Text of the mock-up: size, weight, letter spacing.
    func homeText(_ size: CGFloat, _ weight: Font.Weight = .regular, tracking: CGFloat = 0, _ color: Color = HomeTheme.body) -> some View {
        font(.system(size: size, weight: weight)).kerning(tracking).foregroundStyle(color)
    }

    func homeText(_ size: CGFloat, _ color: Color) -> some View { homeText(size, .regular, tracking: 0, color) }
    /// A card: ground, 1 pt border, radius 10. Only the summary card has the soft shadow.
    func homeCard(shadow: Bool = false) -> some View {
        background(
            RoundedRectangle(cornerRadius: HomeTheme.cardRadius, style: .continuous).fill(HomeTheme.card)
                .shadow(color: shadow ? HomeTheme.cardShadow : .clear, radius: 14, y: 10)
        )
        .overlay(RoundedRectangle(cornerRadius: HomeTheme.cardRadius, style: .continuous).strokeBorder(HomeTheme.border, lineWidth: 1))
    }
}
#endif
