import Foundation

/// One folder in the plugins directory, loaded or not.
public struct LoadedPlugin: Equatable {
    /// The folder name (a valid manifest's id equals it).
    public let id: String
    public let folder: URL
    public let manifest: PluginManifest?
    /// Why it could not be loaded; nil when `manifest` is set.
    public let error: String?
    /// `requires` commands not found on the search path.
    public let missing: [String]
    /// `folderIdentity(folder)`: which folder this is, not just its name.
    public let identity: String

    public init(id: String, folder: URL, manifest: PluginManifest?, error: String?, missing: [String], identity: String = "") {
        self.id = id
        self.folder = folder
        self.manifest = manifest
        self.error = error
        self.missing = missing
        self.identity = identity
    }

    public var displayName: String { manifest?.name ?? id }
}

private func visibleChildren(_ dir: URL) -> [URL] {
    let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
    return names.filter { !$0.hasPrefix(".") }.sorted().map { dir.appendingPathComponent($0) }
}

private func isDirectory(_ url: URL) -> Bool {
    var d: ObjCBool = false
    return FileManager.default.fileExists(atPath: url.path, isDirectory: &d) && d.boolValue
}

/// Loads every non-hidden subfolder of `dir`, sorted by display name (case-insensitive).
public func loadPlugins(in dir: URL, searchPath: String) -> [LoadedPlugin] {
    let plugins = visibleChildren(dir).filter(isDirectory).map { folder -> LoadedPlugin in
        let id = folder.lastPathComponent
        let identity = folderIdentity(folder)
        guard let data = FileManager.default.contents(atPath: folder.appendingPathComponent("plugin.json").path) else {
            return LoadedPlugin(id: id, folder: folder, manifest: nil, error: "no plugin.json", missing: [], identity: identity)
        }
        switch parseManifest(data, folderName: id) {
        case .failure(let e):
            return LoadedPlugin(id: id, folder: folder, manifest: nil, error: e.description, missing: [], identity: identity)
        case .success(let m):
            let missing = (m.requires ?? []).filter { findExecutable($0, searchPath: searchPath) == nil }
            return LoadedPlugin(id: id, folder: folder, manifest: m, error: nil, missing: missing, identity: identity)
        }
    }
    return plugins.sorted {
        let a = $0.displayName.lowercased(), b = $1.displayName.lowercased()
        return a == b ? $0.id < $1.id : a < b
    }
}

/// Which folder this is: its inode number and creation time. Editing files inside keeps it; deleting the
/// folder and making it again changes it. Empty if the folder cannot be read.
public func folderIdentity(_ url: URL) -> String {
    var st = stat()
    guard stat(url.path, &st) == 0 else { return "" }
    return "\(st.st_ino)-\(st.st_birthtimespec.tv_sec).\(st.st_birthtimespec.tv_nsec)"
}

/// The first executable regular file called `name` in a colon-separated search path.
public func findExecutable(_ name: String, searchPath: String) -> URL? {
    let fm = FileManager.default
    for dir in searchPath.split(separator: ":") where !dir.isEmpty {
        let url = URL(fileURLWithPath: String(dir)).appendingPathComponent(name)
        if !isDirectory(url), fm.isExecutableFile(atPath: url.path) { return url }
    }
    return nil
}

/// A fingerprint of every file up to two levels below `dir` (name, size, modification time).
/// It changes whenever a plugin file is added, removed or edited. Empty when `dir` is missing.
public func folderSignature(_ dir: URL) -> String {
    var parts: [String] = []
    func add(_ url: URL, _ rel: String, depth: Int) {
        let a = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (a?[.size] as? NSNumber)?.int64Value ?? -1
        let time = (a?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        parts.append("\(rel)|\(size)|\(time)")
        if depth < 2, isDirectory(url) {
            for child in visibleChildren(url) { add(child, rel + "/" + child.lastPathComponent, depth: depth + 1) }
        }
    }
    guard isDirectory(dir) else { return "" }
    for child in visibleChildren(dir) { add(child, child.lastPathComponent, depth: 1) }
    return parts.joined(separator: "\n")
}

/// True while the plugin folder is still the one that was loaded and its files are as they were when
/// `signature` (`folderSignature` of the folder) was taken: what the user reviewed is what gets enabled.
public func folderUnchanged(_ p: LoadedPlugin, signature: String) -> Bool {
    !p.identity.isEmpty && folderIdentity(p.folder) == p.identity && folderSignature(p.folder) == signature
}

public let fallbackSearchPath = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

/// The PATH a login shell sets up (where Homebrew lives). The app itself starts from launchd with a bare PATH.
public func loginShellPath(shell: String = "/bin/zsh") -> String {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: shell)
    p.arguments = ["-lc", "printf %s \"$PATH\""]
    let out = Pipe()
    p.standardOutput = out
    p.standardError = FileHandle.nullDevice
    p.standardInput = FileHandle.nullDevice
    let done = DispatchSemaphore(value: 0)
    p.terminationHandler = { _ in done.signal() }
    do { try p.run() } catch { return fallbackSearchPath }
    if done.wait(timeout: .now() + 5) == .timedOut {
        p.terminate()
        return fallbackSearchPath
    }
    let path = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        .trimmingCharacters(in: .whitespacesAndNewlines)
    return p.terminationStatus == 0 && !path.isEmpty ? path : fallbackSearchPath
}
