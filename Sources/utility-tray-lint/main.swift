import AppKit
import UtilityTrayCore

// utility-tray-lint [--write] [PLUGINS_DIR]
// Checks every plugin under PLUGINS_DIR (default: plugins) with the same rules the app uses, and that
// PLUGINS_DIR/index.json (what Get plugins reads) matches them. --write updates index.json instead.
// Every icon must be an SF Symbol this Mac knows: the app shows nothing for an unknown name.

var args = Array(CommandLine.arguments.dropFirst())
let write = args.first == "--write"
if write { args.removeFirst() }
let dir = URL(fileURLWithPath: args.first ?? "plugins")
let indexURL = dir.appendingPathComponent("index.json")

func fail(_ lines: [String]) -> Never {
    for l in lines { FileHandle.standardError.write(Data((l + "\n").utf8)) }
    exit(1)
}

/// "plugin: unknown icon" lines for every icon in the folder's plugins that is not an SF Symbol.
func unknownIcons(in dir: URL) -> [String] {
    let folders = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
    var problems: [String] = []
    for folder in folders.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
        let id = folder.lastPathComponent
        guard let data = FileManager.default.contents(atPath: folder.appendingPathComponent("plugin.json").path),
              case .success(let m) = parseManifest(data, folderName: id) else { continue }
        for icon in [m.icon] + m.actions.map(\.icon) + m.jobs.map(\.icon) {
            guard let icon, NSImage(systemSymbolName: icon, accessibilityDescription: nil) == nil else { continue }
            problems.append("\(id): icon \"\(icon)\" is not an SF Symbol name")
        }
    }
    return problems
}

let iconProblems = unknownIcons(in: dir)
if !iconProblems.isEmpty { fail(iconProblems) }

switch buildCatalogIndex(pluginsDir: dir) {
case .failure(let p):
    fail(p.problems)
case .success(let index):
    guard !index.plugins.isEmpty else { fail(["no plugins in \(dir.path)"]) }
    let data: Data
    do { data = try encodeCatalog(index) } catch { fail(["cannot encode the index: \(error)"]) }
    if write {
        do { try data.write(to: indexURL) } catch { fail(["cannot write \(indexURL.path): \(error)"]) }
        print("wrote \(indexURL.path): \(index.plugins.count) plugins")
    } else if FileManager.default.contents(atPath: indexURL.path) != data {
        fail(["\(indexURL.path) is out of date: run  swift run utility-tray-lint --write"])
    } else {
        print("\(index.plugins.count) plugins OK, index.json is up to date")
    }
}
