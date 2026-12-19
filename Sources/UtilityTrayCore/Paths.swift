import Foundation

/// Every place Utility Tray reads or writes, derived from one home folder (tests pass a temp one).
public struct Paths: Equatable {
    public let home: URL
    /// Installed plugins: one folder per plugin.
    public let plugins: URL
    public let appSupport: URL
    /// Trusted plugin ids and last results.
    public let stateFile: URL
    /// Parent of the per-plugin writable folders.
    public let data: URL
    public let logFile: URL

    public init(home: URL) {
        self.home = home
        plugins = home.appendingPathComponent(".config/utility-tray/plugins", isDirectory: true)
        appSupport = home.appendingPathComponent("Library/Application Support/UtilityTray", isDirectory: true)
        stateFile = appSupport.appendingPathComponent("state.json")
        data = appSupport.appendingPathComponent("data", isDirectory: true)
        logFile = home.appendingPathComponent("Library/Logs/UtilityTray/utility-tray.log")
    }

    /// The writable folder handed to a plugin's runs as UTILITY_TRAY_DATA_DIR.
    public func dataDir(for id: String) -> URL {
        data.appendingPathComponent(id, isDirectory: true)
    }
}
