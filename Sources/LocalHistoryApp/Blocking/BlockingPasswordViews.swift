#if os(macOS)
import SwiftUI

extension BlockLock {
    /// Weakest first: the order the member reads them in.
    static let ordered: [BlockLock] = [.free, .typing, .password, .locked]

    var title: String {
        switch self {
        case .free: return "Libre"
        case .typing: return tu("Difficile")
        case .password: return "Mot de passe"
        case .locked: return "Verrouillé"
        }
    }

    var symbol: String {
        switch self {
        case .free: return "lock.open"
        case .typing: return "lock"
        case .password: return "key.fill"
        case .locked: return "lock.fill"
        }
    }
}

/// How hard a block is to stop. « Mot de passe » needs the blocking password first: the picker
/// offers to set it right there, so the choice never ends on a refusal.
@MainActor struct BlockingLockPicker: View {
    @ObservedObject var controller: BlockingController
    @Binding var lock: BlockLock
    /// Locks below this one cannot be chosen (a locked program can only get stricter).
    var minimum: BlockLock = .free
    @State private var settingPassword = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            GoalongSegmentedControl("Arrêt", selection: Binding(get: { lock }, set: { lock = stronger($0, minimum) }),
                                    options: BlockLock.ordered.filter { $0.strength >= minimum.strength }) { $0.title }
            BlockingLockExplainer(lock: lock)
            if lock == .password, !controller.hasPassword {
                HStack(spacing: 10) {
                    Text("Pas encore de mot de passe.")
                        .font(.system(size: 12)).foregroundStyle(LHTheme.warning).fixedSize()
                    Button("Le choisir…") { settingPassword = true }
                        .buttonStyle(LHQuietButtonStyle()).fixedSize()
                        .accessibilityIdentifier("blocking-password-set")
                }
            }
        }
        .sheet(isPresented: $settingPassword) {
            BlockingPasswordSheet(controller: controller, purpose: .create) { settingPassword = false }
                .goalongControls()
        }
    }
}

private func stronger(_ a: BlockLock, _ b: BlockLock) -> BlockLock { a.strength >= b.strength ? a : b }

/// T-060 L2: which password stops a « Mot de passe » range, block or red-screen range: the blocking password, a named
/// one, or « Nouveau mot de passe… » (creates a named one and picks it, T-060 L2b). The menu shows once a named one exists; « Nouveau » once any password exists (before, the stop row offers the first).
@MainActor struct BlockingPasswordProfilePicker: View {
    @ObservedObject var controller: BlockingController
    @Binding var profile: UUID?
    @State private var creating = false
    @State private var before: Set<UUID> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !controller.passwordProfiles.isEmpty {
                Picker("Mot de passe", selection: $profile) {
                    Text("Mot de passe de blocage").tag(UUID?.none)
                    ForEach(controller.passwordProfiles) { summary in
                        Text(summary.defined ? summary.name : "\(summary.name) (illisible)").tag(UUID?.some(summary.id))
                    }
                }
                .pickerStyle(.menu).fixedSize()
                .accessibilityIdentifier("blocking-password-profile")
                if profile.map({ id in !controller.passwordProfiles.contains { $0.id == id } }) == true {
                    Text(tu("Ce mot de passe n’existe plus : choisissez-en un autre."))
                        .font(.system(size: 12)).foregroundStyle(LHTheme.warning)
                } else if profile != nil, !controller.passwordAvailable(profile) {
                    Text("Ce mot de passe n’est pas utilisable : la plage serait verrouillée.")
                        .font(.system(size: 12)).foregroundStyle(LHTheme.warning)
                }
            }
            if controller.hasPassword || !controller.passwordProfiles.isEmpty,
               controller.passwordProfiles.count < BlockPasswordProfile.maximumCount {
                Button("Nouveau mot de passe…") { before = Set(controller.passwordProfiles.map(\.id)); creating = true }
                    .buttonStyle(LHQuietButtonStyle()).controlSize(.small).fixedSize()
                    .accessibilityIdentifier("blocking-password-profile-new")
            }
        }
        .sheet(isPresented: $creating) {
            BlockingPasswordSheet(controller: controller, purpose: .createProfile) {
                creating = false
                // The profile just created is the new choice.
                if let made = controller.passwordProfiles.first(where: { !before.contains($0.id) }) { profile = made.id }
            }.goalongControls()
        }
    }
}

/// T-060 L2: the named passwords, under the blocking password in « Protection ».
@MainActor struct BlockingPasswordProfileRows: View {
    @ObservedObject var controller: BlockingController
    @Binding var purpose: BlockingPasswordSheet.Purpose?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(controller.passwordProfiles) { summary in
                HStack(spacing: 12) {
                    Image(systemName: "key").font(.system(size: 13)).foregroundStyle(LHTheme.tertiaryText)
                        .frame(width: 20).accessibilityHidden(true)
                    Text(summary.name).font(.system(size: 13))
                    Spacer(minLength: 12)
                    Menu(summary.defined ? (summary.inUse ? "En cours" : "Défini") : "Illisible") {
                        Button("Renommer…") { purpose = .renameProfile(summary.id) }
                        Button("Changer…") { purpose = .changeProfile(summary.id) }
                        Button("Supprimer…") { purpose = .deleteProfile(summary.id) }
                    }
                    .menuStyle(.borderlessButton).fixedSize()
                    .foregroundStyle(LHTheme.secondaryText)
                    .accessibilityLabel("Actions pour le mot de passe « \(summary.name) »")
                }
                .frame(minHeight: 32)
                .accessibilityIdentifier("blocking-password-profile-row")
            }
            if controller.hasPassword || !controller.passwordProfiles.isEmpty,
               controller.passwordProfiles.count < BlockPasswordProfile.maximumCount {
                Button("Ajouter un mot de passe nommé…") { purpose = .createProfile }
                    .buttonStyle(LHQuietButtonStyle()).controlSize(.small)
                    .padding(.leading, 32).padding(.vertical, 6)
                    .accessibilityIdentifier("blocking-password-profile-add")
            }
        }
    }
}

/// Every use of the blocking password: choose it, unlock one block, change or remove it.
@MainActor struct BlockingPasswordSheet: View {
    enum Purpose: Equatable {
        case create
        /// Stops an active block, cancels a scheduled one or skips one program range.
        case unlock(UUID, what: String)
        case change
        case remove
        /// One break more for a password block whose breaks of the day are used.
        case extraBreak(UUID, what: String)
        /// T-060 L2: a named password, for the rules that should not share the blocking password.
        case createProfile
        case renameProfile(UUID)
        case changeProfile(UUID)
        case deleteProfile(UUID)
    }

    @ObservedObject var controller: BlockingController
    let purpose: Purpose
    var onClose: () -> Void
    /// Renders only: Caps Lock shown on or off whatever the keyboard says.
    var capsLock: Bool?
    @State private var old = ""
    @State private var new = ""
    @State private var again = ""
    @State private var name = ""
    @State private var message: String?
    @State private var deriving = false
    /// The last try was a wrong password: the sheet also says what « oublié » means.
    @State private var refusedPassword = false
    @State private var closed = false
    @FocusState private var focused: Field?

    enum Field: Hashable { case old, new, again, name }

    /// Long enough that it is not guessed, short enough that a friend types it without a fuss.
    static let minimumLength = 6

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(LHTheme.sheetTitleFont).tracking(-0.4)
                Text(subtitle).font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if purpose == .create || purpose == .createProfile { handOver }
            VStack(alignment: .leading, spacing: 10) {
                if needsName {
                    GoalongFormField(title: "Nom") {
                        TextField("", text: $name)
                            .textFieldStyle(GoalongFieldStyle()).focused($focused, equals: .name)
                            .accessibilityLabel("Nom du mot de passe")
                            .accessibilityIdentifier("blocking-password-name")
                    }
                }
                if needsOld {
                    GoalongFormField(title: oldTitle) {
                        SecureField("", text: $old).withoutSavedPasswords()
                            .textFieldStyle(GoalongFieldStyle()).focused($focused, equals: .old)
                            .accessibilityLabel(oldTitle)
                            .accessibilityIdentifier("blocking-password-field")
                    }
                }
                if needsNew {
                    GoalongFormField(title: isChange ? "Nouveau mot de passe" : "Mot de passe") {
                        SecureField("", text: $new).withoutSavedPasswords()
                            .textFieldStyle(GoalongFieldStyle()).focused($focused, equals: .new)
                            .accessibilityLabel(isChange ? "Nouveau mot de passe" : "Mot de passe")
                            .accessibilityIdentifier("blocking-password-new")
                    }
                    GoalongFormField(title: "Confirmer le mot de passe") {
                        SecureField("", text: $again).withoutSavedPasswords()
                            .textFieldStyle(GoalongFieldStyle()).focused($focused, equals: .again)
                            .accessibilityLabel("Confirmer le mot de passe")
                            .accessibilityIdentifier("blocking-password-again")
                    }
                }
                if needsOld || needsNew { CapsLockNotice(fixed: capsLock) }
            }
            if let message {
                GoalongNote(message, tone: .warning).accessibilityIdentifier("blocking-password-message")
                if needsOld, refusedPassword { Text(BlockingPasswordHelp.forgotten).font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText) }
            }
            HStack {
                Spacer()
                Button(cancelTitle) { closed = true; clear(); onClose() }.keyboardShortcut(.cancelAction)
                Button(actionTitle, action: submit)
                    .buttonStyle(LHPrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .disabled(deriving)
                    .accessibilityIdentifier("blocking-password-submit")
            }
        }
        .font(.system(size: 13))
        .padding(28).frame(width: 480)
        .background(LHTheme.pageBackground)
        .onAppearWhenShown {
            if case .renameProfile(let id) = purpose { name = controller.passwordProfileName(id) ?? "" }
            focused = Self.firstField(purpose)
        }
    }

    /// T-063: the field that takes the keys when the sheet opens: the password to check, or the new one for « create ».
    static func firstField(_ purpose: Purpose) -> Field {
        switch purpose {
        case .create: return .new
        case .createProfile, .renameProfile: return .name
        default: return .old
        }
    }

    private var profileID: UUID? {
        switch purpose {
        case .renameProfile(let id), .changeProfile(let id), .deleteProfile(let id): return id
        default: return nil
        }
    }

    private var profileName: String { profileID.flatMap(controller.passwordProfileName) ?? "" }
    private var isChange: Bool { if case .changeProfile = purpose { return true }; return purpose == .change }
    private var oldTitle: String {
        if isChange { return "Mot de passe actuel" }
        if profileID != nil { return "Mot de passe « \(profileName) »" }
        return "Mot de passe de blocage"
    }

    /// The point of the password: someone else keeps it.
    private var handOver: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array([
                ("person.2", tu("Demandez à un proche de le taper, sans vous le montrer.")),
                ("key", tu("Votre proche le garde. Sans lui, un blocage « Mot de passe » va jusqu’à sa fin.")),
                ("arrow.counterclockwise", "Oublié ? Le blocage finit à son heure. Goalong ne peut pas le retrouver."),
            ].enumerated()), id: \.offset) { _, line in
                // A fixed icon column keeps the three texts on one left edge.
                Label { Text(line.1).fixedSize(horizontal: false, vertical: true) } icon: {
                    Image(systemName: line.0).frame(width: 18)
                }
                .font(.system(size: 12)).foregroundStyle(LHTheme.text)
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(LHTheme.insetBackground, in: RoundedRectangle(cornerRadius: LHTheme.controlRadius, style: .continuous))
    }

    private var title: String {
        switch purpose {
        case .create: return "Mot de passe de blocage"
        case .unlock: return "Débloquer avec le mot de passe"
        case .change: return "Changer le mot de passe"
        case .remove: return "Supprimer le mot de passe"
        case .extraBreak: return "Pause supplémentaire"
        case .createProfile: return "Nouveau mot de passe nommé"
        case .renameProfile: return "Renommer le mot de passe"
        case .changeProfile: return "Changer « \(profileName) »"
        case .deleteProfile: return "Supprimer « \(profileName) »"
        }
    }

    private var subtitle: String {
        switch purpose {
        case .create:
            return "Un seul mot de passe pour tous les blocages « Mot de passe ». Il faut le taper pour les arrêter, alléger leurs listes, couper le module ou quitter Goalong."
        case .unlock(_, let what), .extraBreak(_, let what): return what
        case .change: return "Possible seulement quand aucun blocage « Mot de passe » n’est actif ou prévu."
        case .remove: return "Possible seulement quand aucun blocage « Mot de passe » n’est actif ou prévu."
        case .createProfile:
            return "Un mot de passe à part, pour les plages qui le choisissent. Le mot de passe de blocage ne les arrête pas."
        case .renameProfile: return "Le mot de passe reste le même."
        case .changeProfile: return "Possible seulement quand aucun blocage qui l’utilise n’est actif ou prévu."
        case .deleteProfile: return "Possible seulement quand plus aucune plage ne l’utilise."
        }
    }

    private var actionTitle: String {
        switch purpose {
        case .create: return "Enregistrer"
        case .unlock: return "Débloquer"
        case .change: return "Changer"
        case .remove: return "Supprimer"
        case .extraBreak: return "Prendre la pause"
        case .createProfile: return "Enregistrer"
        case .renameProfile: return "Renommer"
        case .changeProfile: return "Changer"
        case .deleteProfile: return "Supprimer"
        }
    }

    private var cancelTitle: String {
        switch purpose {
        case .unlock, .extraBreak: return "Garder le blocage"
        default: break
        }
        return "Annuler"
    }

    private var needsOld: Bool {
        switch purpose {
        case .create, .createProfile, .renameProfile: return false
        default: return true
        }
    }
    private var needsNew: Bool { purpose == .create || purpose == .createProfile || isChange }
    private var needsName: Bool { purpose == .createProfile || profileID != nil && !needsOld }

    /// What is still missing, in the order of the fields, and the field to fill. Nil = the sheet can be sent.
    private var missing: (words: String, field: Field)? {
        if needsName, BlockPasswordProfile.normalizedName(name) == nil { return ("Le nom doit contenir de 1 à 40 caractères.", .name) }
        if needsOld, old.isEmpty { return (profileID == nil && !isChange ? BlockingController.emptyPasswordText : "Entre le mot de passe actuel.", .old) }
        if needsNew, new.count < Self.minimumLength { return ("Le mot de passe doit avoir \(Self.minimumLength) caractères au moins.", .new) }
        if needsNew, new != again { return (again.isEmpty ? "Confirme le mot de passe." : "Les deux mots de passe sont différents.", .again) }
        return nil
    }

    private func submit() {
        guard !deriving else { return }
        refusedPassword = false
        // Nothing is sent before the sheet is ready (T-063), and no click is without an answer (D71).
        if let missing {
            if missing.field == .again { again = "" }
            message = missing.words; focused = missing.field
            return
        }
        if case .renameProfile(let id) = purpose {
            // Renaming asks no password: nothing to derive.
            if let refusal = controller.renamePasswordProfile(id, to: name) { message = refusal; focused = .name } else { clear(); onClose() }
            return
        }
        // The slow key derivation runs off the main actor; the checks and counters run in `apply()` right after.
        deriving = true
        let oldText = needsOld ? old : nil, newText = needsNew ? new : nil
        var profile = profileID
        if case .unlock(let id, _) = purpose { profile = controller.passwordProfileID(forBlock: id) }
        Task { @MainActor in
            await controller.prepareDerivations(old: oldText, new: newText, profile: profile)
            deriving = false
            // « Annuler » during the check: nothing is applied, no try is counted.
            if !closed { apply() }
            controller.discardPreparedDerivations()
        }
    }

    private func apply() {
        let result: BlockingPasswordResult
        switch purpose {
        case .create: result = controller.setPassword(new) ? .ok : .refused(reason: controller.error ?? tu("Mot de passe refusé : choisissez-en un non vide, plus court."))
        case .unlock(let id, _): result = controller.unlockWithPassword(old, blockID: id)
        case .change: result = controller.changePassword(old: old, new: new)
        case .remove: result = controller.removePassword(old: old)
        case .extraBreak(let id, _): result = controller.takeBreak(listID: id, password: old)
        case .createProfile:
            result = controller.createPasswordProfile(name: name, password: new) != nil ? .ok
                : .refused(reason: controller.error ?? tu("Mot de passe refusé : choisissez-en un non vide, plus court."))
        case .renameProfile: result = .ok
        case .changeProfile(let id): result = controller.changePasswordProfile(id, old: old, new: new)
        case .deleteProfile(let id): result = controller.deletePasswordProfile(id, password: old)
        }
        switch result {
        case .ok:
            controller.error = nil
            clear(); onClose()
        case .wrong(let remaining):
            controller.error = nil
            old = ""; refusedPassword = true; focused = .old
            message = Self.wrongMessage(remaining: remaining, purpose: purpose)
        case .wait(let until):
            controller.error = nil
            old = ""; refusedPassword = true; focused = .old
            message = tu("Trop d’essais. Réessayez \(BlockingFormat.moment(until)).")
        case .refused(let reason):
            controller.error = nil
            message = reason
        }
    }

    private func clear() { old = ""; new = ""; again = ""; name = "" }

    static func wrongMessage(remaining: Int, purpose: Purpose) -> String {
        var lead = "Mot de passe incorrect"
        if case .extraBreak = purpose { lead += " : pas de pause supplémentaire" }
        return BlockingPasswordHelp.wrongMessage(remaining: remaining, lead: lead)
    }
}

/// One password for one action (the rule switch's stop, T-063): the field has the focus, Enter sends, Esc keeps the
/// rule, an empty field sends nothing, and a refusal stays under the field for another try.
@MainActor struct BlockingPasswordPrompt: View {
    let title: String
    let message: String
    let actionTitle: String
    /// Nil = done; otherwise why not.
    let submit: (String) -> String?
    let onClose: () -> Void
    /// The controller whose password check `submit` runs: its key derivation runs off the main actor (T-057 C4).
    var deriving: BlockingController?
    /// Renders only.
    var capsLock: Bool?
    @State private var password = ""
    @State private var refusal: String?
    @State private var busy = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(LHTheme.sheetTitleFont).tracking(-0.4)
                Text(message).font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 10) {
                GoalongFormField(title: "Mot de passe de blocage") {
                    SecureField("", text: $password).withoutSavedPasswords()
                        .textFieldStyle(GoalongFieldStyle()).focused($focused)
                        .onSubmit(send)
                        .accessibilityLabel("Mot de passe de blocage")
                        .accessibilityIdentifier("blocking-password-prompt-field")
                }
                CapsLockNotice(fixed: capsLock)
            }
            if let refusal {
                GoalongNote(refusal, tone: .warning).accessibilityIdentifier("blocking-password-prompt-message")
            }
            HStack {
                Spacer()
                Button("Annuler") { password = ""; onClose() }.keyboardShortcut(.cancelAction)
                Button(actionTitle, action: send)
                    .buttonStyle(LHPrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .disabled(password.isEmpty || busy)
                    .accessibilityIdentifier("blocking-password-prompt-submit")
            }
        }
        .font(.system(size: 13))
        .padding(28).frame(width: 440)
        .background(LHTheme.pageBackground)
        .takesKeyboardWhenShown($focused)
    }

    private func send() {
        guard !busy else { return }
        let typed = password
        password = ""
        guard let deriving, !typed.isEmpty else { finish(Self.answer(typed, submit: submit)); return }
        busy = true
        Task { @MainActor in
            let words = await deriving.withPreparedPassword(typed) { Self.answer(typed, submit: submit) }
            busy = false
            finish(words)
        }
    }

    private func finish(_ words: String?) {
        switch words {
        case .none: onClose()
        case .some(let words): refusal = words; focused = true
        }
    }

    /// Nil = done. An empty field is never sent (no try counted). Pure.
    static func answer(_ typed: String, submit: (String) -> String?) -> String? {
        guard !typed.isEmpty else { return BlockingController.emptyPasswordText }
        return submit(typed)
    }
}

/// One-time blocks set for later, under the state: each can be cancelled at the price of its lock.
@MainActor struct BlockingScheduledList: View {
    @ObservedObject var controller: BlockingController
    let now: Date
    var onTyping: (BlockSession) -> Void
    var onPassword: (BlockSession) -> Void

    var body: some View {
        let upcoming = controller.scheduledBlocks.filter { $0.start > now }
        if !upcoming.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text("Programmés une fois").font(.system(size: 12, weight: .medium))
                    .foregroundStyle(LHTheme.secondaryText).padding(.bottom, 6)
                ForEach(upcoming) { session in
                    if session.id != upcoming.first?.id { GoalongRowDivider() }
                    row(session)
                }
            }
            .accessibilityIdentifier("blocking-scheduled")
        }
    }

    private func row(_ session: BlockSession) -> some View {
        let lists = session.listIDs.compactMap(controller.list)
        return HStack(spacing: 12) {
            BlockingIconCluster(lists: lists, size: 18, limit: 5)
            VStack(alignment: .leading, spacing: 2) {
                Text(lists.map(\.name).joined(separator: ", ")).font(.system(size: 13, weight: .medium)).lineLimit(1)
                Text("\(BlockingFormat.moment(session.start, now: now)) → \(BlockingFormat.endTime(session.end))")
                    .font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
            }
            Spacer(minLength: 12)
            Label(session.lock.title, systemImage: session.lock.symbol)
                .font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
            switch session.lock {
            case .free: Button("Annuler") { controller.cancelScheduled(id: session.id) }
            case .typing: Button("Annuler…") { onTyping(session) }
            case .password: Button("Annuler…") { onPassword(session) }
            case .locked: EmptyView()
            }
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .contain)
    }
}
/// Help under every blocking password field (Mathis, 2026-12-08: « Test123 » typed for « test123 », and no way out):
/// « Verr. Maj activé » while Caps Lock is on, and after a refusal « Attention aux majuscules » with the tries left.
@MainActor enum BlockingPasswordHelp {
    static let capsLockText = "Verr. Maj activé"
    static let caseHint = "Attention aux majuscules."
    /// After a refusal: the way out, without opening one.
    static let forgotten = "Oublié ? Goalong ne peut pas le retrouver. Le blocage en cours finit à son heure."

    /// « Mot de passe incorrect. Attention aux majuscules. Encore 4 essais avant une attente. »
    static func wrongMessage(remaining: Int, lead: String = "Mot de passe incorrect") -> String {
        let tries = remaining > 0 ? " Encore \(GoalongUIFormat.count(remaining, "essai")) avant une attente." : ""
        return lead + ". " + caseHint + tries
    }

    /// The keyboard's Caps Lock now. Always off in tests and renders (a picture never depends on the real keyboard);
    /// they pass a fixed state to the views instead.
    static var capsLockIsOn: @MainActor () -> Bool = {
        NSClassFromString("XCTestCase") == nil && NSEvent.modifierFlags.contains(.capsLock)
    }

    /// The accessory of an AppKit password alert: the field, « Verr. Maj activé » under it, then the alert's own
    /// `note` (a refusal) when it has one. The height is fixed: the alert never jumps when a line appears.
    /// `capsLock`: renders only, a fixed state instead of the keyboard's.
    static func accessory(_ field: NSTextField, note: NSTextField? = nil, capsLock: Bool? = nil) -> NSView {
        let width = max(field.frame.width, 280)
        field.widthAnchor.constraint(equalToConstant: width).isActive = true
        let stack = NSStackView(views: [field, CapsLockLabel.make(fixed: capsLock)] + (note.map { [$0] } ?? []))
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 6
        stack.frame = NSRect(x: 0, y: 0, width: width, height: field.frame.height + 22 + (note == nil ? 0 : 50))
        return stack
    }
}

/// Follows Caps Lock while a password field is on screen: read at once, at each modifier key Goalong receives, and
/// when Goalong comes back to the front (the key may have changed elsewhere).
@MainActor final class CapsLockWatcher: ObservableObject {
    @Published private(set) var isOn: Bool
    private var monitor: Any?
    private var observer: NSObjectProtocol?

    init() {
        isOn = BlockingPasswordHelp.capsLockIsOn()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            let on = event.modifierFlags.contains(.capsLock)
            MainActor.assumeIsolated { self?.set(on) }
            return event
        }
        observer = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.set(BlockingPasswordHelp.capsLockIsOn()) }
        }
    }

    deinit {
        if let monitor { NSEvent.removeMonitor(monitor) }
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    private func set(_ on: Bool) { if isOn != on { isOn = on } }
}

/// « Verr. Maj activé » under a blocking password field, only while Caps Lock is on.
@MainActor struct CapsLockNotice: View {
    /// Renders and tests: a fixed state instead of the keyboard's.
    var fixed: Bool?
    @StateObject private var watcher = CapsLockWatcher()

    var body: some View {
        if fixed ?? watcher.isOn {
            Label(BlockingPasswordHelp.capsLockText, systemImage: "capslock.fill")
                .font(.system(size: 12, weight: .medium)).foregroundStyle(LHTheme.warning)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("blocking-password-caps-lock")
        }
    }
}

/// AppKit side of `CapsLockNotice`, for the password alerts: hidden unless Caps Lock is on, kept in step while its
/// window is there.
@MainActor final class CapsLockLabel: NSTextField {
    private var monitor: Any?
    private var observer: NSObjectProtocol?
    /// Renders only: a fixed state, the keyboard is not followed.
    private var fixed: Bool?

    static func make(fixed: Bool? = nil) -> CapsLockLabel {
        let label = CapsLockLabel(labelWithString: "⇪ " + BlockingPasswordHelp.capsLockText)
        label.font = .systemFont(ofSize: 11, weight: .medium)
        label.textColor = .systemOrange
        label.setAccessibilityIdentifier("blocking-password-caps-lock")
        label.fixed = fixed
        label.show(fixed ?? BlockingPasswordHelp.capsLockIsOn())
        return label
    }

    func show(_ on: Bool) { isHidden = !on }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let monitor { NSEvent.removeMonitor(monitor) }
        if let observer { NotificationCenter.default.removeObserver(observer) }
        monitor = nil; observer = nil
        guard window != nil, fixed == nil else { return }
        show(BlockingPasswordHelp.capsLockIsOn())
        monitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            let on = event.modifierFlags.contains(.capsLock)
            MainActor.assumeIsolated { self?.show(on) }
            return event
        }
        observer = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.show(BlockingPasswordHelp.capsLockIsOn()) }
        }
    }
}
#endif
