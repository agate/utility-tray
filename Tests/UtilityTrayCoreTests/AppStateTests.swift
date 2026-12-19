import XCTest
@testable import UtilityTrayCore

final class AppStateTests: XCTestCase {
    var file: URL!

    override func setUp() {
        file = FileManager.default.temporaryDirectory
            .appendingPathComponent("ut-state-\(UUID().uuidString)/nested/state.json")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: file.deletingLastPathComponent().deletingLastPathComponent())
    }

    func testStateRoundTripsThroughDisk() throws {
        var s = AppState()
        s.trust = ["bluetooth-restart": "123-456"]
        s.lastResults[actionKey(pluginId: "bluetooth-restart", index: 0)] =
            RunSummary(at: Date(timeIntervalSince1970: 1_800_000_000), kind: "ok", status: "Bluetooth is on")
        s.disabled = ["x"]
        s.jobs[jobKey(pluginId: "cs", jobId: "sync")] = JobState(autoOn: false, lastRun: Date(timeIntervalSince1970: 1_800_000_000), finished: true)
        try saveAppState(s, to: file)
        XCTAssertEqual(loadAppState(from: file), s)
    }

    func testCorruptStateFileLoadsEmpty() throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: file)
        XCTAssertEqual(loadAppState(from: file), AppState())
    }

    func testStateWithMissingKeysKeepsTheRest() throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"trust":{"a":"1-2"},"futureKey":true}"#.utf8).write(to: file)
        XCTAssertEqual(loadAppState(from: file).trust, ["a": "1-2"])
    }

    func testMissingStateFileLoadsEmpty() {
        XCTAssertEqual(loadAppState(from: file), AppState())
    }

    func testJobStateDefaults() {
        XCTAssertEqual(JobState(), JobState(autoOn: true, lastRun: nil, finished: true))
        XCTAssertEqual(jobKey(pluginId: "cs", jobId: "sync"), "cs/sync")
    }

    func testActionKey() {
        XCTAssertEqual(actionKey(pluginId: "bt", index: 2), "bt#2")
    }

    private func loaded(_ id: String, identity: String) -> LoadedPlugin {
        LoadedPlugin(id: id, folder: URL(fileURLWithPath: "/p/\(id)"), manifest: nil, error: "x", missing: [], identity: identity)
    }

    func testPruneDropsIdsWhoseFolderIsGone() {
        XCTAssertEqual(pruneTrust(["a": "1", "b": "2"], plugins: [loaded("a", identity: "1")]), ["a": "1"])
    }

    func testReAddedFolderIsNotTrusted() {
        // Same id, but a different folder (deleted and added back while the app was not looking).
        let plugins = [loaded("a", identity: "new")]
        XCTAssertEqual(enabledIds(["a": "old"], plugins: plugins), [])
        XCTAssertEqual(pruneTrust(["a": "old"], plugins: plugins), [:])
        XCTAssertEqual(enabledIds(["a": "new"], plugins: plugins), ["a"])
    }
}
