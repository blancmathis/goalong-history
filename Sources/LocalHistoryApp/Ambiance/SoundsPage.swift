#if os(macOS)
import Ambiance
import AppKit
import AppleScreenTime
import Combine
import SwiftUI
import UniformTypeIdentifiers

/// The twenty sounds of the app in the order and with the names of the new interface. The ids are those of the engine.
enum SoundsCatalog {
    struct Piece: Identifiable, Equatable {
        let id: String
        let name: String
        let kind: AmbianceSource.Kind
    }
    static let focus = pieces(.focus, [("orbit", "Orbite"), ("gravite", "Gravité"), ("sonar", "Sonar"), ("ambre", "Ambre"), ("canopee", "Canopée"),
                                       ("meridien", "Méridien"), ("sillage", "Sillage"), ("filigrane", "Filigrane"), ("confluence", "Confluent"),
                                       ("sanctuaire", "Sanctuaire")])
    static let relax = pieces(.relax, [("lagoon", "Lagon"), ("stillwater", "Eau calme"), ("hearth", "Âtre"), ("reverie", "Rêverie"), ("driftwood", "Bois flotté")])
    static let textures = pieces(.texture, [("rain", "Pluie douce"), ("ocean", "Marée"), ("brown", "Velours brun"), ("pink", "Air rose"), ("aube", "Aube")])
    static let all = focus + relax + textures

    private static func pieces(_ kind: AmbianceSource.Kind, _ values: [(String, String)]) -> [Piece] { values.map { Piece(id: $0.0, name: $0.1, kind: kind) } }

    static func name(of source: AmbianceSource) -> String {
        source.kind == .ownFile ? AmbiancePageContent.fileTitle(source.title) : all.first { $0.id == source.id }?.name ?? source.title
    }
    static func kindName(_ kind: AmbianceSource.Kind) -> String { kind == .texture ? "Textures" : kind.displayName }
    static func pack(of kind: AmbianceSource.Kind) -> String? {
        switch kind {
        case .focus, .relax: return "orchestra"
        case .texture: return "textures"
        case .ownFile: return nil
        }
    }
    static func tone(_ kind: AmbianceSource.Kind) -> Color {
        switch kind {
        case .focus: return HomeTheme.lime
        case .relax: return HomeTheme.health
        case .texture, .ownFile: return HomeTheme.lineStrong
        }
    }
}

/// « Lancer avec les séances »: off at first, and only a choice of the new interface.
enum SoundsWithSessions {
    static let key = "goalong.sounds.withSessions"
    /// The gallery only: a session it starts reads no preference.
    nonisolated(unsafe) static var gallery: Bool?
    static var isOn: Bool { GoalongNewInterface.current && (gallery ?? GoalongDefaults.standard.bool(forKey: key)) }
}

/// What has played since the app opened, for the small player of the menu, and the sound to start when its pack arrives.
/// It creates no controller and starts nothing by itself.
@MainActor final class SoundsDeck: ObservableObject {
    static let shared = SoundsDeck()
    struct Now: Equatable {
        var source: AmbianceSource
        var playing: Bool
        var failed = false
    }
    @Published private(set) var now: Now?
    private(set) var wanted: String?
    private weak var controller: AmbianceController?
    private var bag: Set<AnyCancellable> = []

    func follow(_ controller: AmbianceController) {
        guard self.controller !== controller else { return }
        self.controller = controller
        bag = []; wanted = nil
        controller.$state.receive(on: DispatchQueue.main).sink { [weak self] state in self?.heard(state) }.store(in: &bag)
        controller.$packs.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.arrived() }.store(in: &bag)
    }

    func heard(_ state: AmbianceController.State) {
        var next = now
        switch state {
        case .playing(let source): next = Now(source: source, playing: true)
        case .loading: return
        case .idle: next?.playing = false; next?.failed = false
        case .error: next?.playing = false; next?.failed = true
        }
        if next != now { now = next }
    }

    /// The member asked for a sound that is not on this Mac: its pack comes down, then the sound starts if nothing plays.
    func get(_ id: String, pack: String, with controller: AmbianceController) {
        follow(controller)
        wanted = id
        controller.download(pack)
    }

    func toggle() {
        guard let controller, let now else { return }
        if now.playing || controller.state == .loading { controller.stop() } else { controller.play(now.source) }
    }

    private func arrived() {
        guard let wanted, let controller else { return }
        if let source = controller.sources.first(where: { $0.id == wanted && $0.isAvailable }) {
            self.wanted = nil
            switch controller.state {
            case .idle, .error: controller.play(source)
            case .loading, .playing: break
            }
            return
        }
        let pack = SoundsCatalog.all.first { $0.id == wanted }.flatMap { SoundsCatalog.pack(of: $0.kind) }
        switch controller.packs.first(where: { $0.id == pack })?.status {
        case .downloading?, .installed?: break
        case .notInstalled?, .failed?, nil: self.wanted = nil
        }
    }

    #if DEBUG
    func setForTesting(_ now: Now?) { bag = []; controller = nil; wanted = nil; self.now = now }
    #endif
}

/// « Sons » of the new interface (T-portage C2a). Opening it plays nothing and downloads nothing. While the module is
/// off the page keeps its shape; the first action turns it on.
@MainActor struct SoundsPage: View {
    let model: DashboardViewModel
    @ObservedObject private var modules = GoalongModuleStore.shared

    var body: some View {
        let controller = modules.isEnabled(.ambiance) ? model.ambianceModule.controller : nil
        ObservedOptional(object: controller) { controller in
            SoundsPageContent(sources: controller?.sources ?? [], packs: controller?.packs ?? [], state: controller?.state ?? .idle,
                              lastSource: model.ambianceModule.settings.lastSource, notice: controller?.importNotice,
                              volume: Binding(get: { controller?.volume ?? model.ambianceModule.settings.volume }, set: { turnOn()?.volume = $0 }),
                              actions: actions)
        }
        .onAppearWhenShown {
            guard let controller else { return }
            controller.refresh(); AmbianceDownloadSignal.shared.follow(controller); SoundsDeck.shared.follow(controller)
        }
    }

    private var actions: SoundsActions {
        SoundsActions(
            play: { play($0) },
            stop: { turnOn()?.stop() },
            get: { piece in
                guard let controller = turnOn(), let pack = SoundsCatalog.pack(of: piece.kind) else { return }
                SoundsDeck.shared.get(piece.id, pack: pack, with: controller)
            },
            cancel: { turnOn()?.cancelDownload($0) },
            wake: { piece in
                guard let controller = turnOn() else { return }
                if let source = controller.sources.first(where: { $0.id == piece.id && $0.isAvailable }) { play(source); return }
                guard let pack = controller.packs.first(where: { $0.id == SoundsCatalog.pack(of: piece.kind) }) else { return }
                GoalongToastCenter.shared.show("\(piece.name) n’est pas encore sur ce Mac. Clique encore pour télécharger \(AmbiancePageContent.megabytes(pack.bytes)).",
                                               symbol: "arrow.down.circle")
            },
            addFiles: { turnOn()?.addOwnFiles($0) },
            removeFile: { turnOn()?.removeOwnFile($0) },
            withSessions: { _ = turnOn() })
    }

    private func play(_ source: AmbianceSource) {
        guard let controller = turnOn() else { return }
        model.ambianceModule.settings.lastSource = source.id
        controller.play(source)
    }

    /// Every action goes through here: the module turns on at the first one.
    private func turnOn() -> AmbianceController? {
        if !modules.isEnabled(.ambiance) {
            modules.setEnabled(.ambiance, true)
            model.ambianceModule.setEnabled(true)
        }
        guard let controller = model.ambianceModule.controller else { return nil }
        AmbianceDownloadSignal.shared.follow(controller); SoundsDeck.shared.follow(controller)
        return controller
    }
}

struct SoundsActions {
    var play: (AmbianceSource) -> Void = { _ in }
    var stop: () -> Void = {}
    /// Downloads the pack of a sound, then plays the sound.
    var get: (SoundsCatalog.Piece) -> Void = { _ in }
    var cancel: (String) -> Void = { _ in }
    /// A sound chosen while the module is off: whether it is on this Mac is not known yet.
    var wake: (SoundsCatalog.Piece) -> Void = { _ in }
    var addFiles: ([URL]) -> Void = { _ in }
    var removeFile: (AmbianceSource) -> Void = { _ in }
    var withSessions: () -> Void = {}
}

/// Values in, actions out, so renders and tests can show every state.
@MainActor struct SoundsPageContent: View {
    enum TileState: Equatable {
        case ready, playing
        /// Not on this Mac: the size of its pack, in bytes.
        case absent(Int64)
        case downloading(Double, Int64)
        case failed(Int64)
        /// The module is off: nothing was read.
        case unknown
    }

    let sources: [AmbianceSource]
    let packs: [AmbiancePackState]
    let state: AmbianceController.State
    var lastSource: String?
    var notice: String?
    @Binding var volume: Double
    var actions = SoundsActions()
    @AppStorage(SoundsWithSessions.key) private var withSessions = false

    var body: some View {
        GeometryReader { area in
            ScrollView { content(page: area.size.width) }
        }
        .background(HomeTheme.canvas)
        .accessibilityIdentifier("sounds-page")
    }

    // MARK: Layout

    /// Three columns and the wave on its own line in a window of 900 or less (the menu is then 64 wide).
    static func stacks(_ page: CGFloat) -> Bool { page <= HomeShellLayout.narrowWindow - HomeShellLayout.narrow }

    private func content(page: CGFloat) -> some View {
        let stacked = Self.stacks(page)
        return VStack(alignment: .leading, spacing: 0) {
            Text(GoalongPageName.sounds).homeText(26, .medium, tracking: -0.6, HomeTheme.ink).accessibilityAddTraits(.isHeader)
                .frame(height: 34).padding(.bottom, 20)
            player(stacked: stacked)
            section("Concentration", phrase: taken("Les \(SoundsCatalog.focus.count + SoundsCatalog.relax.count) musiques, Détente comprise", SoundsCatalog.focus), pieces: SoundsCatalog.focus, stacked: stacked, failure: "orchestra")
            section("Détente", pieces: SoundsCatalog.relax, stacked: stacked)
            section("Textures", phrase: ["Des sons continus, sans mélodie.", taken("Les \(SoundsCatalog.textures.count) textures", SoundsCatalog.textures)].compactMap { $0 }.joined(separator: " "), pieces: SoundsCatalog.textures, stacked: stacked, failure: "textures")
            ownMusic
        }
        .frame(width: ScreenPageContent.contentWidth(page), alignment: .leading).padding(.top, HomeLayout(width: page).top).padding(.bottom, 56).frame(maxWidth: .infinity)
    }

    // MARK: State

    private var playingID: String? {
        if case .playing(let source) = state { return source.id }
        // While a sound gets ready, its tile stays the chosen one.
        return state == .loading ? lastSource : nil
    }
    private var plays: Bool { if case .playing = state { return true } else { return false } }

    func tileState(_ piece: SoundsCatalog.Piece) -> TileState {
        if playingID == piece.id { return .playing }
        if sources.contains(where: { $0.id == piece.id && $0.isAvailable }) { return .ready }
        guard let pack = packs.first(where: { $0.id == SoundsCatalog.pack(of: piece.kind) }) else { return .unknown }
        switch pack.status {
        case .notInstalled: return .absent(pack.bytes)
        case .downloading(let progress): return .downloading(progress, pack.bytes)
        case .failed: return .failed(pack.bytes)
        case .installed: return .ready
        }
    }

    /// The sound of the big player: the one that plays, else the last one played, else the first one that is on this
    /// Mac, else Orbite, still to download.
    enum Shown: Equatable {
        case piece(SoundsCatalog.Piece), file(AmbianceSource)
        var id: String { switch self { case .piece(let piece): return piece.id; case .file(let source): return source.id } }
        var name: String { switch self { case .piece(let piece): return piece.name; case .file(let source): return SoundsCatalog.name(of: source) } }
        var kind: AmbianceSource.Kind { switch self { case .piece(let piece): return piece.kind; case .file: return .ownFile } }
    }
    var shown: Shown {
        func shown(_ id: String) -> Shown? {
            if let piece = SoundsCatalog.all.first(where: { $0.id == id }) { return .piece(piece) }
            return sources.first { $0.id == id && $0.kind == .ownFile && ($0.isAvailable || playingID == id) }.map { .file($0) }
        }
        if case .playing(let source) = state { return shown(source.id) ?? .file(source) }
        if let lastSource, let last = shown(lastSource) { return last }
        let here = SoundsCatalog.all.first { piece in sources.contains { $0.id == piece.id && $0.isAvailable } }
        return .piece(here ?? SoundsCatalog.focus[0])
    }

    func press(_ piece: SoundsCatalog.Piece) {
        switch tileState(piece) {
        case .playing: actions.stop()
        case .ready: if let source = sources.first(where: { $0.id == piece.id }) { actions.play(source) }
        case .absent, .failed: actions.get(piece)
        case .downloading: if let pack = SoundsCatalog.pack(of: piece.kind) { actions.cancel(pack) }
        case .unknown: actions.wake(piece)
        }
    }
    private func press(_ source: AmbianceSource) { if playingID == source.id { actions.stop() } else { actions.play(source) } }

    /// « 6 sur 77 Mo ». The first half of the progress is the download, the second one the installation.
    static func downloaded(_ progress: Double) -> Double { min(1, max(0, progress * 2)) }
    static func progressText(_ progress: Double, _ bytes: Int64) -> String {
        guard progress < 0.5 else { return "Installation…" }
        return "\(Int(Double(bytes) * downloaded(progress) / 1_000_000)) sur \(AmbiancePageContent.megabytes(bytes))"
    }

    // MARK: Player

    private func player(stacked: Bool) -> some View {
        let shown = shown, busy = plays || state == .loading
        let wave = SoundWaveLine(id: shown.id, playing: plays, tone: SoundsCatalog.tone(shown.kind)).frame(height: 64)
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 20) {
                    playButton(shown, busy: busy)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(shown.name).homeText(18, .semibold, tracking: -0.35, HomeTheme.ink).lineLimit(1).truncationMode(.tail).help(shown.name)
                        Text(detail(shown)).homeText(12, HomeTheme.muted).monospacedDigit().lineLimit(1)
                    }
                    .accessibilityElement(children: .combine).accessibilityIdentifier("sounds-now")
                    .frame(width: stacked ? nil : 150, alignment: .leading)
                    if stacked { Spacer(minLength: 0) } else { wave.frame(maxWidth: .infinity) }
                    volumeControl
                }
                .frame(height: stacked ? 44 : 64)
                if stacked { wave }
            }
            if case .error(let message) = state {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "exclamationmark.circle").font(.system(size: 12)).foregroundStyle(HomeTheme.error).accessibilityHidden(true)
                    Text(tu(message)).homeText(12, HomeTheme.ink).fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 14).accessibilityElement(children: .combine).accessibilityIdentifier("sounds-error")
            }
            HomeLine().padding(.top, 22).padding(.bottom, 16)
            sessions
        }
        .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 16)
        .homeCard(shadow: true)
        .accessibilityElement(children: .contain).accessibilityIdentifier("sounds-player")
    }

    private func detail(_ shown: Shown) -> String {
        let kind = SoundsCatalog.kindName(shown.kind)
        if state == .loading { return "Préparation…" }
        guard case .piece(let piece) = shown else { return kind }
        switch tileState(piece) {
        case .absent: return "À télécharger"
        case .downloading(let progress, let bytes): return Self.progressText(progress, bytes)
        case .ready, .playing, .failed, .unknown: return kind
        }
    }

    private func playButton(_ shown: Shown, busy: Bool) -> some View {
        var label = busy ? "Arrêter \(shown.name)" : "Lancer \(shown.name)"
        if case .piece(let piece) = shown, !busy { label = Self.spoken(piece, tileState(piece)) }
        return Button {
            if busy { actions.stop(); return }
            switch shown {
            case .piece(let piece): press(piece)
            case .file(let source): press(source)
            }
        } label: { SoundGlyph(pause: busy).fill(HomeTheme.onInk).frame(width: 16, height: 16) }
            .buttonStyle(SoundRoundButtonStyle(size: 44, ground: HomeTheme.ink, hover: HomeTheme.inkHover))
            .help(label).accessibilityLabel(label).accessibilityIdentifier("sounds-play")
    }

    private var volumeControl: some View {
        HStack(spacing: 10) {
            HomeIcon(path: SoundGlyph.speaker, size: 13, stroke: 1.8).foregroundStyle(HomeTheme.muted)
            HomeSlider(value: $volume, label: "Volume", spoken: GoalongUIFormat.percent(volume * 100), id: "sounds-volume").frame(width: 105)
        }
        .frame(width: 128, alignment: .trailing)
    }

    /// The session plays the last « Concentration » sound that is on this Mac, not the one shown above.
    private var sessions: some View {
        let source = AmbianceFocusSessionAudio.focusSource(in: ordered, last: lastSource)
        let change = "Pour en changer, lance un autre son de Concentration."
        let detail = source.map { "\(SoundsCatalog.name(of: $0)) démarre avec la séance et s’arrête aux pauses." }
            ?? "Une fois téléchargé, le son démarre avec la séance et s’arrête aux pauses."
        return HStack(spacing: 20) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Lancer avec les séances").homeText(13, HomeTheme.ink)
                // One line in every case: nothing moves below when a sound is chosen.
                ViewThatFits(in: .horizontal) {
                    if source != nil { Text("\(detail) \(change)").homeText(12, HomeTheme.muted).lineLimit(1).fixedSize() }
                    Text(detail).homeText(12, HomeTheme.muted).lineLimit(1)
                }
            }
            .accessibilityElement(children: .combine).frame(maxWidth: .infinity, alignment: .leading).help(source == nil ? "" : change)
            Toggle("Lancer avec les séances", isOn: Binding(get: { withSessions }, set: { value in
                withSessions = value
                if value { actions.withSessions() }
            }))
            .toggleStyle(.goalongSwitchOnly).accessibilityIdentifier("sounds-with-sessions")
        }
        .frame(minHeight: 34)
    }
    /// The engine takes the first focus source of its own list.
    private var ordered: [AmbianceSource] { sources }

    // MARK: Tiles

    /// A click takes the whole pack: its size is said once, beside the title, while it is not on this Mac.
    /// On its way: how much came down is said here too, and each tile keeps to the percentage.
    func taken(_ what: String, _ pieces: [SoundsCatalog.Piece]) -> String? {
        guard let first = pieces.first else { return nil }
        switch tileState(first) {
        case .absent(let bytes): return "\(what), \(AmbiancePageContent.megabytes(bytes)) en une fois."
        case .downloading(let progress, let bytes):
            return progress < 0.5 ? "Téléchargement : \(Self.progressText(progress, bytes))." : Self.progressText(progress, bytes)
        case .ready, .playing, .failed, .unknown: return nil
        }
    }

    private func title(_ text: String, phrase: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(text).homeText(14, .semibold, HomeTheme.ink).accessibilityAddTraits(.isHeader)
            if let phrase { Text(phrase).homeText(12, HomeTheme.muted).lineLimit(1) }
        }
    }

    private func section(_ name: String, phrase: String? = nil, pieces: [SoundsCatalog.Piece], stacked: Bool, failure pack: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            title(name, phrase: phrase).frame(height: 20).padding(.bottom, 5)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: stacked ? 3 : 5), alignment: .leading, spacing: 10) {
                ForEach(pieces) { piece in
                    let state = tileState(piece)
                    SoundTile(piece: piece, state: state, spoken: Self.spoken(piece, state)) { press(piece) }
                }
            }
            if let pack, case .failed(let message)? = packs.first(where: { $0.id == pack })?.status { note(tu(message), id: "sounds-failure-\(pack)") }
        }
        .padding(.top, 28)
        .accessibilityElement(children: .contain).accessibilityLabel(name)
    }

    private func note(_ text: String, id: String) -> some View {
        Text(text).homeText(12, HomeTheme.muted).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier(id)
    }

    static func spoken(_ piece: SoundsCatalog.Piece, _ state: TileState) -> String {
        switch state {
        case .playing: return "Arrêter \(piece.name)"
        case .ready, .unknown: return "Lancer \(piece.name)"
        case .absent(let bytes): return "Télécharger \(piece.name), \(AmbiancePageContent.megabytes(bytes))"
        case .downloading(let progress, let bytes): return "Annuler le téléchargement de \(piece.name), \(progressText(progress, bytes))"
        case .failed: return "Réessayer de télécharger \(piece.name)"
        }
    }

    // MARK: Own music

    private var ownMusic: some View {
        let files = sources.filter { $0.kind == .ownFile }
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                title("Ma musique", phrase: "Lue là où elle est, jamais copiée.")
                Spacer(minLength: 0)
                Button("Ajouter des fichiers") { chooseFiles() }.buttonStyle(HomeLinkButtonStyle())
                    .help("Des fichiers audio, ou un dossier entier").accessibilityIdentifier("sounds-add-files")
            }
            .frame(height: 28)
            if !files.isEmpty {
                VStack(spacing: 0) {
                    ForEach(files) { file in
                        if file.id != files.first?.id { HomeLine() }
                        SoundFileRow(source: file, playing: playingID == file.id, onPlay: { press(file) }, onLocate: { locate(file) },
                                     onRemove: { actions.removeFile(file) })
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: HomeTheme.cardRadius, style: .continuous)).homeCard(shadow: true)
            }
            if let notice { note(tu(notice), id: "sounds-import-notice") }
        }
        .padding(.top, 28)
    }

    private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.audio]
        panel.prompt = "Ajouter"
        panel.message = "Choisis des fichiers audio ou un dossier. Goalong les lit là où ils sont."
        guard panel.runInSight() == .OK else { return }
        actions.addFiles(panel.urls)
    }

    /// A file moved away is found again from its row; the old line gives way to the new one.
    private func locate(_ file: AmbianceSource) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.audio]
        panel.prompt = "Choisir"
        panel.message = "Où se trouve « \(SoundsCatalog.name(of: file)) » ? Goalong le lit là où il est."
        guard panel.runInSight() == .OK, let url = panel.url else { return }
        actions.addFiles([url])
        actions.removeFile(file)
    }
}

// MARK: - Parts

/// A sound of the app: its own wave, its name, and what a click does.
private struct SoundTile: View {
    let piece: SoundsCatalog.Piece
    let state: SoundsPageContent.TileState
    let spoken: String
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        let playing = state == .playing, shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        Button(action: action) {
            VStack(alignment: .leading, spacing: 12) {
                Group {
                    switch state {
                    case .downloading(let progress, _): bar(SoundsPageContent.downloaded(progress))
                    case .failed: bar(0)
                    case .ready, .playing, .absent, .unknown:
                        SoundWaveStill(id: piece.id, kind: piece.kind).foregroundStyle(hovered || playing ? SoundsCatalog.tone(piece.kind) : HomeTheme.wave)
                            .opacity(isAbsent ? 0.55 : 1)
                    }
                }
                .frame(height: 28)
                // The name of the sound comes first: a word that has no room beside it gets shorter.
                ViewThatFits(in: .horizontal) {
                    foot(playing: playing, short: false).fixedSize(horizontal: false, vertical: true)
                    foot(playing: playing, short: true)
                }
                .frame(height: 16)
            }
            .padding(.top, 14).padding(.horizontal, 14).padding(.bottom, 12)
            .frame(maxWidth: .infinity).frame(height: 84, alignment: .top)
            .background(shape.fill(HomeTheme.card))
            .overlay(shape.strokeBorder(playing ? HomeTheme.ink : hovered ? HomeTheme.lineStrong : HomeTheme.border, lineWidth: 1))
            .contentShape(shape)
        }
        .buttonStyle(.plain).onHover { hovered = $0 }
        .animation(.easeOut(duration: 0.2), value: hovered)
        .help(help).accessibilityLabel(spoken).accessibilityAddTraits(playing ? .isSelected : [])
        .accessibilityIdentifier("sounds-tile-\(piece.id)")
    }

    private var isAbsent: Bool { if case .absent = state { return true } else { return false } }

    /// A click takes the whole pack: said before the click.
    private var help: String {
        let what = piece.kind == .texture ? "les textures" : "les musiques"
        switch state {
        case .absent(let bytes): return "Télécharger toutes \(what) d’un coup, \(AmbiancePageContent.megabytes(bytes))"
        case .downloading: return "Annuler"
        default: return spoken
        }
    }

    private func bar(_ progress: Double) -> some View {
        GeometryReader { area in
            ZStack(alignment: .leading) {
                Capsule().fill(HomeTheme.sliderTrack)
                if progress > 0 { Capsule().fill(HomeTheme.ink).frame(width: max(3, area.size.width * min(1, progress))) }
            }
        }
        .frame(height: 3).accessibilityHidden(true)
    }

    private func foot(playing: Bool, short: Bool) -> some View {
        HStack(spacing: 0) {
            Text(piece.name).homeText(13, .medium, HomeTheme.ink).lineLimit(1)
            Spacer(minLength: 6)
            trailing(playing: playing, short: short)
        }
    }

    @ViewBuilder private func trailing(playing: Bool, short: Bool) -> some View {
        switch state {
        case .absent: if hovered { Image(systemName: "arrow.down").font(.system(size: 11, weight: .medium)).foregroundStyle(HomeTheme.ink) }
        case .downloading(let progress, _): size(GoalongUIFormat.percent(SoundsPageContent.downloaded(progress) * 100))
        case .failed where short: Image(systemName: "arrow.clockwise").font(.system(size: 11, weight: .medium)).foregroundStyle(HomeTheme.ink)
        case .failed: Text("Réessayer").underline().homeText(12, HomeTheme.ink).lineLimit(1).fixedSize()
        case .ready, .playing, .unknown:
            if playing || hovered { SoundGlyph(pause: playing).fill(HomeTheme.ink).frame(width: 12, height: 12) }
        }
    }
    private func size(_ text: String) -> some View { Text(text).homeText(12, HomeTheme.muted).monospacedDigit().lineLimit(1).fixedSize() }
}

private struct SoundFileRow: View {
    let source: AmbianceSource
    let playing: Bool
    let onPlay: () -> Void
    let onLocate: () -> Void
    let onRemove: () -> Void

    var body: some View {
        let name = SoundsCatalog.name(of: source)
        HStack(spacing: 12) {
            if source.isAvailable {
                Button(action: onPlay) {
                    HStack(spacing: 12) {
                        SoundGlyph(pause: playing).fill(HomeTheme.ink).frame(width: 12, height: 12)
                        Text(name).homeText(13, HomeTheme.ink).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .frame(maxHeight: .infinity).contentShape(Rectangle())
                }
                .buttonStyle(.plain).help(source.path ?? name).accessibilityLabel(playing ? "Arrêter \(name)" : "Lancer \(name)")
            } else {
                Text(name).homeText(13, HomeTheme.muted).lineLimit(1).padding(.leading, 24)
                Text("Il a été déplacé ou renommé.").homeText(12, HomeTheme.muted).lineLimit(1).layoutPriority(-1)
                Spacer(minLength: 0)
                Button("Retrouver", action: onLocate).buttonStyle(HomeLinkButtonStyle()).accessibilityLabel("Retrouver \(name)")
            }
            Button(action: onRemove) { HomeIcon(path: HomeIcons.close, size: 12, stroke: 2) }.buttonStyle(HomeIconButtonStyle())
                .help("Retirer de la liste. Le fichier reste à sa place.").accessibilityLabel("Retirer \(name)")
        }
        .padding(.leading, 16).padding(.trailing, 14).frame(height: 46)
        .accessibilityElement(children: .contain).accessibilityIdentifier("sounds-file")
    }
}

/// A round button that gives a little under the finger.
struct SoundRoundButtonStyle: ButtonStyle {
    let size: CGFloat
    let ground: Color
    let hover: Color
    func makeBody(configuration: Configuration) -> some View { Face(style: self, configuration: configuration) }

    private struct Face: View {
        let style: SoundRoundButtonStyle
        let configuration: ButtonStyleConfiguration
        @State private var hovered = false
        @Environment(\.goalongReduceMotion) private var reduceMotion

        var body: some View {
            configuration.label.frame(width: style.size, height: style.size)
                .background(Circle().fill(hovered ? style.hover : style.ground)).contentShape(Circle())
                .scaleEffect(configuration.isPressed ? 0.96 : 1).onHover { hovered = $0 }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
        }
    }
}

/// The full ▶ and ❚❚ of the mock-up, in a 24-point box.
struct SoundGlyph: Shape {
    let pause: Bool
    static let speaker = HomePathData.path("M11 5L6.5 9H3v6h3.5L11 19zM15.5 9a4.2 4.2 0 0 1 0 6M18.5 6.2a8.2 8.2 0 0 1 0 11.6")
    private static let play = HomePathData.path("M7 4.5v15a1 1 0 0 0 1.5 0.86l12 -7.5a1 1 0 0 0 0 -1.72l-12 -7.5A1 1 0 0 0 7 4.5z")
    private static let stop: Path = {
        var path = Path()
        for x in [5.5, 13.9] { path.addRoundedRect(in: CGRect(x: x, y: 4.5, width: 4.6, height: 15), cornerSize: CGSize(width: 1.6, height: 1.6)) }
        return path
    }()

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 24
        return (pause ? Self.stop : Self.play).applying(CGAffineTransform(translationX: rect.minX, y: rect.minY).scaledBy(x: scale, y: scale))
    }
}

/// The small player of the menu: after the first sound, on every page but « Sons ».
struct SoundsMiniPlayer: View {
    let now: SoundsDeck.Now
    let compact: Bool
    let toggle: () -> Void
    let open: () -> Void

    var body: some View {
        let name = SoundsCatalog.name(of: now.source), label = now.playing ? "Arrêter \(name)" : "Lancer \(name)"
        let button = Button(action: toggle) { SoundGlyph(pause: now.playing).fill(HomeTheme.ink).frame(width: 12, height: 12) }
            .buttonStyle(SoundRoundButtonStyle(size: 30, ground: HomeTheme.chip, hover: HomeTheme.hover))
            .help(label).accessibilityLabel(label).accessibilityIdentifier("home-menu-sound-toggle")
        Group {
            if compact {
                button.frame(maxWidth: .infinity)
            } else {
                HStack(spacing: 10) {
                    button
                    Button(action: open) {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(name).homeText(12, .medium, HomeTheme.ink).lineLimit(1)
                                Text(now.failed ? "Lecture impossible" : SoundsCatalog.kindName(now.source.kind)).homeText(11, HomeTheme.muted).lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            SoundBars(playing: now.playing, tone: SoundsCatalog.tone(now.source.kind))
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).help("Ouvrir \(GoalongPageName.sounds)").accessibilityLabel("\(name). Ouvrir \(GoalongPageName.sounds)")
                    .accessibilityIdentifier("home-menu-sound-open")
                }
                .padding(.vertical, 8).padding(.leading, 8).padding(.trailing, 10)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(HomeTheme.card))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(HomeTheme.border, lineWidth: 1))
            }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("home-menu-sound")
    }
}

/// Three small bars that move while a sound plays. A sign, not a measure.
private struct SoundBars: View {
    let playing: Bool
    let tone: Color
    @Environment(\.goalongReduceMotion) private var reduceMotion

    var body: some View {
        let moves = playing && !reduceMotion
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !moves)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            HStack(spacing: 2) {
                ForEach(Array([0.9, 0.7, 1.1].enumerated()), id: \.offset) { index, length in
                    let turn = (1 - cos((time + Double(index) * 0.3) * .pi / length)) / 2
                    Capsule().fill(playing ? tone : HomeTheme.rest).frame(width: 2.5, height: moves ? 4 + 9 * turn : 4)
                }
            }
        }
        .frame(height: 14).accessibilityHidden(true)
    }
}
#endif
