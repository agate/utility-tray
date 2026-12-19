import Foundation

/// What the settings window can edit: a plugin that is one command, run on click or on a schedule.
public struct SimplePlugin: Equatable {
    public var name: String
    public var command: String
    /// nil: run on click only. Otherwise a schedule string (see `parseSchedule`).
    public var schedule: String?
    public var timeout: String?
    /// Ask before running (click only).
    public var confirm: Bool

    public init(name: String, command: String, schedule: String?, timeout: String?, confirm: Bool) {
        self.name = name
        self.command = command
        self.schedule = schedule
        self.timeout = timeout
        self.confirm = confirm
    }
}

/// The editable form of a manifest, or nil when it has more than one command, a menu script, or a
/// Terminal action (those are edited as files).
public func simplePlugin(from m: PluginManifest) -> SimplePlugin? {
    guard m.menu == nil else { return nil }
    if m.actions.count == 1, m.jobs.isEmpty, m.actions[0].terminal != true {
        let a = m.actions[0]
        return SimplePlugin(name: m.name, command: a.run, schedule: nil, timeout: a.timeout, confirm: a.confirm == true)
    }
    if m.jobs.count == 1, m.actions.isEmpty {
        let j = m.jobs[0]
        return SimplePlugin(name: m.name, command: j.run, schedule: j.schedule, timeout: j.timeout, confirm: false)
    }
    return nil
}

/// Writes the form back into a manifest, keeping everything the form does not show (id, description,
/// requires, exit codes...). With a schedule the command becomes the job "main"; without, one action.
public func applySimple(_ s: SimplePlugin, to m: PluginManifest) -> PluginManifest {
    var out = m
    let ok = m.actions.first?.okExitCodes ?? m.jobs.first?.okExitCodes
    let skip = m.actions.first?.skipExitCodes ?? m.jobs.first?.skipExitCodes
    out.name = s.name
    out.menu = nil
    if let schedule = s.schedule {
        out.actions = []
        out.jobs = [PluginJob(id: m.jobs.first?.id ?? "main", title: s.name, run: s.command, schedule: schedule,
                              timeout: s.timeout, okExitCodes: ok, skipExitCodes: skip)]
    } else {
        out.jobs = []
        out.actions = [PluginAction(title: s.name, run: s.command, timeout: s.timeout, confirm: s.confirm ? true : nil,
                                    okExitCodes: ok, skipExitCodes: skip)]
    }
    return out
}

public struct NotAManifest: Error {}

/// Writes the form into plugin.json text, changing only what the form shows: every other key, known to
/// this version or not, stays. A command title follows the plugin name only if it was the same before.
public func applySimple(_ s: SimplePlugin, toJSON data: Data) throws -> Data {
    guard var root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw NotAManifest() }
    let oldName = root["name"] as? String
    let action = (root["actions"] as? [[String: Any]])?.first
    let job = (root["jobs"] as? [[String: Any]])?.first
    var entry = (s.schedule != nil ? job ?? action : action ?? job) ?? [:]
    if entry["title"] == nil || entry["title"] as? String == oldName { entry["title"] = s.name }
    entry["run"] = s.command
    entry["timeout"] = s.timeout
    root["name"] = s.name
    root["menu"] = nil
    if let schedule = s.schedule {
        entry["id"] = job?["id"] ?? "main"
        entry["schedule"] = schedule
        entry["confirm"] = nil
        entry["terminal"] = nil
        root["jobs"] = [entry]
        root["actions"] = nil
    } else {
        entry["id"] = nil
        entry["schedule"] = nil
        entry["confirm"] = s.confirm ? true : nil
        root["actions"] = [entry]
        root["jobs"] = nil
    }
    return try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        + Data("\n".utf8)
}

/// What is wrong with the form, in words for the user; nil when it can be saved.
public func validateSimple(_ s: SimplePlugin) -> String? {
    if s.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Give it a name." }
    if s.command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Give it a command." }
    if let sch = s.schedule, parseSchedule(sch) == nil {
        return "Schedule: use times like 03:17 (daily), 30m or 6h (every, 5 minutes to 7 days), or a cron expression."
    }
    if let t = s.timeout, parseDuration(t) == nil { return "Timeout: use e.g. 30s, 5m or 1h." }
    return nil
}

/// A folder name for a new plugin: lower-case letters, digits and "-", unique among `existing`.
public func pluginSlug(_ name: String, existing: Set<String>) -> String {
    var slug = ""
    for ch in name.lowercased() {
        if ch.isASCII, ch.isLetter || ch.isNumber { slug.append(ch) } else if !slug.hasSuffix("-") { slug.append("-") }
    }
    slug = String(slug.trimmingCharacters(in: CharacterSet(charactersIn: "-")).prefix(48))
    slug = slug.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    if slug.isEmpty { slug = "plugin" }
    guard existing.contains(slug) else { return slug }
    var n = 2
    while existing.contains("\(slug)-\(n)") { n += 1 }
    return "\(slug)-\(n)"
}
