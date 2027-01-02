#if os(macOS)
    import AppKit
    import SwiftUI
    import LocalHistoryCore

    /// The group surface: only for what is manipulated (a list of settings, a form, a
    /// clickable list). What is simply read sits on the page, in a `GoalongSection`.
    struct LHCard<Content: View>: View {
        @Environment(\.colorSchemeContrast) private var contrast
        private let padding: CGFloat
        private let content: Content

        init(padding: CGFloat = LHTheme.cardInset, @ViewBuilder content: () -> Content) {
            self.padding = padding
            self.content = content()
        }

        var body: some View {
            content
                .padding(padding)
                .background(GoalongSurface(corner: LHTheme.cardRadius, increased: contrast == .increased))
                // Full-bleed rows keep their hover inside the rounded corners.
                .clipShape(RoundedRectangle(cornerRadius: LHTheme.cardRadius, style: .continuous))
        }
    }

    /// Figures and reports set on the page itself: same inset rhythm as `LHCard`, no frame (DESIGN §1, §3.1).
    /// A frame stays for lists and for groups of controls.
    struct GoalongPlainBlock<Content: View>: View {
        private let content: Content
        init(@ViewBuilder content: () -> Content) { self.content = content() }
        var body: some View {
            content.padding(.vertical, 4).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Content that is read, set directly on the page: a title, an optional quiet action,
    /// then the content with no frame around it.
    struct GoalongSection<Trailing: View, Content: View>: View {
        let title: String
        var subtitle: String?
        @ViewBuilder var trailing: () -> Trailing
        @ViewBuilder var content: () -> Content
        @Environment(\.goalongSectionTitleHidden) private var titleHidden

        var body: some View {
            VStack(alignment: .leading, spacing: 16) {
                if !titleHidden || subtitle != nil || Trailing.self != EmptyView.self {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            if !titleHidden {
                                Text(title).font(LHTheme.sectionTitleFont).tracking(-0.2)
                                    .accessibilityAddTraits(.isHeader)
                            }
                            if let subtitle {
                                Text(subtitle).font(.system(size: 12)).foregroundStyle(LHTheme.secondaryText)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        Spacer(minLength: 8)
                        trailing()
                    }
                }
                // Only the section a dépliant wraps loses its title: the sections inside keep theirs.
                content().environment(\.goalongSectionTitleHidden, false)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private struct GoalongSectionTitleHiddenKey: EnvironmentKey { static let defaultValue = false }

    extension EnvironmentValues {
        /// True inside a dépliant whose row already says the section's title (page « Blocages »): the section keeps
        /// its subtitle, its action and its content.
        var goalongSectionTitleHidden: Bool {
            get { self[GoalongSectionTitleHiddenKey.self] }
            set { self[GoalongSectionTitleHiddenKey.self] = newValue }
        }
    }

    extension GoalongSection where Trailing == EmptyView {
        init(title: String, subtitle: String? = nil, @ViewBuilder content: @escaping () -> Content) {
            self.init(title: title, subtitle: subtitle, trailing: { EmptyView() }, content: content)
        }
    }

    extension View {
        /// The one title of a page.
        func goalongPageTitle() -> some View { modifier(GoalongPageTitleStyle()) }
    }

    private struct GoalongPageTitleStyle: ViewModifier {
        /// Read so that the switch « Nouvelle interface » draws the title again.
        @Environment(\.goalongNewLook) private var newLook

        func body(content: Content) -> some View {
            _ = newLook
            return content.font(LHTheme.pageTitleFont).tracking(LHTheme.pageTitleTracking)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
        }
    }

    /// Whole-row feedback; selection also has a shape cue, not just color.
    struct LHNavigationButtonStyle: ButtonStyle {
        var selected = false
        var cornerRadius: CGFloat = LHTheme.controlRadius
        /// Keep full color when disabled: help and disclosure rows stay readable inside a locked zone.
        var readableWhenDisabled = false
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.isFocused) private var isFocused
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var isHovered = false

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .environment(\.goalongRowHovered, isHovered && isEnabled)
                .background(
                    !isEnabled ? Color.clear : configuration.isPressed ? LHTheme.pressedBackground
                        : selected ? LHTheme.selectionBackground : isHovered ? LHTheme.hoverBackground : .clear,
                    in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                )
                .overlay(alignment: .leading) {
                    if selected {
                        Capsule().fill(LHTheme.accent)
                            .frame(width: 3, height: 16).padding(.leading, 4)
                            .accessibilityHidden(true)
                    }
                }
                .overlay {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(isFocused ? LHTheme.accent : .clear, lineWidth: 2)
                }
                .opacity(isEnabled || readableWhenDisabled ? 1 : 0.6)
                .contentShape(Rectangle())
                .onHover { isHovered = $0 }
                .animation(reduceMotion ? nil : LHTheme.hover, value: isHovered)
                .animation(reduceMotion ? nil : LHTheme.hover, value: configuration.isPressed)
        }
    }

    struct SettingsBackBar: View {
        var title = "Retour aux réglages"
        let onBack: () -> Void

        var body: some View {
            HStack {
                Button(action: onBack) {
                    Label(title, systemImage: "chevron.left")
                        .foregroundStyle(LHTheme.secondaryText)
                        .padding(.horizontal, 8).frame(minHeight: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(LHNavigationButtonStyle(cornerRadius: 6))
                .padding(.leading, -8)
                .keyboardShortcut("[", modifiers: .command)
                .accessibilityHint("Revenir à la page précédente")
                .accessibilityIdentifier("settings-back")
                Spacer()
            }
            .font(.system(size: 13, weight: .medium))
            .padding(.horizontal, LHTheme.pageInset)
            .padding(.vertical, 8)
            .background(LHTheme.pageBackground)
            // An explicit rule: a Divider in an overlay inherits the root HStack's axis
            // and was drawn as a vertical line across the bar.
            .overlay(alignment: .bottom) { Rectangle().fill(LHTheme.separator).frame(height: 1).opacity(0.5) }
        }
    }

    struct PageHeader<Trailing: View>: View {
        let title: String
        let subtitle: String
        private let trailing: Trailing

        init(title: String, subtitle: String, @ViewBuilder trailing: () -> Trailing) {
            self.title = title
            self.subtitle = subtitle
            self.trailing = trailing()
        }

        var body: some View {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 24) {
                    heading
                    Spacer(minLength: 16)
                    trailing.fixedSize(horizontal: true, vertical: false)
                }
                VStack(alignment: .leading, spacing: 16) {
                    heading
                    trailing
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }

        private var heading: some View {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).goalongPageTitle()
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 13))
                        .foregroundStyle(LHTheme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    extension PageHeader where Trailing == EmptyView {
        init(title: String, subtitle: String) {
            self.init(title: title, subtitle: subtitle) { EmptyView() }
        }
    }

    /// A figure with its label: the label names it, a neutral glyph hints at its kind.
    struct MetricCard: View {
        let title: String
        let value: String
        let detail: String
        let symbol: String
        let tint: Color

        var body: some View {
            LHCard(padding: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: symbol).font(.system(size: 11, weight: .medium)).accessibilityHidden(true)
                        Text(title).font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(LHTheme.secondaryText)
                    Text(value)
                        .font(LHTheme.figureFont(22)).tracking(-0.4)
                        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                    Text(detail)
                        .font(.system(size: 12))
                        .foregroundStyle(LHTheme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                // Fill the row's height, content at the top: cards side by side share one height.
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .accessibilityElement(children: .combine)
        }
    }

    /// A state in one glance: the glyph carries the colour, the words stay in ink. Never a pill without words
    /// (déc. 14, T-043 R-10): the title is required and is also what VoiceOver reads, unless a fuller
    /// `accessibilityLabel` is given. `kind` picks the shared glyph of a state sort when no symbol is chosen.
    struct StatusPill: View {
        let title: String
        let symbol: String
        let tint: Color
        var accessibilityLabel: String?

        /// Shown when a caller passes an empty title: a pill always has words, and never stops the app (R281-10).
        static let fallbackTitle = "Statut"

        /// `kind` is required (T-043 R4d-7); `symbol` replaces the glyph of the sort when a state has its own.
        init(title: String, kind: GoalongStateKind, symbol: String? = nil, tint: Color = LHTheme.secondaryText,
             accessibilityLabel: String? = nil) {
            self.title = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? Self.fallbackTitle : title
            self.symbol = symbol ?? kind.symbol
            self.tint = tint
            self.accessibilityLabel = accessibilityLabel
        }

        var body: some View {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 10, weight: .semibold)).foregroundStyle(tint)
                    .accessibilityHidden(true)
                Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(LHTheme.text)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(LHTheme.insetBackground, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityLabel ?? title)
        }
    }

    struct AppIconView: View {
        let bundleIdentifier: String?
        let appName: String
        var size: CGFloat = 34

        var body: some View {
            Group {
                if let image = Self.icon(bundleIdentifier: bundleIdentifier) {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                } else if GoalongNewInterface.current {
                    SiteLetterTile(letter: Self.initial(for: appName), size: size)
                } else {
                    ZStack(alignment: .bottomTrailing) {
                        RoundedRectangle(cornerRadius: size * 0.23, style: .continuous)
                            .fill(LHTheme.insetBackground)
                        RoundedRectangle(cornerRadius: size * 0.23, style: .continuous)
                            .strokeBorder(LHTheme.separator)
                        Text(Self.initial(for: appName))
                            .font(.system(size: WebsiteIconView.letterSize(for: size), weight: .semibold))
                            .foregroundStyle(LHTheme.secondaryText)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.23, style: .continuous))
        }

        /// Icons asked to macOS, and the apps it does not know (T-portage R16). An `NSCache` is emptied when memory is short:
        /// every page then asked again (201 ms). An unknown app was asked at each draw: now once a minute, so an app just
        /// installed still gets its icon.
        private static let known = KnownIcons()
        private final class KnownIcons: @unchecked Sendable {
            private let lock = NSLock()
            private var icons: [String: NSImage] = [:]
            private var unknown: [String: TimeInterval] = [:]
            /// Nil = ask macOS. `.some(nil)` = macOS does not know this app.
            func icon(_ id: String) -> NSImage?? {
                lock.lock(); defer { lock.unlock() }
                if let icon = icons[id] { return .some(icon) }
                guard let asked = unknown[id], ProcessInfo.processInfo.systemUptime - asked < 60 else { return nil }
                return .some(nil)
            }
            func keep(_ icon: NSImage?, for id: String) {
                lock.lock(); defer { lock.unlock() }
                if icons.count >= 256 { icons.removeAll() }
                if unknown.count >= 1_024 { unknown.removeAll() }
                icons[id] = icon; unknown[id] = icon == nil ? ProcessInfo.processInfo.systemUptime : nil
            }
        }

        #if DEBUG
        /// Test gallery only: no icon is read from this Mac, every app shows its initial.
        static var galleryHidesHostIcons = false
        /// Test gallery only: the invented icon of an app, drawn by the gallery. Nil keeps the initial.
        static var galleryIconProvider: ((String) -> NSImage?)?
        #endif

        static func icon(bundleIdentifier: String?) -> NSImage? {
            #if DEBUG
            if galleryHidesHostIcons {
                guard let bundleIdentifier, !bundleIdentifier.isEmpty else { return nil }
                return galleryIconProvider?(bundleIdentifier)
            }
            #endif
            guard let bundleIdentifier, !bundleIdentifier.isEmpty else { return nil }
            if let held = known.icon(bundleIdentifier) { return held }

            let aliases: [String: String] = [
                "com.apple.mobilesafari": "com.apple.Safari",
                "com.apple.mobilemail": "com.apple.mail",
                "com.apple.preferences": "com.apple.systempreferences",
                "com.apple.appstore": "com.apple.AppStore",
            ]
            let candidates = [bundleIdentifier, aliases[bundleIdentifier.lowercased()]].compactMap { $0 }
            for candidate in candidates {
                guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: candidate) else {
                    continue
                }
                let icon = NSWorkspace.shared.icon(forFile: url.path)
                known.keep(icon, for: bundleIdentifier)
                return icon
            }
            known.keep(nil, for: bundleIdentifier)
            return nil
        }

        static func initial(for appName: String) -> String {
            guard let first = GoalongActivityPresentation.displayName(appName).first else {
                return "•"
            }
            return String(first).uppercased()
        }
    }

    /// Centered empty state for a whole pane or list: what is missing and, at most, the one named action that
    /// helps (déc. 9, T-043 R-10/R-11). No dotted thread: the state glyph alone, above the title.
    struct EmptyStateView: View {
        let symbol: String
        let title: String
        let message: String
        var buttonTitle: String?
        var action: (() -> Void)?

        init(symbol: String, title: String, message: String, buttonTitle: String? = nil, action: (() -> Void)? = nil) {
            self.symbol = symbol
            self.title = title
            self.message = message
            self.buttonTitle = buttonTitle
            self.action = action
        }

        init(kind: GoalongStateKind, title: String, message: String, buttonTitle: String? = nil,
             action: (() -> Void)? = nil) {
            self.init(symbol: kind.symbol, title: title, message: message, buttonTitle: buttonTitle, action: action)
        }

        var body: some View {
            VStack(spacing: 10) {
                Image(systemName: symbol).font(.system(size: 22, weight: .medium))
                    .foregroundStyle(LHTheme.secondaryText)
                    .padding(.bottom, 2)
                    .accessibilityHidden(true)
                Text(title)
                    .font(LHTheme.cardTitleFont)
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                Text(message)
                    .font(.system(size: 13))
                    .foregroundStyle(LHTheme.secondaryText)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 380)
                if let buttonTitle, !buttonTitle.isEmpty, let action {
                    Button(buttonTitle, action: action)
                        .buttonStyle(LHPrimaryButtonStyle())
                        .padding(.top, 6)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(28)
        }
    }

    struct DateSelectionControl: View {
        let date: Date
        let onChange: (Date) -> Void
        /// Steps by a whole period (7 or 28 days in Activité); nil steps one day.
        var onStep: ((Int) -> Void)?
        var previousLabel = "Jour précédent"
        var nextLabel = "Jour suivant"
        var identifierPrefix: String?
        var showsToday = true
        /// Shown instead of the day when the control steps a whole period (« 23 oct. – 29 oct. »).
        var dateLabel: String? = nil
        /// First day with history (M3, UI-17A): the calendar and « Jour précédent » never go before it. Nil: no bound.
        var earliest: Date? = nil
        /// Days shown at once (7 or 28 in Activité): « précédent » stops when the period starts on `earliest` (R-265).
        var periodDays: Int = 1

        var body: some View {
            HStack(spacing: 8) {
                stepper
                if showsToday && !GoalongToday.isToday(date) {
                    Button("Aujourd’hui") {
                        onChange(GoalongToday.now)
                    }
                    .controlSize(.small)
                    .help("Revenir à aujourd’hui")
                }
            }
        }

        private var stepper: some View {
            HStack(spacing: 2) {
                stepButton(-1, symbol: "chevron.left", label: previousLabel, identifier: "previous-period")
                    .disabled(Self.isAtEarliest(date, earliest: earliest, periodDays: periodDays))
                GoalongCalendarButton(date: date, onChange: onChange, label: dateLabel, earliest: earliest)
                    .accessibilityIdentifier(identifierPrefix.map { "\($0)-date-picker" } ?? "")
                stepButton(1, symbol: "chevron.right", label: nextLabel, identifier: "next-period")
                    .disabled(GoalongToday.isToday(date))
            }
            .padding(.horizontal, 3)
            .frame(minHeight: 30)
            .goalongControlSurface()
        }

        /// The day one step away, or nil when it would be in the future or before `earliest` (M3, UI-17A). Compares
        /// the day's start: `date` may carry a later hour than now (a page opened yesterday evening, viewed after midnight).
        static func steppedDay(from date: Date, by direction: Int, now: Date, earliest: Date? = nil,
                               calendar: Calendar = .current) -> Date? {
            guard let day = calendar.date(byAdding: .day, value: direction, to: date),
                  calendar.startOfDay(for: day) <= now else { return nil }
            if let earliest, calendar.startOfDay(for: day) < calendar.startOfDay(for: earliest) { return nil }
            return day
        }

        /// True when the shown day is the first day with history: nothing older to step back to.
        static func isAtEarliest(_ date: Date, earliest: Date?, periodDays: Int = 1, calendar: Calendar = .current) -> Bool {
            guard let earliest else { return false }
            let start = calendar.date(byAdding: .day, value: 1 - max(1, periodDays), to: date) ?? date
            return calendar.startOfDay(for: start) <= calendar.startOfDay(for: earliest)
        }

        private func stepButton(_ direction: Int, symbol: String, label: String, identifier: String) -> some View {
            Button {
                if let onStep { onStep(direction) }
                else if let day = Self.steppedDay(from: date, by: direction, now: GoalongToday.now, earliest: earliest) { onChange(day) }
            } label: {
                Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).frame(width: 26, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(LHNavigationButtonStyle(cornerRadius: 6))
            .help(label)
            .accessibilityLabel(label)
            .accessibilityIdentifier(identifierPrefix.map { "\($0)-\(identifier)" } ?? "")
        }
    }

    /// The day itself; opens a calendar so any day is two clicks away.
    struct GoalongCalendarButton: View {
        let date: Date
        let onChange: (Date) -> Void
        var label: String? = nil
        /// A chevron that says the button opens a calendar, when nothing around it does (UI-16A, 4).
        var chevron = false
        var accessibilityName = "Choisir un jour"
        /// First day with history: older days are not offered (M3, UI-17A).
        var earliest: Date? = nil
        @State private var showsCalendar = false
        @State private var calendarDate = GoalongToday.now

        private var calendarRange: ClosedRange<Date> {
            let now = GoalongToday.now
            return min(earliest.map { Calendar.current.startOfDay(for: $0) } ?? .distantPast, now)...now
        }

        var body: some View {
            Button {
                calendarDate = date
                showsCalendar.toggle()
            } label: {
                HStack(spacing: 6) {
                    Text(label ?? date.formatted(.dateTime.day().month(.abbreviated).year().locale(GoalongUIFormat.locale)))
                        .font(.system(size: 13, weight: .medium)).monospacedDigit()
                    if chevron {
                        Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(LHTheme.secondaryText).accessibilityHidden(true)
                    }
                }
                .fixedSize()
                .padding(.horizontal, 8).frame(height: 24)
                .contentShape(Rectangle())
            }
            .buttonStyle(LHNavigationButtonStyle(cornerRadius: 6))
            .accessibilityLabel(accessibilityName)
            .accessibilityValue(date.formatted(.dateTime.weekday(.wide).day().month(.wide).year().locale(GoalongUIFormat.locale)))
            .help("Choisir un jour dans le calendrier")
            .popover(isPresented: $showsCalendar, arrowEdge: .bottom) {
                VStack(alignment: .trailing, spacing: 12) {
                    DatePicker("Jour", selection: $calendarDate, in: calendarRange, displayedComponents: .date)
                        .labelsHidden()
                        .datePickerStyle(.graphical)
                        .environment(\.locale, GoalongUIFormat.locale)
                        .fixedSize()
                    Button("Afficher le jour") {
                        onChange(Calendar.current.startOfDay(for: calendarDate))
                        showsCalendar = false
                    }
                    .buttonStyle(LHPrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
                }
                .padding(12)
            }
        }
    }

    struct SectionTitle: View {
        let title: String
        let subtitle: String?
        var trailing: AnyView? = nil

        var body: some View {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(LHTheme.cardTitleFont)
                    if let subtitle {
                        Text(subtitle)
                            .font(.system(size: 12))
                            .foregroundStyle(LHTheme.secondaryText)
                    }
                }
                Spacer()
                trailing
            }
        }
    }

    struct CategoryBadge: View {
        let category: String?

        var body: some View {
            let label = category.map(Self.prettyCategory) ?? "Non classé"
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(LHTheme.secondaryText)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(LHTheme.insetBackground, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }

        private static let frenchCategories: [String: String] = [
            "software_development": "Développement", "web": "Web", "research": "Recherche",
            "media": "Médias", "document_productivity": "Documents", "design": "Design",
            "communication": "Communication", "other": "Autre", "private_browsing": "Navigation privée",
            "secure_input": "Saisie sécurisée", "excluded": "Exclu", "paused": "En pause",
            "session_unavailable": "Session inactive", "accessibility_unavailable": "Non accessible",
        ]

        static func prettyCategory(_ raw: String) -> String {
            if let french = frenchCategories[raw] { return french }
            return raw
                .split(separator: "_")
                .map { word in
                    let lower = word.lowercased()
                    return lower.prefix(1).uppercased() + lower.dropFirst()
                }
                .joined(separator: " ")
        }
    }

    struct ProgressBar: View {
        let value: Double
        let tint: Color

        var body: some View {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2).fill(LHTheme.separator)
                    RoundedRectangle(cornerRadius: 2)
                        .fill(tint)
                        .frame(width: max(4, proxy.size.width * min(max(value, 0), 1)))
                }
            }
            .frame(height: 4)
        }
    }

    extension RuntimePresentation {
        /// True when the user needs to act or should know that nothing is being recorded.
        var needsAttention: Bool {
            switch state {
            case .permissionsMissing, .inputTapUnavailable, .storageUnavailable: return true
            default: return false
            }
        }

        var storageFailure: CaptureStorageFailureKind? {
            if case .storageUnavailable(let kind) = state { return kind }
            return nil
        }

        private var showsStuckSecureInput: Bool { secureInputStuck && state == .suppressed(.secureInput) }

        private var isBackgroundPrivacyRule: Bool {
            if showsStuckSecureInput { return false }
            switch state {
            case .suppressed(.privateBrowserWindow), .suppressed(.excludedApplication),
                 .suppressed(.excludedDomain), .suppressed(.secureInput):
                return true
            default:
                return false
            }
        }

        var displayTitle: String {
            if showsStuckSecureInput { return SecureInputNotice.title }
            if isBackgroundPrivacyRule { return "Enregistrement actif" }
            switch state {
            case .recording: return "Enregistrement actif"
            case .paused: return "Enregistrement suspendu"
            case .permissionsMissing: return "Accès à rétablir"
            case .inputTapUnavailable: return "Pas d’interactions"
            case .storageUnavailable(.diskFull): return "Enregistrement interrompu : le disque est plein"
            case .storageUnavailable(.permissionDenied): return GoalongAttentionBanner.storageRefusedTitle
            case .storageUnavailable: return "Enregistrement interrompu"
            case .suppressed(let reason):
                switch reason {
                case .manualPause: return "Enregistrement suspendu"
                case .sessionUnavailable: return "Session Mac inactive"
                case .accessibilityUnavailable: return "Navigateur non accessible"
                case .privateBrowserWindow, .excludedApplication, .excludedDomain, .secureInput:
                    return "Enregistrement actif"
                }
            }
        }

        /// UI-15A: the sidebar row holds one line (≤ 24 characters, « Enregistrement désactivé »); the page says the rest.
        /// `storageNamedByBanner`: the banner already says the storage cause (GoalongAttentionBanner.storageSlot == .storage),
        /// so the row only says the state, short (« Interrompu »), never the cause nor « Voir le bandeau » (R8-6).
        func sidebarTitle(recordingEnabled: Bool, globallyPaused: Bool, storageNamedByBanner: Bool = false) -> String {
            if globallyPaused { return "Tout suspendu" }
            if !recordingEnabled { return "Enregistrement désactivé" }
            if showsStuckSecureInput { return SecureInputNotice.shortTitle }
            if isBackgroundPrivacyRule { return "Enregistrement actif" }
            if storageNamedByBanner, storageFailure != nil { return "Interrompu" }
            switch state {
            case .recording: return "Enregistrement actif"
            case .paused, .suppressed(.manualPause): return "Enregistrement suspendu"
            case .permissionsMissing: return "Accès à rétablir"
            case .inputTapUnavailable: return "Pas d’interactions"
            case .storageUnavailable(.diskFull): return "Disque plein"
            case .storageUnavailable(.permissionDenied): return "Écriture refusée"
            case .storageUnavailable: return "Interrompu"
            case .suppressed(.sessionUnavailable): return "Session Mac inactive"
            case .suppressed(.accessibilityUnavailable): return "Navigateur illisible"
            case .suppressed: return "Enregistrement actif"
            }
        }

        var displayDetail: String {
            if showsStuckSecureInput { return SecureInputNotice.detail }
            if isBackgroundPrivacyRule {
                return "L’enregistrement respecte vos exclusions. Modifiez-les dans Réglages › Apps et sites."
            }
            switch state {
            case .recording:
                return
                    "L’activité détaillée reste sur ce Mac. Les envois et analyses nécessitent des choix séparés."
            case .paused:
                return "L’enregistrement détaillé est arrêté jusqu’à la reprise."
            case .permissionsMissing:
                return "Vérifiez les accès macOS nécessaires aux enregistrements choisis."
            case .inputTapUnavailable:
                return "Les interactions clavier et souris ne sont pas encore disponibles."
            case .storageUnavailable(.diskFull):
                return "Le disque est plein : rien n’est enregistré pour l’instant. Libérez de l’espace, l’enregistrement reprendra tout seul et l’interruption sera signalée dans l’historique."
            case .storageUnavailable(.permissionDenied):
                return "Goalong ne peut plus écrire dans son dossier d’historique : macOS en refuse l’accès. Goalong réessaie automatiquement ; envoyez un diagnostic si cela persiste."
            case .storageUnavailable:
                return "L’historique ne peut pas être écrit pour l’instant. Goalong réessaie automatiquement ; envoyez un diagnostic si cela persiste."
            case .suppressed(let reason):
                switch reason {
                case .manualPause:
                    return "L’enregistrement est suspendu."
                case .sessionUnavailable:
                    return "Le Mac est verrouillé, en veille ou indisponible."
                case .accessibilityUnavailable:
                    return "Goalong ne peut pas lire cette fenêtre de navigateur en toute sécurité : aucun détail n’est enregistré."
                case .privateBrowserWindow, .excludedApplication, .excludedDomain, .secureInput:
                    return "Goalong continue d’enregistrer l’activité autorisée pendant que vos règles de confidentialité s’appliquent."
                }
            }
        }

        var displaySymbol: String {
            if showsStuckSecureInput { return "lock.fill" }
            if isBackgroundPrivacyRule { return "record.circle.fill" }
            switch state {
            case .recording: return "record.circle.fill"
            case .paused: return "pause.circle.fill"
            case .permissionsMissing: return "exclamationmark.triangle.fill"
            case .inputTapUnavailable: return "keyboard.badge.ellipsis"
            case .storageUnavailable: return "internaldrive"
            case .suppressed: return "eye.slash.fill"
            }
        }

        var displayTint: Color {
            if showsStuckSecureInput { return LHTheme.warning }
            if isBackgroundPrivacyRule { return LHTheme.success }
            switch state {
            case .recording: return LHTheme.success
            case .paused: return LHTheme.warning
            case .permissionsMissing, .inputTapUnavailable, .storageUnavailable: return LHTheme.danger
            case .suppressed: return LHTheme.privateTint
            }
        }
    }

    enum DashboardFormatters {
        static let dayTitle: DateFormatter = {
            let formatter = DateFormatter()
            formatter.locale = GoalongUIFormat.locale
            formatter.setLocalizedDateFormatFromTemplate("EEEEMMMMd")
            return formatter
        }()

        static let fullTimestamp: DateFormatter = {
            let formatter = DateFormatter()
            formatter.locale = GoalongUIFormat.locale
            formatter.dateStyle = .medium
            formatter.timeStyle = .medium
            return formatter
        }()

        /// Storage sizes in French (« 10,63 Go ») whatever the system region.
        static let byteCount = ByteCountFrench()

        struct ByteCountFrench {
            func string(fromByteCount count: Int64) -> String { GoalongUIFormat.bytes(count) }
        }

        /// French notation with non-breaking spaces: « 42 min », « 2 h », « 5 h 07 ».
        static func duration(minutes: Int) -> String {
            guard minutes > 0 else { return "0\u{00A0}min" }
            let hours = minutes / 60
            let remainder = minutes % 60
            if hours == 0 { return "\(remainder)\u{00A0}min" }
            if remainder == 0 { return "\(hours)\u{00A0}h" }
            return "\(hours)\u{00A0}h\u{00A0}" + String(format: "%02d", remainder)
        }

        /// A missing or zero measurement never acquires a minute through rounding: 0 s is « 0 min »,
        /// anything under a minute is « < 1 min ».
        static func duration(seconds: TimeInterval) -> String {
            guard seconds.isFinite, seconds > 0 else { return "0\u{00A0}min" }
            if seconds < 60 { return "<\u{00A0}1\u{00A0}min" }
            return duration(minutes: roundedMinutes(seconds: seconds))
        }

        /// The one seconds → minutes rule: nearest minute. Truncating would make « 1 h 07 » (4 050 s) disagree with « 1 h 08 ».
        static func roundedMinutes(seconds: TimeInterval) -> Int {
            guard seconds.isFinite, seconds > 0 else { return 0 }
            return Int((seconds / 60).rounded())
        }

        static func percentage(_ numerator: Int, _ denominator: Int) -> String {
            guard denominator > 0 else { return GoalongUIFormat.percent(0) }
            return GoalongUIFormat.percent(Double(numerator) / Double(denominator) * 100)
        }
    }
#endif
