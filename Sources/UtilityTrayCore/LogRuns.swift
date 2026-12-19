import Foundation

public struct LogLine: Equatable {
    public var isError: Bool
    public var text: String
    public init(isError: Bool, text: String) {
        self.isError = isError
        self.text = text
    }
}

/// One run read back from the log file (see `RunLog`).
public struct LogRun: Equatable, Identifiable {
    public var id: Int
    public var startedAt: String
    public var pluginId: String
    public var title: String
    public var reason: String
    /// "ok", "skipped", "failed", "timedOut"; "running" when the log has no end line for it.
    public var kind: String
    public var exitCode: Int32?
    public var duration: String?
    public var lines: [LogLine]
}

/// The runs in a log, newest first, at most `limit`.
public func parseLogRuns(_ text: String, limit: Int = 300) -> [LogRun] {
    var runs: [LogRun] = []
    var open: LogRun?
    func close() {
        if let r = open { runs.append(r) }
        open = nil
    }
    for raw in text.split(separator: "\n", omittingEmptySubsequences: true) {
        if raw.hasPrefix("  | ") || raw == "  |" {
            open?.lines.append(LogLine(isError: false, text: String(raw.dropFirst(4))))
            continue
        }
        if raw.hasPrefix("  ! ") || raw == "  !" {
            open?.lines.append(LogLine(isError: true, text: String(raw.dropFirst(4))))
            continue
        }
        let w = raw.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: false)
        guard w.count == 4 else { continue }
        if w[1] == "start" {
            close()
            // rest: "Title with spaces" (reason)
            let rest = w[3]
            guard rest.hasPrefix("\""), let paren = rest.range(of: "\" (", options: .backwards), rest.hasSuffix(")") else { continue }
            let title = rest[rest.index(after: rest.startIndex)..<paren.lowerBound]
            let reason = rest[paren.upperBound..<rest.index(before: rest.endIndex)]
            open = LogRun(id: runs.count, startedAt: String(w[0]), pluginId: String(w[2]), title: String(title),
                          reason: String(reason), kind: "running", exitCode: nil, duration: nil, lines: [])
        } else if w[1] == "end", var r = open, r.pluginId == w[2] {
            // rest: kind exit N in 1.2s
            let f = w[3].split(separator: " ")
            if f.count == 5, f[1] == "exit", f[3] == "in" {
                r.kind = String(f[0])
                r.exitCode = Int32(f[2])
                r.duration = String(f[4])
            }
            open = r
            close()
        }
    }
    close()
    return Array(runs.reversed().prefix(limit))
}
