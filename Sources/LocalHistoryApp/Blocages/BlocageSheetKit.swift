#if os(macOS)
import SwiftUI

/// The small controls of the sheets of « Blocage »: the menu of the sentence, the chips, the rows that open.
struct BlocageMenu<Items: View>: View {
    let title: String
    let label: String
    var placeholder = false
    @ViewBuilder var items: () -> Items

    var body: some View {
        Menu { items() } label: {
            HStack(spacing: 6) {
                Text(title).homeText(14, .medium, placeholder ? HomeTheme.muted : HomeTheme.ink).lineLimit(1).truncationMode(.tail)
                HomeIcon(path: HomeIcons.chevron, size: 12, stroke: 2).rotationEffect(.degrees(90)).foregroundStyle(HomeTheme.muted)
            }
            .padding(.leading, 10).padding(.trailing, 8).frame(height: 33)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(HomeTheme.card))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(HomeTheme.border, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize(horizontal: title.count < 30, vertical: true)
        .accessibilityLabel(label).accessibilityValue(title)
    }
}

/// One choice of a short row: inverted when it is the current one.
struct BlocageChip: View {
    let title: String
    let selected: Bool
    var locked = false
    var height: CGFloat = 31
    var fill = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if locked { Image(systemName: "lock").font(.system(size: 10, weight: .semibold)).accessibilityHidden(true) }
                Text(title).lineLimit(1).fixedSize()
            }
            .homeText(12, .medium, selected ? HomeTheme.onInk : HomeTheme.ink)
            .padding(.horizontal, fill ? 4 : 10).frame(maxWidth: fill ? .infinity : nil).frame(height: height)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(selected ? HomeTheme.ink : HomeTheme.card))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(selected ? HomeTheme.ink : HomeTheme.border, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The frame that holds the rows that open.
struct BlocageFoldFrame<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(spacing: 0) { content() }
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(HomeTheme.card))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(HomeTheme.border, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

/// One row of the frame: its name, its value, and its choices once open.
struct BlocageFoldRow<Content: View>: View {
    let title: String
    let value: String
    var locked = false
    let open: Bool
    /// Nil = the row only says its value.
    var toggle: (() -> Void)?
    let id: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { toggle?() } label: {
                HStack(spacing: 8) {
                    Text(title).homeText(13, HomeTheme.body).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 12)
                    if locked { Image(systemName: "lock").font(.system(size: 10, weight: .semibold)).foregroundStyle(HomeTheme.muted).accessibilityHidden(true) }
                    Text(value).homeText(13, .medium, HomeTheme.ink).lineLimit(1).truncationMode(.tail)
                    if toggle != nil {
                        HomeIcon(path: HomeIcons.chevron, size: 12, stroke: 2).rotationEffect(.degrees(open ? -90 : 90)).foregroundStyle(HomeTheme.muted)
                    }
                }
                .padding(.horizontal, 14).frame(height: 42).contentShape(Rectangle())
            }
            .buttonStyle(.plain).disabled(toggle == nil)
            .accessibilityLabel(title).accessibilityValue(value).accessibilityHint(toggle == nil ? "" : open ? "Ferme les choix" : "Ouvre les choix")
            .accessibilityIdentifier("blocage-fold-\(id)")
            if open {
                VStack(alignment: .leading, spacing: 10) { content() }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14).padding(.top, 2).padding(.bottom, 14)
            }
        }
    }
}

extension BlocageFoldRow where Content == EmptyView {
    init(title: String, value: String, locked: Bool = false, id: String) {
        self.init(title: title, value: value, locked: locked, open: false, toggle: nil, id: id) { EmptyView() }
    }
}

/// A grey sentence of a sheet.
struct BlocageHelp: View {
    let text: String
    var error = false
    init(_ text: String, error: Bool = false) { (self.text, self.error) = (text, error) }

    var body: some View {
        Text(text).homeText(12, error ? HomeTheme.error : HomeTheme.muted).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
    }
}

/// An hour typed by hand: « 9:00 », « 930 » or « 9 h 30 » work (`ScheduleTimeField.parse`).
struct BlocageHourField: View {
    let title: String
    @Binding var minute: Int
    var onValidity: (Bool) -> Void
    @State private var text: String
    @FocusState private var focused: Bool

    init(title: String, minute: Binding<Int>, onValidity: @escaping (Bool) -> Void) {
        self.title = title; _minute = minute; self.onValidity = onValidity
        _text = State(initialValue: BlocageWords.hour(minute.wrappedValue))
    }

    var body: some View {
        TextField(title, text: $text)
            .textFieldStyle(.plain).multilineTextAlignment(.center)
            .homeText(13, .medium, HomeTheme.ink).monospacedDigit()
            .focused($focused).frame(width: 62, height: 28)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(HomeTheme.card))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(ScheduleTimeField.parse(text) == nil && !focused ? HomeTheme.error : focused ? HomeTheme.lineStrong : HomeTheme.border, lineWidth: 1))
            .accessibilityLabel(title)
            .onSubmit(commit)
            .onChange(of: focused) { if !$0 { commit() } }
            .onChange(of: text) { value in
                onValidity(ScheduleTimeField.parse(value) != nil)
                if let parsed = ScheduleTimeField.minute(typing: value, current: minute) { minute = parsed }
            }
            .onChange(of: minute) { value in
                if ScheduleTimeField.parse(text) != value % 1_440 { text = BlocageWords.hour(value); onValidity(true) }
            }
    }

    private func commit() {
        // « 25:99 » stays as typed, in red: the sheet says how to write it. It went back to the old hour without a word.
        guard let parsed = ScheduleTimeField.parse(text) else { onValidity(false); return }
        if parsed != minute % 1_440 { minute = parsed }
        text = BlocageWords.hour(minute); onValidity(true)
    }
}

/// A one-line field of a sheet.
struct BlocageField: View {
    let label: String
    let placeholder: String
    @Binding var text: String
    var size: CGFloat = 13
    var weight: Font.Weight = .regular
    var height: CGFloat = 34
    var radius: CGFloat = 6

    var body: some View {
        TextField("", text: $text)
            .textFieldStyle(.plain).homeText(size, weight, HomeTheme.ink)
            .overlay(alignment: .leading) {
                if text.isEmpty { Text(placeholder).homeText(size, weight, HomeTheme.faint).lineLimit(1).allowsHitTesting(false).accessibilityHidden(true) }
            }
            .padding(.horizontal, 12).frame(height: height)
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(HomeTheme.card))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(HomeTheme.border, lineWidth: 1))
            .accessibilityLabel(label)
    }
}
#endif
