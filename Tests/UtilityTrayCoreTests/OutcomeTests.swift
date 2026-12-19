import XCTest
@testable import UtilityTrayCore

final class OutcomeTests: XCTestCase {
    private func o(_ code: Int32, timedOut: Bool = false) -> RunOutcome {
        RunOutcome(exitCode: code, timedOut: timedOut, stdout: "", stderr: "", duration: 0)
    }

    func testClassify() {
        XCTAssertEqual(classify(o(0)), .ok)
        XCTAssertEqual(classify(o(2), skipExitCodes: [2]), .skipped)
        XCTAssertEqual(classify(o(1)), .failed)
        XCTAssertEqual(classify(o(3), okExitCodes: [0, 3]), .ok)
        XCTAssertEqual(classify(o(0, timedOut: true), okExitCodes: [0]), .timedOut)
    }

    func testStatusTextTakesLastMarker() {
        XCTAssertEqual(statusText(fromStdout: "a\nUTILITY_TRAY_STATUS: one\nUTILITY_TRAY_STATUS:  5 of 5 OK \n"), "5 of 5 OK")
        XCTAssertNil(statusText(fromStdout: "no marker\n"))
        XCTAssertNil(statusText(fromStdout: "UTILITY_TRAY_STATUS:   \n"))
    }
}
