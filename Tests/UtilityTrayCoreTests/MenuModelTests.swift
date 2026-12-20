import XCTest
@testable import UtilityTrayCore

final class MenuModelTests: XCTestCase {
    private func action(_ title: String) -> PluginAction {
        PluginAction(title: title, run: "true")
    }

    private func plugin(_ id: String, _ name: String, actions: [String], jobs: [String] = [], menu: Bool = false,
                        missing: [String] = []) -> LoadedPlugin {
        var m = PluginManifest(id: id, name: name, actions: actions.map(action))
        m.jobs = jobs.map { PluginJob(id: $0, title: $0.capitalized, run: "true", schedule: "daily 03:17") }
        if menu { m.menu = PluginMenu(run: "./menu.sh", refresh: nil) }
        return LoadedPlugin(id: id, folder: URL(fileURLWithPath: "/p/\(id)"), manifest: m, error: nil, missing: missing)
    }

    private func broken(_ id: String, _ msg: String) -> LoadedPlugin {
        LoadedPlugin(id: id, folder: URL(fileURLWithPath: "/p/\(id)"), manifest: nil, error: msg, missing: [])
    }

    func testSingleActionPluginIsTopLevel() {
        XCTAssertEqual(buildMenu(plugins: [plugin("bt", "Bluetooth", actions: ["Restart Bluetooth"])], enabled: ["bt"]),
                       [.action(key: "bt#0", title: "Restart Bluetooth", enabled: true, hint: nil)])
    }

    func testMultiActionPluginIsSubmenu() {
        XCTAssertEqual(buildMenu(plugins: [plugin("d", "Dock", actions: ["Restart Dock", "Restart Finder"])], enabled: ["d"]),
                       [.submenu(title: "Dock", items: [
                           .action(key: "d#0", title: "Restart Dock", enabled: true, hint: nil),
                           .action(key: "d#1", title: "Restart Finder", enabled: true, hint: nil),
                       ])])
    }

    func testUnenabledPluginOnlyAppearsAsReview() {
        XCTAssertEqual(buildMenu(plugins: [plugin("x", "X", actions: ["Do"])], enabled: []),
                       [.review(pluginId: "x", name: "X")])
    }

    func testBrokenPluginAppearsAfterReviews() {
        let menu = buildMenu(plugins: [broken("bad", "no plugin.json"), plugin("x", "X", actions: ["Do"]),
                                       plugin("ok", "OK", actions: ["Go"])], enabled: ["ok", "bad"])
        XCTAssertEqual(menu, [
            .action(key: "ok#0", title: "Go", enabled: true, hint: nil),
            .separator,
            .review(pluginId: "x", name: "X"),
            .broken(pluginId: "bad", message: "no plugin.json"),
        ])
    }

    func testMissingCommandDisablesActionsWithHint() {
        XCTAssertEqual(buildMenu(plugins: [plugin("bt", "B", actions: ["Restart Bluetooth"], missing: ["blueutil"])], enabled: ["bt"]),
                       [.action(key: "bt#0", title: "Restart Bluetooth", enabled: false, hint: "Needs blueutil on PATH")])
    }

    func testEmptyInputGivesEmptyMenu() {
        XCTAssertEqual(buildMenu(plugins: [], enabled: ["gone"]), [])
    }

    func testDisabledPluginIsHidden() {
        XCTAssertEqual(buildMenu(plugins: [plugin("bt", "B", actions: ["Go"])], enabled: ["bt"], disabled: ["bt"]), [])
        XCTAssertEqual(buildMenu(plugins: [plugin("x", "X", actions: ["Go"])], enabled: [], disabled: ["x"]), [])
    }

    func testSingleJobPluginIsTopLevelJob() {
        XCTAssertEqual(buildMenu(plugins: [plugin("cs", "Config sync", actions: [], jobs: ["sync"])], enabled: ["cs"]),
                       [.job(key: "cs/sync", title: "Sync", enabled: true)])
    }

    func testMenuOnlyPluginIsDynamicSubmenu() {
        XCTAssertEqual(buildMenu(plugins: [plugin("p", "Processes", actions: [], menu: true)], enabled: ["p"]),
                       [.dynamic(pluginId: "p", title: "Processes", inline: false)])
    }

    func testMixedPluginIsSubmenuWithInlineDynamicPart() {
        XCTAssertEqual(buildMenu(plugins: [plugin("m", "Mixed", actions: ["Open"], jobs: ["sync"], menu: true)], enabled: ["m"]),
                       [.submenu(title: "Mixed", items: [
                           .action(key: "m#0", title: "Open", enabled: true, hint: nil),
                           .job(key: "m/sync", title: "Sync", enabled: true),
                           .separator,
                           .dynamic(pluginId: "m", title: "Mixed", inline: true),
                       ])])
    }

    private func withIcons(_ p: LoadedPlugin, plugin: String? = nil, actions: [String?] = [], jobs: [String?] = []) -> LoadedPlugin {
        var m = p.manifest!
        m.icon = plugin
        for (i, icon) in actions.enumerated() { m.actions[i].icon = icon }
        for (i, icon) in jobs.enumerated() { m.jobs[i].icon = icon }
        return LoadedPlugin(id: p.id, folder: p.folder, manifest: m, error: nil, missing: p.missing)
    }

    func testSingleActionShowsThePluginIcon() {
        let p = withIcons(plugin("bt", "Bluetooth", actions: ["Restart Bluetooth"]), plugin: "keyboard")
        XCTAssertEqual(buildMenu(plugins: [p], enabled: ["bt"]),
                       [.action(key: "bt#0", title: "Restart Bluetooth", enabled: true, hint: nil, icon: "keyboard")])
    }

    func testAnActionsOwnIconWinsOverThePluginIcon() {
        let p = withIcons(plugin("bt", "Bluetooth", actions: ["Restart Bluetooth"]), plugin: "keyboard", actions: ["bolt"])
        XCTAssertEqual(buildMenu(plugins: [p], enabled: ["bt"]),
                       [.action(key: "bt#0", title: "Restart Bluetooth", enabled: true, hint: nil, icon: "bolt")])
    }

    func testSingleJobShowsThePluginIcon() {
        let p = withIcons(plugin("cs", "Config sync", actions: [], jobs: ["sync"]), plugin: "arrow.triangle.2.circlepath")
        XCTAssertEqual(buildMenu(plugins: [p], enabled: ["cs"]),
                       [.job(key: "cs/sync", title: "Sync", enabled: true, icon: "arrow.triangle.2.circlepath")])
    }

    func testMenuOnlyPluginShowsThePluginIcon() {
        let p = withIcons(plugin("p", "Processes", actions: [], menu: true), plugin: "waveform.path.ecg")
        XCTAssertEqual(buildMenu(plugins: [p], enabled: ["p"]),
                       [.dynamic(pluginId: "p", title: "Processes", inline: false, icon: "waveform.path.ecg")])
    }

    func testSubmenuShowsThePluginIconAndItemsShowOnlyTheirOwn() {
        let p = withIcons(plugin("m", "Mixed", actions: ["Open", "Check"], jobs: ["sync"]), plugin: "tray",
                          actions: ["pencil", nil], jobs: ["clock"])
        XCTAssertEqual(buildMenu(plugins: [p], enabled: ["m"]),
                       [.submenu(title: "Mixed", items: [
                           .action(key: "m#0", title: "Open", enabled: true, hint: nil, icon: "pencil"),
                           .action(key: "m#1", title: "Check", enabled: true, hint: nil),
                           .job(key: "m/sync", title: "Sync", enabled: true, icon: "clock"),
                       ], icon: "tray")])
    }

    func testNoIconAnywhereMeansNoIcon() {
        XCTAssertEqual(buildMenu(plugins: [plugin("d", "Dock", actions: ["A", "B"])], enabled: ["d"]),
                       [.submenu(title: "Dock", items: [
                           .action(key: "d#0", title: "A", enabled: true, hint: nil, icon: nil),
                           .action(key: "d#1", title: "B", enabled: true, hint: nil, icon: nil),
                       ], icon: nil)])
    }
}
