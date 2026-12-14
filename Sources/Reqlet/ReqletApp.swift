import AppKit
import ReqletCore
import SwiftUI

@MainActor
@main
struct ReqletApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var store = AppStore()
    @AppStorage(SettingsKey.appearance) private var appearance = AppearanceSetting.system

    var body: some Scene {
        Window("Reqlet", id: "main") {
            ContentView(store: store)
                .frame(minWidth: 940, minHeight: 600)
                .onChange(of: appearance, initial: true) { appearance.apply() }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    store.saveTabs()
                }
        }
        .defaultSize(width: 1280, height: 820)
        // 顶部栏改为自绘：隐藏原生标题栏，只保留红绿灯。
        .windowStyle(.hiddenTitleBar)
        .commands { ReqletCommands(store: store) }

        Settings {
            SettingsView(store: store)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Needed when launched as a bare executable (`swift run`) rather than a .app bundle.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(windowDidBecomeKey(_:)),
            name: NSWindow.didBecomeKeyNotification,
            object: nil
        )
        if let window = NSApp.keyWindow {
            enableTextUndo(in: window)
        }
        IdleCaretGuard.shared.start()
    }

    /// SwiftUI TextField 会复用窗口的 field editor，但其撤销栈默认关闭。
    /// 每个窗口激活时开启一次，普通表单、sheet、设置页和弹窗即可统一支持撤销/重做。
    @objc private func windowDidBecomeKey(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        enableTextUndo(in: window)
    }

    private func enableTextUndo(in window: NSWindow) {
        guard let editor = window.fieldEditor(true, for: nil) as? NSTextView else { return }
        editor.allowsUndo = true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@MainActor
struct ReqletCommands: Commands {
    @Bindable var store: AppStore
    @AppStorage(SettingsKey.appearance) private var appearance = AppearanceSetting.system
    private static let recentLimit = 15

    /// Most recent first, one item per method + URL.
    private static func recentEntries(_ history: [HistoryEntry]) -> [HistoryEntry] {
        var seen = Set<String>()
        var result: [HistoryEntry] = []
        for entry in history where result.count < recentLimit {
            if seen.insert("\(entry.spec.method.rawValue) \(entry.spec.url)").inserted { result.append(entry) }
        }
        return result
    }

    /// "GET  api.example.com/users/42", shortened in the middle so the menu stays narrow.
    /// The query string is left out: it often carries tokens, and menus can't hide them.
    private static func menuTitle(for entry: HistoryEntry) -> String {
        var target = String(entry.spec.url.prefix { $0 != "?" && $0 != "#" })
        for scheme in ["https://", "http://"] where target.hasPrefix(scheme) {
            target.removeFirst(scheme.count)
        }
        if target.count > 70 { target = "\(target.prefix(45))…\(target.suffix(24))" }
        return "\(entry.spec.method.rawValue)  \(target)"
    }

    var body: some Commands {
        CommandGroup(after: .sidebar) {
            Picker("Appearance", selection: $appearance) {
                ForEach(AppearanceSetting.allCases) { option in
                    Text(option.title).tag(option)
                }
            }
            Picker("Group History By", selection: $store.historyGrouping) {
                ForEach(HistoryGrouping.allCases) { option in
                    Text(option.title).tag(option)
                }
            }
        }
        CommandMenu("History") {
            Button("Reopen Closed Tab") { store.reopenClosedTab() }
                .keyboardShortcut("t", modifiers: [.command, .shift])
                .disabled(store.closedTabs.isEmpty)
            Section("Recent Requests") {
                if store.history.isEmpty {
                    Text("No Requests Yet")
                }
                ForEach(Self.recentEntries(store.history)) { entry in
                    Button(Self.menuTitle(for: entry)) { store.open(entry.spec) }
                }
            }
            Divider()
            Button("Clear History…") { store.isConfirmingClearHistory = true }
                .disabled(store.history.isEmpty)
        }
        CommandGroup(replacing: .newItem) {
            Button("New Tab") { store.newTab() }
                .keyboardShortcut("t")
            Button("Close Tab") { store.closeSelectedTab() }
                .keyboardShortcut("w")
            Divider()
            Button("Save") { store.saveSelected() }
                .keyboardShortcut("s")
                .disabled(
                    store.selectedRequestTab == nil
                        || (store.selectedRequestTab?.savedRequestID != nil
                            && store.selectedRequestTab?.hasUnsavedChanges == false)
                )
            Button("Save As…") { store.saveSelectedAs() }
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .disabled(store.selectedRequestTab == nil)
            Divider()
            // ⌘1…⌘9 按标签栏顺序切换。
            ForEach(Array(store.tabs.prefix(9).enumerated()), id: \.element.id) { index, tab in
                Button("\(index + 1)  \(tab.title)") { store.selectTab(at: index) }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
                    .disabled(store.selectedTabID == tab.id)
            }
            Divider()
            Button("Import cURL from Clipboard") { store.importCurlFromClipboard() }
                .keyboardShortcut("v", modifiers: [.command, .shift])
            Divider()
            Button("Import Reqlet, Postman or Bruno…") { store.importCollections() }
            Button("Export All Collections…") { store.exportCollections() }
                .disabled(store.library.isEmpty)
        }
        CommandMenu("Environment") {
            Button("No Environment") { store.selectEnvironment(nil) }
                .disabled(store.environments.activeID == nil)
            if !store.environments.environments.isEmpty {
                Divider()
            }
            ForEach(store.environments.environments) { environment in
                Button(environment.name.isEmpty ? "Untitled" : environment.name) {
                    store.selectEnvironment(environment.id)
                }
                .disabled(store.environments.activeID == environment.id)
            }
            Divider()
            Button("Manage Environments…") { store.openEnvironmentManager() }
                .keyboardShortcut("e", modifiers: [.command, .shift])
        }
        CommandMenu("Request") {
            Button("Send") { store.sendSelected() }
                .keyboardShortcut(.return)
                .disabled(store.selectedRequestTab?.spec.url.isEmpty ?? true)
            Button("Cancel") { store.selectedRequestTab?.cancel() }
                .keyboardShortcut(".")
                .disabled(!(store.selectedRequestTab?.isLoading ?? false))
            Divider()
            Button("Copy as cURL") {
                if let spec = store.selectedRequestTab?.spec { store.copyAsCurl(spec) }
            }
            .keyboardShortcut("c", modifiers: [.command, .shift])
            .disabled(store.selectedRequestTab == nil)
            Divider()
            Button("Next Tab") { store.selectTab(offset: 1) }
                .keyboardShortcut("]", modifiers: [.command, .shift])
            Button("Previous Tab") { store.selectTab(offset: -1) }
                .keyboardShortcut("[", modifiers: [.command, .shift])
        }
    }
}
