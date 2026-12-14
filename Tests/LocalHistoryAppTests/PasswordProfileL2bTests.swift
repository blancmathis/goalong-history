#if os(macOS)
import BraiseCore
import Foundation
import LocalHistoryCore
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryQueryCLI

/// T-060 L2b: named passwords on red-screen ranges, held windows, sessions, rule keys and the command line.
/// Test controllers only: no keychain, no app data, no window.
@MainActor final class PasswordProfileL2bTests: XCTestCase {
    private var paris: Calendar {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "Europe/Paris")!; return calendar
    }
    /// Saturday 23:00 in Paris; the ranges run 21:00 → 06:00.
    private let now = ISO8601DateFormatter().date(from: "2026-11-21T22:00:00Z")!
    private let first = UUID(), second = UUID(), profileID = UUID()

    private func range(_ id: UUID, profile: UUID?) -> String {
        let key = profile.map { #", "passwordProfileID": "\#($0.uuidString)""# } ?? ""
        return #"{"id": "\#(id.uuidString)", "startMinute": 1260, "endMinute": 360, "weekdays": [1, 2, 3, 4, 5, 6, 7], "lock": "password"\#(key)}"#
    }

    private func braise(_ ranges: [String], profileAvailable: Bool = true) throws -> BraiseController {
        let root = URL(fileURLWithPath: "/private/tmp/goalong-l2b-" + UUID().uuidString)
        let dir = root.appendingPathComponent("Braise", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let json = """
        {"version": 1, "follows": true, "fullDayPaused": false, "skips": [], "holds": [], "disabled": [], "brightness": [],
         "intensities": [], "program": {"ranges": [\(ranges.joined(separator: ","))]}}
        """
        try Data(json.utf8).write(to: dir.appendingPathComponent("ranges.json"))
        let store = BraiseStore(directory: dir, legacySettings: dir.appendingPathComponent("missing"))
        let now = self.now, profileID = self.profileID
        let c = try BraiseController(store: store, gamma: BraiseTestGamma(), runsTimers: false, clock: { now }, calendar: paris,
                                     continuous: { 50_000 }, boot: { "boot-1" }, hasPassword: { true },
                                     verifyPassword: { $0 == "global-word" ? .ok : .wrong(remaining: 3) },
                                     profileAvailable: { $0 == profileID && profileAvailable },
                                     verifyProfilePassword: { typed, key in key == profileID && typed == "friend-word" ? .ok : .wrong(remaining: 3) })
        addTeardownBlock { @MainActor in c.shutdown() }
        c.evaluate()
        return c
    }

    // MARK: Red screen

    func testARangeWithAProfileStopsOnlyWithThatPassword() throws {
        let c = try braise([range(first, profile: profileID)])
        XCTAssertEqual(c.protectedWindow?.lock, .password)
        XCTAssertEqual(c.passwordKeys, [profileID])
        XCTAssertEqual(c.stopRange(first, password: "global-word"), .password(.wrong(remaining: 3)),
                       "the blocking password does not stop a range with its own password")
        XCTAssertEqual(c.stopRange(first, password: "friend-word"), .stopped)
        XCTAssertNil(c.protectedWindow)
    }

    func testAnUnknownOrUnreadableProfileHoldsTheRangeAsLocked() throws {
        let c = try braise([range(first, profile: profileID)], profileAvailable: false)
        XCTAssertEqual(c.protectedWindow?.lock, .locked)
        XCTAssertEqual(c.stopRange(first, password: "friend-word"), .locked(until: try XCTUnwrap(c.protectedWindow?.end)))
    }

    func testNoProfileKeepsTheGlobalPassword() throws {
        let c = try braise([range(first, profile: nil)])
        XCTAssertEqual(c.passwordKeys, [nil])
        XCTAssertEqual(c.stopRange(first, password: "global-word"), .stopped)
    }

    func testOneFieldNeverStopsWindowsOfTwoPasswords() throws {
        let c = try braise([range(first, profile: nil), range(second, profile: profileID)])
        XCTAssertEqual(c.passwordKeys, [nil, profileID])
        XCTAssertEqual(c.stopActiveRanges(password: "friend-word"), .password(.refused(reason: BraiseController.severalPasswordsText)))
        XCTAssertEqual(c.windows.count, 2, "nothing stopped")
        XCTAssertEqual(c.stopRange(second, password: "friend-word"), .stopped, "one by one still works")
    }

    func testChangingThePasswordOfAProtectedRangeIsAWeakening() throws {
        let c = try braise([range(first, profile: profileID)])
        var next = c.ranges
        next.program.ranges[0].passwordProfileID = nil
        XCTAssertNotNil(RedScreenRules.weakening(from: c.ranges, to: next, passwords: { _ in true }))
        XCTAssertEqual(RedScreenRules.weakeningStop(from: c.ranges, to: next, passwords: { _ in true }), .password,
                       "outside its window, the change asks the stop of the range")
        XCTAssertEqual(c.weakeningKeys(for: next), [profileID], "the stop asks the password the range had")
        XCTAssertThrowsError(try c.saveRanges([.init(range: next.program.ranges[0], intensity: 1)], asking: false))
    }

    func testAHeldWindowKeepsItsProfileAndRefusesAMissingOne() throws {
        let c = try braise([])
        let end = now.addingTimeInterval(3_600)
        let id = try c.holdNow(intensity: 1, until: end, lock: .password, passwordProfileID: profileID)
        XCTAssertEqual(c.ranges.holds[id]?.passwordProfileID, profileID)
        XCTAssertEqual(c.passwordKeys, [profileID])
        let free = try c.holdNow(intensity: 1, until: end, lock: .typing, passwordProfileID: profileID)
        XCTAssertNil(c.ranges.holds[free]?.passwordProfileID, "a key counts only with « Mot de passe »")
        XCTAssertNotNil(c.holdRefusal(intensity: 1, until: end, lock: .password, passwordProfileID: UUID()))
    }

    // MARK: Sessions

    func testASessionTakesAProfileAndRefusesAMissingOne() throws {
        let list = BlockList(name: "Sites")
        var doc = BlockingDocument(lists: [list])
        doc.passwordLock = BlockPasswordLock.make("global-word", at: now)
        doc.passwordProfiles = [BlockPasswordProfile(id: profileID, name: "Ami", lock: BlockPasswordLock.make("friend-word", at: now))]
        let clock = now
        let c = BlockingController(document: doc, clock: { clock })
        c.refresh(enforceLast: false)
        let end = now.addingTimeInterval(3_600)
        let id = try XCTUnwrap(c.startSession(listIDs: [list.id], until: end, lock: .password, passwordProfileID: profileID))
        XCTAssertEqual(c.passwordProfileID(forBlock: id), profileID)
        XCTAssertNil(c.startSession(listIDs: [list.id], until: end, lock: .password, passwordProfileID: UUID()))
        XCTAssertEqual(c.error, "Ce mot de passe n’existe plus ou n’est pas défini.")
        let typed = try XCTUnwrap(c.schedule(listIDs: [list.id], start: now.addingTimeInterval(600), end: end, lock: .typing,
                                             passwordProfileID: profileID))
        XCTAssertNil(c.passwordProfileID(forBlock: typed))
        let global = try XCTUnwrap(c.startSession(listIDs: [list.id], until: end, lock: .password))
        XCTAssertNil(c.passwordProfileID(forBlock: global), "no profile = the global password, as before")
    }

    // MARK: Rules

    func testRulesAreKeyedAndAppliedByTheirPassword() {
        var protected = BlockProgramRange(weekdays: [1], startMinute: 60, endMinute: 120, lock: .password)
        protected.passwordProfileID = profileID
        var typing = protected
        typing.lock = .typing
        XCTAssertEqual(BlockRule.Key(protected).passwordProfileID, profileID)
        XCTAssertNil(BlockRule.Key(typing).passwordProfileID, "a key counts only with « Mot de passe »")
        XCTAssertNotEqual(BlockRule.Key(protected).text, BlockRule.Key(BlockProgramRange(weekdays: [1], startMinute: 60, endMinute: 120, lock: .password)).text)
        var input = BlockRules.Input(now: now)
        input.hasPassword = true
        XCTAssertEqual(BlockRules.applied(BlockRule.Key(protected), input), .locked, "a missing profile holds as « Verrouillé »")
        input.availableProfiles = [profileID]
        XCTAssertEqual(BlockRules.applied(BlockRule.Key(protected), input), .password)
    }

    // MARK: Command line

    func testTheCommandLineTakesAProfileIdentifierButNeverAPassword() throws {
        let id = UUID().uuidString, profile = UUID().uuidString
        for args in [["schedule", "add", "1,7", "21:00", "07:00", "--lock", "password", "--password-profile", profile],
                     ["schedule", "add", "1,7", "21:00", "07:00", "--lock", "password", "--password-profile", "global"],
                     ["schedule", "set", id, "--password-profile", profile],
                     ["schedule", "set", id, "--lock", "password", "--password-profile", "global"]] {
            let request = try GoalongFocusCLI.parse(command: "braise", arguments: args)
            XCTAssertEqual(try request.validated(), request, "\(args)")
        }
        for args in [["schedule", "add", "1,7", "21:00", "07:00", "--password-profile", profile],
                     ["schedule", "add", "1,7", "21:00", "07:00", "--lock", "typing", "--password-profile", profile],
                     ["schedule", "add", "1,7", "21:00", "07:00", "--lock", "password", "--password-profile", "friend-word"],
                     ["schedule", "set", id, "--lock", "free", "--password-profile", profile],
                     ["schedule", "set", id, "--password-profile", profile, "--password-profile", "global"],
                     ["schedule", "set", id, "--password", "friend-word"]] {
            XCTAssertThrowsError(try GoalongBraiseCLI.parse(args), "\(args)")
        }
        XCTAssertTrue(GoalongCLIContract.definition(named: "braise")?.syntax.contains("--password-profile UUID|global") == true)
    }
}
#endif
