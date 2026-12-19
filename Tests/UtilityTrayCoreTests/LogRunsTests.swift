import XCTest
@testable import UtilityTrayCore

final class LogRunsTests: XCTestCase {
    let text = """
    2026-12-18T10:45:03-08:00 start bluetooth-restart "Restart Bluetooth" (click)
      | UTILITY_TRAY_STATUS: Bluetooth is on
    2026-12-18T10:45:05-08:00 end bluetooth-restart ok exit 0 in 1.2s
    2026-12-18T11:00:00-08:00 start config-sync "Config sync" (schedule)
      | copied
      ! rsync: oops
    2026-12-18T11:00:09-08:00 end config-sync failed exit 1 in 9.0s

    """

    func testParsesRunsNewestFirst() {
        let runs = parseLogRuns(text)
        XCTAssertEqual(runs.count, 2)
        XCTAssertEqual(runs[0].pluginId, "config-sync")
        XCTAssertEqual(runs[0].title, "Config sync")
        XCTAssertEqual(runs[0].reason, "schedule")
        XCTAssertEqual(runs[0].kind, "failed")
        XCTAssertEqual(runs[0].exitCode, 1)
        XCTAssertEqual(runs[0].duration, "9.0s")
        XCTAssertEqual(runs[0].lines, [LogLine(isError: false, text: "copied"), LogLine(isError: true, text: "rsync: oops")])
        XCTAssertEqual(runs[1].kind, "ok")
        XCTAssertEqual(runs[1].startedAt, "2026-12-18T10:45:03-08:00")
    }

    func testIgnoresGarbageAndRespectsLimit() {
        XCTAssertEqual(parseLogRuns("garbage\n  | orphan\n").count, 0)
        XCTAssertEqual(parseLogRuns(text, limit: 1).map(\.pluginId), ["config-sync"])
    }

    func testTitleWithQuotes() {
        let r = parseLogRuns("2026-01-01T00:00:00Z start x \"Say \"hi\"\" (click)\n2026-01-01T00:00:01Z end x ok exit 0 in 0.1s\n")
        XCTAssertEqual(r.first?.title, "Say \"hi\"")
    }
}
