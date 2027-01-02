#if os(macOS)
import SwiftUI

/// Colours of the blocks, from the mock-up. Lime and blue come with the goals: until then a block is grey.
enum CalendarTheme {
    static let meeting = HomeTone(0xF3F3F3, 0x2B2B2B, high: (0xE2E2E2, 0x3A3A3A)).color
    static let past = HomeTone(0xFCFCFC, 0x1F1F1F, high: (0xF1F1F1, 0x2A2A2A)).color
    /// What comes back every day: lighter than the rest, so what happens once stands out.
    static let routine = HomeTone(0xF9F9F9, 0x222222, high: (0xEEEEEE, 0x303030)).color
    static let routineRing = HomeTone(0xC4C4C4, 0x6A6A6A, high: (0x4A4A4A, 0xBDBDBD)).color
    static let hourColumn: CGFloat = 52
    static func ground(_ block: CalendarBlock, over: Bool) -> Color { block.isTypical ? routine : over ? past : meeting }
}

/// Where the popover opens: `open` is the block, the row or the draft it is about; `add` the button of the header.
struct CalendarAnchors: PreferenceKey {
    static let open = "open", add = "add"
    static let defaultValue: [String: Anchor<CGRect>] = [:]
    static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) {
        value.merge(nextValue()) { first, _ in first }
    }
}
extension View {
    func calendarAnchor(_ isOpen: Bool, _ key: String = CalendarAnchors.open) -> some View {
        anchorPreference(key: CalendarAnchors.self, value: .bounds) { isOpen ? [key: $0] : [:] }
    }
}

/// Jour / Semaine / Mois.
struct CalendarSpanPicker: View {
    let span: CalendarSpan
    let onSelect: (CalendarSpan) -> Void
    @Environment(\.goalongReduceMotion) private var reduceMotion
    @Namespace private var space

    var body: some View {
        HStack(spacing: 2) {
            ForEach(CalendarSpan.allCases) { value in
                let selected = value == span
                Button { withAnimation(reduceMotion ? nil : .timingCurve(0.32, 0.72, 0, 1, duration: 0.32)) { onSelect(value) } } label: {
                    Text(value.title).homeText(12, .medium, selected ? HomeTheme.ink : HomeTheme.muted).lineLimit(1).fixedSize()
                        .padding(.horizontal, 11).frame(height: 25)
                        .background {
                            if selected {
                                RoundedRectangle(cornerRadius: 5, style: .continuous).fill(HomeTheme.thumb)
                                    .shadow(color: HomeTheme.shadow, radius: 1, y: 1).matchedGeometryEffect(id: "thumb", in: space)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : []).accessibilityIdentifier("calendar-span-\(value.rawValue)")
            }
        }
        .padding(3).background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(HomeTheme.sidebar))
        .accessibilityElement(children: .contain).accessibilityLabel("Vue")
    }
}

/// ‹ and ›.
struct CalendarArrow: View {
    let path: Path
    let label: String
    var help: String?
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovered = false
    var body: some View {
        Button(action: action) {
            HomeIcon(path: path, size: 15, stroke: 2.4)
                .foregroundStyle(isEnabled ? HomeTheme.body : HomeTheme.lineStrong)
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(hovered && isEnabled ? HomeTheme.hover : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovered = $0 }.help(help ?? label).accessibilityLabel(label)
    }
}

/// « Journée type »: shows what comes back every day.
struct CalendarTypicalSwitch: View {
    @ObservedObject var calendar: CalendarModel
    var body: some View {
        Toggle(isOn: Binding(get: { calendar.showsTypical }, set: calendar.showTypical)) {
            Text("Journée type").homeText(12, HomeTheme.soft).lineLimit(1).fixedSize()
        }
        .toggleStyle(.goalongSwitchInline).controlSize(.small).fixedSize()
        .help("Montrer aussi ce qui revient chaque jour : ta journée type, tes routines, les événements répétés")
        .accessibilityHint("Montre aussi ce qui revient chaque jour").accessibilityIdentifier("calendar-typical")
    }
}

/// Otto, what he says, and one button at most.
struct CalendarOttoLine: View {
    let title: String
    let text: String?
    var action: String?
    var perform: () -> Void = {}
    var body: some View {
        HStack(alignment: .center, spacing: 20) {
            HomeOtto(width: 62).foregroundStyle(HomeTheme.ink)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).homeText(16.5, .medium, tracking: -0.2, HomeTheme.strong)
                if let text { Text(text).homeText(14, HomeTheme.body) }
            }
            .fixedSize(horizontal: false, vertical: true).accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            if let action { Button(action, action: perform).buttonStyle(HomeSecondaryButtonStyle(tall: true)).accessibilityIdentifier("calendar-otto-action") }
        }
        .padding(.top, 12).padding(.bottom, 10)
        .accessibilityElement(children: .contain).accessibilityIdentifier("calendar-otto")
    }
}

// MARK: Week

struct CalendarWeek: View {
    @ObservedObject var calendar: CalendarModel
    let days: [CalendarDay]
    let focus: FocusState<String?>.Binding
    let onDay: (Date) -> Void
    @State private var hover: Hover?
    private struct Hover: Equatable { let day: Int; let half: Int }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Color.clear.frame(width: CalendarTheme.hourColumn, height: 1)
                // One day: its name is already in the header of the page.
                if days.count > 1 { ForEach(days) { day in CalendarDayHead(day: day, isToday: day.key == calendar.now.key) { onDay(day.date) } } }
            }
            .padding(.bottom, 8)
            if days.contains(where: { !$0.anytime.isEmpty }) { anytime }
            grid
        }
        .padding(.top, 18).padding(.trailing, 24).padding(.bottom, 24).padding(.leading, 14)
        .homeCard(shadow: true)
        .accessibilityElement(children: .contain).accessibilityIdentifier("calendar-week")
    }

    private var anytime: some View {
        HStack(alignment: .top, spacing: 0) {
            Text("Quand\ntu veux").homeText(11, HomeTheme.muted).multilineTextAlignment(.trailing).lineSpacing(1)
                .padding(.trailing, 8).padding(.top, 5).frame(width: CalendarTheme.hourColumn, alignment: .trailing)
            ForEach(days) { day in
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(day.anytime.prefix(3)) { item in
                        Text(item.title).homeText(12, item.isDaily ? HomeTheme.muted : HomeTheme.soft).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                            .padding(.vertical, 4).padding(.horizontal, 7).frame(maxWidth: .infinity, alignment: .leading)
                            .help([item.title, item.calendarName].compactMap { $0 }.joined(separator: " · "))
                            .accessibilityLabel("\(item.title), toute la journée, vient de ton calendrier")
                    }
                    if day.anytime.count > 3 {
                        Button("+\(day.anytime.count - 3) de plus") { onDay(day.date) }.buttonStyle(HomeLinkButtonStyle()).padding(.leading, 7)
                    }
                }
                .padding(.horizontal, 3).frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
        .padding(.bottom, 10)
    }

    private var draft: CalendarDraft? { calendar.panel == .editor ? calendar.draft : nil }

    private var grid: some View {
        let hours = CalendarLayout.hours(days, also: draft.map { ($0.start, $0.end) })
        let height = CGFloat(hours.upperBound - hours.lowerBound) * CalendarLayout.hourHeight
        return GeometryReader { area in
            let column = max(1, (area.size.width - CalendarTheme.hourColumn) / CGFloat(max(1, days.count)))
            ZStack(alignment: .topLeading) {
                lines(hours, width: area.size.width, column: column, height: height)
                ForEach(Array(days.enumerated()), id: \.element.id) { index, day in
                    free(day, index: index, column: column, firstHour: hours.lowerBound)
                        .frame(width: column, height: height)
                        .offset(x: CalendarTheme.hourColumn + CGFloat(index) * column)
                }
                nowLine(hours, column: column)
                ForEach(Array(days.enumerated()), id: \.element.id) { index, day in
                    dayBlocks(day, x: CalendarTheme.hourColumn + CGFloat(index) * column, column: column, firstHour: hours.lowerBound)
                }
                if let draft, draft.isNew, let index = days.firstIndex(where: { $0.date == draft.date }) {
                    draftBlock(draft).frame(width: column - 6, height: CalendarLayout.height(draft.start, draft.end))
                        .calendarAnchor(true)
                        .offset(x: CalendarTheme.hourColumn + CGFloat(index) * column + 3, y: CalendarLayout.y(draft.start, from: hours.lowerBound))
                }
                if let sketch = calendar.sketch, let index = days.firstIndex(where: { $0.date == sketch.date }) {
                    let height = CalendarLayout.height(sketch.start, sketch.end)
                    Text(CalendarText.hours(sketch.start, sketch.end)).homeText(12, .medium, HomeTheme.ink).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                        .padding(.horizontal, 8).padding(.top, height < 26 ? 1 : 5).frame(width: column - 6, height: height, alignment: .topLeading)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(HomeTheme.card))
                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(HomeTheme.ink, lineWidth: 1.5))
                        .offset(x: CalendarTheme.hourColumn + CGFloat(index) * column + 3, y: CalendarLayout.y(sketch.start, from: hours.lowerBound))
                        .allowsHitTesting(false).accessibilityHidden(true)
                    Button("") { calendar.cancelDrag() }.keyboardShortcut(.cancelAction).buttonStyle(.plain).frame(width: 0, height: 0)
                        .opacity(0).accessibilityHidden(true)
                }
                if let drag = calendar.drag, let index = days.firstIndex(where: { $0.date == drag.date }) {
                    CalendarBlockLabel(block: moved(drag), over: false, height: CalendarLayout.height(drag.block.start, drag.block.end), isOpen: true)
                        .frame(width: column - 6, height: CalendarLayout.height(drag.block.start, drag.block.end))
                        .shadow(color: HomeTheme.cardShadow, radius: 8, y: 4)
                        .opacity(drag.refused ? 0.4 : 1)
                        .offset(x: CalendarTheme.hourColumn + CGFloat(index) * column + 3, y: CalendarLayout.y(drag.start, from: hours.lowerBound))
                        .allowsHitTesting(false).accessibilityHidden(true)
                    // Échap puts the block back.
                    Button("") { calendar.cancelDrag() }.keyboardShortcut(.cancelAction).buttonStyle(.plain).frame(width: 0, height: 0)
                        .opacity(0).accessibilityHidden(true)
                }
            }
        }
        .frame(height: height)
    }

    private func moved(_ drag: CalendarModel.Drag) -> CalendarBlock {
        var block = drag.block
        block.end = drag.start + block.end - block.start; block.start = drag.start
        return block
    }

    private func lines(_ hours: ClosedRange<Int>, width: CGFloat, column: CGFloat, height: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(hours.dropLast()), id: \.self) { hour in
                let y = CGFloat(hour - hours.lowerBound) * CalendarLayout.hourHeight
                Rectangle().fill(HomeTheme.subtle).frame(width: width - CalendarTheme.hourColumn, height: 1).offset(x: CalendarTheme.hourColumn, y: y)
                if hour > hours.lowerBound {
                    Text(GoalongUIFormat.time(minuteOfDay: hour * 60)).homeText(11, HomeTheme.muted).monospacedDigit().lineLimit(1).fixedSize()
                        .frame(width: CalendarTheme.hourColumn - 8, height: 14, alignment: .trailing).offset(y: y - 7)
                }
            }
            ForEach(0...days.count, id: \.self) { index in
                Rectangle().fill(HomeTheme.subtle).frame(width: 1, height: height)
                    .offset(x: CalendarTheme.hourColumn + CGFloat(index) * column - (index == days.count ? 1 : 0))
            }
        }
        .accessibilityHidden(true).allowsHitTesting(false)
    }

    /// The empty part of a day: a half-hour answers the pointer, a click opens the editor there, a drag draws the block. With the keyboard and
    /// VoiceOver, « + Ajouter » does the same.
    private func free(_ day: CalendarDay, index: Int, column: CGFloat, firstHour: Int) -> some View {
        ZStack(alignment: .topLeading) {
            Color.clear.contentShape(Rectangle())
            if let hover, hover.day == index, calendar.panel == nil, calendar.drag == nil, calendar.sketch == nil,
               let offer = CalendarLayout.offer(day, at: hover.half, now: calendar.now) {
                Text("+ \(GoalongUIFormat.time(minuteOfDay: offer.start))").homeText(11, HomeTheme.soft).monospacedDigit().padding(.horizontal, 7)
                    .frame(width: column - 6, height: 19, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(HomeTheme.chip))
                    .offset(x: 3, y: CalendarLayout.y(hover.half, from: firstHour) + 1).allowsHitTesting(false)
            }
        }
        .onContinuousHover { phase in
            switch phase {
            case .active(let point): set(Hover(day: index, half: half(point, firstHour)))
            case .ended: if hover?.day == index { set(nil) }
            }
        }
        .gesture(DragGesture(minimumDistance: 4)
            .onChanged { calendar.sketch(on: day, from: minute($0.startLocation, firstHour), to: minute($0.location, firstHour)) }
            .onEnded { _ in calendar.endSketch() }
            .exclusively(before: SpatialTapGesture().onEnded { value in calendar.add(on: day, at: half(value.location, firstHour)) }))
        .accessibilityHidden(true)
    }
    private func half(_ point: CGPoint, _ firstHour: Int) -> Int { firstHour * 60 + max(0, Int(point.y / (CalendarLayout.hourHeight / 2))) * 30 }
    private func minute(_ point: CGPoint, _ firstHour: Int) -> Int { firstHour * 60 + Int((point.y * 60 / CalendarLayout.hourHeight).rounded()) }
    private func set(_ value: Hover?) { if hover != value { hover = value } }

    @ViewBuilder private func nowLine(_ hours: ClosedRange<Int>, column: CGFloat) -> some View {
        let now = calendar.now
        if let index = days.firstIndex(where: { $0.key == now.key }), now.minute >= hours.lowerBound * 60, now.minute < hours.upperBound * 60 {
            ZStack(alignment: .leading) {
                Rectangle().fill(HomeTheme.ink).frame(width: column - 4, height: 1.5).offset(x: 4)
                Circle().fill(HomeTheme.ink).frame(width: 8, height: 8)
            }
            .frame(height: 8)
            .offset(x: CalendarTheme.hourColumn + CGFloat(index) * column - 4, y: CalendarLayout.y(now.minute, from: hours.lowerBound) - 4)
            .allowsHitTesting(false).accessibilityHidden(true)
        }
    }

    private func dayBlocks(_ day: CalendarDay, x: CGFloat, column: CGFloat, firstHour: Int) -> some View {
        let lanes = CalendarLayout.lanes(day.blocks)
        // One section per day: Tab reads a day to its end, then the next one.
        return ZStack(alignment: .topLeading) {
            ForEach(day.blocks) { block in
                let lane = lanes[block.id] ?? .init(index: 0, count: 1)
                let share = (column - 6) / CGFloat(lane.count), height = CalendarLayout.height(block.start, block.end)
                CalendarBlockButton(calendar: calendar, block: block, height: height, column: column, focus: focus)
                    .frame(width: max(8, share - (lane.count > 1 ? 2 : 0)), height: height)
                    .offset(x: 3 + CGFloat(lane.index) * share, y: CalendarLayout.y(block.start, from: firstHour))
            }
        }
        .frame(width: column, alignment: .topLeading).frame(maxHeight: .infinity, alignment: .topLeading).focusSection().offset(x: x)
    }

    private func draftBlock(_ draft: CalendarDraft) -> some View {
        Text(draft.cleanTitle.isEmpty ? "Nouveau" : draft.cleanTitle).homeText(12, .medium, HomeTheme.ink).lineLimit(1)
            .padding(.horizontal, 8).padding(.top, 5).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(HomeTheme.card))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(HomeTheme.ink, lineWidth: 1.5))
            .accessibilityHidden(true)
    }
}

struct CalendarDayHead: View {
    let day: CalendarDay
    let isToday: Bool
    let onOpen: () -> Void
    @State private var hovered = false
    var body: some View {
        Button(action: onOpen) {
            Group {
                if isToday {
                    // A narrow column says « Auj. »: the whole word ran under the next day.
                    ViewThatFits(in: .horizontal) { name("Aujourd’hui"); name("Auj.") }
                } else { name(HomeDate.text(day.date, "EEE")) }
            }
            .padding(.vertical, 6).padding(.horizontal, 7).frame(minWidth: 0, maxWidth: .infinity, alignment: .leading) // 0: its column keeps its width
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(hovered ? HomeTheme.well : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovered = $0 }.padding(.horizontal, 3).frame(minWidth: 0, maxWidth: .infinity)
        .help("Voir ce jour").accessibilityLabel("Voir \(HomeDate.text(day.date, "EEEE d MMMM"))")
    }

    private func name(_ word: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(word).homeText(12, isToday ? .semibold : .regular, isToday ? HomeTheme.ink : HomeTheme.soft)
            Text(HomeDate.text(day.date, "d")).homeText(17, isToday ? .semibold : .medium, HomeTheme.ink)
        }.fixedSize()
    }
}

/// A block of the week: click for its detail; one of yours moves by quarters of an hour, from day to day.
struct CalendarBlockButton: View {
    @ObservedObject var calendar: CalendarModel
    @Environment(\.calendarSides) private var sides
    let block: CalendarBlock
    let height: CGFloat
    let column: CGFloat
    let focus: FocusState<String?>.Binding

    private var isOpen: Bool {
        calendar.panel == .detail(block.id) || (calendar.panel == .editor && calendar.draft?.editing?.id == block.id)
    }
    var body: some View {
        let label = Button { calendar.open(block) } label: {
            CalendarBlockLabel(block: block, over: block.isOver(calendar.now), height: height, isOpen: isOpen)
        }
        .buttonStyle(.plain)
        .focused(focus, equals: block.id)
        .opacity(calendar.drag?.block.id == block.id ? 0.35 : 1)
        .help("\(block.title)\n\(CalendarText.hours(block.start, block.end))")
        .accessibilityLabel(CalendarText.spoken(block, now: calendar.now) + sides.spoken(block)).accessibilityIdentifier("calendar-block")
        .calendarAnchor(isOpen)
        if calendar.canMove(block) || calendar.drag?.block.id == block.id { label.highPriorityGesture(drag) } else { label }
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 5)
            .onChanged { value in
                calendar.move(block, dayOffset: Int((value.translation.width / column).rounded()),
                              minutes: Int((value.translation.height * 60 / CalendarLayout.hourHeight).rounded()))
            }
            .onEnded { _ in calendar.drop() }
    }
}

struct CalendarBlockLabel: View {
    let block: CalendarBlock
    let over: Bool
    let height: CGFloat
    let isOpen: Bool
    @State private var hovered = false

    var body: some View {
        let quiet = block.isTypical || over || block.isDone, shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        let name = HStack(alignment: .firstTextBaseline, spacing: 5) {
            if !block.isTypical { CalendarDot(block: block, size: 6).alignmentGuide(.firstTextBaseline) { $0[.bottom] + 1 } }
            Text((block.isDone ? "✓ " : "") + block.title).homeText(12, block.isTypical ? .regular : .medium, quiet ? HomeTheme.soft : HomeTheme.ink)
        }
        Group {
            if height < CalendarLayout.shortHeight {
                name.lineLimit(1).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    name.lineLimit(CalendarLayout.nameLines(height)).fixedSize(horizontal: false, vertical: true)
                    Text(CalendarText.hours(block.start, block.end)).homeText(11, quiet ? HomeTheme.soft : HomeTheme.body).monospacedDigit().lineLimit(1)
                }
                .padding(.vertical, 4).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .padding(.horizontal, 7)
        .background(shape.fill(CalendarTheme.ground(block, over: over || block.isDone)))
        .overlay(shape.strokeBorder(block.isRunning ? HomeTheme.ink : hovered || isOpen
            ? (block.isTypical ? CalendarTheme.routineRing : HomeTheme.lineStrong) : .clear, lineWidth: 1))
        .clipShape(shape).contentShape(shape).onHover { hovered = $0 }
    }
}

// MARK: Day

struct CalendarDayList: View {
    @ObservedObject var calendar: CalendarModel
    @Environment(\.calendarSides) private var sides
    let day: CalendarDay
    let focus: FocusState<String?>.Binding

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if day.blocks.isEmpty {
                HStack(spacing: 12) {
                    Text(day.hidden > 0 ? "Rien de prévu en plus de ta journée type." : "Rien à heure fixe.").homeText(13, HomeTheme.soft)
                    Spacer(minLength: 0)
                    if day.key >= calendar.now.key, !day.isUnreadable {
                        Button("Ajouter un créneau") { calendar.add() }.buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("calendar-first")
                    }
                }
                .frame(minHeight: 46)
                if day.key == calendar.now.key { nowRow }
            }
            ForEach(Array(day.blocks.enumerated()), id: \.element.id) { index, block in
                if index == nextIndex { nowRow }
                if index > 0 { HomeLine() } // nothing above the first one: a line there closes nothing
                row(block)
            }
            if nextIndex == day.blocks.count, !day.blocks.isEmpty { nowRow }
            if !day.anytime.isEmpty {
                Text("Quand tu veux ce jour-là").homeText(12, .medium, HomeTheme.muted).padding(.top, 26).padding(.bottom, 8)
                    .accessibilityAddTraits(.isHeader)
                ForEach(day.anytime) { item in
                    HomeLine()
                    line(nil, when: "Toute la journée", title: item.title, quiet: false, note: "Vient de ton calendrier")
                        .help(item.calendarName ?? "").accessibilityElement(children: .combine)
                }
            }
        }
        .padding(.top, 20).padding(.horizontal, 24).padding(.bottom, 16).homeCard(shadow: true)
        .accessibilityElement(children: .contain).accessibilityIdentifier("calendar-day")
    }

    /// The line of now comes before the first block that has not started.
    private var nextIndex: Int? {
        guard day.key == calendar.now.key else { return nil }
        return day.blocks.firstIndex { $0.start > calendar.now.minute } ?? day.blocks.count
    }
    private var nowRow: some View {
        HStack(spacing: 10) {
            Text(GoalongUIFormat.time(minuteOfDay: calendar.now.minute)).homeText(11, .semibold, HomeTheme.ink).monospacedDigit()
            Rectangle().fill(HomeTheme.ink).frame(height: 1.5)
        }
        .frame(height: 13).accessibilityElement(children: .ignore)
        .accessibilityLabel("Maintenant, \(GoalongUIFormat.time(minuteOfDay: calendar.now.minute))")
    }

    private func row(_ block: CalendarBlock) -> some View {
        let isOpen = calendar.panel == .detail(block.id) || (calendar.panel == .editor && calendar.draft?.editing?.id == block.id)
        return Button { calendar.open(block) } label: {
            line(block, when: CalendarText.hours(block.start, block.end), title: (block.isDone ? "✓ " : "") + block.title,
                 quiet: block.isTypical || block.isDone || block.isOver(calendar.now), note: note(block)).calendarAnchor(isOpen)
        }
        .buttonStyle(HomeRowButtonStyle(radius: 6, spread: 8)).focused(focus, equals: block.id)
        .accessibilityLabel(CalendarText.spoken(block, now: calendar.now) + sides.spoken(block)).accessibilityIdentifier("calendar-row")
    }
    private func note(_ block: CalendarBlock) -> String? {
        switch block.kind {
        case .agenda: return "Vient de ton calendrier"
        case .routine: return block.routine == nil ? "Journée type" : "Routine"
        case .own: return block.isRunning ? "En cours" : block.project
        }
    }
    private func line(_ block: CalendarBlock?, when: String, title: String, quiet: Bool, note: String?) -> some View {
        HStack(spacing: 0) {
            Text(when).homeText(12, HomeTheme.soft).monospacedDigit().lineLimit(1).frame(width: 140, alignment: .leading)
            Group { if let block { CalendarDot(block: block) } else { Circle().fill(HomeTheme.rest).frame(width: 7, height: 7).accessibilityHidden(true) } }.padding(.trailing, 10)
            Text(title).homeText(14, quiet ? HomeTheme.soft : HomeTheme.ink).lineLimit(2)
            Spacer(minLength: 16)
            if let note { Text(note).homeText(12, HomeTheme.soft).lineLimit(1) }
        }
        .frame(minHeight: 46).contentShape(Rectangle())
    }
}

// MARK: Month

struct CalendarMonth: View {
    @ObservedObject var calendar: CalendarModel
    @Environment(\.calendarSides) private var sides
    let days: [CalendarDay]
    let month: Date
    let focus: FocusState<String?>.Binding

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                ForEach(days.prefix(7)) { day in
                    Text(HomeDate.text(day.date, "EEE")).homeText(11, HomeTheme.muted).padding(.horizontal, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.bottom, 8).accessibilityHidden(true)
            ForEach(Array(stride(from: 0, to: days.count, by: 7)), id: \.self) { first in
                HomeLine()
                HStack(alignment: .top, spacing: 0) { ForEach(days[first..<min(first + 7, days.count)]) { day in cell(day) } }
                    .frame(minHeight: 111, alignment: .top)
                    // The whole cell answers, as high as its row.
                    .background { HStack(spacing: 0) { ForEach(days[first..<min(first + 7, days.count)]) { day in ground(day) } } }
            }
        }
        .padding(.top, 18).padding(.trailing, 24).padding(.bottom, 20).padding(.leading, 22).homeCard(shadow: true)
        .accessibilityElement(children: .contain).accessibilityIdentifier("calendar-month")
    }

    private func ground(_ day: CalendarDay) -> some View {
        let isDraft = calendar.panel == .editor && calendar.draft?.isNew == true && calendar.draft?.date == day.date
        let offers = day.key >= calendar.now.key && !day.isUnreadable
        return CalendarMonthGround(offers: offers, isOpen: isDraft, help: offers ? "Ajouter ce jour-là" : "Voir ce jour") { calendar.add(on: day) }
            .calendarAnchor(isDraft)
    }
    private func cell(_ day: CalendarDay) -> some View {
        let isToday = day.key == calendar.now.key, past = day.key < calendar.now.key
        let outside = !Calendar.current.isDate(day.date, equalTo: month, toGranularity: .month)
        let items = CalendarLayout.monthItems(day)
        return VStack(alignment: .leading, spacing: 0) {
            CalendarMonthNumber(text: HomeDate.text(day.date, "d"), isToday: isToday, quiet: past || outside,
                                help: "Voir ce jour", label: HomeDate.text(day.date, "EEEE d MMMM")) { calendar.showDay(day.date) }
                .padding(.bottom, 2)
            ForEach(items.shown) { block in item(block) }
            if items.more > 0 {
                Button { calendar.showDay(day.date) } label: {
                    Text("+\(items.more) de plus").homeText(11.5, HomeTheme.muted).padding(.horizontal, 5).frame(height: 20).contentShape(Rectangle())
                }
                .buttonStyle(HomeRowButtonStyle(radius: 4))
                .accessibilityLabel("\(items.more) de plus le \(HomeDate.text(day.date, "d MMMM"))")
            }
        }
        .padding(.top, 6).padding(.horizontal, 4).padding(.bottom, 10).frame(maxWidth: .infinity, alignment: .topLeading).focusSection()
    }

    private func item(_ block: CalendarBlock) -> some View {
        let quiet = block.isTypical || block.isDone || block.isOver(calendar.now)
        let isOpen = calendar.panel == .detail(block.id) || (calendar.panel == .editor && calendar.draft?.editing?.id == block.id)
        return Button { calendar.open(block) } label: {
            HStack(spacing: 6) {
                if block.day >= calendar.now.key, !block.isTypical { CalendarDot(block: block) }
                Text((block.isDone ? "✓ " : "") + block.title).homeText(11.5, quiet ? HomeTheme.muted : HomeTheme.ink).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 5).frame(height: 20).contentShape(Rectangle()).calendarAnchor(isOpen)
        }
        .buttonStyle(HomeRowButtonStyle(radius: 4)).focused(focus, equals: block.id)
        .help("\(block.title)\n\(CalendarText.hours(block.start, block.end))").accessibilityLabel(CalendarText.spoken(block, now: calendar.now) + sides.spoken(block))
    }
}

/// The free part of a day of the month. With the keyboard and VoiceOver, its number and « + Ajouter » do the same.
private struct CalendarMonthGround: View {
    let offers, isOpen: Bool
    let help: String
    let action: () -> Void
    @State private var hovered = false
    var body: some View {
        RoundedRectangle(cornerRadius: 6, style: .continuous).fill(hovered || isOpen ? HomeTheme.well : .clear)
            .overlay(alignment: .topTrailing) { if hovered, offers { Text("+").homeText(14, HomeTheme.soft).padding(.top, 7).padding(.trailing, 9) } }
            .padding(.horizontal, 1).padding(.vertical, 3).frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
            .onHover { hovered = $0 }.onTapGesture(perform: action).help(help).accessibilityHidden(true)
    }
}

private struct CalendarMonthNumber: View {
    let text: String
    let isToday, quiet: Bool
    let help, label: String
    let action: () -> Void
    @State private var hovered = false
    var body: some View {
        Button(action: action) {
            Text(text).homeText(12, isToday ? .semibold : .regular, isToday ? HomeTheme.onInk : quiet ? HomeTheme.muted : HomeTheme.ink)
                .monospacedDigit().frame(width: 24, height: 24)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(isToday ? HomeTheme.ink : hovered ? HomeTheme.hover : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovered = $0 }.help(help).accessibilityLabel(label)
    }
}

// MARK: Under the days

/// « Pas encore prévu »: what is on today's plan and has no hour.
struct CalendarWaitingCard: View {
    @ObservedObject var calendar: CalendarModel
    let isNarrow: Bool
    let onPlan: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("Pas encore prévu").homeText(15, .semibold, HomeTheme.ink).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 12)
                Button("Ta journée →", action: onPlan).buttonStyle(HomeLinkButtonStyle()).accessibilityIdentifier("calendar-plan")
            }
            .padding(.bottom, 6)
            ForEach(calendar.waiting) { value in
                HomeLine()
                HStack(spacing: 12) {
                    Button { calendar.open(value) } label: {
                        HStack(spacing: 12) {
                            Text(value.title).homeText(13, HomeTheme.ink).lineLimit(isNarrow ? 1 : 2)
                            Spacer(minLength: 8)
                            if let note = value.note { Text(note).homeText(12, HomeTheme.soft).lineLimit(1) }
                        }
                        .frame(minHeight: 40).contentShape(Rectangle()).calendarAnchor(calendar.panel == .waiting(value.id))
                    }
                    .buttonStyle(HomeRowButtonStyle(radius: 6, spread: 6)).accessibilityHint("Voir les actions")
                    Button("Trouver un créneau") { Task { await calendar.find(value) } }.buttonStyle(HomeSecondaryButtonStyle())
                        .accessibilityLabel("Trouver un créneau pour \(value.title)").accessibilityIdentifier("calendar-find")
                }
            }
        }
        .padding(.top, 20).padding(.horizontal, 24).padding(.bottom, 12).homeCard(shadow: true)
        .accessibilityElement(children: .contain).accessibilityIdentifier("calendar-waiting")
    }
}

extension View {
    /// The ground of a popover: card, border, a deeper shadow.
    func calendarPopover() -> some View {
        background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(HomeTheme.card)
            .shadow(color: HomeTheme.cardShadow, radius: 4, y: 2).shadow(color: HomeTheme.shadow, radius: 18, y: 12))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(HomeTheme.border, lineWidth: 1))
    }
}
#endif
