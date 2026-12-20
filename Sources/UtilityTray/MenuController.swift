import AppKit
import UtilityTrayCore

/// Turns the menu model into NSMenu items whose clicks call back into the app.
final class MenuController: NSObject {
    unowned let model: AppModel
    var onReview: (String) -> Void = { _ in }
    var onSettings: (SettingsTab) -> Void = { _ in }
    var onQuit: () -> Void = {}
    var onAbout: () -> Void = {}

    /// One lasting submenu per plugin with a menu script, refilled in place when its script finishes
    /// (so it can update while the menu is open).
    private var dynamicMenus: [String: NSMenu] = [:]

    init(model: AppModel) {
        self.model = model
    }

    func fill(_ menu: NSMenu) {
        // A lasting submenu can hang under one item only: let go of it before the items are replaced.
        for item in menu.items where item.submenu.map({ m in dynamicMenus.values.contains { $0 === m } }) == true {
            item.submenu = nil
        }
        menu.removeAllItems()
        let entries = buildMenu(plugins: model.plugins, enabled: enabledIds(model.state.trust, plugins: model.plugins),
                                disabled: model.state.disabled)
        add(entries, to: menu)
        if !entries.isEmpty { menu.addItem(.separator()) }
        let settings = item("Settings…", #selector(openSettings))
        settings.keyEquivalent = ","
        // macOS 26 and later give "Settings…" a gear on their own. Only plugins carry icons here.
        settings.image = nil
        menu.addItem(settings)
        menu.addItem(item("Show log…", #selector(openLog)))
        menu.addItem(item("Get plugins…", #selector(openCatalog)))
        menu.addItem(.separator())
        let about = item("About Utility Tray", #selector(openAbout))
        about.image = nil
        menu.addItem(about)
        let quit = item("Quit Utility Tray", #selector(quit))
        quit.keyEquivalent = "q"
        quit.image = nil
        menu.addItem(quit)
    }

    /// Refills the lasting submenus from the latest script output.
    func refillDynamicMenus() {
        for (id, menu) in dynamicMenus { fillDynamic(menu, pluginId: id) }
    }

    /// What each lasting submenu shows now: an open submenu is rebuilt only when this differs, so rows do
    /// not move under the pointer for no reason.
    private var shown: [String: Shown] = [:]
    private struct Shown: Equatable {
        var lines: [MenuLine]
        var error: String?
        var loaded: Bool
        var running: Set<String>
    }

    private func add(_ entries: [MenuEntry], to menu: NSMenu) {
        for e in entries {
            switch e {
            case .action(let key, let title, let enabled, let hint, let icon):
                let i = item(title, #selector(action(_:)), enabled: enabled)
                i.image = Self.symbol(icon)
                i.representedObject = key
                i.toolTip = model.lastText(key)
                if model.running.contains(key) { i.title = title + " (running…)" }
                menu.addItem(i)
                addHint(hint, to: menu)
            case .job(let key, let title, let enabled, let icon):
                let i = jobItem(key: key, title: title, enabled: enabled)
                i.image = Self.symbol(icon)
                menu.addItem(i)
            case .dynamic(let pluginId, let title, let inline, let icon):
                if inline {
                    addDynamic(to: menu, pluginId: pluginId)
                } else {
                    let sub = dynamicMenus[pluginId] ?? NSMenu(title: title)
                    dynamicMenus[pluginId] = sub
                    fillDynamic(sub, pluginId: pluginId)
                    let i = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                    i.submenu = sub
                    i.image = Self.symbol(icon)
                    menu.addItem(i)
                }
            case .submenu(let title, let items, let icon):
                let i = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                i.image = Self.symbol(icon)
                let sub = NSMenu(title: title)
                add(items, to: sub)
                i.submenu = sub
                menu.addItem(i)
            case .review(let pluginId, let name):
                let i = item("New plugin: \(name) — review…", #selector(review(_:)))
                i.representedObject = pluginId
                menu.addItem(i)
            case .broken(let pluginId, let message):
                let i = NSMenuItem(title: "⚠︎ \(pluginId): \(message)", action: nil, keyEquivalent: "")
                i.isEnabled = false
                menu.addItem(i)
            case .separator:
                menu.addItem(.separator())
            }
        }
    }

    private func addHint(_ hint: String?, to menu: NSMenu) {
        guard let hint else { return }
        let h = NSMenuItem(title: hint, action: nil, keyEquivalent: "")
        h.isEnabled = false
        h.indentationLevel = 1
        menu.addItem(h)
    }

    /// A job: Run now, the auto switch with its schedule, and the last result.
    private func jobItem(key: String, title: String, enabled: Bool) -> NSMenuItem {
        let parent = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let sub = NSMenu(title: title)
        let running = model.running.contains(key)
        let run = item(running ? "Running…" : "Run now", #selector(runJob(_:)), enabled: enabled && !running)
        run.representedObject = key
        sub.addItem(run)
        let schedule = model.plugins.lazy.compactMap { p in
            p.manifest?.jobs.first { jobKey(pluginId: p.id, jobId: $0.id) == key }?.schedule
        }.first ?? ""
        let auto = item("Auto: " + describeSchedule(schedule), #selector(toggleAuto(_:)), enabled: enabled)
        auto.representedObject = key
        auto.state = (model.state.jobs[key] ?? JobState()).autoOn ? .on : .off
        sub.addItem(auto)
        let last = NSMenuItem(title: model.lastText(key) ?? "Last: never", action: nil, keyEquivalent: "")
        last.isEnabled = false
        sub.addItem(last)
        parent.submenu = sub
        let kind = model.state.lastResults[key]?.kind
        if kind == "failed" || kind == "timedOut" { parent.title = "⚠︎ " + title }
        return parent
    }

    private func fillDynamic(_ menu: NSMenu, pluginId: String) {
        let d = model.dynamic[pluginId] ?? DynamicMenu()
        let now = Shown(lines: d.lines, error: d.error, loaded: d.at != nil,
                        running: model.running.filter { $0.hasPrefix("dyn:\(pluginId):") })
        if shown[pluginId] == now, menu.numberOfItems > 0 { return }
        shown[pluginId] = now
        menu.removeAllItems()
        addDynamic(to: menu, pluginId: pluginId)
    }

    private func addDynamic(to menu: NSMenu, pluginId: String) {
        let d = model.dynamic[pluginId] ?? DynamicMenu()
        if let error = d.error {
            let i = NSMenuItem(title: "⚠︎ " + error, action: nil, keyEquivalent: "")
            i.isEnabled = false
            menu.addItem(i)
        }
        if d.lines.isEmpty, d.error == nil {
            let i = NSMenuItem(title: d.at == nil ? "Loading…" : "Nothing to show", action: nil, keyEquivalent: "")
            i.isEnabled = false
            menu.addItem(i)
        }
        add(menuTree(d.lines), to: menu, pluginId: pluginId)
    }

    private func add(_ nodes: [MenuNode], to menu: NSMenu, pluginId: String) {
        for node in nodes {
            let l = node.line
            if l.isSeparator {
                menu.addItem(.separator())
                continue
            }
            let clickable = l.run != nil && !l.disabled
            let i = NSMenuItem(title: l.title, action: clickable ? #selector(dynamic(_:)) : nil, keyEquivalent: "")
            i.target = self
            i.representedObject = DynamicClick(pluginId: pluginId, line: l)
            i.toolTip = l.tooltip
            i.image = Self.symbol(l.sfimage)
            if let color = l.color.flatMap(Self.color) {
                i.attributedTitle = NSAttributedString(string: l.title, attributes: [.foregroundColor: color])
            }
            if !node.children.isEmpty {
                let sub = NSMenu(title: l.title)
                add(node.children, to: sub, pluginId: pluginId)
                i.submenu = sub
                i.action = nil
            } else if !clickable, l.run != nil || l.disabled {
                i.isEnabled = false
            }
            menu.addItem(i)
        }
    }

    /// The SF Symbol with this name; nil for no name or a name macOS does not know.
    private static func symbol(_ name: String?) -> NSImage? {
        name.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
    }

    /// "#rrggbb" to a color.
    private static func color(_ hex: String) -> NSColor? {
        guard hex.hasPrefix("#"), hex.count == 7, let v = Int(hex.dropFirst(), radix: 16) else { return nil }
        return NSColor(srgbRed: CGFloat((v >> 16) & 0xff) / 255, green: CGFloat((v >> 8) & 0xff) / 255,
                       blue: CGFloat(v & 0xff) / 255, alpha: 1)
    }

    private func item(_ title: String, _ sel: Selector, enabled: Bool = true) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: enabled ? sel : nil, keyEquivalent: "")
        i.target = self
        i.isEnabled = enabled
        return i
    }

    @objc private func action(_ sender: NSMenuItem) { (sender.representedObject as? String).map(model.runAction) }
    @objc private func runJob(_ sender: NSMenuItem) { (sender.representedObject as? String).map { model.runJob($0, reason: "click") } }
    @objc private func toggleAuto(_ sender: NSMenuItem) { (sender.representedObject as? String).map(model.toggleAuto) }
    @objc private func dynamic(_ sender: NSMenuItem) {
        guard let c = sender.representedObject as? DynamicClick else { return }
        model.runDynamic(c.pluginId, c.line)
    }
    @objc private func review(_ sender: NSMenuItem) { (sender.representedObject as? String).map(onReview) }
    @objc private func openSettings() { onSettings(.plugins) }
    @objc private func openLog() { onSettings(.log) }
    @objc private func openCatalog() { onSettings(.catalog) }
    @objc private func openAbout() { onAbout() }
    @objc private func quit() { onQuit() }
}

private final class DynamicClick: NSObject {
    let pluginId: String
    let line: MenuLine
    init(pluginId: String, line: MenuLine) {
        self.pluginId = pluginId
        self.line = line
    }
}
