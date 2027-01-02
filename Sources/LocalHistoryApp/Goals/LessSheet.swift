#if os(macOS)
import LocalHistoryCore
import SwiftUI

/// What opens the sheet « Moins de… »: a maximum that is there, or what the sentence already said.
struct LessDraft: Identifiable {
    let id = UUID()
    var limitID: UUID?
    var thing: LessThing?
    var minutes: Int?
}

/// « Bloquer »: which window of Blocage opens, and with what in it. Objectifs decides and writes nothing there.
@MainActor enum LessBlocage {
    enum Way: Equatable {
        /// No list for this app or this site yet: the window « Nouvelle liste », filled.
        case list(BlocageListForm.Draft)
        /// The limits of the list that is there, with this maximum.
        case limits(UUID, BlocageLimits)
        /// A rule that the small window cannot show: the page Blocage.
        case page
    }

    private static func same(_ thing: LessThing, _ lists: [BlockList]) -> [BlockList] {
        guard let target = BlocageThings.Target(thing.list) else { return [] }
        return lists.filter { BlocageThings.Target($0) == target }
    }
    static func way(_ thing: LessThing, minutes: Int, lists: [BlockList]) -> Way {
        guard let first = same(thing, lists).first else { return .list(.init(thing.list)) }
        guard let limits = Self.limits(first.id, minutes: minutes, lists: lists) else { return .page }
        return .limits(first.id, limits)
    }
    /// Never proposes more time than the rule gives now.
    static func limits(_ id: UUID, minutes: Int, lists: [BlockList]) -> BlocageLimits? {
        guard var limits = BlocageLimits(BlocageLimitsSheet.lists(of: id, in: lists)) else { return nil }
        limits.quota = min(limits.quota ?? minutes, minutes)
        return limits
    }
    /// The time a day that Blocage has for exactly this app or this site.
    static func maximum(_ thing: LessThing, lists: [BlockList]) -> Int? { same(thing, lists).compactMap(\.quotaMinutesPerDay).min() }
}

/// « Moins de… »: the app or the site, the time a day, and what happens then.
struct LessSheet: View {
    private enum Stage: Equatable { case form, list(BlocageListForm.Draft), limits(UUID, BlocageLimits) }

    let draft: LessDraft
    @ObservedObject var less: LessCenter
    /// Nil: Blocage is off.
    let blocking: BlockingController?
    let onUndo: (PageUndo) -> Void
    /// Opens the page Blocage.
    let onBlocage: () -> Void
    let onClose: () -> Void
    @State private var typed = ""
    @State private var thing: LessThing?
    @State private var length: String
    @State private var blocks = false
    @State private var apps: [BlockAppRule] = []
    @State private var problem: String?
    /// The apps of this Mac are read once; a name written before that is looked for right after.
    @State private var appsAreRead = false
    @State private var choosesLater = false
    @State private var stage = Stage.form
    /// The time a day in Blocage before its window opened.
    @State private var before: Int?
    static let width: CGFloat = 480
    static let lengths = [15, 30, 60, 120]

    init(draft: LessDraft, less: LessCenter, blocking: BlockingController?, blocks: Bool = false, onUndo: @escaping (PageUndo) -> Void = { _ in },
         onBlocage: @escaping () -> Void = {}, onClose: @escaping () -> Void) {
        self.draft = draft; self.less = less; self.blocking = blocking; self.onUndo = onUndo; self.onBlocage = onBlocage; self.onClose = onClose
        let limit = less.book.limit(draft.limitID)
        _thing = State(initialValue: limit?.thing ?? draft.thing)
        _length = State(initialValue: LessText.minutes(limit?.minutes ?? draft.minutes ?? 30))
        _blocks = State(initialValue: blocks)
    }

    private var limit: LessLimit? { less.book.limit(draft.limitID) }
    private var minutes: Int? { LessPhrase.minutes(length) }
    private var isDirty: Bool {
        if let limit { return minutes != limit.minutes || blocks }
        return !typed.isEmpty || thing != draft.thing || length != LessText.minutes(draft.minutes ?? 30)
    }

    var body: some View {
        switch stage {
        case .form: form
        case .list(let value):
            if let blocking {
                BlocageListForm(controller: blocking, listID: nil, now: GoalongToday.now, title: "Nouvelle liste", onMore: nil, draft: value) { made in
                    // Nothing was made: back to the maximum, as it was written.
                    guard let made, let limits = LessBlocage.limits(made, minutes: minutes ?? 30, lists: blocking.lists) else { stage = .form; return }
                    stage = .limits(made, limits)
                }
            }
        case .limits(let id, let value):
            if let blocking {
                BlocageLimitsSheet(blocking: blocking, thing: nil, now: GoalongToday.now, draft: value, chosen: id, onOther: leave, onList: { _ in leave() }) { settle(blocking) }
                    .id(id)
            }
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 0) {
            BlocageSheetHeader(title: limit.map { "Moins de \($0.thing.name)" } ?? "Moins de…", onClose: onClose).padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 16)
            VStack(alignment: .leading, spacing: 18) {
                if let limit { time(limit) } else { labelled("App ou site") { what } }
                labelled("Au maximum, par jour") {
                    VStack(alignment: .leading, spacing: 8) {
                        BlockingFlow(spacing: 8) {
                            ForEach(Self.lengths, id: \.self) { value in
                                BlocageChip(title: LessText.minutes(value), selected: minutes == value, height: 34) { length = LessText.minutes(value); problem = nil }
                                    .accessibilityIdentifier("less-length-\(value)")
                            }
                            BlocageField(label: "Au maximum, par jour", placeholder: "45 min", text: $length).frame(width: 96).accessibilityIdentifier("less-length")
                        }
                        if let limit, let minutes, minutes > limit.maximum(on: less.today), limit.created < less.today {
                            BlocageHelp("Un maximum plus haut compte à partir de demain.").accessibilityIdentifier("less-tomorrow")
                        }
                    }
                }
                labelled("Quand c’est dépassé") {
                    VStack(alignment: .leading, spacing: 8) {
                        GoalSegment(label: "Quand c’est dépassé", values: [(false, "Me prévenir"), (true, "Bloquer")], selected: blocks, id: "less-blocks") { blocks = $0; problem = nil }
                        BlocageHelp(help)
                        if blocks, blocking == nil {
                            Button("Ouvrir Blocage", action: leave).buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("less-open-blocage")
                        }
                    }
                }
                if let problem { BlocageHelp(problem, error: true).accessibilityIdentifier("less-problem") }
            }
            .padding(.horizontal, 24).padding(.bottom, 20)
            HomeLine()
            HStack(spacing: 10) {
                if let limit {
                    Button("Supprimer") { if let undo = less.remove(limit.id) { onUndo(undo); onClose() } else { problem = Self.unsaved } }
                        .buttonStyle(HomeLinkButtonStyle()).accessibilityLabel("Supprimer ce maximum").accessibilityIdentifier("less-remove")
                }
                Spacer(minLength: 0)
                Button("Annuler", action: onClose).buttonStyle(HomeSecondaryButtonStyle(tall: true)).keyboardShortcut(.cancelAction)
                Button(blocks ? "Continuer dans Blocage" : "Enregistrer", action: save).buttonStyle(HomeMainButtonStyle()).keyboardShortcut(.defaultAction)
                    .disabled(blocks && blocking == nil).accessibilityIdentifier("less-save")
            }.padding(.horizontal, 24).padding(.vertical, 16)
        }
        .frame(width: Self.width).background(HomeTheme.card)
        .goalongDismissOnOutsideClick(isDirty: { isDirty }, onCancel: onClose)
        .taskWhenShown(id: draft.id) {
            less.refresh(always: true)
            if limit == nil, apps.isEmpty { apps = await BlockingController.installedApps() }
            appsAreRead = true
            if choosesLater { choosesLater = false; choose() }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("less-sheet")
    }

    private var help: String {
        guard blocks else { return "Un seul message par jour, puis plus rien. L’app reste ouverte." }
        return blocking == nil ? "Blocage est éteint. Allume-le pour bloquer une app ou un site."
            : "La règle s’ouvre dans Blocage, déjà remplie. Rien n’est bloqué tant que tu ne l’enregistres pas."
    }

    // MARK: The app or the site

    @ViewBuilder private var what: some View {
        if let thing {
            HStack(spacing: 10) {
                BlockingIconStack(items: [thing.item], size: 20)
                Text(thing.name).homeText(14, .medium, HomeTheme.ink).lineLimit(1).truncationMode(.middle)
                if let seen = seenToday(thing) { Text(seen).homeText(12, HomeTheme.muted).lineLimit(1).fixedSize() }
                Spacer(minLength: 0)
                Button("Changer") { self.thing = nil; typed = "" }.buttonStyle(HomeLinkButtonStyle()).accessibilityLabel("Choisir une autre app ou un autre site")
                    .accessibilityIdentifier("less-change")
            }.frame(height: 34).accessibilityElement(children: .contain)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                BlocageField(label: "App ou site", placeholder: "YouTube, ou une adresse comme tiktok.com", text: $typed).onSubmit { choose() }.accessibilityIdentifier("less-thing")
                let ideas = LessRules.ideas(less.readings[less.today], without: Set(less.book.limits.map(\.thing.key)))
                if typed.isEmpty, !ideas.isEmpty {
                    BlocageHelp("Les plus longs aujourd’hui")
                    BlockingFlow(spacing: 8) {
                        ForEach(ideas, id: \.key) { idea in BlocageChip(title: idea.name, selected: false) { thing = idea; problem = nil } }
                    }.accessibilityElement(children: .contain).accessibilityLabel("Les plus longs aujourd’hui")
                }
            }
        }
    }
    /// « 41 min aujourd’hui »; nothing when the day is not measured or not read.
    private func seenToday(_ thing: LessThing) -> String? {
        guard let reading = less.readings[less.today] else { return nil }
        return reading.isMeasured ? "\(LessText.minutes(Int(reading.seconds(thing) / 60))) aujourd’hui" : "Pas de mesure aujourd’hui"
    }

    /// Reads the field. False: the reason is under it.
    @discardableResult private func choose() -> Bool {
        if thing != nil { return true }
        guard appsAreRead else { choosesLater = !typed.isEmpty; return false }
        switch LessPhrase.find(typed, apps: apps) {
        case .thing(let found)?: thing = found; problem = nil; return true
        case .page?: problem = "Goalong mesure un site entier, pas une seule page. Écris seulement le site, par exemple youtube.com."
        case nil: problem = "Aucune app ni aucun site à ce nom. Écris le nom d’une app installée, ou une adresse comme youtube.com."
        }
        return false
    }

    // MARK: Its time

    private func time(_ limit: LessLimit) -> some View {
        let day = less.day(limit), week = less.week(limit)
        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    BlockingIconStack(items: [limit.thing.item], size: 20)
                    Text("Aujourd’hui").homeText(13, HomeTheme.body)
                    Spacer(minLength: 0)
                    if day.isKnown { HabitFigure(got: LessText.minutes(day.minutes), of: LessText.minutes(day.maximum)) }
                    Text(LessText.rest(day)).homeText(13, HomeTheme.muted).monospacedDigit().lineLimit(1).fixedSize()
                }
                HomeBar(fraction: day.isKnown ? day.fraction : 0, color: day.mark == .over ? HomeTheme.muted : HomeTheme.rest, height: 6)
                if let tomorrow = LessText.tomorrow(limit, today: less.today) { BlocageHelp(tomorrow) }
            }
            .accessibilityElement(children: .ignore).accessibilityLabel(limit.thing.name).accessibilityValue(LessText.today(day)).accessibilityIdentifier("less-today")
            if limit.created < less.today {
                LessWeek(days: week)
                if let text = LessText.week(week) { Text(text).homeText(12, HomeTheme.muted).monospacedDigit().accessibilityIdentifier("less-week-text") }
            }
            BlocageHelp("Compté sur ce Mac. Un maximum ne change jamais ton score.")
        }
    }

    private func labelled(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).homeText(12, .medium, HomeTheme.soft).accessibilityHidden(true)
            content()
        }
    }

    // MARK: Saving

    private static let unsaved = "Goalong n’a pas pu enregistrer. Rien n’a été perdu ; réessaie."

    private func save() {
        guard choose(), let thing else { return }
        guard let minutes else { problem = "Écris une durée, par exemple « 45 min » ou « 1 h 15 »."; return }
        guard blocks else {
            if less.save(thing, minutes: minutes) { onClose() } else { problem = Self.unsaved }
            return
        }
        guard let blocking else { return }
        before = LessBlocage.maximum(thing, lists: blocking.lists)
        switch LessBlocage.way(thing, minutes: minutes, lists: blocking.lists) {
        case .list(let value): stage = .list(value)
        case .limits(let id, let value): stage = .limits(id, value)
        case .page: leave()
        }
    }

    /// The window of Blocage is closed. With a new time a day there, the message has nothing left to say. Cancelled: it stays.
    private func settle(_ blocking: BlockingController) {
        if let thing, let minutes = LessBlocage.maximum(thing, lists: blocking.lists), minutes != before, let known = less.book.limit(of: thing),
           let undo = less.remove(known.id, text: "« \(thing.name) » est réglé dans Blocage. Le message s’arrête.") { onUndo(undo) }
        onClose()
    }
    private func leave() { onClose(); onBlocage() }
}
#endif
