#if os(macOS)
    import AppKit
    import SwiftUI

    /// Goalong's own control chrome, so forms read as one product instead of stock grey
    /// AppKit bezels on forest surfaces. Actions, roles, focus and accessibility stay native.

    /// The one manipulable surface: a tonal fill and a single hairline. No gradient, no rim,
    /// no shadow; depth comes from tone alone.
    struct GoalongSurface: View {
        var corner: CGFloat = LHTheme.cardRadius
        var fill: Color = LHTheme.cardBackground
        var increased = false
        var highlighted = false

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
            shape.fill(fill)
                .overlay(shape.strokeBorder(increased ? LHTheme.strongSeparator
                                            : highlighted ? LHTheme.controlEdge : LHTheme.separator, lineWidth: 1))
        }
    }

    /// The one disabled look of every button style (déc. 3, T-043 R-5, R281-3): a faint flat fill, no edge, so it reads
    /// as off next to a raised, edged secondary button or a lime primary one; its label is `LHTheme.disabledText`
    /// (≥ 3:1). A dashed edge stays for « add » chips only (« Tout le Mac + »), never for a disabled control.
    struct GoalongDisabledControlSurface: View {
        /// Share of `LHTheme.text` laid over the surface; the contrast test blends the same amount.
        static let fillOpacity = 0.05
        var corner: CGFloat = LHTheme.controlRadius
        var body: some View {
            RoundedRectangle(cornerRadius: corner, style: .continuous).fill(LHTheme.text.opacity(Self.fillOpacity))
        }
    }

    /// A count next to a title (« 1 284 »): always the French grouping, never a bare interpolation (R4d-20).
    struct GoalongRuleCount: View {
        let count: Int
        init(_ count: Int) { self.count = count }
        var body: some View {
            Text(GoalongUIFormat.number(count))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(LHTheme.secondaryText)
        }
    }

    /// Shared control heights so a primary and a secondary button always sit on one line.
    enum GoalongControlMetrics {
        static func height(_ size: ControlSize) -> CGFloat {
            switch size {
            case .mini: return 22
            case .small: return 26
            case .large: return 36
            default: return 30
            }
        }
        static func font(_ size: ControlSize) -> CGFloat {
            switch size {
            case .mini: return 11
            case .small: return 12
            case .large: return 14
            default: return 13
            }
        }
        static func inset(_ size: ControlSize) -> CGFloat {
            switch size {
            case .mini: return 8
            case .small: return 10
            case .large: return 18
            default: return 13
            }
        }
    }

    /// Quiet companion to `LHPrimaryButtonStyle`: raised forest surface, hairline border.
    struct LHSecondaryButtonStyle: ButtonStyle {
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.isFocused) private var isFocused
        @Environment(\.controlSize) private var controlSize
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.colorSchemeContrast) private var contrast
        @State private var isHovered = false

        func makeBody(configuration: Configuration) -> some View {
            let destructive = configuration.role == .destructive
            let shape = RoundedRectangle(cornerRadius: LHTheme.controlRadius, style: .continuous)
            configuration.label
                .font(.system(size: GoalongControlMetrics.font(controlSize), weight: .medium))
                .lineLimit(1)
                .padding(.horizontal, GoalongControlMetrics.inset(controlSize))
                .frame(minHeight: GoalongControlMetrics.height(controlSize))
                .foregroundStyle(!isEnabled ? LHTheme.disabledText : destructive ? LHTheme.danger : LHTheme.text)
                .background {
                    if isEnabled {
                        GoalongSurface(corner: LHTheme.controlRadius,
                                       fill: configuration.isPressed ? LHTheme.pressedBackground
                                           : isHovered ? LHTheme.hoverBackground : LHTheme.controlBackground,
                                       increased: contrast == .increased, highlighted: true)
                    } else {
                        GoalongDisabledControlSurface()
                    }
                }
                .overlay {
                    // A destructive action keeps a red edge, so it never looks like its neighbours (T-043 R-13).
                    if destructive && isEnabled { shape.strokeBorder(LHTheme.danger, lineWidth: 1) }
                }
                .overlay {
                    shape.strokeBorder(isFocused ? LHTheme.accent : .clear, lineWidth: 2).padding(-3)
                }
                .scaleEffect(configuration.isPressed && isEnabled && !reduceMotion ? 0.97 : 1)
                .contentShape(shape)
                .onHover { isHovered = $0 }
                .animation(reduceMotion ? nil : LHTheme.hover, value: isHovered)
                .animation(reduceMotion ? nil : LHTheme.press, value: configuration.isPressed)
        }
    }

    /// Third-rank actions and text links ("Modifier", "Voir les 12 usages"): accent text (≥ 4.5:1 in every
    /// appearance), no chrome at rest, so they read as links while lime stays the one filled action of a screen.
    /// The hover fill bleeds outside the layout bounds so the label stays on the text column.
    struct LHQuietButtonStyle: ButtonStyle {
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.isFocused) private var isFocused
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var isHovered = false

        func makeBody(configuration: Configuration) -> some View {
            let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
            configuration.label
                .fontWeight(.medium)
                .foregroundStyle(!isEnabled ? LHTheme.disabledText
                                 : configuration.role == .destructive ? LHTheme.danger : LHTheme.accent)
                .padding(.horizontal, 7).padding(.vertical, 4)
                .background(configuration.isPressed && isEnabled ? LHTheme.pressedBackground
                            : isHovered && isEnabled ? LHTheme.hoverBackground : .clear, in: shape)
                .overlay { shape.strokeBorder(isFocused ? LHTheme.accent : .clear, lineWidth: 2) }
                .contentShape(shape)
                .padding(.horizontal, -7).padding(.vertical, -4)
                .onHover { isHovered = $0 }
                .animation(reduceMotion ? nil : LHTheme.hover, value: isHovered)
        }
    }

    /// Small inline loading ring tinted `LHTheme.progressTint` (≥ 3:1), for "Préparation…" / "Recherche…" rows.
    /// The native macOS spinner ignores tint and is too faint on the light page (R-6). Static under Reduce Motion.
    struct GoalongSpinnerStyle: ProgressViewStyle {
        @Environment(\.controlSize) private var controlSize
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var turning = false

        func makeBody(configuration: Configuration) -> some View {
            let side: CGFloat = switch controlSize {
            case .mini: 10
            case .small: 14
            default: 18
            }
            Circle().trim(from: 0, to: 0.72)
                .stroke(LHTheme.progressTint, style: StrokeStyle(lineWidth: max(1.5, side / 7), lineCap: .round))
                .rotationEffect(.degrees(turning ? 360 : 0))
                .frame(width: side, height: side)
                .onAppearWhenShown {
                    guard !reduceMotion else { return }
                    withAnimation(.linear(duration: 1).repeatForever(autoreverses: false)) { turning = true }
                }
                .accessibilityElement()
                .accessibilityLabel("Chargement en cours")
                .accessibilityAddTraits(.updatesFrequently)
        }
    }

    /// One field chrome for single-line, multi-line and search inputs.
    struct GoalongFieldStyle: TextFieldStyle {
        /// A font and its line height, for a field whose text is not the standard 13 pt system text.
        /// Each case's `lineHeight` is the default line height of its `nsFont` and the height of an AppKit field in that
        /// font: a unit test checks every case. 15 and 16 pt system text fail (a 19 pt field for an 18 pt line).
        enum TextFont: CaseIterable {
            /// Type-to-stop challenge: 14 pt monospaced.
            case monospaced14
            /// Block list name: 14 pt semibold (15 pt drew its text half a point off).
            case semibold14
            /// Focus intent « Je fais… »: 17 pt medium.
            case medium17

            var font: Font {
                switch self {
                case .monospaced14: return .system(size: 14, design: .monospaced)
                case .semibold14: return .system(size: 14, weight: .semibold)
                case .medium17: return .system(size: 17, weight: .medium)
                }
            }

            /// The AppKit font that draws the same text.
            var nsFont: NSFont {
                switch self {
                case .monospaced14: return .monospacedSystemFont(ofSize: 14, weight: .regular)
                case .semibold14: return .systemFont(ofSize: 14, weight: .semibold)
                case .medium17: return .systemFont(ofSize: 17, weight: .medium)
                }
            }

            var lineHeight: CGFloat {
                switch self {
                case .monospaced14: return 17
                case .semibold14: return 17
                case .medium17: return 20
                }
            }
        }

        var textFont: TextFont?

        init(textFont: TextFont? = nil) { self.textFont = textFont }

        // swiftlint:disable:next identifier_name
        func _body(configuration: TextField<Self._Label>) -> some View {
            // The field keeps its own text height: a layout pass that offered it less (15 pt for 16) moved its text
            // half a point off, from one launch to the next (C final UI check).
            GoalongFieldChrome(textFont: textFont) { configuration.textFieldStyle(.plain).fixedSize(horizontal: false, vertical: true) }
        }
    }

    /// Wraps one focusable input (TextField, TextEditor) and draws its focus.
    struct GoalongFieldChrome<Content: View>: View {
        @FocusState private var focused: Bool
        private let content: Content
        private let textFont: GoalongFieldStyle.TextFont?

        init(textFont: GoalongFieldStyle.TextFont? = nil, @ViewBuilder content: () -> Content) {
            self.textFont = textFont
            self.content = content()
        }

        var body: some View {
            content
                .focused($focused)
                .modifier(GoalongFieldSurface(focused: focused, focus: { focused = true; FieldCursor.toTheEnd() }, textFont: textFont))
        }
    }

    /// Sunken field surface: hairline border, lime ring and halo when focused.
    struct GoalongFieldSurface: ViewModifier {
        var focused = false
        /// Clicks on the padding focus the field; clicks on the text stay with the field itself.
        var focus: () -> Void = {}
        /// Replaces the standard text font; the field's padding then fits that line height on whole points.
        var textFont: GoalongFieldStyle.TextFont?
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.controlSize) private var controlSize
        @Environment(\.colorSchemeContrast) private var contrast
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var hovered = false

        func body(content: Content) -> some View {
            let shape = RoundedRectangle(cornerRadius: LHTheme.controlRadius, style: .continuous)
            let small = controlSize == .small || controlSize == .mini
            let minHeight: CGFloat = small ? 26 : 34
            let top: CGFloat = small ? 5 : 8
            // A custom font keeps the top padding; the bottom takes what is left, so top + line + bottom fills the height.
            let bottom: CGFloat = textFont.map { max(top, minHeight - top - $0.lineHeight) } ?? (small ? 6 : 8)
            content
                .font(textFont?.font ?? .system(size: small ? 12 : 13))
                .padding(.horizontal, small ? 9 : 11)
                // A small field's line is 15 pt high: 5 + 15 + 6 fills its 26 pt, so the text starts on a whole point.
                // Centred, it started on a half point and drew half a point off from one launch to the next.
                .padding(.top, top).padding(.bottom, bottom)
                .frame(minHeight: minHeight)
                .background {
                    shape.fill(LHTheme.fieldBackground).onTapGesture(perform: focus)
                }
                .overlay {
                    shape.strokeBorder(focused ? LHTheme.accent
                                       : contrast == .increased || hovered ? LHTheme.controlEdgeHover : LHTheme.controlEdge,
                                       lineWidth: focused ? 1.5 : 1)
                        .allowsHitTesting(false)
                }
                .background { shape.fill(LHTheme.accent.opacity(focused ? 0.16 : 0)).padding(-3).allowsHitTesting(false) }
                .opacity(isEnabled ? 1 : 0.55)
                .contentShape(shape)
                .onHover { hovered = $0 }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: focused)
        }
    }

    extension View {
        /// A placeholder drawn by Goalong, in the placeholder colour, because the system one is
        /// not always told apart from typed text. Put it on a field that has the Goalong field style.
        func goalongPlaceholder(_ placeholder: String, isEmpty: Bool, alignment: Alignment = .leading,
                                font: Font = .system(size: 13), top: CGFloat = 0,
                                textFont: GoalongFieldStyle.TextFont? = nil) -> some View {
            // A field with a custom text font starts its line 8 pt from the top: the placeholder starts there too,
            // so typed text and placeholder share the same x and baseline.
            overlay(alignment: textFont == nil ? alignment : .topLeading) {
                if isEmpty && !placeholder.isEmpty {
                    Text(placeholder).font(textFont?.font ?? font).foregroundStyle(LHTheme.placeholder)
                        .padding(.horizontal, 11).padding(.top, textFont == nil ? top : 8)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
        }
    }

    extension View {
        /// Tab and Shift-Tab leave a long text, as they leave a field. Before macOS 14: Control-Tab, the system's own way.
        @ViewBuilder func goalongTabLeaves() -> some View {
            if #available(macOS 14, *) {
                onKeyPress(phases: .down) { press in
                    let back = press.key.character == "\u{19}" || (press.key == .tab && press.modifiers.contains(.shift))
                    guard back || press.key == .tab, press.modifiers.isSubset(of: .shift), let window = NSApp.currentEvent?.window ?? NSApp.keyWindow else { return .ignored }
                    if back { window.selectPreviousKeyView(nil) } else { window.selectNextKeyView(nil) }
                    return .handled
                }
            } else { self }
        }
    }

    /// TextEditor with the same chrome and an in-field placeholder.
    struct GoalongTextArea: View {
        @Binding var text: String
        var placeholder = ""
        var minHeight: CGFloat = 72

        var body: some View {
            GoalongFieldChrome {
                TextEditor(text: $text).goalongTabLeaves()
                    .scrollContentBackground(.hidden)
                    .padding(.horizontal, -5)
                    .padding(.vertical, -1)
                    .frame(minHeight: minHeight)
                    .overlay(alignment: .topLeading) {
                        if text.isEmpty && !placeholder.isEmpty {
                            Text(placeholder).foregroundStyle(LHTheme.placeholder)
                                .padding(.top, 1).allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
            }
        }
    }

    /// Lot 2b: the least hit sizes of small controls (points 16, 19).
    enum GoalongHitTarget {
        static let clearButton: CGFloat = 24
        static let listLink: CGFloat = 28
    }

    /// Lot 2b (19): the link under a list (« Voir les 9 usages »): one size, one alignment, a 28 pt target.
    struct GoalongListLink: View {
        let title: String
        let action: () -> Void
        var identifier: String?

        init(_ title: String, identifier: String? = nil, action: @escaping () -> Void) {
            self.title = title
            self.identifier = identifier
            self.action = action
        }

        var body: some View {
            Button(action: action) {
                Text(title).frame(minHeight: GoalongHitTarget.listLink - 8, alignment: .leading)
            }
            .buttonStyle(LHQuietButtonStyle()).font(.system(size: 13))
            .accessibilityIdentifier(identifier ?? "")
        }
    }

    /// Search input: glass, field and a clear button once something is typed.
    struct GoalongSearchField: View {
        let prompt: String
        @Binding var text: String
        var accessibilityLabel: String?
        var identifier: String?
        var trailing: String?
        /// A change of this number puts the cursor in the field (⌘F).
        var focusRequest = 0
        @FocusState private var focused: Bool

        init(_ prompt: String, text: Binding<String>, accessibilityLabel: String? = nil,
             identifier: String? = nil, trailing: String? = nil, focusRequest: Int = 0) {
            self.focusRequest = focusRequest
            self.prompt = prompt
            _text = text
            self.accessibilityLabel = accessibilityLabel
            self.identifier = identifier
            self.trailing = trailing
        }

        var body: some View {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .medium))
                    .foregroundStyle(LHTheme.secondaryText).accessibilityHidden(true)
                TextField(prompt, text: $text).textFieldStyle(.plain).focused($focused)
                    // Its own text height, as in GoalongFieldStyle: a layout pass that offers 17 pt for a 16 pt line sizes the field from another font.
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(accessibilityLabel ?? prompt)
                    .accessibilityIdentifier(identifier ?? "")
                    // Lot 2b (16): Échap empties a filled field; with nothing typed the key goes on (back from a page).
                    .onExitCommand { if !text.isEmpty { text = "" } }
                if !text.isEmpty {
                    Button { text = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(LHTheme.secondaryText)
                            .frame(width: GoalongHitTarget.clearButton, height: GoalongHitTarget.clearButton)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel("Effacer la recherche").help("Effacer la recherche (Échap)")
                        // The target is 24 pt; the field keeps its height.
                        .padding(-(GoalongHitTarget.clearButton - 14) / 2)
                }
                if let trailing {
                    Text(trailing).font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText).fixedSize()
                }
            }
            .modifier(GoalongFieldSurface(focused: focused, focus: { focused = true; FieldCursor.toTheEnd() }))
            .onChange(of: focusRequest) { _ in focused = true }
        }
    }

    /// Brand switch: the same corner family as buttons and fields, ink track and page-coloured knob
    /// when on, an empty edged well when off. Lime stays for the one main action of the screen. A locked switch
    /// (déc. 13, T-043 R-9) still shows its real position, solid, with a padlock beside it; never a padlock alone.
    /// A real Button underneath keeps keyboard focus and Space activation.
    struct GoalongSwitch: View {
        @Binding var isOn: Bool
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.controlSize) private var controlSize
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        /// VoiceOver value of a locked switch: its state, then that it is locked.
        static func lockedAccessibilityValue(isOn: Bool) -> String {
            isOn ? "Activé, verrouillé" : "Désactivé, verrouillé"
        }

        /// Off when a `GoalongSwitchStyle` toggle already says « verrouillé » in its own representation: the value is
        /// set once (R281-6).
        var speaksLockedValue = true

        var body: some View {
            let small = controlSize == .small || controlSize == .mini
            // The padlock sits in the knob (`GoalongSwitchButtonStyle`): same size locked or not, so the controls beside
            // it never move (R281-6).
            Button {
                withAnimation(reduceMotion ? nil : LHTheme.press) { isOn.toggle() }
            } label: { EmptyView() }
                .buttonStyle(GoalongSwitchButtonStyle(isOn: isOn, small: small))
                .modifier(GoalongLockedSwitchAccessibility(locked: !isEnabled && speaksLockedValue, isOn: isOn))
        }
    }

    /// A locked switch says its state then « verrouillé »; an enabled one keeps the native value.
    private struct GoalongLockedSwitchAccessibility: ViewModifier {
        let locked: Bool
        let isOn: Bool
        func body(content: Content) -> some View {
            if locked {
                content.accessibilityElement(children: .combine)
                    .accessibilityValue(GoalongSwitch.lockedAccessibilityValue(isOn: isOn))
            } else {
                content
            }
        }
    }

    private struct GoalongSwitchButtonStyle: ButtonStyle {
        let isOn: Bool
        let small: Bool
        @Environment(\.isFocused) private var isFocused
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.colorSchemeContrast) private var contrast
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.goalongNewLook) private var newLook
        @State private var hovered = false

        private var trackFill: Color {
            switch (isOn, isEnabled) {
            case (true, true): return hovered ? LHTheme.text.opacity(0.82) : LHTheme.text
            // Locked on (T-043 R-9): a full track in secondary ink (≥ 5:1 on every surface); full reads as on.
            case (true, false): return LHTheme.secondaryText
            // Off, locked or not: the same empty well with its solid ≥ 3:1 edge, knob on the leading side.
            case (false, _): return hovered && isEnabled ? LHTheme.switchTrackHover : LHTheme.switchTrack
            }
        }

        private var knobFill: Color {
            isOn ? LHTheme.pageBackground : LHTheme.switchKnob
        }

        @ViewBuilder func makeBody(configuration: Configuration) -> some View {
            if newLook { pill(configuration) } else { squared(configuration) }
        }

        /// The switch of the mock-up: a capsule and a round knob, no line around it but with Increase Contrast.
        private func pill(_ configuration: Configuration) -> some View {
            let width: CGFloat = small ? 30 : 34, height: CGFloat = small ? 18 : 20, knob = height - 4
            let stretch: CGFloat = configuration.isPressed && !reduceMotion ? 3 : 0
            return ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule(style: .continuous).fill(trackFill)
                if contrast == .increased { Capsule(style: .continuous).strokeBorder(LHTheme.strongSeparator, lineWidth: 1) }
                Capsule(style: .continuous).fill(knobFill).shadow(color: HomeTheme.shadow, radius: 1, y: 1)
                    .overlay {
                        if !isEnabled {
                            Image(systemName: "lock.fill").font(.system(size: small ? 7 : 8, weight: .bold))
                                .foregroundStyle(isOn ? LHTheme.secondaryText : LHTheme.switchLock).accessibilityHidden(true)
                        }
                    }
                    .frame(width: knob + stretch, height: knob).padding(.horizontal, 2)
            }
            .frame(width: width, height: height)
            .overlay { Capsule(style: .continuous).strokeBorder(isFocused ? LHTheme.accent : .clear, lineWidth: 2).padding(-3) }
            .contentShape(Capsule())
            .onHover { hovered = $0 }
            .animation(reduceMotion ? nil : LHTheme.press, value: configuration.isPressed)
            .animation(reduceMotion ? nil : LHTheme.hover, value: hovered)
        }

        private func squared(_ configuration: Configuration) -> some View {
            let width: CGFloat = small ? 30 : 36, height: CGFloat = small ? 18 : 22
            let knob = height - 6
            let radius = height * 0.32
            let track = RoundedRectangle(cornerRadius: radius, style: .continuous)
            // The knob stretches toward its destination while pressed, like a finger pushing it.
            let stretch: CGFloat = configuration.isPressed && !reduceMotion ? 4 : 0
            return ZStack(alignment: isOn ? .trailing : .leading) {
                track.fill(trackFill)
                if !isOn || contrast == .increased {
                    // The off track keeps a solid ≥ 3:1 edge (WCAG 1.4.11), locked or not: never dashed (T-043 R-9).
                    track.strokeBorder(LHTheme.strongSeparator, lineWidth: 1)
                }
                RoundedRectangle(cornerRadius: radius - 2.5, style: .continuous)
                    .fill(knobFill)
                    .overlay {
                        if !isOn {
                            // The white off knob on the pale light well: a 1 pt edge, 4.6:1 (clear in dark, UI-17A).
                            RoundedRectangle(cornerRadius: radius - 2.5, style: .continuous)
                                .strokeBorder(LHTheme.switchKnobEdge, lineWidth: 1)
                        }
                    }
                    .overlay {
                        if !isEnabled {
                            // Locked (déc. 13): a padlock in the knob, the switch keeps its size and position. On the
                            // on knob (page colour) secondary ink ≥ 5:1; on the pale off knob a fixed dark ink ≥ 4.5:1.
                            Image(systemName: "lock.fill").font(.system(size: small ? 7 : 8, weight: .bold))
                                .foregroundStyle(isOn ? LHTheme.secondaryText : LHTheme.switchLock)
                                .accessibilityHidden(true)
                        }
                    }
                    .frame(width: knob + stretch, height: knob)
                    .padding(.horizontal, 3)
            }
            .frame(width: width, height: height)
            .overlay { RoundedRectangle(cornerRadius: radius + 3, style: .continuous)
                .strokeBorder(isFocused ? LHTheme.accent : .clear, lineWidth: 2).padding(-3) }
            .contentShape(track)
            .onHover { hovered = $0 }
            .animation(reduceMotion ? nil : LHTheme.press, value: configuration.isPressed)
            .animation(reduceMotion ? nil : LHTheme.hover, value: hovered)
        }
    }

    enum GoalongSwitchLayout { case row, inline, switchOnly }

    /// `.row`: label on the leading edge, switch on a shared trailing edge (settings rows).
    /// `.inline`: label then switch. `.switchOnly`: the label only names it for accessibility.
    struct GoalongSwitchStyle: ToggleStyle {
        var layout: GoalongSwitchLayout = .row
        func makeBody(configuration: Configuration) -> some View {
            GoalongSwitchToggle(configuration: configuration, layout: layout)
        }
    }

    private struct GoalongSwitchToggle: View {
        let configuration: ToggleStyleConfiguration
        let layout: GoalongSwitchLayout
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            Group {
                switch layout {
                case .switchOnly:
                    GoalongSwitch(isOn: configuration.$isOn, speaksLockedValue: false)
                case .inline:
                    HStack(spacing: 8) {
                        label
                        GoalongSwitch(isOn: configuration.$isOn, speaksLockedValue: false)
                    }
                case .row:
                    HStack(alignment: .center, spacing: 0) {
                        // Lot 2b (21): the 16 pt between the label and the switch belongs to the label's click zone.
                        label.frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 16)
                            .contentShape(Rectangle())
                            .onTapGesture { if isEnabled { configuration.isOn.toggle() } }
                        GoalongSwitch(isOn: configuration.$isOn, speaksLockedValue: false)
                    }
                }
            }
            .accessibilityRepresentation {
                if isEnabled {
                    Toggle(isOn: configuration.$isOn) { configuration.label }
                } else {
                    Toggle(isOn: configuration.$isOn) { configuration.label }
                        .accessibilityValue(GoalongSwitch.lockedAccessibilityValue(isOn: configuration.isOn))
                }
            }
        }

        private var label: some View {
            configuration.label
                .fixedSize(horizontal: false, vertical: true)
                .opacity(isEnabled ? 1 : 0.55)
                .contentShape(Rectangle())
                .onTapGesture { if isEnabled { configuration.isOn.toggle() } }
        }
    }

    extension ToggleStyle where Self == GoalongSwitchStyle {
        static var goalongSwitch: GoalongSwitchStyle { GoalongSwitchStyle() }
        static var goalongSwitchInline: GoalongSwitchStyle { GoalongSwitchStyle(layout: .inline) }
        static var goalongSwitchOnly: GoalongSwitchStyle { GoalongSwitchStyle(layout: .switchOnly) }
    }

    /// Checkbox in the control family: a small sunken box, lime with an ink check when on.
    /// The whole label toggles it; assistive technologies see a native toggle.
    /// `ink`: an ink box with a page-coloured check, for long lists of choices where lime would stop being rare.
    struct GoalongCheckboxStyle: ToggleStyle {
        var ink = false
        func makeBody(configuration: Configuration) -> some View {
            Button { configuration.isOn.toggle() } label: { configuration.label }
                .buttonStyle(GoalongCheckboxButtonStyle(isOn: configuration.isOn, ink: ink))
                .accessibilityRepresentation {
                    Toggle(isOn: configuration.$isOn) { configuration.label }
                }
        }
    }

    private struct GoalongCheckboxButtonStyle: ButtonStyle {
        let isOn: Bool
        var ink = false
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.isFocused) private var isFocused
        @Environment(\.colorSchemeContrast) private var contrast
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var hovered = false

        func makeBody(configuration: Configuration) -> some View {
            let box = RoundedRectangle(cornerRadius: 4.5, style: .continuous)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                ZStack {
                    box.fill(!isOn ? LHTheme.fieldBackground
                             : ink ? (hovered && isEnabled ? LHTheme.text.opacity(0.82) : LHTheme.text)
                             : (hovered && isEnabled ? LHTheme.actionHover : LHTheme.actionBackground))
                    if !isOn {
                        box.strokeBorder(contrast == .increased || hovered ? LHTheme.strongSeparator : LHTheme.controlBorder)
                    } else {
                        GoalongCheckShape()
                            .stroke(ink ? LHTheme.pageBackground : LHTheme.onAccent, style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                            .padding(4)
                    }
                }
                .frame(width: 16, height: 16)
                .overlay { RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(isFocused ? LHTheme.accent : .clear, lineWidth: 2).padding(-3) }
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.9 : 1)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 3 }
                configuration.label.fixedSize(horizontal: false, vertical: true)
            }
            .opacity(isEnabled ? 1 : 0.5)
            .contentShape(Rectangle())
            .onHover { hovered = $0 }
            .animation(reduceMotion ? nil : LHTheme.press, value: configuration.isPressed)
            .animation(reduceMotion ? nil : LHTheme.hover, value: isOn)
        }
    }

    extension ToggleStyle where Self == GoalongCheckboxStyle {
        static var goalongCheckbox: GoalongCheckboxStyle { GoalongCheckboxStyle() }
        static var goalongCheckboxInk: GoalongCheckboxStyle { GoalongCheckboxStyle(ink: true) }
    }

    /// Segmented choice drawn in Goalong's surfaces; the selected segment is raised.
    struct GoalongSegmentedControl<Value: Hashable>: View {
        let label: String
        @Binding var selection: Value
        let options: [Value]
        let title: (Value) -> String
        var fills = false
        /// False only where the value drives a whole page read (Activité's period): the content changes without
        /// animation and only the pill slides. Elsewhere the content keeps its animated change (R13c).
        var animatesContent = true
        /// Why an option cannot be chosen here: it stays shown, greyed, with its reason as help (T-050 A1-4).
        var unavailable: (Value) -> String? = { _ in nil }

        init(_ label: String, selection: Binding<Value>, options: [Value], fills: Bool = false,
             animatesContent: Bool = true, unavailable: @escaping (Value) -> String? = { _ in nil },
             title: @escaping (Value) -> String) {
            self.label = label
            _selection = selection
            self.options = options
            self.fills = fills
            self.animatesContent = animatesContent
            self.unavailable = unavailable
            self.title = title
        }

        @Namespace private var pill
        /// While set, the raised pill stays on this value; then it slides to `selection`.
        @State private var pillHold: Value?
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            HStack(spacing: 2) {
                ForEach(options, id: \.self) { option in
                    let selected = selection == option
                    Button {
                        choose(option)
                    } label: {
                        Text(title(option)).lineLimit(1)
                            .frame(maxWidth: fills ? .infinity : nil)
                    }
                    .buttonStyle(GoalongSegmentStyle(selected: selected, unavailable: unavailable(option) != nil && !selected))
                    .disabled(unavailable(option) != nil && !selected)
                    .help(unavailable(option) ?? "")
                    .accessibilityHint(unavailable(option) ?? "")
                    // The raised pill slides between segments instead of jumping.
                    .background {
                        if (pillHold ?? selection) == option {
                            GoalongSurface(corner: LHTheme.controlRadius - 2, fill: LHTheme.segmentSelected, highlighted: true)
                                .matchedGeometryEffect(id: "selection", in: pill)
                        }
                    }
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(2)
            .background(LHTheme.insetBackground, in: RoundedRectangle(cornerRadius: LHTheme.controlRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: LHTheme.controlRadius, style: .continuous).strokeBorder(LHTheme.controlEdge))
            .fixedSize(horizontal: !fills, vertical: true)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(label)
        }

        /// With `animatesContent`, the value and everything it changes move with the settle animation. Without it
        /// (R13a), the new value goes out without an animated transaction, so a whole page does not animate its new
        /// data, and the pill slides on the next turn of the main loop. R13c: the ~300 ms read delay seen in R13a came
        /// from the window's SwiftUI sizing (`DashboardWindowController.hostingSizing`), not from this transaction.
        private func choose(_ option: Value) {
            guard option != selection else { return }
            guard !animatesContent else {
                withAnimation(reduceMotion ? nil : LHTheme.settle) { selection = option }
                return
            }
            if !reduceMotion { pillHold = selection }
            selection = option
            guard !reduceMotion else { return }
            DispatchQueue.main.async {
                withAnimation(LHTheme.settle) { pillHold = nil }
            }
        }
    }

    private struct GoalongSegmentStyle: ButtonStyle {
        let selected: Bool
        /// A choice this screen does not allow: struck through, so it never looks like a choice (no fade: contrast stays ≥ 4.5:1).
        var unavailable = false
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.controlSize) private var controlSize
        @Environment(\.isFocused) private var isFocused
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var hovered = false

        func makeBody(configuration: Configuration) -> some View {
            let shape = RoundedRectangle(cornerRadius: LHTheme.controlRadius - 2, style: .continuous)
            let small = controlSize == .small || controlSize == .mini
            configuration.label
                .strikethrough(unavailable)
                .font(.system(size: small ? 12 : 13, weight: selected ? .semibold : .medium))
                .padding(.horizontal, small ? 10 : 14)
                .frame(minHeight: small ? 22 : 26)
                .foregroundStyle(selected && isEnabled ? LHTheme.text : hovered && isEnabled ? LHTheme.text.opacity(0.85) : LHTheme.secondaryText)
                .background(!selected && hovered && isEnabled ? LHTheme.hoverBackground.opacity(0.6) : .clear, in: shape)
                .overlay { shape.strokeBorder(isFocused ? LHTheme.accent : .clear, lineWidth: 2) }
                // Disabled: no extra fade. Every label, the selected one too, is secondary text (≥ 4.5:1); the raised pill marks the choice (UI-16A, 5).
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
                .contentShape(shape)
                .onHover { hovered = $0 }
                .animation(reduceMotion ? nil : LHTheme.hover, value: hovered)
                .animation(reduceMotion ? nil : LHTheme.press, value: configuration.isPressed)
        }
    }

    /// A field with its own label, an optional one-line help, and a longer explanation
    /// kept behind an info button rather than printed under the label.
    struct GoalongFormField<Field: View>: View {
        let title: String
        var detail: String?
        var help: String?
        @ViewBuilder var field: () -> Field

        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(title).font(.system(size: 13, weight: .medium))
                        if let help { GoalongHelpButton(text: help) }
                    }
                    if let detail {
                        Text(detail).font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                field()
            }
        }
    }

    /// The one alert surface of the app (T-043 R-7): a yellow (`LHTheme.warning`) wash, stronger in light
    /// (14 %, was 8 %), and a 1 pt edge of the same tint in dark and with Increase Contrast. `corner == nil` is a
    /// full-width strip (page banner): the edge is drawn on its top. Text on it stays ink or secondary (≥ 4.6:1),
    /// the glyph in the tint (≥ 4:1).
    struct GoalongAlertSurface: ViewModifier {
        var tint: Color = LHTheme.warning
        var corner: CGFloat? = LHTheme.controlRadius
        @Environment(\.colorScheme) private var scheme
        @Environment(\.colorSchemeContrast) private var contrast

        func body(content: Content) -> some View {
            let fill = tint.opacity(scheme == .dark ? 0.10 : 0.14)
            let edge = scheme == .dark || contrast == .increased ? tint : Color.clear
            if let corner {
                let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
                content.background(fill, in: shape).overlay(shape.strokeBorder(edge, lineWidth: 1))
            } else {
                content.background(fill)
                    .overlay(alignment: .top) { Rectangle().fill(edge).frame(height: 1).accessibilityHidden(true) }
            }
        }
    }

    extension View {
        /// The shared alert block (T-043 R-7); see `GoalongAlertSurface`.
        func goalongAlertSurface(tint: Color = LHTheme.warning, corner: CGFloat? = LHTheme.controlRadius) -> some View {
            modifier(GoalongAlertSurface(tint: tint, corner: corner))
        }
    }

    /// Secondary information (privacy, scope, limits) as one deliberate, quiet block
    /// instead of loose paragraphs of fine print. A warning tints the glyph and the block, never the text
    /// (DESIGN §9, UI-16A): the sentence stays in ink and readable.
    struct GoalongNote: View {
        enum Tone { case neutral, privacy, warning }
        let text: String
        var symbol: String?
        var tone: Tone = .neutral
        /// Lot 2b (15): a note that can be closed shows a « Fermer » cross (24 pt target).
        var onDismiss: (() -> Void)?

        init(_ text: String, symbol: String? = nil, tone: Tone = .neutral, onDismiss: (() -> Void)? = nil) {
            self.text = text
            self.symbol = symbol
            self.tone = tone
            self.onDismiss = onDismiss
        }

        private var tint: Color {
            switch tone {
            case .neutral: return LHTheme.secondaryText
            case .privacy: return LHTheme.accent
            case .warning: return LHTheme.warning
            }
        }

        var body: some View {
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                Image(systemName: symbol ?? (tone == .privacy ? "lock" : tone == .warning ? "exclamationmark.triangle" : "info.circle"))
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(tint)
                    .frame(width: 14).accessibilityHidden(true)
                Text(text).font(.system(size: 12)).foregroundStyle(tone == .warning ? LHTheme.text : LHTheme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let onDismiss {
                    Button(action: onDismiss) {
                        Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(LHTheme.secondaryText)
                            .frame(width: GoalongHitTarget.clearButton, height: GoalongHitTarget.clearButton)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).padding(-6)
                    .accessibilityLabel("Fermer").help("Fermer")
                    .accessibilityIdentifier("note-close")
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .modifier(GoalongNoteBackground(warning: tone == .warning))
        }
    }

    /// Inset block for a neutral note or banner; the shared alert surface for a warning (T-043 R-7).
    private struct GoalongNoteBackground: ViewModifier {
        let warning: Bool
        func body(content: Content) -> some View {
            if warning {
                content.goalongAlertSurface()
            } else {
                content.background(LHTheme.insetBackground,
                                   in: RoundedRectangle(cornerRadius: LHTheme.controlRadius, style: .continuous))
            }
        }
    }

    /// A standing explanation at the top of a tool page: neutral glyph, a title, one or two
    /// sentences and an optional trailing control. Same quiet block as `GoalongNote`.
    struct GoalongBanner<Trailing: View>: View {
        /// Neutral or warning (DESIGN §9): a warning tints the glyph and the block, never the text.
        enum Tone { case neutral, warning }
        let symbol: String
        let title: String
        let detail: String
        var tone: Tone = .neutral
        @ViewBuilder var trailing: () -> Trailing

        var body: some View {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: symbol).font(.system(size: 14, weight: .medium))
                    .foregroundStyle(tone == .warning ? LHTheme.warning : LHTheme.secondaryText)
                    .frame(width: 22, height: 18).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 13, weight: .semibold))
                    // On the warning wash the detail stays in ink, like GoalongNote (≥ 13:1).
                    Text(detail).font(.system(size: 12))
                        .foregroundStyle(tone == .warning ? LHTheme.text : LHTheme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                trailing()
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .modifier(GoalongNoteBackground(warning: tone == .warning))
        }
    }

    extension GoalongBanner where Trailing == EmptyView {
        init(symbol: String, title: String, detail: String, tone: Tone = .neutral) {
            self.init(symbol: symbol, title: title, detail: detail, tone: tone) { EmptyView() }
        }
    }

    private struct GoalongControlSurface: ViewModifier {
        @Environment(\.colorSchemeContrast) private var contrast
        func body(content: Content) -> some View {
            content
                .background(LHTheme.controlBackground, in: RoundedRectangle(cornerRadius: LHTheme.controlRadius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: LHTheme.controlRadius, style: .continuous)
                    .strokeBorder(contrast == .increased ? LHTheme.controlEdgeHover : LHTheme.controlEdge))
        }
    }

    /// Date or time field: one Goalong frame. The AppKit picker inside loses its own bezel and background, so the
    /// field never shows a grey AppKit box within the Goalong one.
    private struct GoalongDateFieldModifier: ViewModifier {
        let label: String?
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.colorSchemeContrast) private var contrast
        @State private var hovered = false

        func body(content: Content) -> some View {
            let shape = RoundedRectangle(cornerRadius: LHTheme.controlRadius, style: .continuous)
            HStack(spacing: 8) {
                if let label { Text(label).font(.system(size: 13)) }
                content.labelsHidden().datePickerStyle(.field).fixedSize()
                    .background(BorderlessDatePickerProbe().allowsHitTesting(false))
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    .frame(minHeight: 28)
                    .background(LHTheme.fieldBackground, in: shape)
                    .overlay(shape.strokeBorder(contrast == .increased || hovered ? LHTheme.controlEdgeHover
                                                : LHTheme.controlEdge).allowsHitTesting(false))
                    .opacity(isEnabled ? 1 : 0.55)
                    .onHover { hovered = $0 }
            }
        }
    }

    /// Finds the AppKit date picker drawn under it and removes its bezel and background.
    private struct BorderlessDatePickerProbe: NSViewRepresentable {
        func makeNSView(context: Context) -> ProbeView { ProbeView() }
        func updateNSView(_ view: ProbeView, context: Context) { view.strip() }

        final class ProbeView: NSView {
            override func viewDidMoveToWindow() {
                super.viewDidMoveToWindow()
                strip()
                DispatchQueue.main.async { [weak self] in self?.strip() }
            }

            override func layout() {
                super.layout()
                strip()
            }

            func strip() {
                guard window != nil else { return }
                let frame = convert(bounds, to: nil).insetBy(dx: -2, dy: -2)
                var container = superview
                for _ in 0..<4 where container != nil {
                    if let parent = container, strip(in: parent, within: frame) { return }
                    container = container?.superview
                }
            }

            private func strip(in view: NSView, within frame: NSRect) -> Bool {
                if let picker = view as? NSDatePicker, frame.intersects(picker.convert(picker.bounds, to: nil)) {
                    if picker.isBezeled { picker.isBezeled = false }
                    if picker.isBordered { picker.isBordered = false }
                    if picker.drawsBackground { picker.drawsBackground = false }
                    return true
                }
                return view.subviews.contains { strip(in: $0, within: frame) }
            }
        }
    }

    /// Pop-up menu for one choice among several, drawn on the Goalong control surface instead of the AppKit bezel.
    /// VoiceOver reads the title as the label and the current choice as the value, like the native Picker.
    struct GoalongMenuPicker<Value: Hashable>: View {
        let title: String
        @Binding var selection: Value
        let options: [(Value, String)]
        @Environment(\.isEnabled) private var isEnabled

        init(_ title: String, selection: Binding<Value>, options: [(Value, String)]) {
            self.title = title
            self._selection = selection
            self.options = options
        }

        var body: some View {
            Menu {
                ForEach(options.indices, id: \.self) { index in
                    let option = options[index]
                    Button { selection = option.0 } label: {
                        if option.0 == selection { Label(option.1, systemImage: "checkmark") } else { Text(option.1) }
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    // Locked: the current value stays readable in secondary text (≥ 4.5:1), only the chevron fades (UI-14, 24/44).
                    Text(Self.selectedLabel(selection, in: options) ?? title).font(.system(size: 13)).lineLimit(1)
                        .foregroundStyle(isEnabled ? LHTheme.text : LHTheme.secondaryText)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(LHTheme.secondaryText).opacity(isEnabled ? 1 : 0.5).accessibilityHidden(true)
                }
                .padding(.horizontal, 10).frame(minHeight: 28)
                .goalongControlSurface()
                .contentShape(Rectangle())
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel(title)
            .accessibilityValue(Self.selectedLabel(selection, in: options) ?? "")
        }

        nonisolated static func selectedLabel(_ selection: Value, in options: [(Value, String)]) -> String? {
            options.first { $0.0 == selection }?.1
        }
    }

    private struct RowHoveredKey: EnvironmentKey { static let defaultValue = false }
    extension EnvironmentValues {
        /// Set by row buttons so their chevron can lean toward where the row leads.
        var goalongRowHovered: Bool {
            get { self[RowHoveredKey.self] }
            set { self[RowHoveredKey.self] = newValue }
        }
    }

    /// Trailing chevron of a navigation row; it steps forward while the row is hovered.
    struct GoalongRowChevron: View {
        var size: CGFloat = 11
        @Environment(\.goalongRowHovered) private var hovered
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            Image(systemName: "chevron.right").font(.system(size: size, weight: .semibold))
                .foregroundStyle(hovered ? LHTheme.accent : LHTheme.secondaryText)
                .offset(x: hovered && !reduceMotion ? 3 : 0)
                .animation(reduceMotion ? nil : LHTheme.press, value: hovered)
                .accessibilityHidden(true)
        }
    }

    private struct NumericTransition: ViewModifier {
        func body(content: Content) -> some View {
            if #available(macOS 14.0, *) { content.contentTransition(.numericText()) } else { content }
        }
    }

    extension View {
        /// Figures roll to their new value instead of blinking when the day changes.
        func goalongNumericTransition() -> some View { modifier(NumericTransition()) }

        /// Raised surface shared by grouped controls (day stepper, segmented groups).
        func goalongControlSurface() -> some View { modifier(GoalongControlSurface()) }

        /// Date or time field in the Goalong field surface. The label, when given, sits left of the field; without one the
        /// picker keeps its title for VoiceOver only.
        func goalongDateField(label: String? = nil) -> some View { modifier(GoalongDateFieldModifier(label: label)) }

        /// Goalong control chrome for a window, sheet or panel root. Explicit styles still win.
        func goalongControls() -> some View {
            buttonStyle(LHSecondaryButtonStyle())
                .toggleStyle(.goalongCheckbox)
                .textFieldStyle(GoalongFieldStyle())
                .environment(\.locale, GoalongUIFormat.locale)
                .goalongMotion()
                .modifier(GoalongLookFollower())
        }
    }

    /// The bar under a sheet's content: full width, flush with the bottom edge, one hairline above.
    /// Cancel sits first, the one primary action last; a short reason may sit between them (DESIGN §9).
    struct GoalongSheetFooter<Content: View>: View {
        var inset: CGFloat = 24
        private let content: Content
        init(inset: CGFloat = 24, @ViewBuilder content: () -> Content) {
            self.inset = inset
            self.content = content()
        }

        var body: some View {
            VStack(spacing: 0) {
                Rectangle().fill(LHTheme.separator).frame(height: 1)
                HStack(spacing: 12) { content }
                    .padding(.horizontal, inset).padding(.vertical, 16)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity)
            .background(LHTheme.cardBackground)
        }
    }

    /// The scrolling body of a sheet with a footer: exactly the content's height, at most `cap`, from the first layout on
    /// and each time the content changes. A height read after the first layout came too late (the sheet kept its cap: half
    /// of it was empty), and a body with no limit upwards kept the sheet from following its content.
    struct GoalongSheetScroll<Content: View>: View {
        let cap: CGFloat
        private let content: Content
        init(cap: CGFloat, @ViewBuilder content: () -> Content) {
            self.cap = cap
            self.content = content()
        }

        var body: some View {
            // Laid out after the title and the foot of the sheet: they keep their height in a short window.
            GoalongSheetScrollLayout(cap: cap) { ScrollView { content } }.layoutPriority(-1)
        }
    }

    struct GoalongSheetScrollLayout: Layout {
        let cap: CGFloat
        /// Below this height the body no longer shrinks: a few lines stay readable.
        static let floor: CGFloat = 120

        static func height(content: CGFloat, cap: CGFloat, offered: CGFloat?) -> CGFloat {
            let full = min(content, cap)
            // Nothing offered = « the least you need »: the height of the content. A sheet grows only when its least does; else
            // a line added under a form (« Écris ce que tu veux faire. ») stays under the fold.
            guard let offered, offered > 0 else { return full }
            return min(full, max(offered, floor))
        }

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            guard let body = subviews.first else { return .zero }
            let fit = body.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
            return CGSize(width: fit.width, height: Self.height(content: fit.height, cap: cap, offered: proposal.height))
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
        }
    }
#endif
