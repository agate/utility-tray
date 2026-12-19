import Foundation

/// The result of an action's last run, as shown in the menu.
public struct RunSummary: Codable, Equatable {
    public var at: Date
    /// An `OutcomeKind` raw value: "ok", "skipped", "failed" or "timedOut".
    public var kind: String
    public var status: String?

    public init(at: Date, kind: String, status: String?) {
        self.at = at
        self.kind = kind
        self.status = status
    }
}

/// What the app remembers about one scheduled job.
public struct JobState: Codable, Equatable {
    /// Off stops only the scheduled runs; Run now still works.
    public var autoOn: Bool
    /// When the last run started.
    public var lastRun: Date?
    /// False while a run is going; still false after the app died mid-run, so the run is repeated once.
    public var finished: Bool
    /// The run that is going (or was interrupted) is already the repeat of an interrupted one.
    public var retried: Bool
    /// The schedule text `since` belongs to. A different text in plugin.json starts over.
    public var schedule: String?
    /// Slots before this moment are not caught up: when the job was first seen, its schedule changed,
    /// or it was switched on again.
    public var since: Date?

    public init(autoOn: Bool = true, lastRun: Date? = nil, finished: Bool = true) {
        self.autoOn = autoOn
        self.lastRun = lastRun
        self.finished = finished
        self.retried = false
    }

    private enum CodingKeys: String, CodingKey { case autoOn, lastRun, finished, retried, schedule, since }

    /// Missing keys keep their defaults: one odd job entry must not cost the whole state file (the trust list).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        autoOn = try c.decodeIfPresent(Bool.self, forKey: .autoOn) ?? true
        lastRun = try c.decodeIfPresent(Date.self, forKey: .lastRun)
        finished = try c.decodeIfPresent(Bool.self, forKey: .finished) ?? true
        retried = try c.decodeIfPresent(Bool.self, forKey: .retried) ?? false
        schedule = try c.decodeIfPresent(String.self, forKey: .schedule)
        since = try c.decodeIfPresent(Date.self, forKey: .since)
    }

    /// A run starts now. Starting while the last one never finished makes this the one repeat.
    public mutating func markStarted(at now: Date) {
        retried = !finished
        lastRun = now
        finished = false
    }

    public mutating func markFinished() {
        finished = true
        retried = false
    }

    /// Forget missed slots: the next run is the next slot after `now` (Auto or the plugin switched on again).
    public mutating func startOver(at now: Date) {
        since = now
    }
}

/// Whether a job should start now; call it only while the job is not running. It also keeps `js` in step with
/// the schedule text. A job seen for the first time, or whose schedule changed, waits for its next slot. A slot
/// missed while asleep is caught up once. A run the app did not see finish is repeated once, not again and again.
public func decideJob(_ js: inout JobState, schedule text: String, now: Date, calendar: Calendar) -> Bool {
    guard let schedule = parseSchedule(text) else { return false }
    if js.schedule != text || (js.since == nil && js.lastRun == nil) {
        js.schedule = text
        js.since = now
        return false
    }
    if !js.finished && !js.retried { return true }
    let reference = max(js.lastRun ?? .distantPast, js.since ?? .distantPast)
    if reference > now.addingTimeInterval(60) {
        // The clock was ahead when that was recorded: start over from the real time.
        js.since = now
        js.lastRun = nil
        return false
    }
    return isDue(now: now, lastRun: reference, finished: true, schedule: schedule, calendar: calendar)
}

/// Drops job switches and last results of plugins that are gone, so a plugin added again starts clean.
public func pruneRunState(_ state: inout AppState, pluginIds: Set<String>) {
    func owner(_ key: String) -> String { String(key.prefix { $0 != "/" && $0 != "#" }) }
    state.jobs = state.jobs.filter { pluginIds.contains(owner($0.key)) }
    state.lastResults = state.lastResults.filter { pluginIds.contains(owner($0.key)) }
}

public func jobKey(pluginId: String, jobId: String) -> String { "\(pluginId)/\(jobId)" }

/// What the app remembers between launches.
public struct AppState: Codable, Equatable {
    /// The trust gate: plugin id -> the identity (`folderIdentity`) of the folder the user enabled.
    /// A folder deleted and added back has a new identity, so it is reviewed again.
    public var trust: [String: String] = [:]
    /// Plugins the user switched off in Settings: hidden from the menu, nothing of theirs runs.
    public var disabled: Set<String> = []
    /// Keyed by `actionKey` or `jobKey`.
    public var lastResults: [String: RunSummary] = [:]
    /// Keyed by `jobKey`.
    public var jobs: [String: JobState] = [:]

    public init() {}

    private enum CodingKeys: String, CodingKey { case trust, disabled, lastResults, jobs }

    /// Missing keys keep their defaults, so a newer or older state file never loses the trust list.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        trust = try c.decodeIfPresent([String: String].self, forKey: .trust) ?? [:]
        disabled = try c.decodeIfPresent(Set<String>.self, forKey: .disabled) ?? []
        lastResults = try c.decodeIfPresent([String: RunSummary].self, forKey: .lastResults) ?? [:]
        jobs = try c.decodeIfPresent([String: JobState].self, forKey: .jobs) ?? [:]
    }
}

public func actionKey(pluginId: String, index: Int) -> String { "\(pluginId)#\(index)" }

/// A missing or unreadable file is a fresh state.
public func loadAppState(from url: URL) -> AppState {
    guard let data = FileManager.default.contents(atPath: url.path) else { return AppState() }
    let d = JSONDecoder()
    d.dateDecodingStrategy = .iso8601
    return (try? d.decode(AppState.self, from: data)) ?? AppState()
}

public func saveAppState(_ s: AppState, to url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let e = JSONEncoder()
    e.dateEncodingStrategy = .iso8601
    e.outputFormatting = [.prettyPrinted, .sortedKeys]
    try e.encode(s).write(to: url, options: .atomic)
}

/// The ids whose current folder is the one the user enabled.
public func enabledIds(_ trust: [String: String], plugins: [LoadedPlugin]) -> Set<String> {
    Set(plugins.filter { !$0.identity.isEmpty && trust[$0.id] == $0.identity }.map(\.id))
}

/// Keeps only trust entries whose folder is still the one enabled: a plugin that is gone, or was deleted
/// and added back, must be reviewed again.
public func pruneTrust(_ trust: [String: String], plugins: [LoadedPlugin]) -> [String: String] {
    let keep = enabledIds(trust, plugins: plugins)
    return trust.filter { keep.contains($0.key) }
}
