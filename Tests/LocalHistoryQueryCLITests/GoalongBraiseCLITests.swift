#if os(macOS)
import XCTest
@testable import LocalHistoryQueryCLI

final class GoalongBraiseCLITests: XCTestCase {
    func testAllCommandsValidateAgainAtAppBoundary() throws {
        let id = UUID().uuidString
        let examples = [
            ["enable"], ["disable"], ["quit"], ["status"], ["probe"], ["show"], ["on"], ["off"], ["auto"], ["pause"], ["resume"],
            ["intensity", "0"], ["intensity", "100"], ["brightness", "20"], ["brightness", "100"],
            ["schedule", "list"], ["schedule", "add", "2,3,4,5,6", "22:00", "08:00"],
            ["schedule", "remove", id], ["schedule", "enable", id], ["schedule", "disable", id], ["login", "on"], ["login", "off"],
            // T-060 L5.
            ["schedule", "add", "1,7", "21:00", "07:00", "--intensity", "70", "--brightness", "30", "--lock", "typing"],
            ["schedule", "set", id, "--intensity", "40"], ["schedule", "set", id, "--brightness", "off", "--lock", "password"],
            ["schedule", "set", id, "--start", "20:00", "--end", "06:30"], ["evaluate"], ["evaluate", "--at", "23:15"]
        ]
        for args in examples {
            let request = try GoalongFocusCLI.parse(command: "braise", arguments: args)
            XCTAssertEqual(try request.validated(), request, "\(args)")
        }
        XCTAssertEqual(GoalongCLIContract.definition(named: "braise")?.effect, .writesExplicitBraiseState)
    }
    func testMalformedNumbersTimesDaysIDsAndForgedOptionsAreRefused() {
        for args in [[], ["on", "extra"], ["intensity", "nan"], ["intensity", "101"], ["brightness", "19"],
                     ["schedule", "add", "2,,3", "22:00", "08:00"], ["schedule", "add", "8", "22:00", "08:00"],
                     ["schedule", "add", "2", "22::00", "08:00"], ["schedule", "add", "2", "22:00", "22:00"],
                     ["schedule", "remove", "bad"], ["login", "yes"], ["--shell", "anything"],
                     ["schedule", "add", "2", "22:00", "08:00", "--intensity", "101"],
                     ["schedule", "add", "2", "22:00", "08:00", "--brightness", "off"],
                     ["schedule", "add", "2", "22:00", "08:00", "--lock", "locked"],
                     ["schedule", "add", "2", "22:00", "08:00", "--start", "10:00"],
                     ["schedule", "add", "2", "22:00", "08:00", "--intensity"],
                     ["schedule", "set", UUID().uuidString], ["schedule", "set", "bad", "--intensity", "4"],
                     ["schedule", "set", UUID().uuidString, "--start", "20:00"],
                     ["schedule", "set", UUID().uuidString, "--start", "20:00", "--end", "20:00"],
                     ["schedule", "set", UUID().uuidString, "--brightness", "4"],
                     ["schedule", "set", UUID().uuidString, "--intensity", "5", "--intensity", "6"],
                     ["evaluate", "--at"], ["evaluate", "--at", "24:00"], ["evaluate", "now"]] {
            XCTAssertThrowsError(try GoalongBraiseCLI.parse(args))
        }
        for request in [GoalongFocusRequest(command: "braise enable", options: ["arbitrary": "x"]),
                        .init(command: "braise on", flags: ["--open"]), .init(command: "braise on", body: Data()),
                        .init(command: "braise rule-add", options: ["days": "2", "start": "22:00", "end": "08:00", "path": "/tmp/a"]),
                        .init(command: "braise rule-set", options: ["id": UUID().uuidString, "lock": "locked"]),
                        .init(command: "braise evaluate", options: ["at": "7:00"])] {
            XCTAssertThrowsError(try request.validated())
        }
    }
}
#endif
