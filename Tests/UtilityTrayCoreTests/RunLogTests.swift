import XCTest
@testable import UtilityTrayCore

final class RunLogTests: XCTestCase {
    var dir: URL!

    override func setUp() {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("ut-log-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    private let outcome = RunOutcome(exitCode: 3, timedOut: false, stdout: "out\n", stderr: "err\n", duration: 1.24)

    func testLogWritesBlock() throws {
        let url = dir.appendingPathComponent("utility-tray.log")
        RunLog(url: url).record(pluginId: "x", title: "T", reason: "click", outcome: outcome, kind: .failed)
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(text.contains(#"start x "T" (click)"#), text)
        XCTAssertTrue(text.contains("\n  | out\n"), text)
        XCTAssertTrue(text.contains("\n  ! err\n"), text)
        XCTAssertTrue(text.contains("end x failed exit 3 in 1.2s"), text)
    }

    func testLogRotatesPastMaxBytes() throws {
        let url = dir.appendingPathComponent("utility-tray.log")
        let log = RunLog(url: url, maxBytes: 200)
        for _ in 0..<3 { log.record(pluginId: "x", title: "T", reason: "click", outcome: outcome, kind: .failed) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("utility-tray.log.1").path))
        let size = try FileManager.default.attributesOfItem(atPath: url.path)[.size] as! NSNumber
        XCTAssertLessThan(size.intValue, 400)
    }
}
