#if os(macOS)
import Foundation
import XCTest
@testable import LocalHistoryApp
@testable import LocalHistoryQueryCLI

/// T-060 L2a: named passwords. Each one has its own credential, tries and wait; a rule stops only with its own
/// password; an unknown or unreadable one holds as « Verrouillé »; no profile = the behaviour before L2.
/// In-memory controllers only: no keychain, no app data.
@MainActor final class PasswordProfileTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let profileID = UUID()
    private let sessionID = UUID()

    private func document(globalPassword: Bool = true, profile: Bool = true, session: Bool = false) -> BlockingDocument {
        let list = BlockList(name: "Sites")
        var doc = BlockingDocument(lists: [list])
        if globalPassword { doc.passwordLock = BlockPasswordLock.make("global-word", at: now) }
        if profile { doc.passwordProfiles = [BlockPasswordProfile(id: profileID, name: "Ami", lock: BlockPasswordLock.make("friend-word", at: now))] }
        if session {
            var block = BlockSession(id: sessionID, listIDs: [list.id], start: now.addingTimeInterval(-60), end: now.addingTimeInterval(3_600), lock: .password)
            block.passwordProfileID = profileID
            doc.sessions = [block]
        }
        return doc
    }

    private func controller(_ doc: BlockingDocument) -> BlockingController {
        let clock = now
        let c = BlockingController(document: doc, clock: { clock })
        c.refresh(enforceLast: false)
        return c
    }

    // MARK: Model

    func testOldDocumentsDecodeWithoutProfilesAndAnUnreadableCredentialIsKeptAsMissing() throws {
        let old = try JSONEncoder().encode(BlockingDocument(lists: [BlockList(name: "A")]))
        XCTAssertNil(try JSONDecoder().decode(BlockingDocument.self, from: old).passwordProfiles)
        let id = UUID()
        let raw = #"{"id":"\#(id.uuidString)","name":"Ami","lock":{"broken":true}}"#
        let profile = try JSONDecoder().decode(BlockPasswordProfile.self, from: Data(raw.utf8))
        XCTAssertEqual(profile.id, id)
        XCTAssertNil(profile.lock, "an unreadable credential decodes as missing, never as a free rule")
        var range = BlockProgramRange(weekdays: [1], startMinute: 60, endMinute: 120, lock: .password)
        range.passwordProfileID = id
        let back = try JSONDecoder().decode(BlockProgramRange.self, from: JSONEncoder().encode(range))
        XCTAssertEqual(back.passwordProfileID, id)
    }

    func testValidateBoundsCountIdsAndNames() {
        var doc = document(globalPassword: false, profile: false)
        doc.passwordProfiles = (0..<16).map { BlockPasswordProfile(name: "P\($0)", lock: nil) }
        XCTAssertTrue(BlockingRules.validate(doc))
        doc.passwordProfiles?.append(BlockPasswordProfile(name: "P16", lock: nil))
        XCTAssertFalse(BlockingRules.validate(doc), "sixteen profiles at most")
        let id = UUID()
        doc.passwordProfiles = [BlockPasswordProfile(id: id, name: "A", lock: nil), BlockPasswordProfile(id: id, name: "B", lock: nil)]
        XCTAssertFalse(BlockingRules.validate(doc), "unique ids")
        doc.passwordProfiles = [BlockPasswordProfile(name: String(repeating: "x", count: 41), lock: nil)]
        XCTAssertFalse(BlockingRules.validate(doc), "names of 1…40 characters")
        XCTAssertNil(BlockPasswordProfile.normalizedName("a\u{7}b"))
        XCTAssertEqual(BlockPasswordProfile.normalizedName("  Ami  "), "Ami")
    }

    // MARK: Per-profile check

    func testEachPasswordStopsOnlyItsOwnRulesAndCountsItsOwnTries() {
        let c = controller(document())
        XCTAssertEqual(c.verifyProfilePassword("friend-word", profile: profileID), .ok)
        XCTAssertEqual(c.verifyProfilePassword("global-word", profile: profileID), .wrong(remaining: 4),
                       "the blocking password does not stop a rule with its own password")
        XCTAssertEqual(c.verifyProfilePassword("friend-word", profile: nil), .wrong(remaining: 4))
        for _ in 0..<4 { _ = c.verifyProfilePassword("nope", profile: profileID) }
        guard case .wait = c.verifyProfilePassword("friend-word", profile: profileID) else { return XCTFail("the profile waits") }
        XCTAssertEqual(c.verifyProfilePassword("global-word", profile: nil), .ok, "the other password keeps its own tries")
    }

    func testAnUnknownOrUnreadableProfileHoldsAsLockedAndIsRefusedOnSave() {
        var doc = document(globalPassword: true, profile: true)
        doc.passwordProfiles?[0].lock = nil
        let c = controller(doc)
        XCTAssertFalse(c.passwordAvailable(profileID))
        XCTAssertTrue(c.passwordAvailable(nil))
        guard case .refused = c.verifyProfilePassword("friend-word", profile: profileID) else { return XCTFail("unreadable = no try") }
        var list = c.lists[0]
        var range = BlockProgramRange(weekdays: Set(1...7), startMinute: 0, endMinute: 1_440, lock: .password)
        range.passwordProfileID = UUID()
        list.program.ranges = [range]
        XCTAssertNotNil(c.save(list), "a range may not name a password that does not exist")
        range.passwordProfileID = profileID
        list.program.ranges = [range]
        XCTAssertNotNil(c.save(list), "nor an unreadable one")
    }

    func testNoProfileKeepsTheGlobalPasswordBehaviour() {
        let c = controller(document(globalPassword: true, profile: false))
        XCTAssertTrue(c.passwordProfiles.isEmpty)
        var list = c.lists[0]
        list.program.ranges = [BlockProgramRange(weekdays: [1], startMinute: 60, endMinute: 120, lock: .password)]
        XCTAssertNil(c.save(list))
        XCTAssertNil(c.lists[0].program.ranges[0].passwordProfileID)
    }

    // MARK: Profiles' management

    func testCreateRenameChangeAndDeleteAProfile() {
        let c = controller(document(globalPassword: false, profile: false))
        let id = c.createPasswordProfile(name: "Coloc", password: "coloc-word")
        XCTAssertNotNil(id)
        XCTAssertNil(c.createPasswordProfile(name: "coloc", password: "other-word"), "names are unique, any case")
        XCTAssertNil(c.createPasswordProfile(name: "   ", password: "other-word"))
        guard let id else { return }
        XCTAssertEqual(c.passwordProfiles.map(\.name), ["Coloc"])
        XCTAssertNil(c.renamePasswordProfile(id, to: "Colocataire"))
        XCTAssertEqual(c.passwordProfileName(id), "Colocataire")
        XCTAssertEqual(c.changePasswordProfile(id, old: "coloc-word", new: "second-word"), .ok)
        var list = c.lists[0]
        var range = BlockProgramRange(weekdays: [1], startMinute: 60, endMinute: 120, lock: .password)
        range.passwordProfileID = id
        list.program.ranges = [range]
        XCTAssertNil(c.save(list), "a range may name a defined profile without any global password")
        guard case .refused = c.changePasswordProfile(id, old: "second-word", new: "third-word") else { return XCTFail("in use: no change") }
        guard case .refused = c.deletePasswordProfile(id, password: "second-word") else { return XCTFail("named by a range: kept") }
        XCTAssertTrue(c.passwordProfiles.first?.inUse == true)
    }

    /// T-060 revue F1: a red-screen range or held window that names the profile keeps it (no delete, no change).
    func testARedScreenRangeOrHoldKeepsItsProfile() throws {
        let saved = BlockingController.redScreenProfileUses
        defer { BlockingController.redScreenProfileUses = saved }
        var red = RedScreenProgram()
        var range = BlockProgramRange(weekdays: [1], startMinute: 60, endMinute: 120, lock: .password)
        range.passwordProfileID = profileID
        red.program.ranges = [range]
        BlockingController.redScreenProfileUses = { RedScreenProfileUses(red, key: $0, now: $1) }
        let c = controller(document())
        guard case .refused = c.deletePasswordProfile(profileID, password: "friend-word") else { return XCTFail("named by a Braise range: kept") }
        guard case .refused = c.changePasswordProfile(profileID, old: "friend-word", new: "new-word") else { return XCTFail("in use: no change") }
        let row = try XCTUnwrap((c.passwordProfilesPayload()["profiles"] as? [[String: Any]])?.first)
        XCTAssertEqual(row["braiseRanges"] as? Int, 1)
        XCTAssertEqual(row["braiseHolds"] as? Int, 0)

        red.program.ranges = []
        red.holds = [UUID(): .init(end: now.addingTimeInterval(600), lock: .password, intensity: 1, passwordProfileID: profileID)]
        guard case .refused = c.deletePasswordProfile(profileID, password: "friend-word") else { return XCTFail("held window: kept") }
        XCTAssertEqual((c.passwordProfilesPayload()["profiles"] as? [[String: Any]])?.first?["braiseHolds"] as? Int, 1)

        red.holds = [UUID(): .init(end: now.addingTimeInterval(-1), lock: .password, intensity: 1, passwordProfileID: profileID)]
        XCTAssertEqual(c.deletePasswordProfile(profileID, password: "friend-word"), .ok, "an ended hold no longer names it")
    }

    // MARK: Weakening

    func testChangingTheProfileOfAPasswordRangeIsAWeakening() {
        let first = UUID(), second = UUID()
        var a = BlockProgramRange(weekdays: [1], startMinute: 60, endMinute: 120, lock: .password)
        a.passwordProfileID = first
        var b = a
        b.passwordProfileID = second
        let rangeLock: (BlockProgramRange) -> BlockLock = { $0.effectiveLock }
        XCTAssertNotNil(BlockingController.programWeakening(BlockProgram(ranges: [a]), BlockProgram(ranges: [b]), rangeLock: rangeLock),
                        "a locked program keeps each range's password")
        XCTAssertNil(BlockingController.programWeakening(BlockProgram(ranges: [a]), BlockProgram(ranges: [a]), rangeLock: rangeLock))
        var current = BlockList(name: "L"); current.program.ranges = [a]
        var next = current; next.program.ranges = [b]
        XCTAssertEqual(BlockingController.protectedWeakening(current, next, rangeLock: rangeLock), .password)
    }

    // MARK: Quit

    func testQuitNeedsThePasswordOfEachPasswordBlock() {
        let c = controller(document(session: true))
        XCTAssertEqual(c.quitPasswordKeys, [profileID])
        XCTAssertEqual(c.authorizeQuit(password: "global-word", profile: nil), .ok)
        XCTAssertFalse(c.consumeQuitAuthorization(), "the blocking password does not quit over a profile's block")
        XCTAssertEqual(c.authorizeQuit(password: "friend-word", profile: profileID), .ok)
        XCTAssertTrue(c.quitPasswordKeysMissing.isEmpty)
        XCTAssertTrue(c.consumeQuitAuthorization())
    }

    func testABlockStopsOnlyWithItsOwnPassword() {
        let c = controller(document(session: true))
        let id = sessionID
        XCTAssertEqual(c.passwordProfileID(forBlock: id), profileID)
        XCTAssertEqual(c.unlockWithPassword("global-word", blockID: id), .wrong(remaining: 4))
        XCTAssertEqual(c.unlockWithPassword("friend-word", blockID: id), .ok)
    }

    // MARK: Floor

    func testTheFloorCopyBringsBackALostOrChangedProfileAndKeepsItsTries() throws {
        var doc = document(globalPassword: false, profile: true)
        doc.passwordProfiles?[0].lock?.failedAttempts = 3
        let floor = try XCTUnwrap(BlockingFloor.of(doc, now: now))
        XCTAssertEqual(floor.passwordProfiles?.map(\.id), [profileID])
        var lost = doc; lost.passwordProfiles = nil
        let back = BlockingFloor.restore(lost, floor: floor, now: now)
        XCTAssertEqual(back.document.passwordProfiles?.first?.lock?.hash, doc.passwordProfiles?.first?.lock?.hash)
        var reset = doc; reset.passwordProfiles?[0].lock?.failedAttempts = 0
        XCTAssertEqual(BlockingFloor.restore(reset, floor: floor, now: now).document.passwordProfiles?.first?.lock?.failedAttempts, 3,
                       "no more tries by editing the file")
        var replaced = doc; replaced.passwordProfiles?[0].lock = BlockPasswordLock.make("other-word", at: now)
        XCTAssertEqual(BlockingFloor.restore(replaced, floor: floor, now: now).document.passwordProfiles?.first?.lock?.hash,
                       doc.passwordProfiles?.first?.lock?.hash)
        XCTAssertEqual(BlockingFloor.restore(doc, floor: floor, now: now).restored, 0)
    }

    // MARK: CLI

    func testPasswordsPayloadNeverCarriesASecret() throws {
        let c = controller(document(session: true))
        let data = try JSONSerialization.data(withJSONObject: c.passwordProfilesPayload(), options: [.sortedKeys])
        let text = String(decoding: data, as: UTF8.self)
        for word in ["hash", "salt", "iterations", "failedAttempts", "retryAfter", "friend-word", "global-word"] {
            XCTAssertFalse(text.contains(word), word)
        }
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let rows = try XCTUnwrap(object["profiles"] as? [[String: Any]])
        XCTAssertEqual(rows.first?["name"] as? String, "Ami")
        XCTAssertEqual(rows.first?["sessions"] as? Int, 1)
        XCTAssertEqual((object["global"] as? [String: Any])?["defined"] as? Bool, true)
    }

    func testCLIParsesPasswordsAndARangeProfileButNeverAPassword() throws {
        XCTAssertNoThrow(try GoalongFocusCLI.parse(command: "passwords", arguments: []))
        XCTAssertThrowsError(try GoalongFocusCLI.parse(command: "passwords", arguments: ["--password", "x"]))
        func put(_ extra: String) throws {
            let body = #"{"list":{"id":"\#(UUID().uuidString)","name":"L","mode":"block","program":{"ranges":[{"id":"\#(UUID().uuidString)","weekdays":[1],"startMinute":60,"endMinute":120,"lock":"password"\#(extra)}]}}}"#
            let request = try GoalongFocusCLI.parse(command: "block-list", arguments: ["put", "--if-match", "new", "--file", "-"],
                                                    readFile: { _ in Data(body.utf8) })
            _ = try request.validated()
        }
        XCTAssertNoThrow(try put(#","passwordProfileID":"\#(profileID.uuidString)""#))
        XCTAssertThrowsError(try put(#","passwordProfileID":"not-an-id""#))
        XCTAssertThrowsError(try put(#","password":"secret""#), "a range never carries a password")
    }
}
#endif
