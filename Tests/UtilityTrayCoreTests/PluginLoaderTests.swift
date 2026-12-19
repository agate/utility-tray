import XCTest
@testable import UtilityTrayCore

final class PluginLoaderTests: XCTestCase {
    var dir: URL!
    let fm = FileManager.default

    override func setUpWithError() throws {
        dir = fm.temporaryDirectory.appendingPathComponent("ut-loader-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? fm.removeItem(at: dir) }

    private func plugin(_ folder: String, _ json: String) throws {
        let f = dir.appendingPathComponent(folder, isDirectory: true)
        try fm.createDirectory(at: f, withIntermediateDirectories: true)
        try Data(json.utf8).write(to: f.appendingPathComponent("plugin.json"))
    }

    private func valid(_ id: String, name: String, requires: [String] = []) -> String {
        let req = requires.map { "\"\($0)\"" }.joined(separator: ",")
        return #"{"id":"\#(id)","name":"\#(name)","requires":[\#(req)],"actions":[{"title":"T","run":"true"}]}"#
    }

    func testLoadsValidAndBrokenPluginsSortedByName() throws {
        try plugin("zeta", valid("zeta", name: "Alpha"))
        try plugin("beta", "{")
        let ps = loadPlugins(in: dir, searchPath: "/usr/bin:/bin")
        XCTAssertEqual(ps.map(\.id), ["zeta", "beta"])
        XCTAssertEqual(ps[0].manifest?.name, "Alpha")
        XCTAssertNil(ps[0].error)
        XCTAssertNil(ps[1].manifest)
        XCTAssertNotNil(ps[1].error)
        XCTAssertEqual(ps[0].folder.lastPathComponent, "zeta")
    }

    func testFolderWithoutManifestIsBroken() throws {
        try fm.createDirectory(at: dir.appendingPathComponent("empty"), withIntermediateDirectories: true)
        let ps = loadPlugins(in: dir, searchPath: "/usr/bin")
        XCTAssertEqual(ps.count, 1)
        XCTAssertEqual(ps[0].error, "no plugin.json")
    }

    func testSkipsHiddenFoldersAndFiles() throws {
        try plugin(".git", valid("git", name: "Git"))
        try Data().write(to: dir.appendingPathComponent(".DS_Store"))
        try Data().write(to: dir.appendingPathComponent("README.md"))
        XCTAssertEqual(loadPlugins(in: dir, searchPath: "/usr/bin"), [])
    }

    func testMissingRequirementsAreListed() throws {
        try plugin("a", valid("a", name: "A", requires: ["definitely-not-a-cmd-xyz", "sh"]))
        let ps = loadPlugins(in: dir, searchPath: "/bin:/usr/bin")
        XCTAssertEqual(ps[0].missing, ["definitely-not-a-cmd-xyz"])
    }

    func testFindExecutableIgnoresNonExecutableFiles() throws {
        let tool = dir.appendingPathComponent("tool")
        try Data("x".utf8).write(to: tool)
        try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: tool.path)
        XCTAssertNil(findExecutable("tool", searchPath: dir.path))
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
        XCTAssertEqual(findExecutable("tool", searchPath: "/nope:" + dir.path)?.path, tool.path)
        XCTAssertNotNil(findExecutable("sh", searchPath: "/bin"))
    }

    func testSignatureChangesOnEditAddRemove() throws {
        try plugin("a", valid("a", name: "A"))
        try plugin("b", valid("b", name: "B"))
        let s0 = folderSignature(dir)
        XCTAssertEqual(s0, folderSignature(dir))
        try plugin("a", valid("a", name: "A longer name"))
        let s1 = folderSignature(dir)
        XCTAssertNotEqual(s0, s1)
        try Data("#!/bin/sh".utf8).write(to: dir.appendingPathComponent("a/run.sh"))
        let s2 = folderSignature(dir)
        XCTAssertNotEqual(s1, s2)
        try fm.removeItem(at: dir.appendingPathComponent("b"))
        XCTAssertNotEqual(s2, folderSignature(dir))
    }

    func testFolderIdentityStableAcrossEditsChangesOnRecreate() throws {
        try plugin("a", valid("a", name: "A"))
        let folder = dir.appendingPathComponent("a")
        let id0 = folderIdentity(folder)
        XCTAssertFalse(id0.isEmpty)
        try plugin("a", valid("a", name: "A edited"))
        try Data("x".utf8).write(to: folder.appendingPathComponent("run.sh"))
        XCTAssertEqual(folderIdentity(folder), id0)
        XCTAssertEqual(loadPlugins(in: dir, searchPath: "/usr/bin")[0].identity, id0)
        try fm.removeItem(at: folder)
        try plugin("a", valid("a", name: "A"))
        XCTAssertNotEqual(folderIdentity(folder), id0)
    }

    func testMissingPluginsDirYieldsEmptyList() {
        XCTAssertEqual(loadPlugins(in: dir.appendingPathComponent("nope"), searchPath: "/usr/bin"), [])
        XCTAssertEqual(folderSignature(dir.appendingPathComponent("nope")), "")
    }

    func testLoginShellPathContainsUsrBin() {
        XCTAssertTrue(loginShellPath().split(separator: ":").contains("/usr/bin"))
    }
}
