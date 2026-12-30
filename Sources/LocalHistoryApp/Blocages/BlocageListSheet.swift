#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// « Nouvelle liste » and « Modifier la liste » (T-portage C1). « Plus de réglages… » opens the whole editor of the list
/// (exceptions, keywords, triggers, buttons, its own hours): nothing of it is lost.
@MainActor struct BlocageListSheet: View {
    @ObservedObject var controller: BlockingController
    let listID: UUID?
    let now: Date
    var usage: () async -> [GoalongActivityUsageItem] = { [] }
    var maxHeight: CGFloat?
    /// The identifier of the list just made or changed; nil = closed without a change.
    let onClose: (UUID?) -> Void
    @State private var full = false

    var body: some View {
        if full, let listID {
            BlockListSheet(controller: controller, listID: listID, now: now, maxHeight: maxHeight ?? 760) { onClose(listID) }
        } else {
            BlocageListForm(controller: controller, listID: listID, now: now, usage: usage, maxHeight: maxHeight,
                            title: listID == nil ? "Nouvelle liste" : "Modifier la liste", onMore: listID == nil ? nil : { full = true }, onClose: onClose)
        }
    }
}

/// The form of a list: nothing is written before its button.
@MainActor struct BlocageListForm: View {
    struct Draft: Equatable {
        var name = ""
        var mode = BlockList.Mode.block
        var sites: [String] = []
        var apps: [BlockAppRule] = []

        init(_ list: BlockList? = nil) {
            guard let list else { return }
            (name, mode, sites, apps) = (list.name, list.mode, list.sites.map(\.pattern), list.apps)
        }

        /// The list with this content; everything else it holds stays.
        func applied(to list: BlockList) -> BlockList {
            var next = list
            next.name = name.trimmingCharacters(in: .whitespacesAndNewlines); next.mode = mode
            next.sites = sites.map { BlockSiteRule(pattern: $0) }; next.apps = apps
            return next
        }
    }

    @ObservedObject var controller: BlockingController
    let listID: UUID?
    let now: Date
    var usage: () async -> [GoalongActivityUsageItem] = { [] }
    var maxHeight: CGFloat?
    let title: String
    var onMore: (() -> Void)?
    let onClose: (UUID?) -> Void
    @State private var draft: Draft
    @State private var typed = ""
    @State private var refusal: String?
    @State private var known: [BlockAppRule] = []
    @State private var used: [GoalongActivityUsageItem] = []
    @State private var confirmingDelete = false
    /// A list that exists is opened for what it holds, not for its name: the cursor waits in « Ajouter une app ou un site ».
    @FocusState private var addFocused: Bool
    private let initial: Draft

    init(controller: BlockingController, listID: UUID?, now: Date, usage: @escaping () async -> [GoalongActivityUsageItem] = { [] },
         maxHeight: CGFloat? = nil, title: String, onMore: (() -> Void)?, draft: Draft? = nil, onClose: @escaping (UUID?) -> Void) {
        self.controller = controller; self.listID = listID; self.now = now; self.usage = usage
        self.maxHeight = maxHeight; self.title = title; self.onMore = onMore; self.onClose = onClose
        initial = Draft(listID.flatMap(controller.list))
        _draft = State(initialValue: draft ?? initial)
    }

    private var list: BlockList? { listID.flatMap(controller.list) }
    private var nameIsEmpty: Bool { draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            BlocageSheetHeader(title: title) { onClose(nil) }.padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 16)
            GoalongSheetScroll(cap: maxHeight ?? 560) {
                VStack(alignment: .leading, spacing: 16) {
                    BlocageField(label: "Nom de la liste", placeholder: "Nom de la liste", text: $draft.name, size: 17, weight: .medium, height: 42, radius: 8)
                        .accessibilityIdentifier("blocking-list-name")
                    if let listID, controller.isStricterOnly(listID) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: "lock").font(.system(size: 11, weight: .semibold)).accessibilityHidden(true)
                            Text("Liste verrouillée : tu peux seulement la durcir.").fixedSize(horizontal: false, vertical: true)
                        }
                        .homeText(12, HomeTheme.ink).padding(.horizontal, 12).padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(HomeTheme.chip))
                    }
                    contents
                    if listID == nil, draft == Draft() { starts }
                    suggestions
                    type
                    if let onMore { more(onMore) }
                }
                .padding(.horizontal, 24).padding(.bottom, 20).frame(maxWidth: .infinity, alignment: .leading)
            }
            if let refusal {
                BlocageHelp(refusal, error: true).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 24).padding(.vertical, 10).background(HomeTheme.errorGround).accessibilityIdentifier("blocking-list-refusal")
            }
            HomeLine()
            footer
        }
        .frame(width: BlockRuleEditor.sheetWidth).background(HomeTheme.card).foregroundStyle(HomeTheme.body)
        .goalongDismissOnOutsideClick(isDirty: { draft != initial || !typed.isEmpty }, onCancel: { onClose(nil) })
        .taskWhenShown {
            known = await BlockingController.installedApps()
            used = await usage()
        }
        .alert("Supprimer « \(list?.name ?? initial.name) » ?", isPresented: $confirmingDelete) {
            Button("Annuler", role: .cancel) {}
            Button("Supprimer", role: .destructive, action: delete)
        } message: { Text("La liste part avec ses sites et ses apps. Aucune règle ne s’en sert.") }
        .accessibilityElement(children: .contain).accessibilityIdentifier("blocage-list-sheet")
    }

    /// The lists of one rule are one list on the page: they go together. What still protects says no here, in its words.
    private func delete() {
        guard let listID else { return }
        if controller.deleteRule(of: listID) { onClose(nil); return }
        refusal = controller.error ?? "La liste n’a pas pu être supprimée."
        controller.error = nil
    }

    // MARK: Content

    private var contents: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !draft.sites.isEmpty || !draft.apps.isEmpty {
                BlockingFlow(spacing: 6) {
                    ForEach(draft.sites, id: \.self) { site in BlocageItemPill(item: .site(site)) { draft.sites.removeAll { $0 == site } } }
                    ForEach(draft.apps) { app in BlocageItemPill(item: .app(app)) { draft.apps.removeAll { $0 == app } } }
                }
            }
            HStack(spacing: 8) {
                BlocageField(label: "Ajouter une app ou un site", placeholder: "Ajouter une app ou un site", text: $typed)
                    .onSubmit(add).focused($addFocused).takesKeyboardWhenShown($addFocused, if: listID != nil).accessibilityIdentifier("blocking-list-add-field")
                Button("Ajouter", action: add).buttonStyle(HomeSecondaryButtonStyle(tall: true)).disabled(typed.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityIdentifier("blocking-list-add")
            }
        }
    }

    /// An installed app by its name, else a site. Pure.
    static func item(_ text: String, apps: [BlockAppRule]) -> BlockingItem? {
        func fold(_ value: String) -> String { value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "fr_FR")) }
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        if let app = apps.first(where: { fold($0.name) == fold(clean) }) { return .app(app) }
        if clean.contains("."), let site = BlockingRules.normalizeSite(clean) { return .site(site) }
        let close = apps.filter { fold($0.name).hasPrefix(fold(clean)) }
        return close.count == 1 ? close.first.map(BlockingItem.app) : nil
    }

    private func add() {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        guard let item = Self.item(text, apps: known) else {
            refusal = "Aucune app ni aucun site à ce nom. Écris le nom d’une app installée, ou une adresse comme youtube.com."
            return
        }
        refusal = nil; typed = ""; insert(item)
    }

    private func insert(_ item: BlockingItem) {
        switch item {
        case .site(let site): if !draft.sites.contains(site) { draft.sites.append(site) }
        case .app(let app): if !draft.apps.contains(where: { $0.bundleIdentifier == app.bundleIdentifier }) { draft.apps.append(app) }
        case .symbol: break
        }
    }

    private var starts: some View {
        BlockingFlow(spacing: 14) {
            Text("Ou partir de").homeText(12, HomeTheme.muted)
            ForEach(controller.suggestions) { suggestion in
                Button {
                    draft.name = suggestion.title
                    suggestion.sites.compactMap(BlockingRules.normalizeSite).forEach { insert(.site($0)) }
                    suggestion.apps.forEach { insert(.app($0)) }
                } label: { Text(suggestion.title).underline().homeText(12, .medium, HomeTheme.ink) }
                .buttonStyle(.plain).accessibilityIdentifier("blocking-suggestion-\(suggestion.id)")
            }
        }
    }

    /// What took time today and is not in the list yet: four at most.
    static func offers(_ used: [GoalongActivityUsageItem], known: [BlockAppRule], draft: Draft) -> [(item: BlockingItem, seconds: TimeInterval)] {
        var result: [(item: BlockingItem, seconds: TimeInterval)] = []
        for value in used.sorted(by: { $0.seconds > $1.seconds }) where value.seconds >= 60 && result.count < 4 {
            if value.isWebsite {
                guard let site = BlockingRules.normalizeSite(value.name), !draft.sites.contains(site) else { continue }
                result.append((.site(site), value.seconds))
            } else if let app = known.first(where: { $0.bundleIdentifier == value.bundleIdentifier }),
                      !draft.apps.contains(where: { $0.bundleIdentifier == app.bundleIdentifier }) {
                result.append((.app(app), value.seconds))
            }
        }
        return result
    }

    @ViewBuilder private var suggestions: some View {
        let offers = Self.offers(used, known: known, draft: draft)
        if !offers.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Ce qui t’a pris du temps aujourd’hui").homeText(12, HomeTheme.muted)
                BlockingFlow(spacing: 6) {
                    ForEach(Array(offers.enumerated()), id: \.offset) { _, offer in
                        Button { insert(offer.item) } label: {
                            HStack(spacing: 6) {
                                Text("+ \(BlocageItemPill.name(offer.item))").homeText(12, HomeTheme.ink)
                                Text(BlockingFormat.duration(minutes: max(1, Int(offer.seconds / 60)))).homeText(12, HomeTheme.muted).monospacedDigit()
                            }
                            .padding(.horizontal, 10).frame(height: 28)
                            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(HomeTheme.border, lineWidth: 1))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).accessibilityLabel("Ajouter \(BlocageItemPill.name(offer.item))")
                    }
                }
            }
            .accessibilityElement(children: .contain).accessibilityIdentifier("blocking-list-today")
        }
    }

    private var type: some View {
        BlocageFoldFrame {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Type").homeText(13, HomeTheme.body)
                    Spacer(minLength: 12)
                    Text(draft.mode == .block ? "Distractions à masquer" : "Apps qui restent ouvertes").homeText(13, .medium, HomeTheme.ink)
                }
                .frame(height: 22)
                HStack(spacing: 6) {
                    BlocageChip(title: "À masquer", selected: draft.mode == .block, fill: true) { draft.mode = .block }
                        .accessibilityIdentifier("blocking-list-mode-block")
                    BlocageChip(title: "Garder seulement", selected: draft.mode == .allowOnly, fill: true) { draft.mode = .allowOnly }
                        .accessibilityIdentifier("blocking-list-mode-allow")
                }
                BlocageHelp(draft.mode == .block ? "Masquées, jamais fermées. Ton travail est conservé." : "Pendant une règle, tout le reste est masqué.")
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
        }
    }

    private func more(_ open: @escaping () -> Void) -> some View {
        HStack(spacing: 14) {
            if let list, let words = list.keywords?.count, words > 0 { BlocageHelp(FrenchCount.count(words, "mot-clé", "mots-clés")) }
            if let list, let count = list.exceptions?.count, count > 0 { BlocageHelp(FrenchCount.count(count, "exception", "exceptions")) }
            Button("Plus de réglages…") { if draft == initial || store() { open() } }
                .buttonStyle(HomeLinkButtonStyle()).help("Exceptions, mots-clés, déclencheurs, boutons d’ouverture, horaires de la liste.")
                .accessibilityIdentifier("blocking-list-more")
        }
    }

    // MARK: Writes

    /// The rules that hold the list. Same reading as the page.
    private var uses: Int {
        guard let listID else { return 0 }
        return BlocageThings.uses([listID], rules: BlockRules.current(blocking: controller, braise: nil, jev: [], now: now), lists: controller.lists)
    }

    /// One change of the engine, judged by it: a weakening asks its stop or is refused.
    private func store() -> Bool {
        if listID != nil, list == nil { refusal = "Cette liste n’existe plus."; return false }
        let base = list ?? BlockList(name: "")
        let id = base.id, answer = controller.save(draft.applied(to: base))
        made = answer == nil ? id : nil
        refusal = answer
        return answer == nil
    }
    @State private var made: UUID?

    private var footer: some View {
        HStack(spacing: 10) {
            if let listID {
                if uses == 0 {
                    Button("Supprimer") {
                        if controller.ruleLists(listID).count == 1, controller.deleteWithUndo(listID) { onClose(nil) } else { confirmingDelete = true }
                    }
                    .buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("blocking-list-delete")
                } else {
                    Text("Utilisée par \(FrenchCount.count(uses, "règle", "règles"))").homeText(12, HomeTheme.muted)
                }
            }
            Spacer(minLength: 0)
            Button("Annuler") { onClose(nil) }.buttonStyle(HomeSecondaryButtonStyle(tall: true)).keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("blocking-list-cancel")
            Button(listID == nil ? "Créer la liste" : "Enregistrer la liste") {
                if !typed.isEmpty { add(); if refusal != nil { return } }
                if store() { onClose(made) }
            }
            .buttonStyle(HomeMainButtonStyle()).keyboardShortcut(.defaultAction).disabled(nameIsEmpty)
            .accessibilityIdentifier("blocking-list-save")
        }
        .padding(.horizontal, 24).padding(.top, 14).padding(.bottom, 18)
    }
}
#endif
