import ReqletCore
import SwiftUI

enum SidebarMode: String, CaseIterable, Identifiable {
    case collections, history

    var id: String { rawValue }
    var title: String {
        switch self {
        case .collections: "Collections"
        case .history: "History"
        }
    }
}

/// Collections | History, sharing one search field.
struct Sidebar: View {
    @Bindable var store: AppStore
    @AppStorage("sidebarSelection") private var mode = SidebarMode.collections
    @AppStorage("collectionSort") private var collectionSort = CollectionSortOrder.added
    @State private var search = ""
    @State private var isAddingCollection = false
    @State private var historySelection: Set<UUID> = []
    /// 已展开的集合；默认为空，进入应用时全部折叠。
    @State private var expandedCollections: Set<UUID> = []

    var body: some View {
        VStack(spacing: 0) {
            header

            // 搜索框固定在列表上方，不随列表滚动。
            SidebarSearchField(
                text: $search,
                prompt: mode == .history ? "Search history" : "Search collections"
            )
            .padding(.horizontal, Metrics.spacingL)
            .padding(.bottom, Metrics.spacingM)

            if mode == .history, !historySelection.isEmpty {
                historySelectionBar
            }

            Group {
                switch mode {
                case .collections:
                    CollectionsList(
                        store: store,
                        search: search,
                        sortOrder: collectionSort,
                        expanded: $expandedCollections
                    )
                case .history: HistoryList(store: store, search: search, selection: $historySelection)
                }
            }
            // Fill the column so the switch stays at the top, also above empty states.
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Theme.sidebar)
        .onChange(of: mode) {
            historySelection.removeAll()
        }
        .sheet(isPresented: $isAddingCollection) {
            NameInputSheet(
                title: "New Collection",
                fieldLabel: "Name",
                prompt: "Collection name",
                confirmTitle: "Create"
            ) { name in
                let id = store.addCollection(named: name)
                expandedCollections.insert(id)
            }
        }
    }

    /// 第一行：Collections | History 分段 + 最右侧的 “...” 菜单。
    private var header: some View {
        HStack(spacing: 6) {
            TabSwitcher(
                selection: $mode,
                items: SidebarMode.allCases.map { TabSwitcher.Item(value: $0, title: $0.title) }
            )
            .accessibilityLabel("Sidebar")

            Spacer(minLength: 4)

            if mode == .history, !store.history.isEmpty {
                Button {
                    store.isConfirmingClearHistory = true
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 11))
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .tooltip("Clear history…")
                .accessibilityLabel("Clear history")
            }

            Menu {
                menuContent
            } label: {
                HStack(spacing: 2) {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 12))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 7, weight: .semibold))
                }
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            // 用系统 tooltip 而不是自绘浮层，避免鼠标移向菜单时遮挡弹出内容。
            .help("\(mode.title) options")
            .accessibilityLabel("\(mode.title) options")
        }
        .padding(.horizontal, 10)
        .padding(.top, 8)
        .padding(.bottom, 6)
    }

    @ViewBuilder
    private var menuContent: some View {
        switch mode {
        case .collections:
            Button("New Collection…") {
                isAddingCollection = true
            }
            Button("Save Current Request…") { store.saveSelectedAs() }
                .disabled(store.selectedRequestTab == nil)
            Divider()
            Button("Import…") { store.importCollections() }
            Button("Export All…") { store.exportCollections() }
                .disabled(store.library.isEmpty)
            Button("Collapse") { expandedCollections.removeAll() }
                .disabled(expandedCollections.isEmpty)
            Divider()
            Picker("Sort Collections", selection: $collectionSort) {
                ForEach(CollectionSortOrder.allCases) { option in
                    Text(option.title).tag(option)
                }
            }
            .pickerStyle(.inline)
        case .history:
            Picker("Group By", selection: $store.historyGrouping) {
                ForEach(HistoryGrouping.allCases) { option in
                    Text(option.title).tag(option)
                }
            }
            .pickerStyle(.inline)
            Divider()
            Button("Clear History…", role: .destructive) { store.isConfirmingClearHistory = true }
                .disabled(store.history.isEmpty)
        }
    }

    /// 当前搜索下可见的历史记录；Select All 只选可见项，避免选中被搜索隐藏的行。
    private var visibleHistoryIDs: Set<UUID> {
        Set(HistoryList.matchingSearch(store.history, query: search).map(\.id))
    }

    private var historySelectionBar: some View {
        HStack(spacing: 8) {
            Text("\(historySelection.count) selected")
                .font(.system(size: 11, weight: .semibold))
            Spacer(minLength: 4)
            Button("Select All") {
                historySelection.formUnion(visibleHistoryIDs)
            }
            Button("Open") {
                if let entry = store.history.first(where: { historySelection.contains($0.id) }) {
                    store.open(entry.spec)
                }
            }
            Button("Delete", role: .destructive) {
                store.deleteHistory(historySelection)
                historySelection.removeAll()
            }
        }
        .controlSize(.small)
        .padding(.horizontal, 10)
        .padding(.bottom, 6)
    }
}

struct HistoryList: View {
    @Bindable var store: AppStore
    let search: String
    @Binding var selection: Set<UUID>
    @State private var collapsedGroups: Set<String> = []

    private var grouping: HistoryGrouping { store.historyGrouping }

    private var filtered: [HistoryEntry] {
        Self.matchingSearch(store.history, query: search)
    }

    static func matchingSearch(_ entries: [HistoryEntry], query: String) -> [HistoryEntry] {
        let query = query.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return entries }
        return entries.filter {
            $0.spec.url.localizedCaseInsensitiveContains(query)
                || $0.spec.method.rawValue.localizedCaseInsensitiveContains(query)
        }
    }

    private func toggleSelection(_ id: UUID) {
        if selection.contains(id) {
            selection.remove(id)
        } else {
            selection.insert(id)
        }
    }

    private func isExpanded(_ groupID: String) -> Binding<Bool> {
        Binding(
            get: { !collapsedGroups.contains(groupID) },
            set: { expanded in
                if expanded { collapsedGroups.remove(groupID) } else { collapsedGroups.insert(groupID) }
            }
        )
    }

    private func entry(for id: UUID?) -> HistoryEntry? {
        guard let id else { return nil }
        return store.history.first { $0.id == id }
    }

    private func open(_ ids: Set<UUID>) {
        guard let entry = store.history.first(where: { ids.contains($0.id) }) else { return }
        store.open(entry.spec)
    }

    private func delete(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        store.deleteHistory(ids)
        selection.subtract(ids)
    }

    var body: some View {
        Group {
            if store.history.isEmpty {
                ContentUnavailableView(
                    "No History",
                    systemImage: "clock.arrow.circlepath",
                    description: Text("Requests you send will show up here.")
                )
            } else if filtered.isEmpty {
                ContentUnavailableView.search(text: search)
            } else {
                List(selection: $selection) {
                    ForEach(grouping.groups(for: filtered)) { group in
                        Section(isExpanded: isExpanded(group.id)) {
                            ForEach(group.entries) { entry in
                                HistoryRow(
                                    entry: entry,
                                    grouping: grouping,
                                    isSelected: selection.contains(entry.id)
                                ) {
                                    toggleSelection(entry.id)
                                }
                                .tag(entry.id)
                            }
                        } header: {
                            HStack {
                                Text(group.title).lineLimit(1).truncationMode(.middle)
                                Spacer()
                                Text("\(group.entries.count)")
                                    .monospacedDigit()
                                    .foregroundStyle(.tertiary)
                                    .padding(.trailing, 8)
                            }
                            .help(group.title)
                        }
                    }
                }
                .listStyle(.sidebar)
                .scrollContentBackground(.hidden)
                // 双击或按回车打开；多选仍由 List 原生处理。
                .contextMenu(forSelectionType: UUID.self) { ids in
                    if ids.count == 1, let entry = entry(for: ids.first) {
                        Button("Open") { store.open(entry.spec) }
                        Button("Open in New Tab") { store.newTab(spec: entry.spec) }
                        Button("Save to Collection…") {
                            store.open(entry.spec)
                            store.saveSelectedAs()
                        }
                        Button("Copy as cURL") { store.copyAsCurl(entry.spec) }
                        Divider()
                    }
                    Button("Delete", role: .destructive) { delete(ids) }
                        .disabled(ids.isEmpty)
                } primaryAction: { ids in
                    open(ids)
                }
                .onDeleteCommand { delete(selection) }
                .onKeyPress(.return) {
                    guard !selection.isEmpty else { return .ignored }
                    open(selection)
                    return .handled
                }
                .onChange(of: search) {
                    // 搜索隐藏的行不应继续留在选择里。
                    let visible = Set(filtered.map(\.id))
                    selection.formIntersection(visible)
                }
            }
        }
    }
}

private struct HistoryRow: View {
    let entry: HistoryEntry
    let grouping: HistoryGrouping
    let isSelected: Bool
    let onToggle: () -> Void

    private var subtitle: String {
        switch grouping {
        // Grouped by date: the host tells requests apart.
        case .date: entry.spec.hostLabel ?? entry.spec.url
        // Grouped by host: the date is what's missing.
        case .host: entry.date.formatted(.relative(presentation: .named))
        }
    }

    var body: some View {
        let path = entry.spec.urlSummary.path
        HStack(spacing: 8) {
            // 常驻复选框：不用按住 ⌘ 也能发现并进入多选。
            Button(action: onToggle) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 13))
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .tooltip(isSelected ? "Deselect" : "Select for bulk actions")
            .accessibilityLabel(isSelected ? "Deselect entry" : "Select entry")

            MethodLabel(method: entry.spec.method)
                .frame(width: 50, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(path.isEmpty ? "/" : path)
                    .font(.system(size: 12))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(subtitle)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 2) {
                Text(entry.statusCode.map(String.init) ?? "ERR")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(StatusStyle.color(for: entry.statusCode))
                Text(entry.date, format: .dateTime.hour().minute())
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .help(tooltip)
    }

    private var tooltip: String {
        var lines = ["\(entry.spec.method.rawValue) \(entry.spec.url)"]
        if let error = entry.errorMessage { lines.append(error) }
        lines.append("Double-click to open · Right-click for more")
        return lines.joined(separator: "\n")
    }
}
