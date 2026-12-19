import AppKit
import SwiftUI
import UtilityTrayCore

struct CatalogTab: View {
    @EnvironmentObject var model: AppModel
    @State private var index: CatalogIndex?
    @State private var error: String?
    @State private var loading = false
    @State private var selected: String?
    /// The files of the selected plugin, exactly as downloaded: what is shown is what gets installed.
    @State private var files: [String: Data] = [:]
    @State private var filesFor: String?
    @State private var filesError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Plugins from \(model.catalogBaseURL)").font(.caption).foregroundColor(.secondary)
                    .lineLimit(1).truncationMode(.middle)
                Spacer()
                Button(loading ? "Loading…" : "Reload", action: load).disabled(loading)
            }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle").foregroundColor(.red)
            }
            HStack(spacing: 0) {
                List(selection: $selected) {
                    ForEach(index?.plugins ?? []) { p in
                        VStack(alignment: .leading, spacing: 1) {
                            HStack {
                                Text(p.name)
                                if model.isInstalled(p.id) { Text("Installed").font(.caption).foregroundColor(.secondary) }
                            }
                            Text(p.description ?? "").font(.caption).foregroundColor(.secondary).lineLimit(2)
                        }
                        .tag(Optional(p.id))
                    }
                }
                .frame(width: 300)
                Divider()
                detail.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(nsColor: .separatorColor)))
        }
        .padding(8)
        .onAppear { if index == nil { load() } }
        .onChange(of: selected) { _ in loadFiles() }
    }

    @ViewBuilder private var detail: some View {
        if let p = index?.plugins.first(where: { $0.id == selected }) {
            VStack(alignment: .leading, spacing: 8) {
                Text(p.name).font(.title3.weight(.semibold))
                Text([p.author.map { "by \($0)" }, p.version.map { "version \($0)" }].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundColor(.secondary)
                Text("Says it needs: " + ((p.permissions ?? []).isEmpty ? "no privacy permissions" : (p.permissions ?? []).joined(separator: ", "))
                     + ((p.requires ?? []).isEmpty ? "" : " · commands: " + (p.requires ?? []).joined(separator: ", ")))
                ScrollView {
                    Text(filesText(p)).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(8)
                }
                .background(Color(nsColor: .textBackgroundColor))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(nsColor: .separatorColor)))
                HStack {
                    Text("An installed plugin runs with every permission you have given Utility Tray. Read its files first.")
                        .font(.caption).foregroundColor(.secondary)
                    Spacer()
                    Button(model.isInstalled(p.id) ? "Installed" : "Install") { install(p) }
                        .disabled(model.isInstalled(p.id) || filesFor != p.id || filesError != nil || !allText(p))
                }
            }
            .padding(14)
        } else {
            Text(index == nil ? (loading ? "Loading…" : "No catalog loaded.") : "Select a plugin to read its files.")
                .foregroundColor(.secondary)
        }
    }

    /// Only what can be read here can be installed.
    private func allText(_ p: CatalogPlugin) -> Bool {
        p.files.allSatisfy { f in files[f.path].map { String(data: $0, encoding: .utf8) != nil } ?? false }
    }

    private func filesText(_ p: CatalogPlugin) -> String {
        if let filesError { return filesError }
        guard filesFor == p.id else { return "Loading files…" }
        return p.files.map { f in
            "━━ \(f.path) ━━\n" + (files[f.path].flatMap { String(data: $0, encoding: .utf8) } ?? "(not text: this plugin cannot be installed from here)") + "\n"
        }.joined(separator: "\n")
    }

    private func fetch(_ url: URL, done: @escaping (Result<Data, Error>) -> Void) {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("UtilityTray", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: request) { data, response, err in
            DispatchQueue.main.async {
                if let err { return done(.failure(err)) }
                guard let http = response as? HTTPURLResponse, http.statusCode == 200, let data, data.count <= 1_000_000 else {
                    return done(.failure(CocoaError(.fileReadUnknown)))
                }
                done(.success(data))
            }
        }.resume()
    }

    private func load() {
        guard let url = catalogIndexURL(base: model.catalogBaseURL) else {
            error = "The catalog address must start with https://"
            return
        }
        loading = true
        error = nil
        fetch(url) { result in
            loading = false
            switch result {
            case .success(let data):
                do { index = try decodeCatalog(data) } catch { self.error = "The catalog could not be read." }
            case .failure:
                error = "Could not load the catalog. Check the network, or the address in ~/.config/utility-tray/settings.json."
            }
        }
    }

    private func loadFiles() {
        files = [:]
        filesFor = nil
        filesError = nil
        guard let p = index?.plugins.first(where: { $0.id == selected }) else { return }
        let base = model.catalogBaseURL
        var pending = p.files.count
        var got: [String: Data] = [:]
        var failed = false
        if pending == 0 { filesError = "This plugin lists no files."; return }
        for f in p.files {
            guard let url = catalogFileURL(base: base, pluginId: p.id, path: f.path) else {
                filesError = "Unsafe file path in the catalog: \(f.path)"
                return
            }
            fetch(url) { result in
                guard selected == p.id else { return }
                if case .success(let data) = result { got[f.path] = data } else { failed = true }
                pending -= 1
                if pending == 0 {
                    if failed { filesError = "Could not download this plugin's files." } else { files = got; filesFor = p.id }
                }
            }
        }
    }

    private func install(_ p: CatalogPlugin) {
        do {
            try model.install(p, files: files)
            model.selectedPlugin = p.id
        } catch {
            filesError = "Could not install: \(error.localizedDescription)"
        }
    }
}
