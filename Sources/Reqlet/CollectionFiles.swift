import AppKit
import ReqletCore
import UniformTypeIdentifiers

/// Export and import of collection files, using the standard save and open panels.
extension AppStore {
    /// Exports the given collections (all when nil). The save panel asks whether to include secret values.
    func exportCollections(_ ids: [UUID]? = nil) {
        let collections = ids.map { ids in library.collections.filter { ids.contains($0.id) } } ?? library.collections
        guard !collections.isEmpty else { return }

        let panel = NSSavePanel()
        panel.title = collections.count == 1 ? "Export “\(collections[0].name)”" : "Export Collections"
        panel.prompt = "Export"
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        let baseName = collections.count == 1 ? collections[0].name : "Reqlet Collections"
        panel.nameFieldStringValue = "\(baseName.replacingOccurrences(of: "/", with: "-")).reqlet.json"

        let includeSecrets = NSButton(checkboxWithTitle: "Include secret values", target: nil, action: nil)
        includeSecrets.state = .off
        let explanation = NSTextField(wrappingLabelWithString:
            "Tokens, API keys, cookies and passwords in headers and query parameters. When unchecked they're exported empty, so the file is safe to share.")
        explanation.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        explanation.textColor = .secondaryLabelColor
        explanation.preferredMaxLayoutWidth = 360
        let accessory = NSStackView(views: [includeSecrets, explanation])
        accessory.orientation = .vertical
        accessory.alignment = .leading
        accessory.spacing = 4
        accessory.edgeInsets = NSEdgeInsets(top: 10, left: 20, bottom: 10, right: 20)
        panel.accessoryView = accessory

        present(panel) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            do {
                let data = try CollectionTransfer.export(collections, includeSecrets: includeSecrets.state == .on)
                try data.write(to: url, options: .atomic)
            } catch {
                self?.alert = AppAlert(title: "Couldn't export", message: error.localizedDescription)
            }
        }
    }

    /// 导入 Reqlet / Postman 集合文件，或 Bruno 集合目录 / 单个 `.bru` 请求。
    func importCollections() {
        let panel = NSOpenPanel()
        panel.title = "Import Collections"
        panel.prompt = "Import"
        panel.message = "Choose Reqlet or Postman collection files, a Bruno collection folder, or a .bru request file."
        var types: [UTType] = [.json, .folder]
        if let bru = UTType(filenameExtension: "bru") { types.append(bru) }
        panel.allowedContentTypes = types
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.canChooseFiles = true

        present(panel) { [weak self] response in
            guard response == .OK else { return }
            self?.importCollections(from: panel.urls)
        }
    }

    func importCollections(from urls: [URL]) {
        var imported: [RequestCollection] = []
        var importedEnvironments: [RequestEnvironment] = []
        var notes: [String] = []
        var failures: [String] = []

        for url in urls {
            do {
                let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                if isDirectory {
                    // Bruno 集合是一个含 bruno.json 的目录。
                    let result = try BrunoImporter.importCollection(at: url)
                    imported.append(result.collection)
                    notes += result.notes
                    for environment in result.environments {
                        var candidate = environment
                        candidate.name = uniqueEnvironmentName(
                            candidate.name,
                            existing: environments.environments + importedEnvironments
                        )
                        importedEnvironments.append(candidate)
                    }
                } else if url.pathExtension.lowercased() == "bru" {
                    let result = try BrunoImporter.importRequest(at: url)
                    imported.append(result.collection)
                    notes += result.notes
                } else {
                    let result = try CollectionTransfer.importFile(try Data(contentsOf: url))
                    imported += result.collections
                    notes += result.notes
                }
            } catch {
                failures.append("\(url.lastPathComponent): \(error.localizedDescription)")
            }
        }

        if !imported.isEmpty {
            library.add(imported)
            persist(persistence.saveCollections(library))
            // Show what was just imported.
            UserDefaults.standard.set(SidebarMode.collections.rawValue, forKey: "sidebarSelection")
        }

        if !importedEnvironments.isEmpty {
            environments.environments.append(contentsOf: importedEnvironments)
            persist(persistence.saveEnvironments(environments))
        }

        let requestCount = imported.reduce(0) { $0 + $1.requests.count }
        var lines: [String] = []
        if !imported.isEmpty {
            lines.append("\(imported.count == 1 ? "1 collection" : "\(imported.count) collections") with \(requestCount == 1 ? "1 request" : "\(requestCount) requests").")
        }
        if !importedEnvironments.isEmpty {
            let count = importedEnvironments.count
            lines.append("\(count == 1 ? "1 environment" : "\(count) environments").")
        }
        lines += Array(Set(notes)).sorted()
        lines += failures
        alert = AppAlert(
            title: imported.isEmpty && importedEnvironments.isEmpty ? "Nothing was imported" : "Imported",
            message: lines.joined(separator: "\n\n")
        )
    }

    /// 同名环境追加 “ 2”、“ 3” 后缀，避免覆盖已有环境。
    private func uniqueEnvironmentName(_ raw: String, existing: [RequestEnvironment]) -> String {
        let base = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallback = base.isEmpty ? "Imported Environment" : base
        let names = Set(existing.map { $0.name.lowercased() })
        var candidate = fallback
        var suffix = 2
        while names.contains(candidate.lowercased()) {
            candidate = "\(fallback) \(suffix)"
            suffix += 1
        }
        return candidate
    }

    private func present(_ panel: NSSavePanel, completion: @escaping (NSApplication.ModalResponse) -> Void) {
        if let window = NSApp.keyWindow ?? NSApp.mainWindow {
            panel.beginSheetModal(for: window, completionHandler: completion)
        } else {
            completion(panel.runModal())
        }
    }
}
