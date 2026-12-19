import XCTest
@testable import UtilityTrayCore

final class SimplePluginTests: XCTestCase {
    func testOneActionIsSimple() {
        var m = PluginManifest(id: "a", name: "A", actions: [PluginAction(title: "Go", run: "echo hi", timeout: "30s", confirm: true)])
        XCTAssertEqual(simplePlugin(from: m), SimplePlugin(name: "A", command: "echo hi", schedule: nil, timeout: "30s", confirm: true))
        m.actions[0].terminal = true
        XCTAssertNil(simplePlugin(from: m))
    }

    func testOneJobIsSimple() {
        var m = PluginManifest(id: "a", name: "A")
        m.jobs = [PluginJob(id: "main", title: "A", run: "./s.sh", schedule: "daily 03:17")]
        XCTAssertEqual(simplePlugin(from: m), SimplePlugin(name: "A", command: "./s.sh", schedule: "daily 03:17", timeout: nil, confirm: false))
    }

    func testAnythingMoreIsNotSimple() {
        var m = PluginManifest(id: "a", name: "A", actions: [PluginAction(title: "x", run: "x"), PluginAction(title: "y", run: "y")])
        XCTAssertNil(simplePlugin(from: m))
        m.actions.removeLast()
        m.menu = PluginMenu(run: "./m.sh", refresh: nil)
        XCTAssertNil(simplePlugin(from: m))
        m.menu = nil
        m.jobs = [PluginJob(id: "j", title: "J", run: "x", schedule: "every 1h")]
        XCTAssertNil(simplePlugin(from: m))
    }

    func testApplyKeepsOtherFieldsAndSwitchesBetweenActionAndJob() throws {
        var m = PluginManifest(id: "a", name: "Old", actions: [PluginAction(title: "Old", run: "old", okExitCodes: [0, 3])])
        m.description = "keep me"
        m.requires = ["blueutil"]
        let job = applySimple(SimplePlugin(name: "New", command: "new", schedule: "every 6h", timeout: "5m", confirm: false), to: m)
        XCTAssertEqual(job.name, "New")
        XCTAssertEqual(job.description, "keep me")
        XCTAssertEqual(job.requires, ["blueutil"])
        XCTAssertEqual(job.actions, [])
        XCTAssertEqual(job.jobs, [PluginJob(id: "main", title: "New", run: "new", schedule: "every 6h", timeout: "5m", okExitCodes: [0, 3])])
        let back = applySimple(SimplePlugin(name: "New", command: "new", schedule: nil, timeout: nil, confirm: true), to: job)
        XCTAssertEqual(back.jobs, [])
        XCTAssertEqual(back.actions, [PluginAction(title: "New", run: "new", confirm: true, okExitCodes: [0, 3])])
        XCTAssertEqual(simplePlugin(from: back)?.confirm, true)
        _ = try parseManifest(encodeManifest(back), folderName: "a").get()
    }

    func testValidateSimple() {
        XCTAssertNil(validateSimple(SimplePlugin(name: "A", command: "x", schedule: nil, timeout: nil, confirm: false)))
        XCTAssertEqual(validateSimple(SimplePlugin(name: " ", command: "x", schedule: nil, timeout: nil, confirm: false)), "Give it a name.")
        XCTAssertEqual(validateSimple(SimplePlugin(name: "A", command: "", schedule: nil, timeout: nil, confirm: false)), "Give it a command.")
        XCTAssertNotNil(validateSimple(SimplePlugin(name: "A", command: "x", schedule: "daily 3", timeout: nil, confirm: false)))
        XCTAssertNotNil(validateSimple(SimplePlugin(name: "A", command: "x", schedule: nil, timeout: "soon", confirm: false)))
    }

    func testSlug() {
        XCTAssertEqual(pluginSlug("Restart Dock!", existing: []), "restart-dock")
        XCTAssertEqual(pluginSlug("Restart Dock", existing: ["restart-dock", "restart-dock-2"]), "restart-dock-3")
        XCTAssertEqual(pluginSlug("重启", existing: []), "plugin")
        XCTAssertEqual(pluginSlug("  --A  b--", existing: []), "a-b")
    }
}
