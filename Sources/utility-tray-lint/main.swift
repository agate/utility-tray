import Foundation
import UtilityTrayCore

// utility-tray-lint [--write] [PLUGINS_DIR]
// Checks every plugin under PLUGINS_DIR (default: plugins) with the same rules the app uses, and that
// PLUGINS_DIR/index.json (what Get plugins reads) matches them. --write updates index.json instead.

var args = Array(CommandLine.arguments.dropFirst())
let write = args.first == "--write"
if write { args.removeFirst() }
let dir = URL(fileURLWithPath: args.first ?? "plugins")
let indexURL = dir.appendingPathComponent("index.json")

func fail(_ lines: [String]) -> Never {
    for l in lines { FileHandle.standardError.write(Data((l + "\n").utf8)) }
    exit(1)
}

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
