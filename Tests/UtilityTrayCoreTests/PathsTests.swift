import XCTest
@testable import UtilityTrayCore

final class PathsTests: XCTestCase {
    func testPathsFromHome() {
        let p = Paths(home: URL(fileURLWithPath: "/tmp/h"))
        XCTAssertEqual(p.plugins.path, "/tmp/h/.config/utility-tray/plugins")
        XCTAssertEqual(p.appSupport.path, "/tmp/h/Library/Application Support/UtilityTray")
        XCTAssertEqual(p.stateFile.path, "/tmp/h/Library/Application Support/UtilityTray/state.json")
        XCTAssertEqual(p.data.path, "/tmp/h/Library/Application Support/UtilityTray/data")
        XCTAssertEqual(p.logFile.path, "/tmp/h/Library/Logs/UtilityTray/utility-tray.log")
        XCTAssertEqual(p.dataDir(for: "x").path, "/tmp/h/Library/Application Support/UtilityTray/data/x")
    }
}
