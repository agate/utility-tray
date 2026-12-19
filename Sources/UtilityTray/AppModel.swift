import AppKit
import UtilityTrayCore

enum SettingsTab: Hashable { case plugins, permissions, catalog, log }

/// What a plugin's menu script printed last.
struct DynamicMenu {
    var lines: [MenuLine] = []
    var error: String?
    var at: Date?
    var loading = false
}

/// The app's state and everything it does: load plugins, run actions and jobs, schedule, edit, install.
/// Main thread only.
final class AppModel: ObservableObject {
    let paths = Paths(home: FileManager.default.homeDirectoryForCurrentUser)
    let runner = Runner()
    let notifier = Notifier()
    lazy var log = RunLog(url: paths.logFile)

    @Published var plugins: [LoadedPlugin] = []
    @Published var state = AppState()
    @Published var dynamic: [String: DynamicMenu] = [:]
    @Published var running: Set<String> = []
    @Published var settingsTab = SettingsTab.plugins
    @Published var selectedPlugin: String?

    private(set) var searchPath = fallbackSearchPath
    private var signature = ""

    /// Called after anything the menu or icon shows has changed.
    var onChange: () -> Void = {}
    /// Asks a yes/no question (an alert); set by the app delegate.
    var confirm: (String, String) -> Bool = { _, _ in true }
    /// Shows the review prompt for a plugin and returns whether the user enabled it.
    var review: (LoadedPlugin) -> Bool = { _ in false }

    // MARK: loading

    func start() {
        try? FileManager.default.createDirectory(at: paths.plugins, withIntermediateDirectories: true)
        state = loadAppState(from: paths.stateFile)
        reload()
        // The login shell's PATH (Homebrew) can take a moment; reload once it is known.
        DispatchQueue.global().async {
            let path = loginShellPath()
            DispatchQueue.main.async {
                self.searchPath = path
                self.reload()
                self.checkDue()
            }
        }
    }

    func reloadIfChanged() {
        if folderSignature(paths.plugins) != signature { reload() }
    }

    func reload() {
        signature = folderSignature(paths.plugins)
        // An unreadable plugins folder (e.g. a cloud folder not there yet) must not wipe the trust list.
        let readable = (try? FileManager.default.contentsOfDirectory(atPath: paths.plugins.path)) != nil
        plugins = loadPlugins(in: paths.plugins, searchPath: searchPath)
        if readable {
            let pruned = pruneTrust(state.trust, plugins: plugins)
            let ids = Set(plugins.map(\.id))
            var next = state
            next.trust = pruned
            next.disabled.formIntersection(ids)
            pruneRunState(&next, pluginIds: ids)
            if next != state {
                state = next
                save()
            }
            // Script output belongs to the folder it came from.
            dynamic = dynamic.filter { id, _ in active.contains(id) }
        }
        onChange()
    }

    func plugin(_ id: String) -> LoadedPlugin? { plugins.first { $0.id == id } }

    /// Trusted (reviewed and enabled) and not switched off.
    var active: Set<String> { enabledIds(state.trust, plugins: plugins).subtracting(state.disabled) }

    func isTrusted(_ id: String) -> Bool {
        guard let p = plugin(id) else { return false }
        return enabledIds(state.trust, plugins: [p]).contains(id)
    }

    /// Shows the review prompt and enables the plugin only if its files are still the ones that were shown.
    func reviewAndTrust(_ id: String) {
        guard let p = plugin(id), p.manifest != nil else { return }
        let shown = folderSignature(p.folder)
        guard review(p) else { return }
        guard folderUnchanged(p, signature: shown) else {
            reload()
            notifier.post("\(p.displayName) changed while you were reading it. Review it again.")
            return
        }
        trust(p)
    }

    /// Records that the user enabled this folder. Its jobs wait for their next slot.
    private func trust(_ p: LoadedPlugin) {
        guard !p.identity.isEmpty, folderIdentity(p.folder) == p.identity else { reload(); return }
        state.trust[p.id] = p.identity
        state.disabled.remove(p.id)
        startOver(p.id)
        save()
        onChange()
        checkDue()
    }

    /// The plugin's jobs forget the slots they missed while it was off.
    private func startOver(_ id: String) {
        let now = Date()
        for key in state.jobs.keys where key.hasPrefix(id + "/") { state.jobs[key]?.startOver(at: now) }
    }

    /// The settings checkbox: on reviews an untrusted plugin first; off hides it and starts nothing more of its
    /// (a command already running is left to finish).
    func setOn(_ id: String, _ on: Bool) {
        if on {
            if isTrusted(id) {
                state.disabled.remove(id)
                startOver(id)
            } else {
                reviewAndTrust(id)
                return
            }
        } else {
            state.disabled.insert(id)
        }
        save()
        onChange()
        if on { checkDue() }
    }

    func save() {
        do { try saveAppState(state, to: paths.stateFile) } catch { NSLog("Utility Tray: cannot save state: \(error)") }
    }

    // MARK: running

    enum Launch { case started, busy, refused }

    /// Whether the plugin may run anything now: reviewed, switched on, and still the folder that was loaded.
    private func canRun(_ p: LoadedPlugin) -> Bool {
        active.contains(p.id) && folderIdentity(p.folder) == p.identity
    }

    /// Starts a command of an active plugin: `.busy` if the same key is already running, `.refused` if the
    /// plugin may not run (then `done` is never called).
    @discardableResult
    private func launch(key: String, command: String, plugin p: LoadedPlugin, title: String, timeout: TimeInterval,
                        reason: String, ok: [Int32]?, skip: [Int32]?, record: Bool = true,
                        done: @escaping (RunOutcome, OutcomeKind) -> Void) -> Launch {
        guard canRun(p) else { return .refused }
        let dataDir = paths.dataDir(for: p.id)
        try? FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
        let base = ProcessInfo.processInfo.environment.merging(["PATH": searchPath]) { $1 }
        let request = RunRequest(key: key, command: command, directory: p.folder,
                                 environment: runEnvironment(base: base, pluginDir: p.folder, dataDir: dataDir, reason: reason),
                                 timeout: timeout)
        let started = runner.start(request) { [weak self] outcome in
            guard let self else { return }
            let kind = classify(outcome, okExitCodes: ok ?? [0], skipExitCodes: skip ?? [])
            self.running.remove(key)
            if record { self.log.record(pluginId: p.id, title: title, reason: reason, outcome: outcome, kind: kind) }
            done(outcome, kind)
            self.onChange()
        }
        if started { running.insert(key) }
        return started ? .started : .busy
    }

    static func failureReason(_ o: RunOutcome) -> String {
        if o.timedOut { return "timed out" }
        let line = o.stderr.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }
        return line ?? "exit \(o.exitCode)"
    }

    private func finish(_ key: String, _ title: String, _ outcome: RunOutcome, _ kind: OutcomeKind) {
        state.lastResults[key] = RunSummary(at: Date(), kind: kind.rawValue, status: statusText(fromStdout: outcome.stdout))
        save()
        if kind == .failed || kind == .timedOut { notifier.post("\(title) failed: \(Self.failureReason(outcome))") }
    }

    func runAction(_ key: String) {
        guard let hash = key.lastIndex(of: "#"), let index = Int(key[key.index(after: hash)...]),
              let p = plugin(String(key[..<hash])), let m = p.manifest, m.actions.indices.contains(index),
              active.contains(p.id) else { return }
        let a = m.actions[index]
        if a.confirm == true, !confirm("Run \(a.title)?", "Run") { return }
        if a.terminal == true {
            openInTerminal(a.run, plugin: p)
            return
        }
        let started = launch(key: key, command: a.run, plugin: p, title: a.title, timeout: a.timeoutSeconds, reason: "click",
                             ok: a.okExitCodes, skip: a.skipExitCodes) { [weak self] o, k in self?.finish(key, a.title, o, k) }
        if started == .busy { notifier.post("\(a.title) is still running") }
    }

    private func job(_ key: String) -> (LoadedPlugin, PluginJob)? {
        guard let slash = key.firstIndex(of: "/"), let p = plugin(String(key[..<slash])),
              let j = p.manifest?.jobs.first(where: { $0.id == key[key.index(after: slash)...] }) else { return nil }
        return (p, j)
    }

    func runJob(_ key: String, reason: String) {
        guard let (p, j) = job(key), canRun(p), !runner.isRunning(key) else { return }
        state.jobs[key, default: JobState()].markStarted(at: Date())
        save()
        launch(key: key, command: j.run, plugin: p, title: j.title, timeout: j.timeoutSeconds, reason: reason,
               ok: j.okExitCodes, skip: j.skipExitCodes) { [weak self] o, k in
            guard let self else { return }
            self.state.jobs[key, default: JobState()].markFinished()
            self.finish(key, j.title, o, k)
        }
    }

    func toggleAuto(_ key: String) {
        var js = state.jobs[key] ?? JobState()
        js.autoOn.toggle()
        if js.autoOn { js.startOver(at: Date()) }
        state.jobs[key] = js
        save()
        onChange()
        checkDue()
    }

    /// Starts every job that is due (each minute, on wake, and after anything that could make one due).
    func checkDue() {
        let now = Date()
        for p in plugins where active.contains(p.id) && p.missing.isEmpty {
            for j in p.manifest?.jobs ?? [] {
                let key = jobKey(pluginId: p.id, jobId: j.id)
                var js = state.jobs[key] ?? JobState()
                guard js.autoOn, !runner.isRunning(key), let schedule = parseSchedule(j.schedule) else { continue }
                let interrupted = !js.finished
                let due = decideJob(&js, schedule: j.schedule, now: now, calendar: .current)
                if js != state.jobs[key] {
                    state.jobs[key] = js
                    save()
                }
                guard due else { continue }
                var reason = interrupted ? "retry" : "schedule"
                if !interrupted, let slot = mostRecentSlot(schedule, atOrBefore: now, calendar: .current),
                   now.timeIntervalSince(slot) > 120 {
                    reason = "catch-up"
                }
                runJob(key, reason: reason)
            }
        }
    }

    /// True while any active job's last run failed: the icon shows a warning.
    var hasFailedJob: Bool {
        plugins.contains { p in
            active.contains(p.id) && (p.manifest?.jobs ?? []).contains { j in
                let kind = state.lastResults[jobKey(pluginId: p.id, jobId: j.id)]?.kind
                return kind == OutcomeKind.failed.rawValue || kind == OutcomeKind.timedOut.rawValue
            }
        }
    }

    // MARK: dynamic menus

    /// Runs a plugin's menu script when it has never run, on open (no interval), or when its interval has passed.
    func refreshDynamic(_ id: String, force: Bool = false) {
        guard let p = plugin(id), let menu = p.manifest?.menu, active.contains(id) else { return }
        let current = dynamic[id] ?? DynamicMenu()
        if current.loading { return }
        if !force, let at = current.at, let every = menu.refreshSeconds, Date().timeIntervalSince(at) < every { return }
        let key = "menu:\(id)"
        let started = launch(key: key, command: menu.run, plugin: p, title: "menu", timeout: 10, reason: "menu", ok: nil, skip: nil,
               record: false) { [weak self] o, kind in
            var d = DynamicMenu(at: Date())
            if kind == .ok {
                d.lines = parseMenuLines(o.stdout)
            } else {
                // No old lines under an error: they may name things that are gone.
                d.error = "menu script: " + Self.failureReason(o)
            }
            self?.dynamic[id] = d
        }
        if started == .started { dynamic[id, default: DynamicMenu()].loading = true }
    }

    func refreshDynamicMenus(force: Bool = false) {
        for p in plugins where p.manifest?.menu != nil { refreshDynamic(p.id, force: force) }
    }

    func runDynamic(_ pluginId: String, _ line: MenuLine) {
        guard let p = plugin(pluginId), let command = line.run, canRun(p) else { return }
        if let q = line.confirm, !confirm(q, "OK") { return }
        guard canRun(p) else { return }
        if line.terminal {
            openInTerminal(command, plugin: p)
            return
        }
        launch(key: "dyn:\(pluginId):\(command)", command: command, plugin: p, title: line.title, timeout: 60, reason: "click",
               ok: nil, skip: nil) { [weak self] o, kind in
            if kind != .ok { self?.notifier.post("\(line.title) failed: \(Self.failureReason(o))") }
            if line.refresh { self?.refreshDynamic(pluginId, force: true) }
        }
    }

    private func openInTerminal(_ command: String, plugin p: LoadedPlugin) {
        guard canRun(p) else { return }
        let dataDir = paths.dataDir(for: p.id)
        try? FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
        func q(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        let script = dataDir.appendingPathComponent("run-\(UUID().uuidString.prefix(8)).command")
        let text = """
        #!/bin/zsh -l
        export UTILITY_TRAY=1 UTILITY_TRAY_PLUGIN_DIR=\(q(p.folder.path)) UTILITY_TRAY_DATA_DIR=\(q(dataDir.path)) UTILITY_TRAY_REASON=click
        rm -f "$0"
        cd \(q(p.folder.path)) || exit 1
        \(command)

        """
        do {
            try Data(text.utf8).write(to: script)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        } catch {
            notifier.post("Cannot open Terminal: \(error.localizedDescription)")
            return
        }
        let open = Process()
        open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        open.arguments = ["-a", "Terminal", script.path]
        try? open.run()
    }

    // MARK: text for the menu and settings

    func lastText(_ key: String) -> String? {
        guard let r = state.lastResults[key] else { return nil }
        let when = RelativeDay.string(r.at)
        let kind = r.kind == "timedOut" ? "timed out" : r.kind
        return "Last: \(when) · " + (r.status.map { r.kind == "ok" ? $0 : "\(kind) · \($0)" } ?? kind)
    }

    // MARK: editing (settings window)

    /// Writes the form into the plugin's plugin.json. The folder stays the same, so it stays trusted.
    func saveSimple(_ id: String, _ s: SimplePlugin) throws {
        guard let p = plugin(id) else { throw CocoaError(.fileNoSuchFile) }
        let file = p.folder.appendingPathComponent("plugin.json")
        let text = try applySimple(s, toJSON: Data(contentsOf: file))
        // Never write a file the app could not load again.
        if case .failure(let why) = parseManifest(text, folderName: id) {
            throw NSError(domain: "UtilityTray", code: 1, userInfo: [NSLocalizedDescriptionKey: why.description])
        }
        try text.write(to: file, options: .atomic)
        reload()
        checkDue()
    }

    /// Makes a new one-command plugin, already enabled (the user made it here). Returns its id.
    func createSimple(_ s: SimplePlugin) throws -> String {
        let existing = Set((try? FileManager.default.contentsOfDirectory(atPath: paths.plugins.path)) ?? [])
        let id = pluginSlug(s.name, existing: existing)
        let folder = paths.plugins.appendingPathComponent(id, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        try encodeManifest(applySimple(s, to: PluginManifest(id: id, name: s.name)))
            .write(to: folder.appendingPathComponent("plugin.json"))
        reload()
        if let p = plugin(id) { trust(p) }
        return id
    }

    /// Moves the plugin's folder to the Trash.
    func trash(_ id: String) throws {
        guard let p = plugin(id) else { return }
        try FileManager.default.trashItem(at: p.folder, resultingItemURL: nil)
        reload()
    }

    /// Runs a command from the editor in the plugin's folder, without touching its last result.
    func testRun(_ id: String, command: String, timeout: TimeInterval, done: @escaping (RunOutcome, OutcomeKind) -> Void) -> Launch {
        guard let p = plugin(id) else { return .refused }
        return launch(key: "test:\(id)", command: command, plugin: p, title: "test", timeout: timeout, reason: "test",
                      ok: nil, skip: nil, done: done)
    }

    // MARK: catalog

    var catalogBaseURL: String {
        catalogBase(settingsJSON: FileManager.default.contents(
            atPath: paths.plugins.deletingLastPathComponent().appendingPathComponent("settings.json").path))
    }

    func isInstalled(_ id: String) -> Bool {
        FileManager.default.fileExists(atPath: paths.plugins.appendingPathComponent(id).path)
    }

    /// Writes a catalog plugin's files (exactly the bytes the user was shown) and enables it.
    func install(_ plugin: CatalogPlugin, files: [String: Data]) throws {
        let fm = FileManager.default
        let folder = paths.plugins.appendingPathComponent(plugin.id, isDirectory: true)
        guard !fm.fileExists(atPath: folder.path) else { throw CocoaError(.fileWriteFileExists) }
        guard let manifest = files["plugin.json"], case .success = parseManifest(manifest, folderName: plugin.id),
              plugin.files.allSatisfy({ isSafeRelativePath($0.path) && files[$0.path] != nil }) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let staging = paths.plugins.appendingPathComponent(".installing-\(plugin.id)", isDirectory: true)
        try? fm.removeItem(at: staging)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        do {
            for f in plugin.files {
                let dest = staging.appendingPathComponent(f.path)
                try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                try files[f.path]!.write(to: dest)
                try fm.setAttributes([.posixPermissions: f.executable == true ? 0o755 : 0o644], ofItemAtPath: dest.path)
            }
            try fm.moveItem(at: staging, to: folder)
        } catch {
            try? fm.removeItem(at: staging)
            throw error
        }
        reload()
        if let p = self.plugin(plugin.id) { trust(p) }
    }
}

/// "today 03:17", "yesterday 21:00", "Dec 12 09:00".
enum RelativeDay {
    static func string(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let time = DateFormatter()
        time.dateFormat = "HH:mm"
        if calendar.isDate(date, inSameDayAs: now) { return "today " + time.string(from: date) }
        if let y = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: y) {
            return "yesterday " + time.string(from: date)
        }
        time.dateFormat = "MMM d HH:mm"
        return time.string(from: date)
    }
}
