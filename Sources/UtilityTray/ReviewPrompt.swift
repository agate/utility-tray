import AppKit
import UtilityTrayCore

/// Asks the user whether to trust a plugin found in the plugins folder, showing what it runs and its files.
enum ReviewPrompt {
    enum Choice { case enable, notNow, openFolder }

    static func show(plugin: LoadedPlugin) -> Choice {
        guard let m = plugin.manifest else { return .notNow }
        var lines: [String] = []
        if let d = m.description { lines.append(d) }
        lines.append("Folder: \(plugin.folder.path)")
        if let a = m.author { lines.append("Author: \(a)" + (m.version.map { " · version \($0)" } ?? "")) }
        let perms = m.permissions ?? []
        lines.append("Says it needs: " + (perms.isEmpty ? "no privacy permissions" : perms.joined(separator: ", ")))
        lines.append("")
        for a in m.actions { lines.append("• Menu item “\(a.title)” runs: \(a.run)") }
        for j in m.jobs { lines.append("• Job “\(j.title)” runs \(describeSchedule(j.schedule)): \(j.run)") }
        if let menu = m.menu { lines.append("• Builds its menu by running: \(menu.run)") }
        lines.append("")
        lines.append("An enabled plugin runs with every permission you have given Utility Tray. Its files are below: enable only what you have read.")

        let alert = NSAlert()
        alert.messageText = "New plugin: \(m.name)"
        alert.informativeText = lines.joined(separator: "\n")
        alert.accessoryView = filesView(plugin.folder)
        alert.addButton(withTitle: "Enable")
        alert.addButton(withTitle: "Not now")
        alert.addButton(withTitle: "Open folder")
        NSApp.activate(ignoringOtherApps: true)
        switch alert.runModal() {
        case .alertFirstButtonReturn: return .enable
        case .alertThirdButtonReturn: return .openFolder
        default: return .notNow
        }
    }

    /// The plugin's files as scrollable text (up to 20 files, 20,000 characters each).
    static func filesText(_ folder: URL) -> String {
        let fm = FileManager.default
        var out = ""
        var count = 0
        let files = (fm.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])?
            .compactMap { $0 as? URL } ?? []).sorted { $0.path < $1.path }
        for url in files where (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
            count += 1
            if count > 20 { out += "… and more files: open the folder to see them all.\n"; break }
            let name = url.path.dropFirst(folder.path.count + 1)
            out += "━━ \(name) ━━\n"
            guard let data = fm.contents(atPath: url.path), let text = String(data: data.prefix(20_000), encoding: .utf8) else {
                out += "(not text)\n\n"
                continue
            }
            out += text + (data.count > 20_000 ? "\n… (cut: open the file to read all of it)" : "") + "\n\n"
        }
        return out
    }

    private static func filesView(_ folder: URL) -> NSView {
        let scroll = NSTextView.scrollableTextView()
        scroll.frame = NSRect(x: 0, y: 0, width: 560, height: 240)
        scroll.borderType = .bezelBorder
        if let text = scroll.documentView as? NSTextView {
            text.isEditable = false
            text.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
            text.string = filesText(folder)
        }
        return scroll
    }
}
