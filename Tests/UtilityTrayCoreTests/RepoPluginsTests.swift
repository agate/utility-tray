import XCTest
@testable import UtilityTrayCore

final class RepoPluginsTests: XCTestCase {
    func testEveryRepoPluginParses() throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let dir = repo.appendingPathComponent("plugins")
        let folders = try FileManager.default.contentsOfDirectory(atPath: dir.path)
            .filter { !$0.hasPrefix(".") && $0 != "index.json" }
        XCTAssertFalse(folders.isEmpty, "no plugins in \(dir.path)")
        for f in folders {
            let data = try Data(contentsOf: dir.appendingPathComponent(f).appendingPathComponent("plugin.json"))
            if case .failure(let e) = parseManifest(data, folderName: f) { XCTFail("\(f): \(e)") }
        }
    }

    func testRepoIndexIsUpToDate() throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let dir = repo.appendingPathComponent("plugins")
        let built = try encodeCatalog(buildCatalogIndex(pluginsDir: dir).get())
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent("index.json")), built,
                       "run: swift run utility-tray-lint --write")
    }
}
