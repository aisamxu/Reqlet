import AppKit
import ReqletCore
import SwiftUI

struct ContentView: View {
    @Bindable var store: AppStore
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            Sidebar(store: store)
                .navigationSplitViewColumnWidth(min: 220, ideal: 280, max: 420)
                // 侧边栏显示时隐藏系统自带的开关：用户可以直接拖分隔条收起，
                // 收起后由自定义顶部栏里的 Show Sidebar 按钮恢复。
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
        // 自绘顶部栏：品牌居中、右侧三个工具，高度比系统紧凑工具栏略矮。
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 0) {
                WindowTopBar(store: store, columnVisibility: $columnVisibility)
                Rectangle()
                    .fill(Theme.separator)
                    .frame(height: 1)
            }
        }
        // 内容顶到窗口最上沿，红绿灯和自绘栏在同一行。
        .ignoresSafeArea(.container, edges: .top)
        .background(WindowChromeConfigurator())
        .overlay(alignment: .top) {
            if let toast = store.toast {
                ToastView(text: toast.text)
                    // 下移到自绘顶部栏下方，避免盖住品牌和工具按钮。
                    .padding(.top, 43)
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

/// 自绘顶部栏：品牌按窗口居中，右侧是侧栏/布局/环境三个工具。
/// 空白区域可以拖动窗口，双击缩放。
private struct WindowTopBar: View {
    @Bindable var store: AppStore
    @Binding var columnVisibility: NavigationSplitViewVisibility

    var body: some View {
        ZStack {
            // 拖拽层铺满整条栏，按钮在上层，不影响点击。
            WindowDragArea()

            TopBarBrand()
                .allowsHitTesting(false)

            HStack(spacing: 0) {
                Spacer(minLength: 0)
                SidebarToggleButton(columnVisibility: $columnVisibility)
                LayoutToggle()
                EnvironmentMenu(store: store)
                    .fixedSize()
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.trailing, 4)
        }
        .frame(height: 32)
        .background(Theme.chrome)
    }
}

/// 顶部栏里的品牌：应用图标 + 名称。
private struct TopBarBrand: View {
    private static let logo: NSImage? = {
        // .app 打包后资源包按标准结构放在 Contents/Resources；SwiftPM 6.1 的
        // Bundle.module 访问器只在 app 根目录查找，找不到会直接 fatalError，
        // 因此这里先显式定位，避免安装版启动时崩溃。
        if let url = Bundle.main.resourceURL?
            .appendingPathComponent("Reqlet_Reqlet.bundle/Logo.png"),
           let image = NSImage(contentsOf: url) {
            return image
        }
        // swift run 时资源包在可执行文件旁，交给 SwiftPM 的访问器。
        if let url = Bundle.module.url(forResource: "Logo", withExtension: "png"),
           let image = NSImage(contentsOf: url) {
            return image
        }
        return NSApp.applicationIconImage
    }()

    var body: some View {
        HStack(spacing: 6) {
            if let logo = Self.logo {
                Image(nsImage: logo)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 17, height: 17)
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            }
            Text("Reqlet")
                .font(.system(size: 12, weight: .semibold))
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

/// 标题栏空白区域的拖拽表面。
private struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class DragView: NSView {
        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            if event.clickCount == 2 {
                window.zoom(nil)
            } else {
                window.performDrag(with: event)
            }
        }
    }
}

/// 让 SwiftUI 内容真正铺进标题栏，同时保留一个空工具栏以保住红绿灯。
private struct WindowChromeConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { configure(view.window) }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        configure(nsView.window)
    }

    private func configure(_ window: NSWindow?) {
        guard let window else { return }
        // 内容延伸到标题栏下面；标题栏透明后由自绘顶部栏负责背景。
        window.styleMask.insert(.fullSizeContentView)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        // 空工具栏是红绿灯的宿主：完全去掉工具栏会把窗口按钮一起隐藏。
        if window.toolbar == nil {
            let toolbar = NSToolbar(identifier: "ReqletChrome")
            toolbar.displayMode = .iconOnly
            window.toolbar = toolbar
        }
    }
}

/// 自定义侧栏开关：图标左侧的小色块表示侧栏当前是否可见。
private struct SidebarToggleButton: View {
    @Binding var columnVisibility: NavigationSplitViewVisibility

    private var isVisible: Bool { columnVisibility != .detailOnly }

    var body: some View {
        Button {
            withAnimation { columnVisibility = isVisible ? .detailOnly : .all }
        } label: {
            SidebarToggleGlyph(isVisible: isVisible)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(isVisible ? "Hide Sidebar" : "Show Sidebar")
        .accessibilityLabel(isVisible ? "Hide Sidebar" : "Show Sidebar")
        .accessibilityValue(isVisible ? "Visible" : "Hidden")
    }
}

private struct SidebarToggleGlyph: View {
    let isVisible: Bool

    var body: some View {
        // 参考系统侧栏图标：可见时左栏填灰色，隐藏时只剩外框，不再用 accentColor。
        HStack(spacing: 2) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(isVisible ? Color.secondary : Color.clear)
                .frame(width: 5)
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(Color.clear)
                .frame(width: 7)
        }
        .padding(2)
        .frame(width: 18, height: 14)
        .overlay(
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .strokeBorder(Color.secondary.opacity(0.8), lineWidth: 1)
        )
        .accessibilityHidden(true)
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
            }
            .padding(.horizontal, 7)
            .frame(height: 22)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Theme.searchField))
            .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.visible)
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
                    // 顶部自绘栏下面还残留约 5pt 的窗口安全区，
                    // 上下边距取 4/8，让标签在“顶部线到标签栏底线”之间视觉居中。
                    .padding(.top, 4)
                    .padding(.bottom, 8)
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
        // 宽度跟随父容器，高度固定为标签栏自然高度（4 + 25 + 8）。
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

    // 选中标签也默认隐藏关闭按钮，只有鼠标悬停时才出现。
    private var showsCloseButton: Bool { isHovering }

    /// 未保存改动优先用琥珀色，其次才是集合颜色；两者都没有时留一个透明槽位。
    private var statusDotColor: Color? {
        if tab.isDirty { return Theme.unsaved }
        guard let collection else { return nil }
        return collection.color?.color ?? .secondary
    }

    var body: some View {
        HStack(spacing: 4) {
            // 整块胶囊都是选中区域，不再只有文字子区域可点。
            HStack(spacing: 6) {
                Circle()
                    .fill(statusDotColor ?? Color.clear)
                    .frame(width: 7, height: 7)
                    .accessibilityHidden(true)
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

            // 关闭按钮保持独立命中区，点它不会触发选中；dirty 状态改由左侧圆点表达。
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold))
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
