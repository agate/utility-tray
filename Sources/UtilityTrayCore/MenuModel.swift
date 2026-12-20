import Foundation

/// The plugin part of the menu, before the app's fixed items. `icon` is an SF Symbol name.
public indirect enum MenuEntry: Equatable {
    case action(key: String, title: String, enabled: Bool, hint: String?, icon: String? = nil)
    /// A scheduled job: the app shows Run now, the auto switch and the last result under it.
    case job(key: String, title: String, enabled: Bool, icon: String? = nil)
    /// The lines a plugin's menu script printed: a submenu of their own, or in place when `inline`.
    case dynamic(pluginId: String, title: String, inline: Bool, icon: String? = nil)
    case submenu(title: String, items: [MenuEntry], icon: String? = nil)
    /// A plugin the user has not enabled yet.
    case review(pluginId: String, name: String)
    case broken(pluginId: String, message: String)
    case separator
}

/// Enabled plugins first, then plugins to review, then broken ones (after a separator when there is
/// something above them). Disabled plugins are left out. A plugin with one action, one job, or only a menu
/// script is a single top-level item; anything else is a submenu named after the plugin. The plugin's
/// top-level item shows the plugin's icon (a single action or job shows its own icon when it has one);
/// items inside a plugin's submenu show only their own.
public func buildMenu(plugins: [LoadedPlugin], enabled: Set<String>, disabled: Set<String> = []) -> [MenuEntry] {
    var top: [MenuEntry] = []
    var reviews: [MenuEntry] = []
    var broken: [MenuEntry] = []
    for p in plugins where !disabled.contains(p.id) {
        guard let m = p.manifest else {
            broken.append(.broken(pluginId: p.id, message: p.error ?? "cannot load"))
            continue
        }
        guard enabled.contains(p.id) else {
            reviews.append(.review(pluginId: p.id, name: m.name))
            continue
        }
        let hint = p.missing.isEmpty ? nil : "Needs \(p.missing.joined(separator: ", ")) on PATH"
        var items = m.actions.enumerated().map { i, a in
            MenuEntry.action(key: actionKey(pluginId: p.id, index: i), title: a.title, enabled: hint == nil, hint: hint, icon: a.icon)
        }
        items += m.jobs.map { .job(key: jobKey(pluginId: p.id, jobId: $0.id), title: $0.title, enabled: hint == nil, icon: $0.icon) }
        if m.menu != nil {
            if items.isEmpty {
                top.append(.dynamic(pluginId: p.id, title: m.name, inline: false, icon: m.icon))
                continue
            }
            items += [.separator, .dynamic(pluginId: p.id, title: m.name, inline: true)]
        }
        if items.count == 1 {
            top.append(items[0].withIcon(fallback: m.icon))
        } else {
            top.append(.submenu(title: m.name, items: items, icon: m.icon))
        }
    }
    let rest = reviews + broken
    if top.isEmpty || rest.isEmpty { return top + rest }
    return top + [.separator] + rest
}

private extension MenuEntry {
    /// The same entry, with `fallback` as its icon when it has none of its own.
    func withIcon(fallback: String?) -> MenuEntry {
        switch self {
        case .action(let key, let title, let enabled, let hint, let icon):
            return .action(key: key, title: title, enabled: enabled, hint: hint, icon: icon ?? fallback)
        case .job(let key, let title, let enabled, let icon):
            return .job(key: key, title: title, enabled: enabled, icon: icon ?? fallback)
        default:
            return self
        }
    }
}
