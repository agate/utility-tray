import Foundation

/// Parses "30s", "5m", "1h": a positive whole number and one unit. Anything else is nil.
public func parseDuration(_ s: String) -> TimeInterval? {
    guard let unit = s.last, let factor: TimeInterval = ["s": 1, "m": 60, "h": 3600][unit] else { return nil }
    let digits = s.dropLast()
    guard !digits.isEmpty, digits.allSatisfy(\.isASCII), digits.allSatisfy(\.isNumber),
          let n = Int(digits), n > 0 else { return nil }
    return TimeInterval(n) * factor
}

/// One menu item a plugin adds.
public struct PluginAction: Codable, Equatable {
    public var title: String
    /// A command line, run by `/bin/zsh -lc` in the plugin's folder.
    public var run: String
    public var timeout: String?
    public var confirm: Bool?
    public var terminal: Bool?
    public var okExitCodes: [Int32]?
    public var skipExitCodes: [Int32]?
    /// An SF Symbol name, shown beside the title.
    public var icon: String?

    public static let defaultTimeout: TimeInterval = 60

    public init(title: String, run: String, timeout: String? = nil, confirm: Bool? = nil, terminal: Bool? = nil,
                okExitCodes: [Int32]? = nil, skipExitCodes: [Int32]? = nil, icon: String? = nil) {
        self.icon = icon
        self.title = title
        self.run = run
        self.timeout = timeout
        self.confirm = confirm
        self.terminal = terminal
        self.okExitCodes = okExitCodes
        self.skipExitCodes = skipExitCodes
    }

    /// The parsed timeout; the default when none is given (validated by parseManifest).
    public var timeoutSeconds: TimeInterval {
        timeout.flatMap(parseDuration) ?? Self.defaultTimeout
    }
}

/// A scheduled run. It also appears in the menu with Run now, an on/off switch and its last result.
public struct PluginJob: Codable, Equatable {
    public var id: String
    public var title: String
    public var run: String
    /// "daily HH:MM ...", "every N(m|h)" or a 5-field cron expression (see `parseSchedule`).
    public var schedule: String
    public var timeout: String?
    public var okExitCodes: [Int32]?
    public var skipExitCodes: [Int32]?
    /// An SF Symbol name, shown beside the title.
    public var icon: String?

    public static let defaultTimeout: TimeInterval = 1800

    public init(id: String, title: String, run: String, schedule: String, timeout: String? = nil,
                okExitCodes: [Int32]? = nil, skipExitCodes: [Int32]? = nil, icon: String? = nil) {
        self.icon = icon
        self.id = id
        self.title = title
        self.run = run
        self.schedule = schedule
        self.timeout = timeout
        self.okExitCodes = okExitCodes
        self.skipExitCodes = skipExitCodes
    }

    public var timeoutSeconds: TimeInterval { timeout.flatMap(parseDuration) ?? Self.defaultTimeout }
}

/// A script that prints menu lines (see `parseMenuLines`).
public struct PluginMenu: Codable, Equatable {
    public var run: String
    /// "on-open" (the default) or a duration such as "5m".
    public var refresh: String?

    public init(run: String, refresh: String?) {
        self.run = run
        self.refresh = refresh
    }

    /// The refresh interval; nil means refresh whenever the menu opens.
    public var refreshSeconds: TimeInterval? {
        guard let r = refresh, r != "on-open" else { return nil }
        return parseDuration(r)
    }
}

/// `plugin.json`. A plugin has at least one of actions, jobs or a menu. `settings` is ignored for now.
public struct PluginManifest: Codable, Equatable {
    public var id: String
    public var name: String
    public var description: String?
    public var author: String?
    public var version: String?
    /// An SF Symbol name, shown on the plugin's item in the menu.
    public var icon: String?
    public var permissions: [String]?
    public var requires: [String]?
    public var actions: [PluginAction] = []
    public var jobs: [PluginJob] = []
    public var menu: PluginMenu?

    public init(id: String, name: String, actions: [PluginAction] = []) {
        self.id = id
        self.name = name
        self.actions = actions
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, description, author, version, icon, permissions, requires, actions, jobs, menu
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        description = try c.decodeIfPresent(String.self, forKey: .description)
        author = try c.decodeIfPresent(String.self, forKey: .author)
        version = try c.decodeIfPresent(String.self, forKey: .version)
        icon = try c.decodeIfPresent(String.self, forKey: .icon)
        permissions = try c.decodeIfPresent([String].self, forKey: .permissions)
        requires = try c.decodeIfPresent([String].self, forKey: .requires)
        actions = try c.decodeIfPresent([PluginAction].self, forKey: .actions) ?? []
        jobs = try c.decodeIfPresent([PluginJob].self, forKey: .jobs) ?? []
        menu = try c.decodeIfPresent(PluginMenu.self, forKey: .menu)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encodeIfPresent(description, forKey: .description)
        try c.encodeIfPresent(author, forKey: .author)
        try c.encodeIfPresent(version, forKey: .version)
        try c.encodeIfPresent(icon, forKey: .icon)
        try c.encodeIfPresent(permissions, forKey: .permissions)
        try c.encodeIfPresent(requires, forKey: .requires)
        if !actions.isEmpty { try c.encode(actions, forKey: .actions) }
        if !jobs.isEmpty { try c.encode(jobs, forKey: .jobs) }
        try c.encodeIfPresent(menu, forKey: .menu)
    }
}

/// `plugin.json` text for a manifest: pretty-printed, stable key order, no empty parts.
public func encodeManifest(_ m: PluginManifest) throws -> Data {
    let e = JSONEncoder()
    e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    return try e.encode(m) + Data("\n".utf8)
}

public enum ManifestError: Error, Equatable, CustomStringConvertible {
    case invalidJSON(String)
    case missingField(String)
    case badId(String)
    case idMismatch(id: String, folder: String)
    case emptyField(String)
    case badTimeout(action: String, value: String)
    case noActions
    case badSchedule(job: String, value: String)
    case duplicateJob(String)
    case badRefresh(String)

    public var description: String {
        switch self {
        case .invalidJSON(let why): return "plugin.json is not valid JSON: \(why)"
        case .missingField(let f): return "missing field \"\(f)\""
        case .badId(let id): return "bad id \"\(id)\": use lower-case letters, digits and -, starting with a letter or digit"
        case .idMismatch(let id, let folder): return "id \"\(id)\" does not match folder \"\(folder)\""
        case .emptyField(let f): return "\"\(f)\" is empty"
        case .badTimeout(let action, let value): return "action \"\(action)\": bad timeout \"\(value)\" (use e.g. 30s, 5m, 1h)"
        case .noActions: return "no actions, jobs or menu"
        case .badSchedule(let job, let value):
            return "job \"\(job)\": bad schedule \"\(value)\" (use daily HH:MM, every N(m|h), or a cron expression)"
        case .duplicateJob(let id): return "two jobs have the id \"\(id)\""
        case .badRefresh(let v): return "menu: bad refresh \"\(v)\" (use on-open or e.g. 5m)"
        }
    }
}

private func isValidId(_ id: String) -> Bool {
    id.range(of: "^[a-z0-9][a-z0-9-]{0,63}$", options: .regularExpression) != nil
}

private func blank(_ s: String) -> Bool { s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

/// Decodes and checks a manifest. `folderName` is the plugin's folder, which the id must equal.
public func parseManifest(_ data: Data, folderName: String) -> Result<PluginManifest, ManifestError> {
    let m: PluginManifest
    do {
        m = try JSONDecoder().decode(PluginManifest.self, from: data)
    } catch DecodingError.keyNotFound(let key, let ctx) {
        let path = (ctx.codingPath + [key]).map { $0.intValue.map { "[\($0)]" } ?? $0.stringValue }
        return .failure(.missingField(path.joined(separator: ".").replacingOccurrences(of: ".[", with: "[")))
    } catch DecodingError.dataCorrupted(let ctx) {
        return .failure(.invalidJSON(ctx.underlyingError.map { "\($0.localizedDescription)" } ?? ctx.debugDescription))
    } catch {
        return .failure(.invalidJSON("\(error)"))
    }
    guard isValidId(m.id) else { return .failure(.badId(m.id)) }
    guard m.id == folderName else { return .failure(.idMismatch(id: m.id, folder: folderName)) }
    if blank(m.name) { return .failure(.emptyField("name")) }
    if m.icon.map(blank) == true { return .failure(.emptyField("icon")) }
    guard !m.actions.isEmpty || !m.jobs.isEmpty || m.menu != nil else { return .failure(.noActions) }
    for (i, a) in m.actions.enumerated() {
        if blank(a.title) { return .failure(.emptyField("actions[\(i)].title")) }
        if blank(a.run) { return .failure(.emptyField("actions[\(i)].run")) }
        if a.icon.map(blank) == true { return .failure(.emptyField("actions[\(i)].icon")) }
        if let t = a.timeout, parseDuration(t) == nil { return .failure(.badTimeout(action: a.title, value: t)) }
    }
    var seen = Set<String>()
    for (i, j) in m.jobs.enumerated() {
        guard isValidId(j.id) else { return .failure(.badId(j.id)) }
        guard seen.insert(j.id).inserted else { return .failure(.duplicateJob(j.id)) }
        if blank(j.title) { return .failure(.emptyField("jobs[\(i)].title")) }
        if blank(j.run) { return .failure(.emptyField("jobs[\(i)].run")) }
        if j.icon.map(blank) == true { return .failure(.emptyField("jobs[\(i)].icon")) }
        if parseSchedule(j.schedule) == nil { return .failure(.badSchedule(job: j.title, value: j.schedule)) }
        if let t = j.timeout, parseDuration(t) == nil { return .failure(.badTimeout(action: j.title, value: t)) }
    }
    if let menu = m.menu {
        if blank(menu.run) { return .failure(.emptyField("menu.run")) }
        if let r = menu.refresh, r != "on-open", parseDuration(r) == nil { return .failure(.badRefresh(r)) }
    }
    return .success(m)
}
