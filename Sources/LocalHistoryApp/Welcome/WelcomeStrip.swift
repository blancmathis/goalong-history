#if os(macOS)
import SwiftUI

enum WelcomeStripScale {
    /// The first hour drawn: a day from 4:00, a night from 14:00, so neither is cut in two.
    static let day = 4 * 60, night = 14 * 60
    static let step = 15, shortest = 60
}

/// Two hours on a band of 24 hours, moved with the mouse, with the arrows, or typed.
struct WelcomeStrip: View {
    let title: String
    let startName: String
    let endName: String
    let origin: Int
    let color: Color
    let id: String
    @Binding var span: WelcomeSpan
    @State private var drag: (isStart: Bool, from: Int)?
    @FocusState private var focus: Bool?

    private func offset(_ minute: Int) -> Int { (minute - origin + 1_440) % 1_440 }
    private var from: Int { offset(span.start) }
    private var to: Int { let value = offset(span.end); return value == 0 ? 1_440 : value }

    private func move(isStart: Bool, to value: Int) {
        let step = WelcomeStripScale.step, rounded = Int((Double(value) / Double(step)).rounded()) * step
        var next = span
        if isStart { next.start = (min(max(0, rounded), to - WelcomeStripScale.shortest) + origin) % 1_440 }
        else { next.end = (max(min(1_440, rounded), from + WelcomeStripScale.shortest) + origin) % 1_440 }
        if next != span, next.isValid { span = next }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text(title).homeText(14, .medium, HomeTheme.ink)
                Text(WelcomeText.length(span.minutes)).homeText(13, HomeTheme.muted).monospacedDigit()
                Spacer(minLength: 12)
                field(startName, Binding { span.start } set: { typed($0, isStart: true) })
                field(endName, Binding { span.end } set: { typed($0, isStart: false) })
            }
            GeometryReader { area in band(area.size.width) }.frame(height: 40)
            HStack(spacing: 0) {
                ForEach(0..<9) { index in
                    Text(GoalongUIFormat.hour((origin / 60 + index * 3) % 24)).homeText(11, HomeTheme.muted).monospacedDigit().fixedSize()
                        .frame(width: 0)
                    if index < 8 { Spacer(minLength: 0) }
                }
            }
            .padding(.horizontal, 1).accessibilityHidden(true)
        }
        .accessibilityElement(children: .contain).accessibilityLabel(title)
    }

    /// A typed hour is kept as it is: only the two hours being the same is refused.
    private func typed(_ minute: Int, isStart: Bool) {
        var next = span
        if isStart { next.start = minute % 1_440 } else { next.end = minute % 1_440 }
        if next.isValid { span = next }
    }

    private func field(_ name: String, _ minute: Binding<Int>) -> some View {
        HStack(spacing: 6) {
            Text(name).homeText(12, HomeTheme.muted).accessibilityHidden(true)
            BlocageHourField(title: "\(title), \(name)", minute: minute, onValidity: { _ in })
        }
        .accessibilityIdentifier("\(id)-\(name)")
    }

    private func band(_ width: CGFloat) -> some View {
        let scale = width / 1_440, x = CGFloat(from) * scale, end = CGFloat(to) * scale
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(HomeTheme.track)
            ForEach(1..<8) { index in
                Rectangle().fill(HomeTheme.lineStrong.opacity(0.5)).frame(width: 1, height: 8).offset(x: width * CGFloat(index) / 8, y: 32)
            }
            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(color).frame(width: max(0, end - x)).offset(x: x)
            grip(isStart: true, x: x, scale: scale)
            grip(isStart: false, x: end, scale: scale)
        }
    }

    private func grip(isStart: Bool, x: CGFloat, scale: CGFloat) -> some View {
        let name = isStart ? startName : endName
        return RoundedRectangle(cornerRadius: 2).fill(HomeTheme.ink).frame(width: 4, height: 48)
            .overlay { if focus == isStart { RoundedRectangle(cornerRadius: 5).strokeBorder(HomeTheme.ink, lineWidth: 2).padding(-5) } }
            .frame(width: 24, height: 48).contentShape(Rectangle())
            .offset(x: x - 12, y: -4)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { value in
                    if drag == nil { drag = (isStart, isStart ? from : to) }
                    if let drag { move(isStart: isStart, to: drag.from + Int(value.translation.width / max(scale, 0.01))) }
                }
                .onEnded { _ in drag = nil })
            .focusable().focused($focus, equals: isStart)
            .focusEffectDisabledIfPossible()
            .onMoveCommand { direction in
                if direction == .left { move(isStart: isStart, to: (isStart ? from : to) - WelcomeStripScale.step) }
                if direction == .right { move(isStart: isStart, to: (isStart ? from : to) + WelcomeStripScale.step) }
            }
            .accessibilityElement()
            .accessibilityLabel("\(title), \(name)").accessibilityValue(WelcomeText.hour(isStart ? span.start : span.end))
            .accessibilityAdjustableAction { direction in
                let step = direction == .increment ? WelcomeStripScale.step : -WelcomeStripScale.step
                move(isStart: isStart, to: (isStart ? from : to) + step)
            }
    }
}

private extension View {
    @ViewBuilder func focusEffectDisabledIfPossible() -> some View {
        if #available(macOS 14, *) { focusEffectDisabled() } else { self }
    }
}
#endif
