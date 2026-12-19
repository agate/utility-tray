import Foundation
import UserNotifications

/// Posts notifications. Authorization is requested only before the first one, never at launch.
final class Notifier {
    private enum Phase { case notAsked, asking, ready }
    private var phase = Phase.notAsked
    private var waiting: [String] = []

    func post(_ body: String) {
        // Outside an .app bundle (swift run) the notification center is unavailable.
        guard Bundle.main.bundleIdentifier != nil else {
            NSLog("Utility Tray: %@", body)
            return
        }
        switch phase {
        case .ready:
            send(body)
        case .asking:
            waiting.append(body)
        case .notAsked:
            phase = .asking
            waiting.append(body)
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in
                DispatchQueue.main.async {
                    self.phase = .ready
                    self.waiting.forEach(self.send)
                    self.waiting = []
                }
            }
        }
    }

    private func send(_ body: String) {
        let c = UNMutableNotificationContent()
        c.title = "Utility Tray"
        c.body = body
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
    }
}
