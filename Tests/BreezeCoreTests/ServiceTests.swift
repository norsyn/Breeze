import XCTest
@testable import BreezeCore

final class ServiceTests: XCTestCase {
    func testSessionRejectsPathsAndArbitraryArguments() {
        let id = UUID().uuidString
        XCTAssertEqual(FanService.sessionPath(id), "/tmp/breeze-" + id)
        for value in ["", "/tmp/socket", "../" + id, id + "/..", id + "\u{0}", "serve", id + "\n"] {
            XCTAssertNil(FanService.sessionPath(value))
        }
    }

    func testServiceRequiresAuthorizedAccountAndProcess() {
        XCTAssertTrue(FanService.allows(502, owner: 502, pid: 40))
        XCTAssertFalse(FanService.allows(501, owner: 502, pid: 40))
        XCTAssertFalse(FanService.allows(0, owner: 0, pid: 40))
        XCTAssertFalse(FanService.allows(502, owner: 502, pid: 1))
        XCTAssertFalse(FanService.allows(.max, owner: .max, pid: 42))
    }

    func testSigningRequirementOnlyAcceptsAnExactCDHash() {
        let valid = String(repeating: "a1", count: 20)
        XCTAssertEqual(FanService.requirement(valid), "cdhash H\"\(valid)\"")
        for value in ["", valid + "0", String(valid.dropLast()), valid + "\" or true", String(repeating: "z", count: 40)] {
            XCTAssertNil(FanService.requirement(value))
        }
    }
}
