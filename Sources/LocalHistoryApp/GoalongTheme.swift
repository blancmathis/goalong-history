#if os(macOS)
    import AppKit
    import SwiftUI

    /// Native translation of goalong-website/styles/landing/shared.css.
    /// Lime fills always use dark ink; light-mode control tint is a readable olive.
    ///
    /// T-portage B0: with « Nouvelle interface » every token takes its `new` value, a tone of `HomeTheme` for the same
    /// role: neutral greys, ink for the main action, the selection and the links, lime for work alone. Where the mock-up
    /// has no tone that keeps the contrast rules below on every surface, a neighbouring grey is written here. Red, amber
    /// and green keep their meaning. Off, nothing changes. The switch in Réglages repaints at once (`goalongControls()`).
    enum LHTheme {
        /// The new interface is on. A stored value: a colour asks it at each resolution.
        static var isNew: Bool { GoalongNewInterface.current }

        static let accent = adaptive(light: 0x4B611B, dark: 0xD3F35F, highLight: 0x354B0C, highDark: 0xE2FF7A, new: HomeTheme.Tone.ink)
        static let actionBackground = adaptive(light: 0xD3F35F, dark: 0xD3F35F, new: HomeTheme.Tone.ink)
        /// The lime dot on an ink track: the brand in both interfaces.
        static let brandDot = adaptive(light: 0xD3F35F, dark: 0xD3F35F, new: HomeTheme.Tone.lime)
        static let actionHover = adaptive(light: 0xE2FF7A, dark: 0xE2FF7A, new: HomeTheme.Tone.inkHover)
        static let actionPressed = adaptive(light: 0xBDD94F, dark: 0xBDD94F, new: HomeTheme.Tone.inkPress)
        static let onAccent = adaptive(light: 0x18210D, dark: 0x18210D, new: HomeTheme.Tone.onInk)
        static let text = adaptive(light: 0x0D100E, dark: 0xF2F6EF, highLight: 0x000000, highDark: 0xFFFFFF, new: HomeTheme.Tone.ink)
        /// T-043 R-1: ≥ 5:1 on every surface (page, card, group, sidebar, hover, selection) in both modes; dark 6:1.
        static let secondaryText = adaptive(light: 0x566252, dark: 0xAEBBB1, highLight: 0x35422F, highDark: 0xCCD6CE,
                                    new: HomeTheme.Tone.soft)
        static let success = adaptive(light: 0x286A3B, dark: 0x98D7A5, highLight: 0x1D5530, highDark: 0xB0E6BB, new: nil)
        static let warning = adaptive(light: 0x7A5B19, dark: 0xEED08C, highLight: 0x654A10, highDark: 0xF7DFA6, new: nil)
        /// T-043 R-13: 4.5:1 (light) and 6.7:1 (dark) on every surface; stronger with Increase Contrast.
        static let danger = adaptive(light: 0xA63D32, dark: 0xFFADA0, highLight: 0x8E2A22, highDark: 0xFFC2B8,
                                    new: HomeTone(0xB93B35, 0xF08880, high: (0x9C1F1A, 0xFFB3AD)))
        static let privateTint = adaptive(light: 0x6D519E, dark: 0xC7B4E8, highLight: 0x563E85, highDark: 0xD8CAF0, new: nil)
        static let teal = adaptive(light: 0x246A66, dark: 0x87CCC1, highLight: 0x1A5552, highDark: 0xA1DDD3, new: nil)
        static let sidebarBackground = adaptive(light: 0xEAE7DC, dark: 0x0B100D, new: HomeTheme.Tone.sidebar)
        static let pageBackground = adaptive(light: 0xF4F2EA, dark: 0x101712, new: HomeTheme.Tone.canvas)
        static let cardBackground = adaptive(light: 0xFAF9F4, dark: 0x131B16, new: HomeTheme.Tone.card)
        static let elevatedBackground = adaptive(light: 0xFFFFFF, dark: 0x1B251E, new: HomeTone(0xFFFFFF, 0x232323))
        /// Decorative hairline between rows and around groups (not a control edge, WCAG 1.4.11 does not apply):
        /// one step stronger so dark groups read apart from the page (T-043 R-4).
        static let separator = adaptive(light: 0xCFD3C5, dark: 0x36443A, highLight: 0x828B76, highDark: 0x718A75,
                                    new: HomeTheme.Tone.border)
        /// ≥ 3:1 on every surface, sidebar, selection and pressed included (T-043 R-4).
        static let strongSeparator = adaptive(light: 0x777E6B, dark: 0x718A75, highLight: 0x5E6655, highDark: 0x8FA592,
                                    new: HomeTone(0x838383, 0x7C7C7C, high: (0x4A4A4A, 0xBDBDBD)))
        static let hoverBackground = adaptive(light: 0xE7EADB, dark: 0x1F2B23, new: HomeTheme.Tone.track)
        static let selectionBackground = adaptive(light: 0xE0E8CA, dark: 0x2C3B22, highLight: 0xCFDDAA, highDark: 0x3B502C,
                                    new: HomeTheme.Tone.hover)
        static let pressedBackground = adaptive(light: 0xD6DFC2, dark: 0x2A3A2E, new: HomeTheme.Tone.hover)
        /// Controls and inputs: raised buttons, sunken fields, quiet inset notes.
        static let controlBackground = adaptive(light: 0xFFFFFF, dark: 0x1B251E, new: HomeTheme.Tone.card)
        /// Edge of fields, checkboxes and raised buttons: ≥ 3:1 on the field and every surface, pressed included (déc. 3, T-043 R-4).
        static let controlBorder = adaptive(light: 0x777E6B, dark: 0x76887B, highLight: 0x666E5C, highDark: 0x8AA08E,
                                    new: HomeTone(0x838383, 0x7C7C7C, high: (0x4A4A4A, 0xBDBDBD)))
        /// The edge drawn around a button, a field and a set of segments. New interface: the soft line of the mock-up, their
        /// ground and their words tell them apart; with Increase Contrast, the same strong edge as before.
        static let controlEdge = adaptive(light: 0x777E6B, dark: 0x76887B, highLight: 0x666E5C, highDark: 0x8AA08E,
                                    new: HomeTone(0xDEDEDE, 0x383838, high: (0x4A4A4A, 0xBDBDBD)))
        static let controlEdgeHover = adaptive(light: 0x777E6B, dark: 0x718A75, highLight: 0x5E6655, highDark: 0x8FA592,
                                    new: HomeTone(0xBDBDBD, 0x585858, high: (0x4A4A4A, 0xBDBDBD)))
        static let fieldBackground = adaptive(light: 0xFFFFFF, dark: 0x0C120E, new: HomeTheme.Tone.well)
        static let insetBackground = adaptive(light: 0xEFEEE4, dark: 0x18211B, new: HomeTone(0xF4F4F4, 0x232323))
        static let segmentSelected = adaptive(light: 0xFFFFFF, dark: 0x2A3A2E, new: HomeTheme.Tone.thumb)
        static let segmentSelectedBorder = adaptive(light: 0xC9D0BC, dark: 0x3D5141, highLight: 0x666E5C, highDark: 0x8AA08E,
                                    new: HomeTheme.Tone.lineStrong)
        /// Off track: an empty well in both modes, so on (ink) and off read apart at a glance (R7, UI-17A). Light: a pale
        /// well, 15:1 against the ink on track; its 1 pt strongSeparator edge is ≥ 3:1 on page, card and inset (WCAG
        /// 1.4.11) and the white knob keeps a 4.2:1 edge on it (`switchKnobEdge`). Dark: a dark well, 12:1 against the on
        /// track; the strongSeparator edge keeps it ≥ 4.2:1 on every background (UI-14, écran 27) and the knob is 12:1.
        static let switchTrack = adaptive(light: 0xE4E7DB, dark: 0x1F2B23, new: HomeTone(0xDCDCDC, 0x3A3A3A))
        /// Hover of the off track: one step darker than the well in light, lighter in dark.
        static let switchTrackHover = adaptive(light: 0xD9DDCE, dark: 0x26332A, new: HomeTone(0xD0D0D0, 0x454545))
        static let switchKnob = adaptive(light: 0xFFFFFF, dark: 0xE6EDE7, new: HomeTone(0xFFFFFF, 0xF4F4F4))
        /// Edge of the off knob: light only (tertiary text, 4.6:1 on the pale well); the dark knob is 12:1 on its well.
        static let switchKnobEdge = Color(nsColor: NSColor(name: nil) { appearance in
            switch style(of: appearance) {
            case (dark: true, _): return .clear
            case (dark: false, _) where isNew: return LHTheme.rgb(0x5C5C5C)
            case (dark: false, high: true): return LHTheme.rgb(0x4C5747)
            case (dark: false, high: false): return LHTheme.rgb(0x5E6859)
            }
        })
        /// The padlock in a locked off knob: a fixed dark ink, the knob is pale in both modes.
        static let switchLock = adaptive(light: 0x4C5747, dark: 0x4C5747, new: HomeTone(0x4A4A4A, 0x4A4A4A))
        /// Increase Contrast only (R12b, WCAG 1.4.11): the 1 pt edge that outlines an empty track (engagement bars) and an
        /// inactive segment (stop-strength indicator), ≥ 3:1 on page, card and inset. Clear otherwise: normal mode is unchanged.
        static let idleMarkEdge = Color(nsColor: NSColor(name: nil) { appearance in
            switch style(of: appearance) {
            case (dark: true, high: true): return LHTheme.rgb(isNew ? 0xBDBDBD : 0x8FA592)
            case (dark: false, high: true): return LHTheme.rgb(isNew ? 0x4A4A4A : 0x5E6655)
            default: return .clear
            }
        })
        /// T-043 R-3: ≥ 4.6:1 on the field (and page/card), still clearly paler than typed text (text is 15:1 / 11:1).
        static let placeholder = adaptive(light: 0x666F61, dark: 0x828F85, highLight: 0x535D4F, highDark: 0xA3B1A6,
                                    new: HomeTheme.Tone.muted)
        /// Chart axes and the resting thread: quieter than secondary text, never body copy. T-043 R-1: ≥ 4.6:1 on
        /// every surface, pressed included, in both modes (it was 3.5:1 on dark selection).
        static let tertiaryText = adaptive(light: 0x5A6355, dark: 0x96A59B, highLight: 0x4C5747, highDark: 0xB1BEB4,
                                    new: HomeTone(0x686868, 0x979797, high: (0x3A3A3A, 0xCFCFCF)))
        /// The label of a disabled control (déc. 3, T-043 R-5): ≥ 3:1 on every surface (selection and pressed included), and
        /// clearly weaker than an active label (ink, 11–15:1). Drawn at full opacity, never faded.
        static let disabledText = adaptive(light: 0x6A7366, dark: 0x839489, highLight: 0x5E6859, highDark: 0x9AAA9E,
                                    new: HomeTone(0x7C7C7C, 0x868686, high: (0x5E5E5E, 0xA0A0A0)))
        /// A loading indicator (T-043 R-6): tinted like secondary text, ≥ 3:1 on every surface.
        static let progressTint = secondaryText

        /// The three states of active time, always in this order. Lime is work as the person
        /// defined it; time outside work is a calm periwinkle, never a warning; what is not
        /// classified yet stays neutral. Validated for colour-vision separation on both pages.
        static let workData = adaptive(light: 0x56701A, dark: 0xD3F35F, new: HomeTheme.Tone.lime)
        static let otherData = adaptive(light: 0x5A69C4, dark: 0x8497F2, new: HomeTheme.Tone.rest)
        static let unclassifiedData = adaptive(light: 0x8A9184, dark: 0x66766A, highLight: 0x6B7366, highDark: 0x93A396,
                                    new: HomeTheme.Tone.unclassified)

        // 4-point grid.
        static let pageInset: CGFloat = 32
        /// Space under the last block of every scrolling page (UI-sombre-25b: one value, not 40 and 48).
        static let pageBottomInset: CGFloat = 40
        static let sectionSpacing: CGFloat = 40
        static let cardInset: CGFloat = 16
        /// One corner per level: data marks, controls, groups.
        static let markRadius: CGFloat = 3
        static var controlRadius: CGFloat { isNew ? 6 : 8 }
        static var cardRadius: CGFloat { isNew ? HomeTheme.cardRadius : 12 }
        static var cardCorner: CGFloat { cardRadius }
        static let readableWidth: CGFloat = 760
        /// T-052 (18): the width of the pages that fill the window, Activité and Réglages alike.
        static let pageWidth: CGFloat = 1080

        /// One family, San Francisco. Character comes from scale and tight tracking, as on the site.
        static let heroFont = Font.system(size: 56, weight: .bold)
        static let heroTracking: CGFloat = -1.8
        /// New interface: the title of Accueil. A page title goes through `goalongPageTitle()`, which follows the switch.
        static var pageTitleFont: Font { isNew ? .system(size: 26, weight: .medium) : .system(size: 28, weight: .bold) }
        static let pageTitleTracking: CGFloat = -0.6
        static var sheetTitleFont: Font { isNew ? .system(size: 16, weight: .semibold) : .system(size: 22, weight: .bold) }
        static func figureFont(_ size: CGFloat) -> Font { .system(size: size, weight: .semibold) }
        /// A title set directly on the page, above content that has no frame.
        static let sectionTitleFont = Font.system(size: 17, weight: .semibold)
        /// The title of a group of controls, inside its surface.
        static let cardTitleFont = Font.system(size: 15, weight: .semibold)

        /// The site's curve for everything that changes state; one short spring for what
        /// answers a press.
        static let easeCurve = (x1: 0.2, y1: 0.8, x2: 0.2, y2: 1.0)
        static func ease(_ duration: Double) -> Animation {
            .timingCurve(easeCurve.x1, easeCurve.y1, easeCurve.x2, easeCurve.y2, duration: duration)
        }
        static let hover = ease(0.12)
        static let settleDuration = 0.24
        static let settle = ease(settleDuration)
        static let draw = ease(0.7)
        static let press = Animation.spring(response: 0.24, dampingFraction: 0.8)

        static func rgb(_ hex: UInt32) -> NSColor {
            NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255,
                    green: CGFloat((hex >> 8) & 255) / 255,
                    blue: CGFloat(hex & 255) / 255, alpha: 1)
        }

        /// Increase Contrast for the colour tokens: nil follows the Mac (Accessibility › Display › Increase contrast).
        /// SwiftUI hands a dynamic NSColor a plain Aqua or Dark Aqua appearance even under Increase Contrast, so the
        /// appearance alone never picks the high* values (R281-1). The gallery and the tests set it.
        static var increasedContrastOverride: Bool?

        /// Dark or light, and whether Increase Contrast is on, for one appearance.
        static func style(of appearance: NSAppearance) -> (dark: Bool, high: Bool) {
            // A high-contrast appearance by name, if a system ever hands one; on macOS 13+ even
            // `NSAppearance(named: .accessibilityHighContrastAqua)` is plain Aqua, so the Mac's setting decides.
            switch appearance.name {
            case .accessibilityHighContrastDarkAqua: return (true, true)
            case .accessibilityHighContrastAqua: return (false, true)
            default:
                return (appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua,
                        increasedContrastOverride ?? NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast)
            }
        }

        /// `new`: the tone of the new interface; nil keeps the colour (amber, green, violet, teal carry a meaning).
        private static func adaptive(light: UInt32, dark: UInt32,
                                     highLight: UInt32? = nil, highDark: UInt32? = nil, new: HomeTone?) -> Color {
            let old = HomeTone(light, dark, high: (highLight ?? light, highDark ?? dark)), new = new ?? old
            return Color(nsColor: NSColor(name: nil) { rgb((isNew ? new : old).hex(style(of: $0))) })
        }
    }
#endif
