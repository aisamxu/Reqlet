import AppKit
import ReqletCore
import SwiftUI

struct ContentView: View {
    @Bindable var store: AppStore
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    /// "Github · Reqlet" for a saved request, else host and path of the open request.
    /// Never the query string: it often carries tokens, and window titles show up in
    /// Mission Control, the Window menu and screen sharing.
    private var windowSubtitle: String {
        guard let tab = store.selectedRequestTab else { return "" }
        if let collection = store.collection(for: tab), let name = tab.savedName {
            return "\(collection.name) · \(name)"
        }
        guard let host = tab.spec.hostLabel else { return "" }
        let path = tab.spec.urlSummary.path
        return path.isEmpty || path == "/" ? host : host + path
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            Sidebar(store: store)
                .navigationSplitViewColumnWidth(min: 220, ideal: 280, max: 420)
                // 侧边栏显示时隐藏系统自带的开关：用户可以直接拖分隔条收起，
                // 收起后由工具栏里的自定义 Show Sidebar 按钮恢复。
                .toolbar(removing: .sidebarToggle)
        } detail: {
            VStack(spacing: 0) {
                TabBar(store: store)
                Rectangle()
                    .fill(Theme.separator)
                    .frame(height: 1)
                if let tab = store.selectedTab {
                    RequestWorkspace(tab: tab, store: store)
                        .id(tab.id)
                }
            }
            .background(Theme.content)
            .toolbar {
                // 侧边栏显示时用户可以直接拖分隔条收起，所以隐藏系统开关；
                // 收起后再提供一个恢复按钮。
                if columnVisibility == .detailOnly {
                    ToolbarItem(placement: .navigation) {
                        Button {
                            withAnimation { columnVisibility = .all }
                        } label: {
                            Image(systemName: "sidebar.left")
                        }
                        .help("Show Sidebar")
                        .accessibilityLabel("Show Sidebar")
                    }
                }
                ToolbarItem(placement: .navigation) {
                    BrandTitle(subtitle: windowSubtitle)
                }
                // 把环境菜单和布局切换推到工具栏最右侧。
                ToolbarItem(placement: .automatic) {
                    Spacer()
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    EnvironmentMenu(store: store)
                    LayoutToggle()
                }
            }
            // 关闭确认挂在 detail 上，和下方“清空历史”的确认对话框分开，避免两个
            // confirmationDialog 同时修饰同一个视图。
            .confirmationDialog(
                "Save changes before closing?",
                isPresented: Binding(
                    get: { store.pendingCloseTabID != nil && !store.pendingCloseAfterSave },
                    set: { presented in
                        // Save 会先置位 pendingCloseAfterSave 再让对话框消失，此时不能当作取消。
                        if !presented, !store.pendingCloseAfterSave { store.cancelPendingClose() }
                    }
                )
            ) {
                Button("Save") { store.savePendingTabAndClose() }
                Button("Don't Save", role: .destructive) { store.closePendingTabWithoutSaving() }
                Button("Cancel", role: .cancel) { store.cancelPendingClose() }
            } message: {
                Text("This request has changes that haven't been saved to a collection.")
            }
        }
        // 原生标题栏/工具栏与内容区同为白色，不再显示系统材质。
        .toolbarBackground(Theme.chrome, for: .windowToolbar)
        .overlay(alignment: .top) {
            if let toast = store.toast {
                ToastView(text: toast.text)
                    .padding(.top, 10)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.18), value: store.toast)
        .alert(
            store.alert?.title ?? "",
            isPresented: Binding(get: { store.alert != nil }, set: { if !$0 { store.alert = nil } }),
            presenting: store.alert
        ) { _ in
            Button("OK") {}
        } message: { alert in
            Text(alert.message)
        }
        .sheet(item: $store.saveRequestTarget, onDismiss: { store.cancelPendingClose() }) { target in
            if let tab = store.tabs.first(where: { $0.id == target.tabID }) {
                SaveRequestSheet(store: store, tab: tab)
            }
        }
        .sheet(isPresented: $store.isManagingEnvironments) {
            EnvironmentManagerSheet(store: store)
        }
        .confirmationDialog("Clear all history?", isPresented: $store.isConfirmingClearHistory) {
            Button("Clear History", role: .destructive) { store.clearHistory() }
        } message: {
            Text("This removes all \(store.history.count) saved requests. It can't be undone.")
        }
        // ⌘V with a cURL command on the clipboard opens it as a request, wherever focus is.
        // Anything else pastes normally.
        .onLocalEvent(matching: .keyDown) { [store] event in
            let isCommandV = event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command
                && event.charactersIgnoringModifiers?.lowercased() == "v"
            guard isCommandV,
                  let text = NSPasteboard.general.string(forType: .string),
                  CurlParser.looksLikeCurl(text)
            else { return event }
            store.importCurl(text)
            return nil
        }
    }
}

/// 顶部品牌：应用图标 + 名称 + 当前请求的简短位置。
private struct BrandTitle: View {
    let subtitle: String

    var body: some View {
        HStack(spacing: 6) {
            if let icon = NSApp.applicationIconImage {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 17, height: 17)
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            }
            Text("Reqlet")
                .font(.system(size: 12, weight: .semibold))
            if !subtitle.isEmpty {
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 320)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// 顶部工具栏里的环境下拉，替代侧边栏原来的整行选择器。
struct EnvironmentMenu: View {
    @Bindable var store: AppStore

    private var activeVariableCount: Int {
        store.environments.active?.variables.filter {
            $0.isEnabled && !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }.count ?? 0
    }

    var body: some View {
        Menu {
            Button {
                store.selectEnvironment(nil)
            } label: {
                if store.environments.activeID == nil {
                    Label("No Environment", systemImage: "checkmark")
                } else {
                    Text("No Environment")
                }
            }
            if !store.environments.environments.isEmpty {
                Divider()
                ForEach(store.environments.environments) { environment in
                    Button {
                        store.selectEnvironment(environment.id)
                    } label: {
                        if environment.id == store.environments.activeID {
                            Label(environment.name, systemImage: "checkmark")
                        } else {
                            Text(environment.name)
                        }
                    }
                }
            }
            Divider()
            Button("Configure Environments…") { store.openEnvironmentManager() }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "globe")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                Text(store.activeEnvironmentName)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if activeVariableCount > 0 {
                    Text("\(activeVariableCount)")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                Image(systemName: "chevron.down")
                    .font(.system(size: 7, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 7)
            .frame(height: 22)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Theme.searchField))
            .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .help("Active environment: \(store.activeEnvironmentName)")
        .accessibilityLabel("Environment: \(store.activeEnvironmentName)")
        .onChange(of: store.environments) {
            // 菜单切换环境后同样落盘（管理页里另有自己的防抖保存）。
            store.scheduleEnvironmentsSave()
        }
    }
}

struct TabBar: View {
    let store: AppStore

    var body: some View {
        // 标签栏滚动区放进独立 hosting view：顶层 SwiftUI ScrollView 会自动
        // 向上扩展进窗口标题栏，而 documentView 不随之变高，导致命中区域越界。
        TabScrollHost {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(store.tabs) { tab in
                            TabChip(
                                tab: tab,
                                collection: store.collection(for: tab),
                                isSelected: tab.id == store.selectedTabID,
                                onSelect: {
                                    store.selectedTabID = tab.id
                                    store.scheduleTabsSave()
                                },
                                onClose: { store.requestCloseTab(tab.id) },
                                onHoverChange: { hovering in
                                    if hovering {
                                        hoverTracker.tabID = tab.id
                                    } else if hoverTracker.tabID == tab.id {
                                        hoverTracker.tabID = nil
                                    }
                                }
                            )
                            .id(tab.id)
                        }

                        // `+` 紧跟最后一个标签，随横向滚动一起移动。
                        // 直接用手势而不是 Button，避开横向 ScrollView 对按钮命中区的裁剪。
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .medium))
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                            .onTapGesture { store.newTab() }
                            .padding(.leading, 2)
                            .tooltip("New Tab (⌘T)")
                            .accessibilityLabel("New Tab")
                            .accessibilityAddTraits(.isButton)
                            .accessibilityAction(.default) { store.newTab() }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                }
                .onChange(of: store.selectedTabID) { _, id in
                    withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(id) }
                }
            }
        }
        .background(Theme.chrome)
        // SwiftUI has no middle-click gesture, so watch for it app-wide and
        // close whichever tab the pointer is over.
        .onLocalEvent(matching: .otherMouseUp) { event in
            guard event.buttonNumber == 2, let id = hoverTracker.tabID else { return event }
            hoverTracker.tabID = nil
            store.requestCloseTab(id)
            return nil
        }
    }

    /// The tab under the pointer. A reference type so the event monitor always reads the current value.
    private final class HoverTracker {
        var tabID: UUID?
    }

    @State private var hoverTracker = HoverTracker()
}

/// 用固定高度的 NSHostingView 承载标签栏内容。
/// 顶层 SwiftUI ScrollView 在窗口标题栏边缘会被向上扩展 38pt，但文档视图
/// 高度不会同步增加，命中区域落到文档边界外，鼠标点击和悬停全部失效。
/// 放进安全区内的 hosting view 后，内部 ScrollView 不再触发该行为。
private struct TabScrollHost<Content: View>: NSViewRepresentable {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    func makeNSView(context: Context) -> NSHostingView<Content> {
        let host = NSHostingView(rootView: content)
        host.frame = NSRect(x: 0, y: 0, width: 320, height: 37)
        return host
    }

    func updateNSView(_ host: NSHostingView<Content>, context: Context) {
        host.rootView = content
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSHostingView<Content>, context: Context) -> CGSize? {
        // 宽度跟随父容器，高度固定为标签栏自然高度（6 + 25 + 6）。
        CGSize(width: proposal.width ?? 320, height: 37)
    }
}

private struct TabChip: View {
    let tab: RequestTab
    /// The collection this tab's saved request is in, if it's linked to one.
    let collection: RequestCollection?
    let isSelected: Bool
    let onSelect: () -> Void
    let onClose: () -> Void
    let onHoverChange: (Bool) -> Void
    @State private var isHovering = false

    private var tabHelp: String {
        var lines: [String] = []
        if !tab.spec.url.isEmpty { lines.append(tab.spec.url) }
        if let collection { lines.append("Saved in “\(collection.name)”") }
        lines.append("Middle-click to close")
        return lines.joined(separator: "\n")
    }

    private var showsCloseButton: Bool { isHovering || isSelected || tab.isDirty }

    var body: some View {
        HStack(spacing: 4) {
            // 整块胶囊都是选中区域，不再只有文字子区域可点。
            HStack(spacing: 6) {
                if let collection {
                    // Saved in a collection: a dot in its color (gray when it has none).
                    Circle()
                        .fill(collection.color.map { AnyShapeStyle($0.color) } ?? AnyShapeStyle(.tertiary))
                        .frame(width: 7, height: 7)
                        .accessibilityHidden(true)
                }
                MethodLabel(method: tab.spec.method)
                Text(tab.title)
                    .font(.system(size: 12, weight: isSelected ? .medium : .regular))
                    .foregroundStyle(isSelected ? .primary : .secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if tab.isLoading {
                    ProgressView().controlSize(.mini)
                }
            }
            .padding(.leading, 10)
            .padding(.vertical, 5)
            .allowsHitTesting(false)

            // 关闭按钮保持独立命中区，点它不会触发选中。
            Button(action: onClose) {
                Group {
                    // Like an editor: unsaved changes show as a dot that turns into the close button on hover.
                    if tab.isDirty && !isHovering {
                        Circle().frame(width: 7, height: 7)
                    } else {
                        Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                    }
                }
                .frame(width: 14, height: 14)
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .opacity(showsCloseButton ? 1 : 0)
            .disabled(!showsCloseButton)
            .padding(.trailing, 6)
            .tooltip(tab.isDirty ? "Unsaved changes. Press ⌘S to save · Close tab (⌘W)" : "Close tab (⌘W)")
            .accessibilityLabel("Close tab")
        }
        .frame(maxWidth: 240)
        // Same soft pill as the other tabs in the app (Keychain Access style).
        .background(
            Capsule(style: .continuous)
                .fill(Color.primary.opacity(isSelected ? 0.09 : (isHovering ? 0.05 : 0)))
        )
        .contentShape(Capsule(style: .continuous))
        .onTapGesture(perform: onSelect)
        .onHover { hovering in
            isHovering = hovering
            onHoverChange(hovering)
        }
        .help(tabHelp)
        .accessibilityElement(children: .combine)
        .accessibilityValue([
            collection.map { "In \($0.name)" },
            tab.isDirty ? "Unsaved changes" : nil,
        ].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, onSelect)
        .accessibilityAction(named: "Close", onClose)
    }
}
