import XCTest
@testable import UtilityTrayCore

final class CatalogTests: XCTestCase {
    func testDecodesIndex() throws {
        let json = #"{"version":1,"plugins":[{"id":"bluetooth-restart","name":"Restart Bluetooth","description":"d","author":"agate","version":"1.0.0","permissions":["bluetooth"],"requires":["blueutil"],"files":[{"path":"plugin.json"},{"path":"restart.sh","executable":true}]}]}"#
        let idx = try decodeCatalog(Data(json.utf8))
        XCTAssertEqual(idx.plugins[0].id, "bluetooth-restart")
        XCTAssertEqual(idx.plugins[0].files.map(\.path), ["plugin.json", "restart.sh"])
        XCTAssertEqual(idx.plugins[0].files[1].executable, true)
    }

    func testFileURL() {
        let base = "https://raw.githubusercontent.com/agate/utility-tray/main/plugins"
        XCTAssertEqual(catalogFileURL(base: base, pluginId: "a", path: "lib/x.sh")?.absoluteString, base + "/a/lib/x.sh")
        XCTAssertEqual(catalogFileURL(base: base + "/", pluginId: "a", path: "plugin.json")?.absoluteString, base + "/a/plugin.json")
        XCTAssertEqual(catalogIndexURL(base: base)?.absoluteString, base + "/index.json")
    }

    func testRejectsUnsafePathsAndIds() {
        let base = "https://example.com/plugins"
        for bad in ["../x", "a/../../x", "/etc/passwd", "a\\b", "", "a//b", ".git/config", "a/.hidden"] {
            XCTAssertNil(catalogFileURL(base: base, pluginId: "a", path: bad), bad)
        }
        XCTAssertNil(catalogFileURL(base: base, pluginId: "../a", path: "x"))
        XCTAssertNil(catalogFileURL(base: "http://example.com/plugins", pluginId: "a", path: "x"), "https only")
        XCTAssertNil(catalogFileURL(base: "file:///tmp", pluginId: "a", path: "x"))
    }

    func testSettingsCatalogURL() {
        XCTAssertEqual(catalogBase(settingsJSON: nil), defaultCatalogBase)
        XCTAssertEqual(catalogBase(settingsJSON: Data(#"{"catalogURL":"https://x.test/p"}"#.utf8)), "https://x.test/p")
        XCTAssertEqual(catalogBase(settingsJSON: Data("nope".utf8)), defaultCatalogBase)
    }
}

final class CatalogIndexBuildTests: XCTestCase {
    func testBuildsIndexFromPluginFolders() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("ut-idx-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: dir) }
        try fm.createDirectory(at: dir.appendingPathComponent("b/lib"), withIntermediateDirectories: true)
        try fm.createDirectory(at: dir.appendingPathComponent("a"), withIntermediateDirectories: true)
        try Data(#"{"id":"b","name":"Bee","description":"d","permissions":["bluetooth"],"actions":[{"title":"T","run":"./run.sh"}]}"#.utf8)
            .write(to: dir.appendingPathComponent("b/plugin.json"))
        try Data("#!/bin/sh\n".utf8).write(to: dir.appendingPathComponent("b/run.sh"))
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.appendingPathComponent("b/run.sh").path)
        try Data("x".utf8).write(to: dir.appendingPathComponent("b/lib/data.txt"))
        try Data("x".utf8).write(to: dir.appendingPathComponent("b/.DS_Store"))
        try Data(#"{"id":"a","name":"Ay","menu":{"run":"./m.sh"}}"#.utf8).write(to: dir.appendingPathComponent("a/plugin.json"))
        try Data("{}".utf8).write(to: dir.appendingPathComponent("index.json"))

        let idx = try buildCatalogIndex(pluginsDir: dir).get()
        XCTAssertEqual(idx.version, 1)
        XCTAssertEqual(idx.plugins.map(\.id), ["a", "b"])
        XCTAssertEqual(idx.plugins[1].name, "Bee")
        XCTAssertEqual(idx.plugins[1].permissions, ["bluetooth"])
        XCTAssertEqual(idx.plugins[1].files, [CatalogFile(path: "lib/data.txt", executable: nil),
                                              CatalogFile(path: "plugin.json", executable: nil),
                                              CatalogFile(path: "run.sh", executable: true)])
        let text = String(decoding: try encodeCatalog(idx), as: UTF8.self)
        XCTAssertEqual(try decodeCatalog(Data(text.utf8)), idx)
        XCTAssertTrue(text.hasSuffix("\n"))
    }

    func testReportsEveryBrokenPlugin() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("ut-idx-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: dir) }
        try fm.createDirectory(at: dir.appendingPathComponent("bad"), withIntermediateDirectories: true)
        try fm.createDirectory(at: dir.appendingPathComponent("worse"), withIntermediateDirectories: true)
        try Data("{".utf8).write(to: dir.appendingPathComponent("bad/plugin.json"))
        guard case .failure(let problems) = buildCatalogIndex(pluginsDir: dir) else { return XCTFail("expected problems") }
        XCTAssertEqual(problems.problems.count, 2)
        XCTAssertTrue(problems.problems[0].hasPrefix("bad: "))
        XCTAssertEqual(problems.problems[1], "worse: no plugin.json")
    }
}
