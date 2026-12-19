import AppKit
import SwiftUI
import UtilityTrayCore

struct LogTab: View {
    @EnvironmentObject var model: AppModel
    @State private var runs: [LogRun] = []
    @State private var selected: Int?
    @State private var failuresOnly = false

    private var shown: [LogRun] { failuresOnly ? runs.filter { $0.kind != "ok" && $0.kind != "skipped" } : runs }

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Toggle("Failures only", isOn: $failuresOnly)
                Spacer()
                Button("Reload", action: reload)
                Button("Open raw log") { NSWorkspace.shared.open(model.paths.logFile) }
                    .disabled(!FileManager.default.fileExists(atPath: model.paths.logFile.path))
            }
            HStack(spacing: 0) {
                List(selection: $selected) {
                    ForEach(shown) { r in
                        HStack {
                            Image(systemName: icon(r.kind)).foregroundColor(color(r.kind)).accessibilityLabel(r.kind)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(r.title)
                                Text("\(when(r.startedAt)) · \(r.reason)" + (r.duration.map { " · \($0)" } ?? ""))
                                    .font(.caption).foregroundColor(.secondary)
                            }
                        }
                        .tag(Optional(r.id))
                    }
                }
                .frame(width: 320)
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        if let r = shown.first(where: { $0.id == selected }) {
                            Text("\(r.pluginId) · \(r.kind)" + (r.exitCode.map { " · exit \($0)" } ?? ""))
                                .font(.caption).foregroundColor(.secondary).padding(.bottom, 4)
                            if r.lines.isEmpty { Text("No output.").foregroundColor(.secondary) }
                            ForEach(Array(r.lines.enumerated()), id: \.offset) { _, l in
                                Text(l.text.isEmpty ? " " : l.text).font(.system(size: 11, design: .monospaced))
                                    .foregroundColor(l.isError ? .red : .primary).textSelection(.enabled)
                            }
                        } else {
                            Text(runs.isEmpty ? "Nothing has run yet." : "Select a run.").foregroundColor(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(nsColor: .separatorColor)))
        }
        .padding(8)
        .onAppear(perform: reload)
        .onChange(of: model.running) { _ in reload() }
    }

    private func reload() {
        // The last megabyte is plenty for 300 runs.
        guard let h = try? FileHandle(forReadingFrom: model.paths.logFile) else { runs = []; return }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        try? h.seek(toOffset: size > 1_000_000 ? size - 1_000_000 : 0)
        runs = parseLogRuns(String(decoding: (try? h.readToEnd()) ?? Data(), as: UTF8.self))
        if selected == nil || !runs.contains(where: { $0.id == selected }) { selected = runs.first?.id }
    }

    private func icon(_ kind: String) -> String {
        switch kind {
        case "ok": return "checkmark.circle.fill"
        case "skipped": return "minus.circle"
        case "running": return "clock"
        default: return "xmark.octagon.fill"
        }
    }

    private func color(_ kind: String) -> Color {
        switch kind {
        case "ok": return .green
        case "skipped", "running": return .secondary
        default: return .red
        }
    }

    private func when(_ iso: String) -> String {
        guard let d = ISO8601DateFormatter().date(from: iso) else { return iso }
        return RelativeDay.string(d)
    }
}
