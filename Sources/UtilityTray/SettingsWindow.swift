import AppKit
import SwiftUI
import UtilityTrayCore

final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let model: AppModel
    private var window: NSWindow?

    init(model: AppModel) {
        self.model = model
    }

    func show(_ tab: SettingsTab) {
        model.settingsTab = tab
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 940, height: 640),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            w.title = "Utility Tray"
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: SettingsView().environmentObject(model))
            w.center()
            w.setFrameAutosaveName("UtilityTraySettings")
            w.delegate = self
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

struct SettingsView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        TabView(selection: $model.settingsTab) {
            PluginsTab().tabItem { Label("Plugins", systemImage: "puzzlepiece.extension") }.tag(SettingsTab.plugins)
            PermissionsTab().tabItem { Label("Permissions", systemImage: "lock") }.tag(SettingsTab.permissions)
            CatalogTab().tabItem { Label("Get plugins", systemImage: "square.and.arrow.down") }.tag(SettingsTab.catalog)
            LogTab().tabItem { Label("Log", systemImage: "list.bullet.rectangle") }.tag(SettingsTab.log)
        }
        .padding(12)
        .frame(minWidth: 860, minHeight: 560)
    }
}

// MARK: Plugins

struct PluginsTab: View {
    @EnvironmentObject var model: AppModel
    @State private var error: String?

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                List(selection: $model.selectedPlugin) {
                    ForEach(model.plugins, id: \.id) { p in PluginRow(plugin: p).tag(Optional(p.id)) }
                }
                Divider()
                HStack(spacing: 2) {
                    Button(action: add) { Image(systemName: "plus").frame(width: 22, height: 18) }
                        .help("Add a one-command plugin").accessibilityLabel("Add a plugin")
                    Button(action: remove) { Image(systemName: "minus").frame(width: 22, height: 18) }
                        .help("Move the selected plugin to the Trash").accessibilityLabel("Remove the plugin")
                        .disabled(model.selectedPlugin == nil)
                    Spacer()
                    Button("Open folder") { NSWorkspace.shared.open(model.paths.plugins) }
                }
                .buttonStyle(.borderless)
                .padding(6)
            }
            .frame(width: 270)
            Divider()
            Group {
                if let id = model.selectedPlugin, let p = model.plugin(id) {
                    PluginDetail(plugin: p).id(p.id + p.identity)
                } else {
                    Text(model.plugins.isEmpty ? "No plugins yet. Click + to add one." : "Select a plugin.")
                        .foregroundColor(.secondary)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .alert("Utility Tray", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") {}
        } message: { Text(error ?? "") }
    }

    private func add() {
        do {
            model.selectedPlugin = try model.createSimple(
                SimplePlugin(name: "New command", command: "echo \"UTILITY_TRAY_STATUS: hello\"", schedule: nil, timeout: nil, confirm: false))
        } catch { self.error = error.localizedDescription }
    }

    private func remove() {
        guard let id = model.selectedPlugin, let p = model.plugin(id) else { return }
        guard model.confirm("Move “\(p.displayName)” to the Trash?", "Move to Trash") else { return }
        do {
            try model.trash(id)
            model.selectedPlugin = nil
        } catch { self.error = error.localizedDescription }
    }
}

struct PluginRow: View {
    @EnvironmentObject var model: AppModel
    let plugin: LoadedPlugin

    var body: some View {
        HStack(spacing: 8) {
            Toggle("", isOn: Binding(get: { model.active.contains(plugin.id) }, set: { model.setOn(plugin.id, $0) }))
                .toggleStyle(.checkbox).labelsHidden().disabled(plugin.manifest == nil)
                .accessibilityLabel("Enable \(plugin.displayName)")
            VStack(alignment: .leading, spacing: 1) {
                Text(plugin.displayName)
                Text(subtitle).font(.caption).foregroundColor(.secondary).lineLimit(1)
            }
            Spacer()
            if plugin.manifest != nil, !model.isTrusted(plugin.id) {
                Text("Review").font(.caption.weight(.semibold)).foregroundColor(.white)
                    .padding(.horizontal, 7).padding(.vertical, 2).background(Capsule().fill(Color.orange))
            }
        }
        .padding(.vertical, 2)
    }

    private var subtitle: String {
        guard let m = plugin.manifest else { return plugin.error ?? "cannot load" }
        if !plugin.missing.isEmpty { return "needs " + plugin.missing.joined(separator: ", ") }
        var parts: [String] = []
        if !m.actions.isEmpty { parts.append(m.actions.count == 1 ? "1 action" : "\(m.actions.count) actions") }
        for j in m.jobs.prefix(1) { parts.append(describeSchedule(j.schedule)) }
        if m.jobs.count > 1 { parts.append("+\(m.jobs.count - 1) jobs") }
        if m.menu != nil { parts.append("dynamic menu") }
        return parts.joined(separator: " · ")
    }
}

struct PluginDetail: View {
    @EnvironmentObject var model: AppModel
    let plugin: LoadedPlugin

    var body: some View {
        if let m = plugin.manifest, let simple = simplePlugin(from: m) {
            SimpleEditor(plugin: plugin, saved: simple)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Text(plugin.displayName).font(.title3.weight(.semibold))
                if let e = plugin.error {
                    Label(e, systemImage: "exclamationmark.triangle").foregroundColor(.red)
                } else {
                    Text("This plugin has several commands or a menu script, so it is edited as files.")
                        .foregroundColor(.secondary)
                }
                ScrollView {
                    Text(ReviewPrompt.filesText(plugin.folder))
                        .font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(8)
                }
                .background(Color(nsColor: .textBackgroundColor))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(nsColor: .separatorColor)))
                HStack {
                    Text(plugin.folder.path).font(.caption).foregroundColor(.secondary).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("Open folder") { NSWorkspace.shared.open(plugin.folder) }
                }
            }
            .padding(18)
        }
    }
}

private enum ScheduleKind: String, CaseIterable, Identifiable {
    case none = "None", daily = "Daily", every = "Every", cron = "Cron"
    var id: String { rawValue }
}

struct SimpleEditor: View {
    @EnvironmentObject var model: AppModel
    let plugin: LoadedPlugin
    let saved: SimplePlugin

    @State private var name = ""
    @State private var command = ""
    @State private var kind = ScheduleKind.none
    @State private var scheduleValue = ""
    @State private var timeout = ""
    @State private var confirm = false
    @State private var output: String?
    @State private var testing = false
    @State private var message: String?

    /// The form as a SimplePlugin.
    private var form: SimplePlugin {
        let value = scheduleValue.trimmingCharacters(in: .whitespaces)
        let schedule: String?
        switch kind {
        case .none: schedule = nil
        case .daily: schedule = "daily " + value
        case .every: schedule = "every " + value
        case .cron: schedule = value
        }
        let t = timeout.trimmingCharacters(in: .whitespaces)
        return SimplePlugin(name: name.trimmingCharacters(in: .whitespaces), command: command, schedule: schedule,
                            timeout: t.isEmpty ? nil : t, confirm: kind == .none && confirm)
    }

    private var key: String {
        guard let m = plugin.manifest else { return "" }
        return m.jobs.first.map { jobKey(pluginId: plugin.id, jobId: $0.id) } ?? actionKey(pluginId: plugin.id, index: 0)
    }

    var body: some View {
        let problem = validateSimple(form)
        VStack(alignment: .leading, spacing: 12) {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    Text("Name").gridColumnAlignment(.trailing)
                    TextField("Name", text: $name).frame(maxWidth: 320)
                }
                GridRow(alignment: .top) {
                    Text("Command")
                    TextEditor(text: $command).font(.system(size: 12, design: .monospaced)).frame(height: 64)
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color(nsColor: .separatorColor)))
                        .accessibilityLabel("Command")
                }
                GridRow {
                    Text("Schedule")
                    HStack {
                        Picker("Schedule", selection: $kind) {
                            ForEach(ScheduleKind.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.segmented).labelsHidden().frame(width: 250)
                        if kind != .none {
                            TextField(placeholder, text: $scheduleValue).frame(maxWidth: 180)
                        }
                    }
                }
                GridRow {
                    Text("Timeout")
                    HStack {
                        TextField(kind == .none ? "60s" : "30m", text: $timeout).frame(width: 80)
                        Text("e.g. 30s, 5m, 1h").font(.caption).foregroundColor(.secondary)
                    }
                }
                GridRow {
                    Text("Options")
                    Toggle("Ask before running", isOn: $confirm).disabled(kind != .none)
                }
                if let perms = plugin.manifest?.permissions, !perms.isEmpty {
                    GridRow {
                        Text("Needs")
                        Text(perms.joined(separator: ", ")).foregroundColor(.secondary)
                    }
                }
                GridRow(alignment: .top) {
                    Text("Test")
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 12) {
                            Button(testing ? "Running…" : "Run now", action: test).disabled(testing || command.isEmpty)
                            Text(model.lastText(key) ?? "Last: never").foregroundColor(.secondary)
                        }
                        if let output {
                            ScrollView {
                                Text(output).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(8)
                            }
                            .frame(maxHeight: 150)
                            .background(Color(nsColor: .textBackgroundColor))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(nsColor: .separatorColor)))
                        }
                    }
                }
            }
            Spacer(minLength: 0)
            HStack {
                Text(plugin.folder.path).font(.caption).foregroundColor(.secondary).lineLimit(1).truncationMode(.middle)
                Button("Open folder") { NSWorkspace.shared.open(plugin.folder) }.buttonStyle(.link)
                Spacer()
                if let text = problem ?? message {
                    Text(text).font(.caption).foregroundColor(problem == nil ? .secondary : .red).lineLimit(2)
                }
                Button("Revert") { load(saved); message = nil }.disabled(form == saved)
                Button("Save", action: save).keyboardShortcut("s").disabled(form == saved || problem != nil)
            }
        }
        .padding(18)
        .onAppear { load(saved) }
        // plugin.json changed on disk (another editor): show the file, never save a stale form over it.
        .onChange(of: saved) { load($0) }
    }

    private var placeholder: String {
        switch kind {
        case .daily: return "03:17 21:00"
        case .every: return "6h or 30m"
        default: return "0 9 * * 1-5"
        }
    }

    private func load(_ s: SimplePlugin) {
        name = s.name
        command = s.command
        timeout = s.timeout ?? ""
        confirm = s.confirm
        guard let schedule = s.schedule else { kind = .none; scheduleValue = ""; return }
        if schedule.hasPrefix("daily ") {
            kind = .daily
            scheduleValue = String(schedule.dropFirst(6))
        } else if schedule.hasPrefix("every ") {
            kind = .every
            scheduleValue = String(schedule.dropFirst(6))
        } else {
            kind = .cron
            scheduleValue = schedule
        }
    }

    private func save() {
        do {
            try model.saveSimple(plugin.id, form)
            message = "Saved."
        } catch { message = error.localizedDescription }
    }

    private func test() {
        let seconds = form.timeout.flatMap(parseDuration) ?? 60
        testing = true
        output = nil
        let started = model.testRun(plugin.id, command: command, timeout: seconds) { o, kind in
            testing = false
            var text = o.stdout
            if !o.stderr.isEmpty { text += (text.isEmpty || text.hasSuffix("\n") ? "" : "\n") + o.stderr }
            text += (text.isEmpty || text.hasSuffix("\n") ? "" : "\n")
                + (o.timedOut ? "timed out" : "exit \(o.exitCode)") + String(format: " · %.1fs", o.duration)
            output = text
        }
        if started != .started {
            testing = false
            output = started == .busy ? "Still running from the last test."
                : "Not run: review and switch on this plugin first."
        }
    }
}
