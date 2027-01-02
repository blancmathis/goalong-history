#if os(macOS)
import SwiftUI

/// The parts of the Settings page of the new interface (T-portage): a card that opens, its rows, the frame of a sheet.
struct SettingsFoldCard<Content: View>: View {
    let title: String
    let summary: SettingsSummary
    @Binding var open: Bool
    let id: String
    @ViewBuilder var content: () -> Content
    @State private var hovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { open.toggle() } label: {
                HStack(spacing: 15) {
                    Text(title).homeText(15, .semibold, tracking: -0.2, HomeTheme.strong).lineLimit(1).fixedSize()
                    Spacer(minLength: 0)
                    summary.shown.lineLimit(1).truncationMode(.tail)
                    HomeIcon(path: HomeIcons.chevron, size: 16, stroke: 1.8).rotationEffect(.degrees(open ? -90 : 90))
                        .foregroundStyle(open ? HomeTheme.ink : HomeTheme.muted)
                }
                .padding(.horizontal, 24).frame(height: 55).contentShape(Rectangle())
                .background(open || hovered ? HomeTheme.well : .clear)
            }
            .buttonStyle(.plain).onHover { hovered = $0 }
            .accessibilityLabel(title).accessibilityValue([open ? "Ouvert" : nil, summary.text.isEmpty ? nil : summary.text].compactMap { $0 }.joined(separator: ", "))
            .accessibilityIdentifier("settings-fold-\(id)")
            // Closed, the content is not built.
            if open {
                HomeLine()
                VStack(alignment: .leading, spacing: 0) { content() }.padding(.horizontal, 24).padding(.top, 4).padding(.bottom, 8)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: HomeTheme.cardRadius, style: .continuous))
        .homeCard(shadow: true)
        .accessibilityElement(children: .contain)
    }
}

/// The few words at the right of a fold: the strong part, then the rest.
struct SettingsSummary: Equatable, ExpressibleByStringLiteral {
    var strong: String?
    var rest: String?
    var separator = " · "
    init(strong: String? = nil, _ rest: String? = nil, separator: String = " · ") { (self.strong, self.rest, self.separator) = (strong, rest, separator) }
    init(stringLiteral value: String) { rest = value }

    var text: String { [strong, rest].compactMap { $0 }.joined(separator: separator) }
    var shown: Text {
        let quiet = Text((strong != nil && rest != nil ? separator : "") + (rest ?? "")).font(.system(size: 12)).foregroundColor(HomeTheme.muted)
        guard let strong else { return quiet }
        return Text(strong).font(.system(size: 12, weight: .medium)).foregroundColor(HomeTheme.ink) + quiet
    }
}

/// A quiet link under the sentence of a setting.
struct SettingsLink: Identifiable {
    let title: String
    let id: String
    let action: () -> Void
    init(_ title: String, id: String, action: @escaping () -> Void) { (self.title, self.id, self.action) = (title, id, action) }
}

/// The name and the sentence of a setting.
struct SettingsRowText: View {
    let title: String
    var detail: String?
    var warning: String?
    var links: [SettingsLink] = []
    var icon: Path?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                if let icon { HomeIcon(path: icon, size: 16, stroke: 1.6).foregroundStyle(HomeTheme.body) }
                Text(title).homeText(13.5, .medium, HomeTheme.strong).fixedSize(horizontal: false, vertical: true)
            }
            if let detail { Text(detail).homeText(12, HomeTheme.muted).lineSpacing(2).fixedSize(horizontal: false, vertical: true) }
            if let warning {
                Label(warning, systemImage: "exclamationmark.triangle").homeText(12, HomeTheme.ink).fixedSize(horizontal: false, vertical: true)
            }
            if !links.isEmpty {
                HStack(spacing: 16) {
                    ForEach(links) { link in
                        Button(link.title, action: link.action).buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier(link.id)
                    }
                }
                .padding(.vertical, -2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One line of a fold: its hairline, then what it holds. The first line of a group has none above.
struct SettingsFoldLine<Content: View>: View {
    var first = false
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !first { HomeLine() }
            content().padding(.vertical, 15).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// One setting: its name and its sentence on the left, its control on the right.
struct SettingsFoldRow<Control: View>: View {
    let title: String
    var detail: String?
    var warning: String?
    var links: [SettingsLink] = []
    var icon: Path?
    var first = false
    @ViewBuilder var control: () -> Control

    var body: some View {
        SettingsFoldLine(first: first) {
            HStack(alignment: .center, spacing: 20) {
                SettingsRowText(title: title, detail: detail, warning: warning, links: links, icon: icon)
                control()
            }
        }
    }
}

struct SettingsGroupTitle: View {
    let text: String
    /// At the top of an open part: no line above, and less air.
    let first: Bool
    init(_ text: String, first: Bool = false) { self.text = text; self.first = first }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !first { HomeLine() }
            Text(text).homeText(12, HomeTheme.muted).frame(height: first ? 20 : 42, alignment: .bottomLeading).padding(.bottom, 2).accessibilityAddTraits(.isHeader)
        }
    }
}

/// The switch of a row: its name is the one of the row.
struct SettingsSwitch: View {
    let title: String
    @Binding var isOn: Bool
    let id: String
    init(_ title: String, isOn: Binding<Bool>, id: String) { self.title = title; _isOn = isOn; self.id = id }

    var body: some View {
        Toggle(title, isOn: $isOn).labelsHidden().toggleStyle(.goalongSwitchOnly).fixedSize().accessibilityIdentifier(id)
    }
}

/// « Clair · Sombre · Comme le Mac ». Nothing is lit when the value is not one of the choices.
struct SettingsSegments<Value: Hashable>: View {
    let title: String
    let options: [(Value, String)]
    let selection: Value?
    let id: String
    let onSelect: (Value) -> Void
    @Environment(\.goalongReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled
    @Namespace private var space

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.0) { value, label in
                let selected = value == selection
                Button { withAnimation(reduceMotion ? nil : .timingCurve(0.32, 0.72, 0, 1, duration: 0.32)) { onSelect(value) } } label: {
                    Text(label).homeText(12, .medium, selected ? HomeTheme.ink : HomeTheme.muted).lineLimit(1).fixedSize()
                        .padding(.horizontal, 11).frame(height: 25)
                        .background {
                            if selected {
                                RoundedRectangle(cornerRadius: 5, style: .continuous).fill(HomeTheme.thumb).shadow(color: HomeTheme.shadow, radius: 1, y: 1)
                                    .matchedGeometryEffect(id: "thumb", in: space)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : []).accessibilityIdentifier("\(id)-\(value)")
            }
        }
        .padding(3).background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(HomeTheme.sidebar)).fixedSize()
        .opacity(isEnabled ? 1 : 0.45)
        .accessibilityElement(children: .contain).accessibilityLabel(title)
    }
}

/// A name that can only be read: an app or a site never recorded.
struct SettingsTag: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).homeText(12, .medium, HomeTheme.body).lineLimit(1).fixedSize().padding(.horizontal, 9).frame(height: 23)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(HomeTheme.chip))
    }
}

/// The card above the others when something needs the member: a sign, what happens, the way out.
struct SettingsStateCard<Actions: View>: View {
    let icon: Path
    let title: String
    let detail: String
    let id: String
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        HStack(spacing: 16) {
            HomeIcon(path: icon, size: 16, stroke: 2).foregroundStyle(HomeTheme.ink).frame(width: 34, height: 34).background(Circle().fill(HomeTheme.chip))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).homeText(13.5, .medium, HomeTheme.strong).fixedSize(horizontal: false, vertical: true)
                Text(detail).homeText(13, HomeTheme.soft).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 8) { actions() }
        }
        .padding(.leading, 20).padding(.trailing, 17).padding(.vertical, 12).frame(minHeight: 66).homeCard(shadow: true)
        .accessibilityElement(children: .contain).accessibilityIdentifier(id)
    }
}

/// The frame of a settings sheet: its title, a cross, then the content that scrolls.
struct SettingsSheetFrame<Content: View>: View {
    let title: String
    var width: CGFloat = 440
    var maxHeight: CGFloat?
    let onClose: () -> Void
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            BlocageSheetHeader(title: title, onClose: onClose).padding(.horizontal, 22).padding(.top, 22).padding(.bottom, 14)
            GoalongSheetScroll(cap: maxHeight ?? 620) {
                VStack(alignment: .leading, spacing: 18) { content() }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 22).padding(.bottom, 22)
            }
        }
        .font(.system(size: 13)).frame(width: width).background(HomeTheme.card).foregroundStyle(LHTheme.text)
        .goalongDismissOnOutsideClick(onCancel: onClose)
    }
}

/// A short sheet that asks: its content, then a line and its buttons, the quiet one on the left.
struct SettingsAskFrame<Content: View, Footer: View>: View {
    let title: String
    var width: CGFloat = 440
    var isDirty: () -> Bool = { false }
    let onClose: () -> Void
    @ViewBuilder var content: () -> Content
    @ViewBuilder var footer: () -> Footer

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            BlocageSheetHeader(title: title, onClose: onClose).padding(.horizontal, 22).padding(.top, 22).padding(.bottom, 12)
            VStack(alignment: .leading, spacing: 14) { content() }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 22).padding(.bottom, 20)
            HomeLine()
            HStack(spacing: 8) { footer() }.padding(.horizontal, 22).padding(.vertical, 14)
        }
        .font(.system(size: 13)).frame(width: width).fixedSize(horizontal: false, vertical: true).background(HomeTheme.card).foregroundStyle(LHTheme.text)
        .goalongDismissOnOutsideClick(isDirty: isDirty, onCancel: onClose)
    }
}
#endif
