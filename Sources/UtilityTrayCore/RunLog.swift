import Foundation

/// Appends one block per run to a text file, keeping one older file (`.1`) once it grows past `maxBytes`.
public final class RunLog {
    public let url: URL
    private let maxBytes: Int
    private let lock = NSLock()
    private let clock: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        f.timeZone = .current
        return f
    }()

    public init(url: URL, maxBytes: Int = 5_000_000) {
        self.url = url
        self.maxBytes = maxBytes
    }

    public func record(pluginId: String, title: String, reason: String, outcome: RunOutcome, kind: OutcomeKind,
                       finishedAt end: Date = Date()) {
        let start = end.addingTimeInterval(-outcome.duration)
        var text = "\(clock.string(from: start)) start \(pluginId) \"\(title)\" (\(reason))\n"
        for line in lines(outcome.stdout) { text += "  | \(line)\n" }
        for line in lines(outcome.stderr) { text += "  ! \(line)\n" }
        text += "\(clock.string(from: end)) end \(pluginId) \(kind.rawValue) exit \(outcome.exitCode) in "
            + String(format: "%.1fs", outcome.duration) + "\n"
        lock.lock()
        defer { lock.unlock() }
        append(Data(text.utf8))
    }

    private func lines(_ s: String) -> [Substring] {
        var ls = s.split(separator: "\n", omittingEmptySubsequences: false)
        if ls.last == "" { ls.removeLast() }
        return ls
    }

    private func append(_ data: Data) {
        let fm = FileManager.default
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let size = (try? fm.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue, size > maxBytes {
            let old = URL(fileURLWithPath: url.path + ".1")
            try? fm.removeItem(at: old)
            try? fm.moveItem(at: url, to: old)
        }
        if let h = try? FileHandle(forWritingTo: url) {
            defer { try? h.close() }
            _ = try? h.seekToEnd()
            try? h.write(contentsOf: data)
        } else {
            try? data.write(to: url)
        }
    }
}
