import SwiftUI
import AppKit
import DiskhoundCore

struct ExplorerView: View {
    @Bindable var appState: AppState
    @State private var query = ""
    @State private var filter = 0
    @State private var category = 0
    @State private var minMB = ""
    @State private var order = 0
    @State private var selection: String?
    @State private var stack: [String] = []
    @State private var children: [DirectoryDelta] = []
    @State private var loading = false
    @State private var issue: String?
    @State private var inspector = false
    @State private var pathSheet = false
    @State private var path = ""
    @FocusState private var searching: Bool

    private var l: L10n { appState.l10n }
    private var entries: [DirectoryDelta] {
        let all = stack.isEmpty ? appState.rangeDeltas : children
        return all.filter { d in
            guard query.isEmpty || (d.label + " " + d.path).localizedCaseInsensitiveContains(query) else { return false }
            if let threshold = Double(minMB), threshold > 0, Double(d.currentBytes) < threshold * 1_000_000 { return false }
            if category != 0 && category != directoryType(d) { return false }
            switch filter {
            case 1: return d.hasBaseline && d.delta24hBytes > 0
            case 2: return d.currentBytes >= 10_000_000_000
            case 3: return d.exists && matching(d) != nil
            case 4: return !d.exists
            case 5: return d.hasBaseline && d.delta24hBytes < 0
            case 6: return d.hasBaseline && d.delta24hBytes == 0
            default: return true
            }
        }.sorted { a, b in
            switch order {
            case 1: return a.currentBytes > b.currentBytes
            case 2: return a.label.localizedStandardCompare(b.label) == .orderedAscending
            case 3: return ratio(a) > ratio(b)
            default: return a.delta24hBytes > b.delta24hBytes
            }
        }
    }

    private func directoryType(_ d: DirectoryDelta) -> Int {
        let name = (d.path + " " + d.label).lowercased()
        if name.contains("log") { return 3 }
        if name.contains("cache") { return 2 }
        if ["developer", "docker", "node_modules", "runner", "xcode", "swiftpm"].contains(where: name.contains) { return 1 }
        return name.hasPrefix("~/") ? 4 : 5
    }

    private func ratio(_ d: DirectoryDelta) -> Double {
        let base = d.currentBytes - d.delta24hBytes
        return d.hasBaseline && base > 0 ? Double(d.delta24hBytes) / Double(base) : -.infinity
    }

    private func matching(_ d: DirectoryDelta) -> CleanupRecipe? {
        appState.recipes.first { recipe in
            recipe.targetPaths.contains { DiskhoundPaths.expandTilde($0) == DiskhoundPaths.expandTilde(d.path) }
        }
    }

    var body: some View {
        let visible = entries
        let item = visible.first { $0.id == selection }
        let maximum = max(1, visible.map(\.currentBytes).max() ?? 1)
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button { up() } label: { Image(systemName: "chevron.left") }
                    .disabled(stack.isEmpty).keyboardShortcut(.upArrow)
                Text(stack.last ?? l.t("Watched directories", "监控目录"))
                    .lineLimit(1).truncationMode(.middle).font(.headline)
                Spacer()
                TextField(l.t("Name or path", "名称或路径"), text: $query)
                    .textFieldStyle(.roundedBorder).frame(width: 175).focused($searching)
                Button { pathSheet = true } label: { Image(systemName: "folder.badge.plus") }
                    .keyboardShortcut("g", modifiers: [.command, .shift]).help(l.t("Go to folder", "前往目录"))
                Button { inspector.toggle() } label: { Image(systemName: "sidebar.right") }.keyboardShortcut("i")
            }
            HStack {
                Picker("", selection: $filter) {
                    ForEach(Array(filters.enumerated()), id: \.offset) { Text($0.element).tag($0.offset) }
                }.labelsHidden().frame(width: 135)
                Picker("", selection: $order) {
                    Text(l.t("Growth", "增长量")).tag(0)
                    Text(l.t("Size", "占用")).tag(1)
                    Text(l.t("Name", "名称")).tag(2)
                    Text(l.t("Growth %", "增长率")).tag(3)
                }.labelsHidden().frame(width: 135)
                Menu {
                    Picker(l.t("Type", "类型"), selection: $category) {
                        ForEach(Array(types.enumerated()), id: \.offset) { Text($0.element).tag($0.offset) }
                    }
                    Button(l.t("Clear extra filters", "清除附加筛选")) { minMB = ""; category = 0 }
                } label: { Image(systemName: category == 0 ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill") }
                .frame(width: 48)
                TextField("≥ MB", text: $minMB).frame(width: 68)
                Spacer()
                if stack.isEmpty {
                    Picker("", selection: $appState.selectedRange) {
                        ForEach(TrajectoryRange.allCases) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented).labelsHidden().frame(width: 208)
                } else {
                    Text(l.t("Current sizes only", "仅显示当前占用")).foregroundStyle(.secondary)
                }
            }
            List(visible, selection: $selection) { d in
                row(d, maximum: maximum).tag(d.id)
                    .contextMenu {
                        Button(l.t("Show in Finder", "在 Finder 中显示")) { reveal(d) }
                        Button(l.t("Inspect", "查看详情")) { selection = d.id; inspector = true }
                    }
            }.listStyle(.inset)
            .contextMenu(forSelectionType: String.self) { _ in } primaryAction: { ids in
                if let d = visible.first(where: { ids.contains($0.id) }) { enter(d) }
            }
            .overlay {
                if loading { ProgressView() }
                else if visible.isEmpty { Text(issue ?? l.t("No matching directories", "没有匹配的目录")).foregroundStyle(.secondary) }
            }
            if let item {
                HStack {
                    Button(l.t("Open", "打开")) { enter(item) }.keyboardShortcut(.downArrow).disabled(!item.exists)
                    Button(l.t("Show in Finder", "在 Finder 中显示")) { reveal(item) }
                        .keyboardShortcut("f", modifiers: [.command, .shift])
                    if let recipe = matching(item) {
                        Button(recipe.name + "…") {
                            appState.cleanupQuery = recipe.name
                            appState.selectedTab = .cleanups
                        }
                    }
                }.controlSize(.small)
            }
        }
        .padding(16)
        .inspector(isPresented: $inspector) {
            if let item {
                VStack(alignment: .leading, spacing: 14) {
                    Text(item.label).font(.headline)
                    Text(item.path).textSelection(.enabled)
                    Text(l.scanStatus(item.status))
                    if item.exists { Text(appState.formatHuman(item.currentBytes)).font(.title2) }
                    if ratio(item).isFinite { Text(ratio(item), format: .percent.precision(.fractionLength(1))) }
                    if item.status == .denied { Text(l.t("Check Full Disk Access in System Settings.", "请检查系统设置中的完全磁盘访问权限。")) }
                    Spacer()
                }.padding().inspectorColumnWidth(230)
            } else { Text(l.t("Select a directory", "选择目录")) }
        }
        .onKeyPress(.space) {
            guard !searching, item != nil else { return .ignored }
            inspector.toggle()
            return .handled
        }
        .onChange(of: appState.searchRequest, initial: true) { _, _ in
            if appState.requestSearch { searching = true; appState.requestSearch = false }
        }
        .onChange(of: appState.selectedRange) { appState.reloadHistory() }
        .task(id: stack.last) { await loadChildren() }
        .sheet(isPresented: $pathSheet) {
            VStack {
                TextField(l.t("Absolute path or ~/…", "绝对路径或 ~/…"), text: $path)
                HStack {
                    Button(l.t("Cancel", "取消")) { pathSheet = false }.keyboardShortcut(.cancelAction)
                    Button(l.t("Go", "前往")) {
                        pathSheet = false
                        navigate([DiskhoundPaths.expandTilde(path)])
                    }.keyboardShortcut(.defaultAction).disabled(!DiskhoundPaths.expandTilde(path).hasPrefix("/"))
                }
            }.padding().frame(width: 400)
        }
    }

    private var types: [String] {
        l.isChinese ? ["全部", "开发", "缓存", "日志", "用户", "其他"] :
            ["All", "Development", "Cache", "Logs", "User", "Other"]
    }

    private var filters: [String] {
        l.isChinese ? ["全部", "增长", "≥ 10 GB", "可清理", "异常", "减少", "无变化"] :
            ["All", "Growing", "≥ 10 GB", "Cleanable", "Issues", "Shrinking", "Unchanged"]
    }

    private func row(_ d: DirectoryDelta, maximum: Int64) -> some View {
        HStack {
            Image(systemName: d.exists ? "folder.fill" : "exclamationmark.triangle").foregroundStyle(.secondary)
            VStack(alignment: .leading) {
                Text(d.label).lineLimit(1)
                Text(d.path).lineLimit(1).truncationMode(.middle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if d.exists {
                ProgressView(value: Double(d.currentBytes), total: Double(maximum)).frame(width: 96)
                Text(appState.formatHuman(d.currentBytes)).frame(width: 90, alignment: .trailing)
                Text(d.hasBaseline ? appState.formatSignedDelta(d.delta24hBytes) : "—")
                    .frame(width: 90, alignment: .trailing)
            } else { Text(l.scanStatus(d.status)) }
        }.monospacedDigit().padding(.vertical, 4)
    }

    private func reveal(_ d: DirectoryDelta) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: DiskhoundPaths.expandTilde(d.path))])
    }

    private func navigate(_ newStack: [String]) {
        stack = newStack
        selection = nil
        query = ""
        filter = 0
        category = 0
        minMB = ""
        children = []
        issue = nil
    }
    private func up() { navigate(Array(stack.dropLast())) }
    private func enter(_ d: DirectoryDelta) {
        if d.exists { navigate(stack + [DiskhoundPaths.expandTilde(d.path)]) }
    }

    private func loadChildren() async {
        guard let root = stack.last else { loading = false; return }
        loading = true
        let job = Task.detached(priority: .utility) {
            let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey]
            let urls = try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: root),
                                                                  includingPropertiesForKeys: Array(keys))
            var values: [DirectoryDelta] = []
            for url in urls {
                try Task.checkCancellation()
                guard let attrs = try? url.resourceValues(forKeys: keys),
                      attrs.isDirectory == true, attrs.isSymbolicLink != true else { continue }
                let (bytes, status) = DirectoryScanner.measurement(atPath: url.path)
                values.append(DirectoryDelta(label: url.lastPathComponent, path: url.path, currentBytes: bytes,
                    delta24hBytes: 0, hasBaseline: false, exists: status == .available, status: status))
            }
            return values
        }
        let result = await withTaskCancellationHandler { await job.result } onCancel: { job.cancel() }
        guard !Task.isCancelled else { return }
        loading = false
        switch result {
        case .success(let values): children = values
        case .failure(let error): issue = error.localizedDescription
        }
    }
}
