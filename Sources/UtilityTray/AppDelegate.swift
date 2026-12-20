import AppKit
import UtilityTrayCore

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let model = AppModel()
    private lazy var controller = MenuController(model: model)
    private lazy var settings = SettingsWindowController(model: model)
    private var statusItem: NSStatusItem!
    private let menu = NSMenu()
    private var menuOpen = false
    private var timers: [Timer] = []
    private var termSource: DispatchSourceSignal?

    func applicationDidFinishLaunching(_ note: Notification) {
        NSApp.mainMenu = Self.mainMenu()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.toolTip = "Utility Tray"
        menu.delegate = self
        statusItem.menu = menu

        controller.onReview = { [weak self] id in
            self?.model.reviewAndTrust(id)
        }
        controller.onSettings = { [weak self] tab in self?.settings.show(tab) }
        controller.onQuit = { NSApp.terminate(nil) }
        controller.onAbout = { AboutPanel.show() }

        model.confirm = { question, button in
            let alert = NSAlert()
            alert.messageText = question
            alert.addButton(withTitle: button)
            alert.addButton(withTitle: "Cancel")
            NSApp.activate(ignoringOtherApps: true)
            return alert.runModal() == .alertFirstButtonReturn
        }
        model.review = { plugin in
            switch ReviewPrompt.show(plugin: plugin) {
            case .enable: return true
            case .openFolder: NSWorkspace.shared.open(plugin.folder); return false
            case .notNow: return false
            }
        }
        model.onChange = { [weak self] in self?.changed() }
        model.start()

        timers = [
            Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.model.reloadIfChanged() },
            Timer(timeInterval: 60, repeats: true) { [weak self] _ in self?.model.checkDue() },
        ]
        // .common: the timers keep firing while the menu is open.
        timers.forEach { RunLoop.main.add($0, forMode: .common) }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) {
            [weak self] _ in self?.model.checkDue()
        }

        signal(SIGTERM, SIG_IGN)
        let s = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        s.setEventHandler { NSApp.terminate(nil) }
        s.resume()
        termSource = s
    }

    func applicationWillTerminate(_ note: Notification) {
        model.runner.stopAll()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func menuNeedsUpdate(_ menu: NSMenu) {
        controller.fill(menu)
        model.refreshDynamicMenus()
    }

    func menuWillOpen(_ menu: NSMenu) { menuOpen = true }
    func menuDidClose(_ menu: NSMenu) { menuOpen = false }

    /// Something the menu or icon shows changed. An open menu is not rebuilt under the pointer: only the
    /// script-built submenus are refilled in place.
    private func changed() {
        statusItem.button?.image = TrayIcon.image(warning: model.hasFailedJob)
        if menuOpen { controller.refillDynamicMenus() } else { controller.fill(menu) }
    }

    /// An accessory app has no menu bar, but text fields need an Edit menu for ⌘C, ⌘V, ⌘X, ⌘A, ⌘Z, and
    /// ⌘W / ⌘Q need their items.
    private static func mainMenu() -> NSMenu {
        let main = NSMenu()
        let app = NSMenuItem()
        app.submenu = NSMenu()
        app.submenu?.addItem(withTitle: "Quit Utility Tray", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        main.addItem(app)
        let edit = NSMenuItem()
        let e = NSMenu(title: "Edit")
        e.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        e.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        e.addItem(.separator())
        e.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        e.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        e.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        e.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.submenu = e
        main.addItem(edit)
        let window = NSMenuItem()
        let w = NSMenu(title: "Window")
        w.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        window.submenu = w
        main.addItem(window)
        return main
    }
}
