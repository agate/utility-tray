import Foundation

public struct CatalogFile: Codable, Equatable {
    /// Relative to the plugin's folder.
    public var path: String
    public var executable: Bool?
}

public struct CatalogPlugin: Codable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var description: String?
    public var author: String?
    public var version: String?
    public var permissions: [String]?
    public var requires: [String]?
    public var files: [CatalogFile]
}

/// `plugins/index.json` in the repo: what Get plugins shows.
public struct CatalogIndex: Codable, Equatable {
    public var version: Int
    public var plugins: [CatalogPlugin]
}

public func decodeCatalog(_ data: Data) throws -> CatalogIndex {
    try JSONDecoder().decode(CatalogIndex.self, from: data)
}

public let defaultCatalogBase = "https://raw.githubusercontent.com/agate/utility-tray/main/plugins"

/// The catalog's base URL: `catalogURL` in settings.json, else the default.
public func catalogBase(settingsJSON: Data?) -> String {
    guard let data = settingsJSON,
          let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let url = obj["catalogURL"] as? String, !url.isEmpty else { return defaultCatalogBase }
    return url
}

private func httpsBase(_ base: String) -> String? {
    guard let u = URL(string: base), u.scheme == "https", u.host != nil else { return nil }
    return base.hasSuffix("/") ? String(base.dropLast()) : base
}

public func catalogIndexURL(base: String) -> URL? {
    httpsBase(base).flatMap { URL(string: $0 + "/index.json") }
}

/// The URL of one file of a catalog plugin; nil for anything that could leave the plugin's folder
/// (.., absolute or hidden parts, backslashes), a bad plugin id, or a base that is not https.
public func catalogFileURL(base: String, pluginId: String, path: String) -> URL? {
    guard let b = httpsBase(base), isSafeRelativePath(path),
          pluginId.range(of: "^[a-z0-9][a-z0-9-]{0,63}$", options: .regularExpression) != nil else { return nil }
    let allowed = CharacterSet.urlPathAllowed
    let parts = path.split(separator: "/").compactMap { String($0).addingPercentEncoding(withAllowedCharacters: allowed) }
    return URL(string: "\(b)/\(pluginId)/\(parts.joined(separator: "/"))")
}

/// A path that stays inside its folder: no empty, "." or ".." parts, no hidden parts, no backslash.
public func isSafeRelativePath(_ path: String) -> Bool {
    guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\\") else { return false }
    let parts = path.split(separator: "/", omittingEmptySubsequences: false)
    return parts.allSatisfy { !$0.isEmpty && !$0.hasPrefix(".") }
}

public struct CatalogProblems: Error, Equatable {
    /// One "<folder>: <what is wrong>" per broken plugin.
    public var problems: [String]
}

/// Builds the catalog from a folder of plugin folders (the repo's `plugins/`): every manifest must be
/// valid; files are every non-hidden file, sorted, with the executable flag from the file's mode.
public func buildCatalogIndex(pluginsDir: URL) -> Result<CatalogIndex, CatalogProblems> {
    let fm = FileManager.default
    var plugins: [CatalogPlugin] = []
    var problems: [String] = []
    for p in loadPlugins(in: pluginsDir, searchPath: "") {
        guard let m = p.manifest else {
            problems.append("\(p.id): \(p.error ?? "cannot load")")
            continue
        }
        var files: [CatalogFile] = []
        let all = (fm.enumerator(at: p.folder, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])?
            .compactMap { $0 as? URL } ?? [])
        let root = p.folder.resolvingSymlinksInPath().path
        for url in all where (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
            let path = String(url.resolvingSymlinksInPath().path.dropFirst(root.count + 1))
            guard isSafeRelativePath(path) else {
                problems.append("\(p.id): unsafe file name \(path)")
                continue
            }
            files.append(CatalogFile(path: path, executable: fm.isExecutableFile(atPath: url.path) ? true : nil))
        }
        files.sort { $0.path < $1.path }
        plugins.append(CatalogPlugin(id: m.id, name: m.name, description: m.description, author: m.author, version: m.version,
                                     permissions: m.permissions, requires: m.requires, files: files))
    }
    if !problems.isEmpty { return .failure(CatalogProblems(problems: problems)) }
    return .success(CatalogIndex(version: 1, plugins: plugins.sorted { $0.id < $1.id }))
}

public func encodeCatalog(_ index: CatalogIndex) throws -> Data {
    let e = JSONEncoder()
    e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    return try e.encode(index) + Data("\n".utf8)
}
