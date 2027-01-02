#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// T-mobile D5 (contract `.orchestrateur/T-mobile/contrat-v2.md` §7): what a linked phone receives, said before the member
/// allows it. Written once, in the old voice (`tu` for the new interface); the two looks are below and in
/// `Sources/SourcePhoneShare.swift`. Nothing but these buttons and switches gives a right to a phone.
struct PhoneLinkShare: Identifiable {
    let right: PhoneLinkRight
    let title: String
    let detail: String
    var id: String { right.rawValue }

    static let all = [
        PhoneLinkShare(right: .journal, title: "Journal", detail: "Temps par app, site et tâche"),
        PhoneLinkShare(right: .checkins, title: "Questions et notes", detail: "Vos réponses et vos notes, en entier"),
        PhoneLinkShare(right: .health, title: "Santé", detail: "Sommeil, pas et séances importées"),
    ]
    static let always = "Plan, agenda, objectifs, habitudes, blocages"
    static let offer = "L’app complète reçoit aussi votre plan, votre agenda, vos objectifs, vos habitudes, votre journal, vos réponses et vos notes. La santé reste coupée."
    static let simple = "Votre journée en résumé, vos limites, vos listes et votre plan du jour."
    /// The actions of the v2 (`PhoneLinkActions`): allowing the app also lets the phone change things on this Mac.
    static let acts = "Le téléphone peut aussi agir : plan, objectifs, habitudes, journal, réponses, notes, séances et blocages. Ses courses arrivent dans votre journal, sans leur tracé. Il n’ouvre jamais une liste verrouillée."
    /// Same list in both: only the words change.
    static var never: String { GoalongNewInterface.current
        ? "Ne sort jamais de ce Mac : titres de fenêtres, adresses de pages, texte tapé ou lu, captures, conversations avec l’IA, liens et consignes du plan, comptes, emplacements de fichiers, clés, preuves, mots de passe lisibles."
        : "Ne sort jamais : titres de fenêtres, adresses de pages, texte tapé ou lu, captures, conversations avec l’IA, liens et consignes du plan, comptes, chemins de fichiers, clés, preuves, mots de passe en clair." }
    static var browser: String { GoalongNewInterface.current
        ? "Dans un navigateur, le téléphone garde la page simple : c’est moins bien protégé qu’une app."
        : "Un navigateur garde la page simple : il protège sa clé moins bien qu’une app." }
    static let stopHelp = "Le téléphone efface ses copies. Il garde la page simple et ses blocages."
    static var notGiven: String { GoalongNewInterface.current
        ? "Ton choix n’est pas enregistré : rien de plus ne part. Le disque est peut-être plein : libère de la place, puis réessaie."
        : "Pas enregistré sur le disque (disque plein ?) : rien de plus ne part." }
    static var notWritten: String { GoalongNewInterface.current
        ? "C’est coupé, mais pas encore enregistré. Goalong réessaie seul. Le disque est peut-être plein : libère de la place."
        : "Coupé, mais pas encore enregistré (disque plein ?). Goalong réessaie." }

    /// The name is the phone's own: a long one is cut.
    static func allow(_ name: String) -> String { "Autoriser l’app complète sur " + (name.count > 26 ? name.prefix(25) + "…" : name) }
}

extension PhoneLinkSharing {
    /// The three switches. « app » is the permission itself: only « Ne plus partager » takes it away.
    subscript(share right: PhoneLinkRight) -> Bool {
        get { allows(right) }
        set {
            switch right {
            case .app: break
            case .journal: journal = newValue
            case .checkins: checkins = newValue
            case .health: health = newValue
            }
        }
    }
}

extension PhoneLinkRuntime {
    /// The switches of a linked phone, on what the Mac knows now: two quick clicks never undo each other, and a switch never
    /// allows again a phone the member just stopped. `done`: written or not.
    func sharing(of device: PhoneLinkDevice, done: @escaping (Bool) -> Void) -> Binding<PhoneLinkSharing> {
        func now() -> PhoneLinkSharing? { devices.first { $0.id == device.id }?.sharing }
        return Binding(get: { now() ?? PhoneLinkSharing(allowedAt: .distantPast, journal: false, checkins: false) },
                       set: { [weak self] in if now() != nil { done(self?.setSharing($0, for: device.id) ?? false) } })
    }
}

/// What the disk refused, until it is written or the member acts again.
@MainActor struct PhoneLinkShareProblem {
    private var given = false, withdrawn = false
    mutating func note(_ saved: Bool, _ phones: PhoneLinkRuntime) { withdrawn = !saved && phones.removalNotSaved; given = !saved && !withdrawn }
    func text(_ phones: PhoneLinkRuntime) -> String? {
        given ? PhoneLinkShare.notGiven : withdrawn && phones.removalNotSaved ? PhoneLinkShare.notWritten : nil
    }
}

// MARK: Réglages › Téléphone (the old look)

private struct PhoneLinkShareSwitches: View {
    @Binding var sharing: PhoneLinkSharing
    let id: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(PhoneLinkShare.all) { share in
                Toggle(isOn: $sharing[share: share.right]) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(share.title).font(.system(size: 13, weight: .medium))
                        Text(tu(share.detail)).font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                    }
                }
                .toggleStyle(.goalongSwitch).accessibilityIdentifier("\(id)-\(share.id)")
            }
        }
    }
}

private struct PhoneLinkShareNote: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(tu(text)).font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText).fixedSize(horizontal: false, vertical: true)
    }
}

/// Under a linked device: « Autoriser l’app complète », or its switches and « Ne plus partager ».
@MainActor struct PhoneLinkDeviceShare: View {
    @ObservedObject var phones: PhoneLinkRuntime
    let device: PhoneLinkDevice
    @State private var problem = PhoneLinkShareProblem()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !device.speaksV2 {
                PhoneLinkShareNote(PhoneLinkShare.browser)
            } else if device.sharing != nil {
                PhoneLinkShareSwitches(sharing: phones.sharing(of: device) { problem.note($0, phones) }, id: "phone-link-share")
                Button("Ne plus partager") { problem.note(phones.setSharing(nil, for: device.id), phones) }.buttonStyle(LHSecondaryButtonStyle())
                    .help(PhoneLinkShare.stopHelp).accessibilityLabel("Ne plus partager avec \(device.name)").accessibilityIdentifier("phone-link-share-stop")
            } else {
                PhoneLinkShareNote(PhoneLinkShare.offer)
                PhoneLinkShareNote(PhoneLinkShare.acts)
                PhoneLinkShareNote(PhoneLinkShare.never)
                Button(PhoneLinkShare.allow(device.name)) { problem.note(phones.setSharing(PhoneLinkSharing(allowedAt: GoalongToday.now), for: device.id), phones) }
                    .buttonStyle(LHSecondaryButtonStyle()).accessibilityIdentifier("phone-link-share-allow")
            }
            if let text = problem.text(phones) { Text(text).font(.system(size: 12)).foregroundStyle(LHTheme.warning).fixedSize(horizontal: false, vertical: true) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Before a code: what will leave, with the switches. The code comes after the click, with these choices.
@MainActor struct PhoneLinkPairChoice: View {
    @ObservedObject var phones: PhoneLinkRuntime
    @State private var sharing = PhoneLinkSharing(allowedAt: GoalongToday.now)

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Ce qui partira vers le téléphone").font(.system(size: 13, weight: .semibold)).accessibilityAddTraits(.isHeader)
            PhoneLinkShareNote("Toujours : " + PhoneLinkShare.always.lowercased() + ".")
            PhoneLinkShareSwitches(sharing: $sharing, id: "phone-link-pair-share")
            PhoneLinkShareNote(PhoneLinkShare.acts)
            PhoneLinkShareNote(PhoneLinkShare.never)
            PhoneLinkShareNote(PhoneLinkShare.browser)
            Button("Relier un téléphone") { phones.startPairing(sharing: PhoneLinkSharing(allowedAt: GoalongToday.now, journal: sharing.journal, checkins: sharing.checkins, health: sharing.health)) }
                .buttonStyle(LHPrimaryButtonStyle()).accessibilityIdentifier("phone-link-pair")
        }
    }
}
#endif
