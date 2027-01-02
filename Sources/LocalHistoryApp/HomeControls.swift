#if os(macOS)
import SwiftUI

/// Hover state for the button styles below: a `ButtonStyle` cannot hold one itself.
private struct HomeHover<Content: View>: View {
    @ViewBuilder let content: (Bool) -> Content
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovered = false
    var body: some View {
        content(hovered && isEnabled).opacity(isEnabled ? 1 : 0.45).onHover { hovered = $0 }
    }
}
private func homeShape(_ radius: CGFloat) -> RoundedRectangle { RoundedRectangle(cornerRadius: radius, style: .continuous) }

/// Black, one per block.
struct HomeMainButtonStyle: ButtonStyle {
    var small = false
    func makeBody(configuration: Configuration) -> some View {
        HomeHover { hovered in
            configuration.label.homeText(small ? 12 : 13, .medium, HomeTheme.onInk).lineLimit(1).fixedSize()
                .padding(.horizontal, small ? 11 : 14).frame(height: small ? 29 : 34)
                .background(homeShape(6).fill(configuration.isPressed ? HomeTheme.inkPress : hovered ? HomeTheme.inkHover : HomeTheme.ink))
                .contentShape(homeShape(6)).offset(y: configuration.isPressed ? 1 : 0)
        }
    }
}
struct HomeSecondaryButtonStyle: ButtonStyle {
    var tall = false
    func makeBody(configuration: Configuration) -> some View {
        HomeHover { hovered in
            configuration.label.homeText(tall ? 13 : 12, .medium, HomeTheme.ink).lineLimit(1).fixedSize()
                .padding(.horizontal, tall ? 14 : 11).frame(height: tall ? 34 : 29)
                .background(homeShape(6).fill(hovered || configuration.isPressed ? HomeTheme.well : HomeTheme.card))
                .overlay(homeShape(6).strokeBorder(hovered ? HomeTheme.lineStrong : HomeTheme.border, lineWidth: 1))
                .contentShape(homeShape(6))
        }
    }
}
/// Text alone: « Toute l’activité → », « + Ajouter un créneau ».
struct HomeLinkButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        HomeHover { hovered in
            configuration.label.homeText(12, .medium, hovered || configuration.isPressed ? HomeTheme.ink : HomeTheme.muted)
                .lineLimit(1).fixedSize().frame(minHeight: 24).contentShape(Rectangle())
        }
    }
}
struct HomeIconButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        HomeHover { hovered in
            configuration.label.foregroundStyle(hovered || configuration.isPressed ? HomeTheme.ink : HomeTheme.faint)
                .frame(width: 26, height: 26).background(homeShape(5).fill(hovered ? HomeTheme.chip : .clear)).contentShape(homeShape(5))
        }
    }
}
/// A whole row or tile that opens something: only its ground answers.
struct HomeRowButtonStyle: PrimitiveButtonStyle {
    var radius: CGFloat = 8
    /// How far the ground goes past the row's text.
    var spread: CGFloat = 0

    /// macOS drops a click outside the button's own bounds, whatever its content shape: the button is as wide as its ground, and
    /// takes the room of its text. Under its neighbours, so a box to tick beside the row keeps its edge.
    func makeBody(configuration: Configuration) -> some View {
        Button(configuration).buttonStyle(Ground(radius: radius, spread: spread)).padding(.horizontal, -spread).zIndex(spread > 0 ? -1 : 0)
    }
    private struct Ground: ButtonStyle {
        let radius, spread: CGFloat
        func makeBody(configuration: Configuration) -> some View {
            HomeHover { hovered in
                configuration.label.padding(.horizontal, spread).contentShape(Rectangle())
                    .background(homeShape(radius).fill(hovered || configuration.isPressed ? HomeTheme.well : .clear))
            }
        }
    }
}

/// Aujourd’hui / Semaine / 28 jours.
struct HomePeriodPicker: View {
    @Binding var period: HomePeriod
    @Environment(\.goalongReduceMotion) private var reduceMotion
    @Namespace private var space

    var body: some View {
        HStack(spacing: 2) {
            ForEach(HomePeriod.allCases) { value in
                let selected = value == period
                Button {
                    withAnimation(reduceMotion ? nil : .timingCurve(0.32, 0.72, 0, 1, duration: 0.32)) { period = value }
                } label: {
                    Text(value.title).homeText(12, .medium, selected ? HomeTheme.ink : HomeTheme.muted).lineLimit(1).fixedSize()
                        .padding(.horizontal, 11).frame(height: 25)
                        .background {
                            if selected {
                                homeShape(5).fill(HomeTheme.thumb).shadow(color: HomeTheme.shadow, radius: 1, y: 1)
                                    .matchedGeometryEffect(id: "thumb", in: space)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("home-period-\(value.rawValue)")
            }
        }
        .padding(3).background(homeShape(7).fill(HomeTheme.sidebar))
        .accessibilityElement(children: .contain).accessibilityLabel("Période")
    }
}

/// A thin horizontal measure.
struct HomeBar: View {
    let fraction: Double
    var color: Color = HomeTheme.lime
    var height: CGFloat = 5
    var body: some View {
        GeometryReader { area in
            ZStack(alignment: .leading) {
                Capsule().fill(HomeTheme.track)
                if fraction > 0 { Capsule().fill(color).frame(width: max(height, area.size.width * min(1, fraction))) }
            }
        }
        .frame(height: height).accessibilityHidden(true)
    }
}

/// A slider of the mock-up: a thin track, full in ink, and a round white knob. Arrow keys move it by one step.
struct HomeSlider: View {
    @Binding var value: Double
    var range: ClosedRange<Double> = 0...1
    /// One step of the arrow keys and of VoiceOver; the pointer rounds to it when `snaps`.
    var step: Double = 0.05
    var snaps = false
    let label: String
    let spoken: String
    var id: String = ""
    @Environment(\.isEnabled) private var isEnabled
    @FocusState private var focused: Bool
    private static let knob: CGFloat = 14

    private var fraction: CGFloat {
        let size = range.upperBound - range.lowerBound
        return size > 0 ? CGFloat((min(range.upperBound, max(range.lowerBound, value)) - range.lowerBound) / size) : 0
    }

    var body: some View {
        GeometryReader { area in
            let run = max(1, area.size.width - Self.knob), x = run * fraction
            ZStack(alignment: .leading) {
                Capsule().fill(HomeTheme.sliderTrack).frame(height: 4)
                Capsule().fill(HomeTheme.ink).frame(width: x + Self.knob / 2, height: 4)
                Circle().fill(Color.white).overlay(Circle().strokeBorder(HomeTheme.lineStrong, lineWidth: 1))
                    .shadow(color: .black.opacity(0.14), radius: 1.5, y: 1).frame(width: Self.knob, height: Self.knob)
                    .overlay(Circle().strokeBorder(focused ? LHTheme.accent : .clear, lineWidth: 2).padding(-3))
                    .offset(x: x)
            }
            .frame(height: area.size.height).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { move in
                guard isEnabled else { return }
                set(range.lowerBound + Double(min(1, max(0, (move.location.x - Self.knob / 2) / run))) * (range.upperBound - range.lowerBound),
                    rounding: snaps)
            })
        }
        .frame(height: 20).opacity(isEnabled ? 1 : 0.45)
        .focusable(isEnabled).focused($focused)
        .onMoveCommand { direction in
            switch direction {
            case .left, .down: move(-1)
            case .right, .up: move(1)
            @unknown default: break
            }
        }
        // VoiceOver meets a real slider, not an unknown element.
        .accessibilityRepresentation {
            Slider(value: Binding(get: { value }, set: { set($0, rounding: true) }), in: range, step: step) { Text(label) }
                .accessibilityValue(spoken).accessibilityIdentifier(id).disabled(!isEnabled)
        }
    }

    private func move(_ count: Double) { set(value + count * step, rounding: true) }
    private func set(_ next: Double, rounding: Bool) {
        let rounded = rounding ? (next / step).rounded() * step : next
        let wanted = min(range.upperBound, max(range.lowerBound, rounded))
        if abs(wanted - value) > 0.0001 { value = wanted }
    }
}

/// The circle in front of a slot: empty, or lime with its tick.
struct HomeTick: View {
    let done: Bool
    var body: some View {
        ZStack {
            if done {
                Circle().fill(HomeTheme.lime)
                HomeIcon(path: HomeIcons.check, size: 12, stroke: 3).foregroundStyle(HomeTheme.onBrand)
            } else { Circle().strokeBorder(HomeTheme.lineMark, lineWidth: 1) }
        }
        .frame(width: 20, height: 20)
    }
}

/// A hairline between two rows.
struct HomeLine: View {
    var body: some View { Rectangle().fill(HomeTheme.hairline).frame(height: 1).accessibilityHidden(true) }
}
#endif
