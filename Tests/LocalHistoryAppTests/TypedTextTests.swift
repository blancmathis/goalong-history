#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import LocalHistoryApp

/// R10a: what is typed is never lost by Escape, a click elsewhere or another page. Real keys, one test for each family: sheet,
/// field deep in a sheet, pop-up, page (and the questions of the day, in `CheckinAnswerTests`; the calendar, in `CalendarPlanWriteTests`).
@MainActor final class TypedTextTests: XCTestCase {
    private func folder() -> URL {
        let url = URL(fileURLWithPath: "/private/tmp/goalong-typed-" + UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }
    private func texts(_ window: NSWindow) -> [String] {
        func walk(_ view: NSView) -> [String] { ((view as? NSTextField).map { [$0.stringValue] } ?? []) + view.subviews.flatMap(walk) }
        return window.contentView.map(walk) ?? []
    }
    /// A page with its sheet open, in a window that never shows.
    private func open(_ make: @escaping (@escaping () -> Void) -> AnyView) throws -> (page: NSWindow, sheet: NSWindow) {
        struct Page: View {
            let make: (@escaping () -> Void) -> AnyView
            @State var shown = true
            var body: some View { Color.clear.frame(width: 700, height: 600).sheet(isPresented: $shown) { make { shown = false }.goalongControls() } }
        }
        let window = RealClick.window(Page(make: make), width: 700, height: 600)
        addTeardownBlock { @MainActor in
            if let sheet = window.attachedSheet {
                if let question = sheet.attachedSheet { sheet.endSheet(question); question.orderOut(nil) }
                window.endSheet(sheet); sheet.orderOut(nil)
            }
            window.orderOut(nil)
        }
        XCTAssertTrue(RealClick.wait { window.attachedSheet != nil })
        RealClick.pump(0.4)
        return (window, try XCTUnwrap(window.attachedSheet))
    }
    /// Through the application, where the sheet listens.
    private func escape(_ window: NSWindow) throws {
        NSApp.sendEvent(try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                       windowNumber: window.windowNumber, context: nil, characters: "\u{1b}",
                                                       charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)))
        RealClick.pump(0.1)
    }

    func testASheetAsksOnlyWhenSomethingIsTyped() throws {
        let journal = FoodJournal(folder: folder())
        let (page, sheet) = try open { close in AnyView(FoodTargetsSheet(journal: journal, onClose: close)) }
        XCTAssertTrue(RealClick.wait { RealClick.hasField(sheet) }, "the first field has the keyboard")
        RealClick.type("2000", in: sheet); try escape(sheet)
        XCTAssertTrue(RealClick.wait { sheet.attachedSheet != nil }, "« Abandonner les modifications ? »"); XCTAssertTrue(page.attachedSheet === sheet)
        let (other, clean) = try open { close in AnyView(FoodTargetsSheet(journal: journal, onClose: close)) }
        try escape(clean)
        XCTAssertTrue(RealClick.wait { other.attachedSheet == nil }, "nothing typed: closed at once")
    }

    func testAFieldDeepInASheetMakesItAsk() throws {
        struct Deep: View {
            @State var site = ""
            var body: some View { TextField("Site", text: $site).goalongUnsaved(!site.isEmpty).frame(width: 200) }
        }
        let (_, sheet) = try open { close in AnyView(SettingsSheetFrame(title: "Exclusions", onClose: close) { Deep(); Text("Le reste") }) }
        XCTAssertTrue(RealClick.wait { RealClick.hasField(sheet) })
        RealClick.type("a.fr", in: sheet); try escape(sheet)
        XCTAssertTrue(RealClick.wait { sheet.attachedSheet != nil })
    }

    func testAPopUpGivesBackWhatWasTyped() throws {
        struct Page: View {
            let list: BlockList
            @State var open = false
            var body: some View {
                Button("Ouvrir") { open.toggle() }.accessibilityIdentifier("open").popover(isPresented: $open) {
                    BlockingWindowTitleEditor(list: list, app: list.apps[0], save: { _ in nil }) { open = false }
                }.frame(width: 500, height: 400)
            }
        }
        let list = BlockList(name: "L", apps: [BlockAppRule(bundleIdentifier: "com.example.typed", name: "App")])
        let window = RealClick.window(Page(list: list), width: 500, height: 400)
        defer { window.childWindows?.forEach { $0.orderOut(nil) }; window.orderOut(nil) }
        func popUp() -> NSWindow? { window.childWindows?.first { !self.texts($0).isEmpty } }
        RealClick.press("open", in: window)
        XCTAssertTrue(RealClick.wait { popUp() != nil })
        let first = try XCTUnwrap(popUp())
        RealClick.press("blocking-window-title-pattern", in: first)
        XCTAssertTrue(RealClick.wait { RealClick.hasField(first) })
        RealClick.type("Devoirs", in: first); RealClick.escape(in: first)
        if !RealClick.wait({ popUp() == nil }) { RealClick.press("open", in: window) }
        XCTAssertTrue(RealClick.wait { popUp() == nil }, "closed")
        RealClick.press("open", in: window)
        XCTAssertTrue(RealClick.wait { popUp().map { self.texts($0).contains("Devoirs") } ?? false }, "the condition begun is there")
    }

    func testAPageGivesBackWhatWasTyped() {
        let journal = FoodJournal(folder: folder()), drafts = TypedDrafts()
        func page() -> NSWindow { RealClick.window(FoodPageContent(journal: journal, drafts: drafts), width: 900) }
        let first = page()
        RealClick.press("food-text", in: first)
        XCTAssertTrue(RealClick.wait { RealClick.hasField(first) })
        RealClick.type("deux oeufs", in: first); RealClick.pump(0.2); first.orderOut(nil); first.contentView = nil
        let second = page()
        XCTAssertTrue(RealClick.wait { self.texts(second).contains("deux oeufs") })
        RealClick.press("food-add", in: second); second.orderOut(nil); second.contentView = nil
        let third = page(); defer { third.orderOut(nil) }
        XCTAssertFalse(texts(third).contains("deux oeufs"), "written: nothing is left to give back")
    }

    func testATextBegunNeverCoversSomethingNewer() {
        let model = NSObject(), drafts = TypedDrafts.of(model)
        XCTAssertTrue(TypedDrafts.of(model) === drafts)
        drafts.keep("Lire 20 min", from: "Lire", as: "name")
        XCTAssertEqual(drafts.value("name", from: "Lire"), "Lire 20 min"); XCTAssertNil(drafts.value("name", from: "Courir"))
        drafts.keep("Lire", from: "Lire", as: "name"); XCTAssertNil(drafts.value("name", from: "Lire"))
    }
}

/// A new sheet with a field must ask before it closes. Reads the sources: every `.sheet`, what it shows, and the fields inside.
final class SheetFieldGuardTests: XCTestCase {
    /// Sheets with a field that do not ask, and why.
    private static let allowed: [String: String] = [
        "BlockingPasswordSheet": "a password: never closed by a click outside, nothing to keep",
        "BlockingPasswordPrompt": "a password",
        "RedScreenPasswordSheet": "a password",
        "BlocageStopSheet": "a password",
        "BlockingTypingChallengeSheet": "a sentence to copy: nothing to keep",
        "ScheduleTimeField": "only its text function is called, beside the sentence to copy",
        "GoalongWebsiteSharingSheet": "a search only",
        "QuickNotesSheet": "the note begun is kept (`keepsTyping`)",
        "GoalongWorkClarifySheet": "the definition begun is kept (`JevWorkContextControls.unsaved`)",
        "GoalongWorkReviewSheet": "its field is in an alert, with its own « Annuler »",
        "GoalongHealthImportSheet": "the address is saved as it is typed",
        "BlocageLiveSheet": "the field of « Écran » is not in the part it shows",
    ]
    private static let asks = "goalongDismissOnOutsideClick(isDirty", closes = "goalongDismissOnOutsideClick("

    func testEverySheetWithAFieldAsksBeforeItCloses() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let found = try Self.silentSheets(in: root.appendingPathComponent("Sources/LocalHistoryApp"))
        XCTAssertGreaterThan(found.sheets, 80, "the reading of the sources is broken")
        for (name, places) in found.silent.sorted(by: { $0.key < $1.key }) where Self.allowed[name] == nil {
            XCTFail("\(name) has a field and closes without asking: add `goalongDismissOnOutsideClick(isDirty:)` (\(places.sorted().joined(separator: ", ")))")
        }
        for name in Self.allowed.keys where found.silent[name] == nil { XCTFail("\(name) is no longer an exception: take it off the list") }
    }

    private struct Source { let bytes: [UInt8]; init(_ text: String) { bytes = Array(text.utf8) }
        func text(_ from: Int, _ to: Int) -> String { String(decoding: bytes[from..<to], as: UTF8.self) }
        /// The place after the bracket that closes the one at `start`.
        func end(_ start: Int) -> Int {
            let open = bytes[start], close: UInt8 = open == 40 ? 41 : 125
            var depth = 0
            return bytes.withUnsafeBufferPointer { all in
                var index = start
                while index < all.count {
                    if all[index] == open { depth += 1 } else if all[index] == close { depth -= 1; if depth == 0 { return index + 1 } }
                    index += 1
                }
                return all.count
            }
        }
        /// The place of the next `{`.
        func brace(after index: Int) -> Int? { bytes[index...].firstIndex(of: 123) }
        /// A closure right after `index`.
        func closure(at index: Int) -> Int? {
            var place = index
            while place < bytes.count, bytes[place] == 32 || bytes[place] == 10 { place += 1 }
            return place < bytes.count && bytes[place] == 123 ? place : nil
        }
    }
    /// The groups of each match, with the place of the match in UTF-8 bytes.
    private static func matches(_ pattern: String, _ text: String) throws -> [(at: Int, end: Int, groups: [String])] {
        let plain = text as NSString, expression = try NSRegularExpression(pattern: pattern)
        var seen = 0, bytes = 0
        func place(_ index: Int) -> Int {
            if index > seen { bytes += plain.substring(with: NSRange(location: seen, length: index - seen)).utf8.count; seen = index }
            return bytes
        }
        return expression.matches(in: text, range: NSRange(location: 0, length: plain.length)).map { match in
            let at = place(match.range.location), end = at + plain.substring(with: match.range).utf8.count
            return (at, end, (1..<match.numberOfRanges).map { match.range(at: $0).location == NSNotFound ? "" : plain.substring(with: match.range(at: $0)) })
        }
    }
    private static func names(_ text: String) throws -> Set<String> { Set(try matches("\\b([A-Z]\\w+)\\s*[({]", text).map { $0.groups[0] }) }

    private static func silentSheets(in folder: URL) throws -> (sheets: Int, silent: [String: [String]]) {
        var types: [String: String] = [:], frames = Set<String>(), sheets: [(file: String, text: String)] = []
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" } ?? []
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n")
                .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.joined(separator: "\n")
            let source = Source(text)
            // What the file names itself: a sheet often shows `editor(value)`.
            var parts: [String: Int] = [:]
            let shown = try matches("\\.(sheet|popover)\\(", text)
            if shown.contains(where: { $0.groups[0] == "sheet" }) {
                for part in try matches("(?:func (\\w+)\\b[^{]*|var (\\w+): some View )\\{", text) {
                    let name = part.groups[0] + part.groups[1]
                    if parts[name] == nil { parts[name] = part.end - 1 }
                }
            }
            // The sheets and pop-ups of a view are not part of it.
            var rest = "", last = 0
            for part in shown {
                let after = source.end(part.end - 1), closure = source.closure(at: after), end = closure.map(source.end) ?? after
                if part.groups[0] == "sheet", let closure {
                    var content = source.text(closure, end), added = Set<String>()
                    for _ in 0..<2 {
                        for name in Set(try matches("\\b([a-z]\\w+)\\b", content).map { $0.groups[0] }) {
                            guard let place = parts[name], added.insert(name).inserted else { continue }
                            content += "\n" + source.text(place, source.end(place))
                        }
                    }
                    sheets.append((file.lastPathComponent, content))
                }
                if part.at >= last { rest += source.text(last, part.at); last = end }
            }
            rest += source.text(last, source.bytes.count)
            let kept = Source(rest)
            for type in try matches("\\b(?:struct|class|enum|extension) ([A-Z]\\w*)(<[^>{]*View[^>{]*>)?", rest) {
                guard let brace = kept.brace(after: type.at) else { continue }
                let body = kept.text(type.at, kept.end(brace))
                types[type.groups[0], default: ""] += "\n" + body
                if !type.groups[1].isEmpty, body.contains(closes) { frames.insert(type.groups[0]) }
            }
        }
        var uses: [String: Set<String>] = [:], fields = Set<String>()
        for (name, text) in types {
            uses[name] = try names(text).filter { $0 != name && types[$0] != nil }
            if try !matches("\\b(TextField|SecureField|TextEditor|NSTextField|NSSecureTextField|NSTextView)\\(", text).isEmpty { fields.insert(name) }
        }
        let direct = fields
        var grows = true
        while grows {
            grows = false
            for (name, used) in uses where !fields.contains(name) && !used.isDisjoint(with: fields) { fields.insert(name); grows = true }
        }
        func asked(_ name: String, _ seen: inout Set<String>) -> Bool {
            guard seen.insert(name).inserted, let text = types[name], let used = uses[name] else { return true }
            if text.contains(asks) || !used.isDisjoint(with: frames) { return true }
            if text.contains(closes) || direct.contains(name) { return false }
            for other in used where fields.contains(other) { if !asked(other, &seen) { return false } }
            return true
        }
        var silent: [String: [String]] = [:]
        for sheet in sheets where !sheet.text.contains(asks) {
            for name in try names(sheet.text) where fields.contains(name) {
                var seen = Set<String>()
                if !asked(name, &seen) { silent[name, default: []].append(sheet.file) }
            }
        }
        return (sheets.count, silent)
    }
}
#endif
