import AppKit

/// The About window: the name, the version of this build, and where the project lives.
enum AboutPanel {
    static let website = "https://honghao.me/utility-tray/"
    static let source = "https://github.com/agate/utility-tray"

    /// The version the bundle was built with; a bare `swift run` has none.
    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "development build"
    }

    static func show() {
        let credits = NSMutableAttributedString()
        let center = NSMutableParagraphStyle()
        center.alignment = .center
        let base: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: center,
        ]
        func line(_ label: String, _ url: String, last: Bool = false) {
            credits.append(NSAttributedString(string: label + "\n", attributes: base))
            var link = base
            link[.link] = URL(string: url)
            credits.append(NSAttributedString(string: url, attributes: link))
            if !last { credits.append(NSAttributedString(string: "\n\n", attributes: base)) }
        }
        line("Website", website)
        line("Source and plugins", source, last: true)
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "Utility Tray",
            .applicationVersion: version,
            .version: "",
            .credits: credits,
        ])
    }
}
