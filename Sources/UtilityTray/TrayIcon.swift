import AppKit

/// The menu bar icon: a tray with a small plus above it, drawn as a template image so macOS tints it.
enum TrayIcon {
    /// `warning`: a job's last run failed; the plus becomes an exclamation mark.
    static func image(warning: Bool = false) -> NSImage {
        let img = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            NSColor.black.setStroke()
            let s: CGFloat = 18.0 / 16.0
            func p(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: x * s, y: y * s) }
            let tray = NSBezierPath()
            tray.move(to: p(2, 9.5)); tray.line(to: p(5.2, 9.5)); tray.line(to: p(6.2, 11.3))
            tray.line(to: p(9.8, 11.3)); tray.line(to: p(10.8, 9.5)); tray.line(to: p(14, 9.5))
            tray.line(to: p(14, 13.5)); tray.line(to: p(2, 13.5)); tray.close()
            let sides = NSBezierPath()
            sides.move(to: p(3.5, 9.5)); sides.line(to: p(5, 3.5)); sides.line(to: p(11, 3.5)); sides.line(to: p(12.5, 9.5))
            let plus = NSBezierPath()
            if warning {
                plus.move(to: p(8, 4.6)); plus.line(to: p(8, 7.0)); plus.move(to: p(8, 8.4)); plus.line(to: p(8, 8.5))
            } else {
                plus.move(to: p(8, 5.2)); plus.line(to: p(8, 7.8)); plus.move(to: p(6.7, 6.5)); plus.line(to: p(9.3, 6.5))
            }
            for path in [tray, sides, plus] {
                path.lineWidth = 1.4
                path.lineJoinStyle = .round
                path.lineCapStyle = .round
                path.stroke()
            }
            return true
        }
        img.isTemplate = true
        img.accessibilityDescription = warning ? "Utility Tray: a job failed" : "Utility Tray"
        return img
    }
}
