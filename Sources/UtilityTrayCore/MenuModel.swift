import Foundation

/// The plugin part of the menu, before the app's fixed items.
public indirect enum MenuEntry: Equatable {
    case action(key: String, title: String, enabled: Bool, hint: String?)
    /// A scheduled job: the app shows Run now, the auto switch and the last result under it.
    case job(key: String, title: String, enabled: Bool)
    /// The lines a plugin's menu script printed: a submenu of their own, or in place when `inline`.
    case dynamic(pluginId: String, title: String, inline: Bool)
    case submenu(title: String, items: [MenuEntry])
    /// A plugin the user has not enabled yet.
    case review(pluginId: String, name: String)
    case broken(pluginId: String, message: String)
    case separator
}

/// Enabled plugins first, then plugins to review, then broken ones (after a separator when there is
/// something above them). Disabled plugins are left out. A plugin with one action, one job, or only a menu
/// script is a single top-level item; anything else is a submenu named after the plugin.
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
            MenuEntry.action(key: actionKey(pluginId: p.id, index: i), title: a.title, enabled: hint == nil, hint: hint)
        }
        items += m.jobs.map { .job(key: jobKey(pluginId: p.id, jobId: $0.id), title: $0.title, enabled: hint == nil) }
        if m.menu != nil {
            if items.isEmpty {
                top.append(.dynamic(pluginId: p.id, title: m.name, inline: false))
                continue
            }
            items += [.separator, .dynamic(pluginId: p.id, title: m.name, inline: true)]
        }
        top.append(contentsOf: items.count == 1 ? items : [.submenu(title: m.name, items: items)])
    }
    let rest = reviews + broken
    if top.isEmpty || rest.isEmpty { return top + rest }
    return top + [.separator] + rest
}
