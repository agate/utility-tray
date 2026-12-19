import Foundation

public enum OutcomeKind: String {
    case ok, skipped, failed, timedOut
}

/// A timeout always counts as `timedOut`; otherwise the exit code decides.
public func classify(_ o: RunOutcome, okExitCodes: [Int32] = [0], skipExitCodes: [Int32] = []) -> OutcomeKind {
    if o.timedOut { return .timedOut }
    if okExitCodes.contains(o.exitCode) { return .ok }
    if skipExitCodes.contains(o.exitCode) { return .skipped }
    return .failed
}

public let statusMarker = "UTILITY_TRAY_STATUS:"

/// The text after the last `UTILITY_TRAY_STATUS:` line, trimmed; nil if there is none or it is empty.
public func statusText(fromStdout s: String) -> String? {
    let line = s.split(separator: "\n", omittingEmptySubsequences: true).last { $0.hasPrefix(statusMarker) }
    guard let line else { return nil }
    let text = line.dropFirst(statusMarker.count).trimmingCharacters(in: .whitespaces)
    return text.isEmpty ? nil : text
}
