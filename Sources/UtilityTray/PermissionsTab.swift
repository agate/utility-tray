import AppKit
import AVFoundation
import Combine
import Contacts
import CoreBluetooth
import CoreLocation
import EventKit
import Photos
import SwiftUI
import UserNotifications
import UtilityTrayCore

enum PermissionStatus {
    case allowed, notAsked, denied, off, unknown

    var label: String {
        switch self {
        case .allowed: return "Allowed"
        case .notAsked: return "Not asked yet"
        case .denied: return "Denied"
        case .off: return "Off"
        case .unknown: return "Can’t check"
        }
    }

    var color: Color {
        switch self {
        case .allowed: return .green
        case .denied: return .red
        case .off: return .orange
        default: return .secondary
        }
    }
}

/// One row of the permissions view.
struct PermissionItem: Identifiable {
    let id: String
    let name: String
    /// What plugins write in `permissions` for this one.
    let names: [String]
    /// The System Settings > Privacy & Security pane.
    let pane: String
    let status: () -> PermissionStatus
    /// Triggers the macOS prompt; nil when there is none.
    let request: (() -> Void)?
}

/// Holds what must outlive a request (a Bluetooth or location manager is dropped mid-prompt otherwise).
final class PermissionCenter: ObservableObject {
    @Published var notifications = PermissionStatus.unknown
    @Published var tick = 0
    private var bluetooth: CBCentralManager?
    private let location = CLLocationManager()
    private let events = EKEventStore()

    private static func privacy(_ anchor: String) -> String {
        "x-apple.systempreferences:com.apple.preference.security?\(anchor)"
    }

    private static func tcc<T: RawRepresentable>(_ s: T, allowed: [T], notAsked: T) -> PermissionStatus where T.RawValue == Int {
        if allowed.contains(where: { $0.rawValue == s.rawValue }) { return .allowed }
        return s.rawValue == notAsked.rawValue ? .notAsked : .denied
    }

    func refresh() {
        guard Bundle.main.bundleIdentifier != nil else { return }
        UNUserNotificationCenter.current().getNotificationSettings { s in
            DispatchQueue.main.async {
                switch s.authorizationStatus {
                case .authorized, .provisional: self.notifications = .allowed
                case .notDetermined: self.notifications = .notAsked
                default: self.notifications = .denied
                }
                self.tick += 1
            }
        }
    }

    private func later() { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.refresh() } }

    /// Reading a folder is what makes macOS ask for it.
    private func touch(_ url: URL) {
        DispatchQueue.global().async {
            _ = try? FileManager.default.contentsOfDirectory(atPath: url.path)
            DispatchQueue.main.async { self.tick += 1 }
        }
    }

    lazy var items: [PermissionItem] = {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [
            PermissionItem(id: "bluetooth", name: "Bluetooth", names: ["bluetooth"], pane: Self.privacy("Privacy_Bluetooth"),
                           status: { Self.tcc(CBCentralManager.authorization, allowed: [.allowedAlways], notAsked: .notDetermined) },
                           request: { [unowned self] in self.bluetooth = CBCentralManager(delegate: nil, queue: nil); self.later() }),
            PermissionItem(id: "notifications", name: "Notifications", names: ["notifications"],
                           pane: "x-apple.systempreferences:com.apple.Notifications-Settings.extension",
                           status: { [unowned self] in self.notifications },
                           request: { [unowned self] in
                               UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in self.refresh() }
                           }),
            PermissionItem(id: "cloud", name: "Cloud folders (Dropbox, iCloud Drive…)", names: ["dropbox", "cloud-storage", "file-provider", "icloud"],
                           pane: Self.privacy("Privacy_FilesAndFolders"), status: { .unknown },
                           request: { [unowned self] in
                               let cloud = home.appendingPathComponent("Library/CloudStorage")
                               for name in (try? FileManager.default.contentsOfDirectory(atPath: cloud.path)) ?? [] {
                                   self.touch(cloud.appendingPathComponent(name))
                               }
                           }),
            PermissionItem(id: "documents", name: "Documents folder", names: ["documents", "files"], pane: Self.privacy("Privacy_FilesAndFolders"),
                           status: { .unknown }, request: { [unowned self] in self.touch(home.appendingPathComponent("Documents")) }),
            PermissionItem(id: "desktop", name: "Desktop folder", names: ["desktop"], pane: Self.privacy("Privacy_FilesAndFolders"),
                           status: { .unknown }, request: { [unowned self] in self.touch(home.appendingPathComponent("Desktop")) }),
            PermissionItem(id: "downloads", name: "Downloads folder", names: ["downloads"], pane: Self.privacy("Privacy_FilesAndFolders"),
                           status: { .unknown }, request: { [unowned self] in self.touch(home.appendingPathComponent("Downloads")) }),
            PermissionItem(id: "calendar", name: "Calendar", names: ["calendar", "calendars"], pane: Self.privacy("Privacy_Calendars"),
                           status: { Self.eventStatus(.event) },
                           request: { [unowned self] in self.requestEvents(.event) }),
            PermissionItem(id: "reminders", name: "Reminders", names: ["reminders"], pane: Self.privacy("Privacy_Reminders"),
                           status: { Self.eventStatus(.reminder) },
                           request: { [unowned self] in self.requestEvents(.reminder) }),
            PermissionItem(id: "contacts", name: "Contacts", names: ["contacts"], pane: Self.privacy("Privacy_Contacts"),
                           status: { Self.tcc(CNContactStore.authorizationStatus(for: .contacts), allowed: [.authorized], notAsked: .notDetermined) },
                           request: { [unowned self] in CNContactStore().requestAccess(for: .contacts) { _, _ in self.refresh() } }),
            PermissionItem(id: "camera", name: "Camera", names: ["camera"], pane: Self.privacy("Privacy_Camera"),
                           status: { Self.tcc(AVCaptureDevice.authorizationStatus(for: .video), allowed: [.authorized], notAsked: .notDetermined) },
                           request: { [unowned self] in AVCaptureDevice.requestAccess(for: .video) { _ in self.refresh() } }),
            PermissionItem(id: "microphone", name: "Microphone", names: ["microphone"], pane: Self.privacy("Privacy_Microphone"),
                           status: { Self.tcc(AVCaptureDevice.authorizationStatus(for: .audio), allowed: [.authorized], notAsked: .notDetermined) },
                           request: { [unowned self] in AVCaptureDevice.requestAccess(for: .audio) { _ in self.refresh() } }),
            PermissionItem(id: "location", name: "Location", names: ["location"], pane: Self.privacy("Privacy_LocationServices"),
                           status: { [unowned self] in
                               switch self.location.authorizationStatus {
                               case .authorizedAlways, .authorized: return .allowed
                               case .notDetermined: return .notAsked
                               default: return .denied
                               }
                           },
                           request: { [unowned self] in self.location.requestWhenInUseAuthorization(); self.later() }),
            PermissionItem(id: "photos", name: "Photos", names: ["photos"], pane: Self.privacy("Privacy_Photos"),
                           status: { Self.tcc(PHPhotoLibrary.authorizationStatus(for: .readWrite), allowed: [.authorized, .limited], notAsked: .notDetermined) },
                           request: { [unowned self] in PHPhotoLibrary.requestAuthorization(for: .readWrite) { _ in self.refresh() } }),
            PermissionItem(id: "automation", name: "Automation (control other apps)", names: ["automation", "apple-events"],
                           pane: Self.privacy("Privacy_Automation"), status: { .unknown }, request: nil),
            PermissionItem(id: "accessibility", name: "Accessibility", names: ["accessibility"], pane: Self.privacy("Privacy_Accessibility"),
                           status: { AXIsProcessTrusted() ? .allowed : .off },
                           request: { [unowned self] in
                               _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
                               self.later()
                           }),
            PermissionItem(id: "screen", name: "Screen Recording", names: ["screen-recording"], pane: Self.privacy("Privacy_ScreenCapture"),
                           status: { CGPreflightScreenCaptureAccess() ? .allowed : .off },
                           request: { [unowned self] in _ = CGRequestScreenCaptureAccess(); self.later() }),
            PermissionItem(id: "fda", name: "Full Disk Access", names: ["full-disk-access"], pane: Self.privacy("Privacy_AllFiles"),
                           status: {
                               // Only an app with Full Disk Access can open the privacy database.
                               let db = home.appendingPathComponent("Library/Application Support/com.apple.TCC/TCC.db")
                               guard let h = try? FileHandle(forReadingFrom: db) else { return .off }
                               try? h.close()
                               return .allowed
                           }, request: nil),
        ]
    }()

    private static func eventStatus(_ type: EKEntityType) -> PermissionStatus {
        let s = EKEventStore.authorizationStatus(for: type)
        if s == .notDetermined { return .notAsked }
        if s == .denied || s == .restricted { return .denied }
        return .allowed   // authorized, full access or write-only
    }

    private func requestEvents(_ type: EKEntityType) {
        if #available(macOS 14.0, *) {
            if type == .event {
                events.requestFullAccessToEvents { _, _ in self.refresh() }
            } else {
                events.requestFullAccessToReminders { _, _ in self.refresh() }
            }
        } else {
            events.requestAccess(to: type) { _, _ in self.refresh() }
        }
    }
}

struct PermissionsTab: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var center = PermissionCenter()
    private let timer = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Every permission is declared, none is allowed until you say so. macOS asks the first time a plugin uses one, or when you click Request.")
                .foregroundColor(.secondary)
            List(center.items) { item in
                let status = item.status()
                HStack {
                    Text(item.name).frame(width: 260, alignment: .leading)
                    Text(status.label).font(.caption.weight(.semibold)).foregroundColor(status.color)
                        .frame(width: 110, alignment: .leading)
                    Text(usedBy(item)).foregroundColor(.secondary).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                    if let request = item.request, status == .notAsked || status == .unknown || status == .off {
                        Button("Request", action: request)
                    }
                    Button("Open System Settings") {
                        if let url = URL(string: item.pane) { NSWorkspace.shared.open(url) }
                    }
                }
                .padding(.vertical, 2)
            }
            .id(center.tick)
            Text("Denied or off: Open System Settings, find Utility Tray, switch it on. Full Disk Access and Automation have no prompt of their own: Full Disk Access is switched on there, and Automation asks the first time a plugin controls another app.")
                .font(.caption).foregroundColor(.secondary)
        }
        .padding(8)
        .onAppear { center.refresh() }
        .onReceive(timer) { _ in center.refresh() }
    }

    private func usedBy(_ item: PermissionItem) -> String {
        model.plugins.filter { p in
            (p.manifest?.permissions ?? []).contains { item.names.contains($0.lowercased()) }
        }.map(\.displayName).joined(separator: ", ")
    }
}
