#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// T-mobile D5: what a phone receives, in the sheets of « Sources ». Words and rules: `PhoneLinkShare`.
struct SourceShareLines: View {
    @Binding var sharing: PhoneLinkSharing
    let id: String

    var body: some View {
        SourceLines {
            line(PhoneLinkShare.always) { Text("Toujours").homeText(12, HomeTheme.muted) }.accessibilityElement(children: .combine)
            ForEach(PhoneLinkShare.all) { share in
                HomeLine()
                line(share.title, tu(share.detail)) { SettingsSwitch(share.title, isOn: $sharing[share: share.right], id: "\(id)-\(share.id)") }
            }
        }
    }

    private func line<Control: View>(_ title: String, _ detail: String? = nil, @ViewBuilder control: () -> Control) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).homeText(13, .medium, HomeTheme.ink)
                if let detail { Text(detail).homeText(12, HomeTheme.muted) }
            }
            Spacer(minLength: 12)
            control()
        }
        .padding(.horizontal, 14).frame(minHeight: detail == nil ? 42 : 54)
    }
}

/// Said wherever the full app is offered: it reads, and it acts.
struct SourceShareActs: View {
    var body: some View { Text(tu(PhoneLinkShare.acts)).homeText(12, HomeTheme.muted).lineSpacing(2).fixedSize(horizontal: false, vertical: true) }
}

struct SourceShareNever: View {
    var body: some View { Text(tu(PhoneLinkShare.never)).homeText(12, HomeTheme.muted).lineSpacing(2).fixedSize(horizontal: false, vertical: true) }
}

/// In the sheet of a linked phone. Return never allows: only the button does.
@MainActor struct SourcePhoneShare: View {
    @ObservedObject var phones: PhoneLinkRuntime
    let device: PhoneLinkDevice
    @State private var problem = PhoneLinkShareProblem()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !device.speaksV2 {
                Text(PhoneLinkShare.browser).homeText(12, HomeTheme.muted).fixedSize(horizontal: false, vertical: true)
            } else if device.sharing != nil {
                SourceShareLines(sharing: phones.sharing(of: device) { problem.note($0, phones) }, id: "source-share")
                Button("Ne plus partager") { problem.note(phones.setSharing(nil, for: device.id), phones) }
                    .buttonStyle(HomeLinkButtonStyle()).help(PhoneLinkShare.stopHelp).accessibilityIdentifier("source-share-stop")
            } else {
                Text(tu(PhoneLinkShare.offer)).homeText(13, HomeTheme.body).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                SourceShareActs()
                SourceShareNever()
                Button(PhoneLinkShare.allow(device.name)) { problem.note(phones.setSharing(PhoneLinkSharing(allowedAt: GoalongToday.now), for: device.id), phones) }
                    .buttonStyle(HomeSecondaryButtonStyle(tall: true)).accessibilityIdentifier("source-share-allow")
            }
            if let text = problem.text(phones) { Text(text).homeText(12, HomeTheme.error).fixedSize(horizontal: false, vertical: true) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Réglages › Téléphone, before a code: what will leave, with its switches. The code comes after the click, with these choices.
@MainActor struct SourcePairChoice: View {
    @ObservedObject var phones: PhoneLinkRuntime
    /// Given when a phone is already linked: the member may change their mind.
    var onCancel: (() -> Void)?
    @State private var sharing = PhoneLinkSharing(allowedAt: GoalongToday.now)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Ce qui partira vers le téléphone").homeText(13, .semibold, HomeTheme.ink).accessibilityAddTraits(.isHeader)
            SourceShareLines(sharing: $sharing, id: "phone-link-pair-share")
            SourceShareActs()
            SourceShareNever()
            Text(PhoneLinkShare.browser).homeText(12, HomeTheme.muted).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button("Relier un téléphone") { phones.startPairing(sharing: PhoneLinkSharing(allowedAt: GoalongToday.now, journal: sharing.journal, checkins: sharing.checkins, health: sharing.health)) }
                    .buttonStyle(HomeMainButtonStyle()).accessibilityIdentifier("phone-link-pair")
                if let onCancel { Button("Annuler", action: onCancel).buttonStyle(HomeSecondaryButtonStyle(tall: true)) }
            }
        }
    }
}
#endif
