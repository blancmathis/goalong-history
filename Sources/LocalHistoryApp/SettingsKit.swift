#if os(macOS)
import SwiftUI

/// The parts of the Settings page of the new interface (T-portage): a card that opens, its rows, the frame of a sheet.
struct SettingsFoldCard<Content: View>: View {
    let title: String
    let summary: String
    @Binding var open: Bool
    let id: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { open.toggle() } label: {
                HStack(spacing: 12) {
                    Text(title).homeText(15, .semibold, HomeTheme.ink)
                    Spacer(minLength: 12)
                    if !open { Text(summary).homeText(12, HomeTheme.muted).lineLimit(1).truncationMode(.tail) }
                    HomeIcon(path: HomeIcons.chevron, size: 16, stroke: 1.8).rotationEffect(.degrees(open ? -90 : 90)).foregroundStyle(HomeTheme.muted)
                }
                .padding(.horizontal, 24).frame(height: 53).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title).accessibilityValue(open ? "Ouvert" : summary).accessibilityIdentifier("settings-fold-\(id)")
            // Closed, the content is not built.
            if open {
                HomeLine()
                VStack(alignment: .leading, spacing: 0) { content() }.padding(.horizontal, 24).padding(.vertical, 4)
            }
        }
        .homeCard(shadow: true)
        .accessibilityElement(children: .contain)
    }
}

/// One setting: its name and its sentence on the left, its control on the right.
struct SettingsFoldRow<Control: View>: View {
    let title: String
    var detail: String?
    /// The first row of a group has no line above.
    var first = false
    @ViewBuilder var control: () -> Control

    var body: some View {
        VStack(spacing: 0) {
            if !first { HomeLine() }
            HStack(alignment: .center, spacing: 20) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).homeText(13.5, .medium, HomeTheme.ink).fixedSize(horizontal: false, vertical: true)
                    if let detail { Text(detail).homeText(12, HomeTheme.muted).fixedSize(horizontal: false, vertical: true) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                control()
            }
            .padding(.vertical, 14)
        }
    }
}

struct SettingsGroupTitle: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HomeLine()
            Text(text).homeText(12, HomeTheme.muted).frame(height: 42, alignment: .bottomLeading).padding(.bottom, 2).accessibilityAddTraits(.isHeader)
        }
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
#endif
