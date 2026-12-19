import Foundation

/// One line a plugin's menu script printed: `Title | key=value key="two words"`.
public struct MenuLine: Equatable {
    public var title = ""
    /// 0 = the plugin's menu; each leading "--" goes one submenu deeper.
    public var depth = 0
    public var isSeparator = false
    /// A command line to run on click, in the plugin's folder.
    public var run: String?
    /// A question to ask before running.
    public var confirm: String?
    public var terminal = false
    /// Rebuild this menu after the command finishes.
    public var refresh = false
    public var disabled = false
    public var color: String?
    public var sfimage: String?
    public var tooltip: String?
}

private let menuLineKeys: Set<String> = ["run", "confirm", "terminal", "refresh", "disabled", "color", "sfimage", "tooltip"]

/// Splits `key=value key2="quoted value"`; nil unless every token is a known key with a value.
private func parseParams(_ s: Substring) -> [String: String]? {
    var out: [String: String] = [:]
    var i = s.startIndex
    while i < s.endIndex {
        if s[i] == " " || s[i] == "\t" { i = s.index(after: i); continue }
        guard let eq = s[i...].firstIndex(of: "=") else { return nil }
        let key = String(s[i..<eq])
        guard menuLineKeys.contains(key) else { return nil }
        var j = s.index(after: eq)
        var value = ""
        if j < s.endIndex, s[j] == "\"" || s[j] == "'" {
            let quote = s[j]
            j = s.index(after: j)
            guard let close = s[j...].firstIndex(of: quote) else { return nil }
            value = String(s[j..<close])
            j = s.index(after: close)
        } else {
            let end = s[j...].firstIndex(where: { $0 == " " || $0 == "\t" }) ?? s.endIndex
            value = String(s[j..<end])
            j = end
        }
        out[key] = value
        i = j
    }
    return out.isEmpty ? nil : out
}

/// Parses a menu script's output. Blank lines and `UTILITY_TRAY_STATUS:` lines are skipped.
public func parseMenuLines(_ text: String) -> [MenuLine] {
    var lines: [MenuLine] = []
    for raw in text.split(separator: "\n", omittingEmptySubsequences: true) {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty || trimmed.hasPrefix(statusMarker) { continue }
        var line = MenuLine()
        if trimmed.allSatisfy({ $0 == "-" }), trimmed.count >= 3, trimmed.count % 2 == 1 {
            line.isSeparator = true
            line.depth = (trimmed.count - 3) / 2
            lines.append(line)
            continue
        }
        var rest = Substring(trimmed)
        while rest.hasPrefix("--") {
            line.depth += 1
            rest = rest.dropFirst(2)
        }
        var title = rest
        if let bar = rest.lastIndex(of: "|"), let params = parseParams(rest[rest.index(after: bar)...]) {
            title = rest[..<bar]
            line.run = params["run"]
            line.confirm = params["confirm"]
            line.terminal = params["terminal"] == "true"
            line.refresh = params["refresh"] == "true"
            line.disabled = params["disabled"] == "true"
            line.color = params["color"]
            line.sfimage = params["sfimage"]
            line.tooltip = params["tooltip"]
        }
        line.title = title.trimmingCharacters(in: .whitespaces)
        lines.append(line)
    }
    return lines
}

public struct MenuNode: Equatable {
    public var line: MenuLine
    public var children: [MenuNode]
}

/// Nests lines by depth: a deeper line is a child of the nearest shallower line above it.
public func menuTree(_ lines: [MenuLine]) -> [MenuNode] {
    func build(_ i: inout Int, depth: Int) -> [MenuNode] {
        var nodes: [MenuNode] = []
        while i < lines.count, lines[i].depth >= depth {
            if lines[i].depth > depth, !nodes.isEmpty {
                nodes[nodes.count - 1].children += build(&i, depth: lines[i].depth)
            } else {
                nodes.append(MenuNode(line: lines[i], children: []))
                i += 1
            }
        }
        return nodes
    }
    var i = 0
    return build(&i, depth: 0)
}
