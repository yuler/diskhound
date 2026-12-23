import SwiftUI
import DiskhoundCore

struct CleanupsView: View {
    @Bindable var appState: AppState
    @State private var pending: CleanupRecipe?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduced

    @State private var estimates: [String: CleanupEstimate] = [:]

    private var recipes: [CleanupRecipe] {
        let first = ["homebrew-cache", "xcode-derived-data", "pnpm-store-prune", "ios-simulator-caches"]
        return first.compactMap { id in appState.recipes.first { $0.id == id } }
            + appState.recipes.filter { !first.contains($0.id) }
    }

    var body: some View {
        let l = appState.l10n
        let t = ThemeTokens.vercel(for: scheme)
        let targets = appState.running == nil ? recipes : []
        VStack(spacing: 9) {
            HStack {
                Text(l.t("Clear caches", "清理缓存")).font(.system(size: 14, weight: .semibold))
                Text(summary).font(.system(size: 12)).foregroundStyle(t.dim)
                    .help(l.t("Includes only measurable cleanup targets.", "仅合计可估算的清理目标。"))
                Spacer()
                Button { appState.editingRecipe = .newDraft() } label: {
                    Label(l.t("New cleanup", "新建方案"), systemImage: "plus")
                }.buttonStyle(VercelButtonStyle()).disabled(appState.running != nil)
            }
            if recipes.isEmpty {
                VercelCard(padding: EdgeInsets(top: 24, leading: 20, bottom: 24, trailing: 20)) {
                    VStack(spacing: 8) {
                        Text(l.t("No cleanup items configured", "暂无清理项目"))
                            .font(.system(size: 13, weight: .semibold))
                        Text(l.t(
                            "Add a cleanup item above or edit ~/.config/diskhound/cleanup.toml directly.",
                            "点击右上角新建方案，或直接编辑 ~/.config/diskhound/cleanup.toml。"
                        ))
                        .font(.system(size: 11.5))
                        .foregroundStyle(t.dim)
                    }
                    .frame(maxWidth: .infinity)
                }
                Spacer(minLength: 0)
            } else {
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 2), spacing: 8) {
                        ForEach(recipes) { recipe in card(recipe) }
                    }
                }
            }
            configFooter
        }
        .task(id: targets, priority: .utility) {
            guard !targets.isEmpty else { return }
            estimates.removeAll()
            await withTaskGroup(of: (String, CleanupEstimate).self) { group in
                for recipe in targets {
                    group.addTask { (recipe.id, await CleanupEstimate.measure(recipe)) }
                }
                for await (id, estimate) in group {
                    guard !Task.isCancelled else { return }
                    estimates[id] = estimate
                }
            }
        }
        .alert(l.t("Run cleanup?", "确认清理？"), isPresented: Binding(
            get: { pending != nil }, set: { if !$0 { pending = nil } }
        ), presenting: pending) { recipe in
            Button(l.t("Cancel", "取消"), role: .cancel) {}
            Button(l.t("Run", "执行"), role: .destructive) { appState.runCleanup(recipe) }
        } message: { recipe in
            let info = description(for: recipe)
            Text([info.title, info.detail, recipe.command].joined(separator: "\n"))
        }
    }

    private var configFooter: some View {
        let l = appState.l10n
        let t = ThemeTokens.vercel(for: scheme)
        return HStack(spacing: 8) {
            Text(l.t("Saved in", "清理项目保存在"))
                .foregroundStyle(t.dim)
            Button {
                appState.openCleanupConfigFile()
            } label: {
                Text("~/.config/diskhound/cleanup.toml")
                    .font(.system(size: 11, design: .monospaced))
                    .underline()
                    .foregroundStyle(t.dim)
            }
            .buttonStyle(.plain)
            .help(appState.cleanupFileURL.path)
            Spacer(minLength: 0)
            Button(l.t("Open config", "打开配置文件")) {
                appState.openCleanupConfigFile()
            }
            .buttonStyle(.plain)
            .foregroundStyle(t.dim)
            Text("·").foregroundStyle(t.dim.opacity(0.6))
            Button(l.t("Show in Finder", "在 Finder 中显示")) {
                appState.revealCleanupConfigInFinder()
            }
            .buttonStyle(.plain)
            .foregroundStyle(t.dim)
        }
        .font(.system(size: 11))
        .padding(.top, 2)
    }

    private func description(for recipe: CleanupRecipe) -> (title: String, detail: String, custom: Bool) {
        let l = appState.l10n
        guard CleanupRecipe.defaultRecipes.contains(recipe) else { return (recipe.name, recipe.description, true) }
        switch recipe.id {
        case "homebrew-cache":
            return (l.t("Homebrew cache", "Homebrew 缓存"), l.t("Remove old downloads and outdated versions.", "移除旧版本及下载缓存。"), false)
        case "xcode-derived-data":
            return (l.t("Xcode build cache", "Xcode 编译缓存"), l.t("Indexes will be rebuilt on the next build.", "下次构建时会重新生成索引。"), false)
        case "pnpm-store-prune":
            return (l.t("pnpm store", "pnpm 存储"), l.t("Remove unreferenced packages.", "移除项目不再引用的软件包。"), false)
        case "ios-simulator-caches":
            return (l.t("Simulator caches", "模拟器缓存"), l.t("Clear simulator caches.", "清理模拟器缓存。"), false)
        default: return (recipe.name, recipe.description, false)
        }
    }

    private var summary: String {
        let l = appState.l10n
        let sizes = estimates.values.compactMap { estimate -> Int64? in
            if case let .bytes(size) = estimate { return size }
            return nil
        }
        if estimates.count < recipes.count { return l.t("Calculating…", "计算中…") }
        guard !sizes.isEmpty else { return "—" }
        let amount = appState.formatHuman(sizes.reduce(0, +))
        return l.t("≈ \(amount) reclaimable", "预计可释放 \(amount)")
    }

    private func amount(_ recipe: CleanupRecipe) -> String {
        switch estimates[recipe.id] {
        case .bytes(let size): return "≈ " + appState.formatHuman(size)
        case .unknown: return "—"
        case nil: return appState.l10n.t("Calculating…", "计算中…")
        }
    }

    private func card(_ recipe: CleanupRecipe) -> some View {
        let l = appState.l10n
        let t = ThemeTokens.vercel(for: scheme)
        let info = description(for: recipe)
        let symbols = ["xcode-derived-data": "slider.horizontal.3", "pnpm-store-prune": "doc", "ios-simulator-caches": "sun.max"]
        return VercelCard(padding: EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12)) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Image(systemName: symbols[recipe.id] ?? "folder").foregroundStyle(t.dim)
                    Text(info.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        .help(info.detail)
                    Spacer(minLength: 0)
                    if recipe.risk != .safe {
                        Text(l.risk(recipe.risk)).foregroundStyle(t.warn).fixedSize()
                    }
                }.frame(height: 17)
                Text(verbatim: recipe.command)
                    .font(.system(size: 11, design: .monospaced)).foregroundStyle(t.dim)
                    .lineLimit(1).truncationMode(.middle).help(recipe.command)
                    .contextMenu {
                        Button(l.t("Copy command", "复制命令")) {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(recipe.command, forType: .string)
                        }
                        Button(l.t("Edit", "编辑")) {
                            appState.editingRecipe = .init(recipe: recipe)
                        }
                        .disabled(appState.running != nil)
                    }
                    .frame(height: 14)
                HStack(spacing: 10) {
                    Text(amount(recipe)).font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(estimates[recipe.id] == .unknown ? t.dim : t.fg)
                        .fixedSize()
                        .help(estimates[recipe.id] == .unknown
                              ? l.t("No reliable estimate", "无法可靠估算")
                              : l.t("Estimated space for measurable targets", "仅估算可测量的清理目标"))
                    Spacer(minLength: 0)
                    Button(l.t("Edit", "编辑")) { appState.editingRecipe = .init(recipe: recipe) }
                        .buttonStyle(.plain).foregroundStyle(t.dim).disabled(appState.running != nil)
                    Group {
                        if appState.running?.id == recipe.id {
                            Button(appState.stopping ? l.t("Stopping…", "停止中…") : l.t("Stop", "停止")) {
                                appState.stopCleanup()
                            }.buttonStyle(VercelButtonStyle(variant: .destructive)).disabled(appState.stopping)
                        } else if let feedback = appState.feedback, feedback.recipe == recipe {
                            Label(feedback.text, systemImage: "checkmark").transition(.opacity)
                        } else {
                            Button {
                                pending = recipe
                            } label: {
                                Text(l.t("Clean", "清理")).frame(minWidth: 50)
                            }.buttonStyle(VercelButtonStyle(variant: .primary)).disabled(appState.running != nil)
                        }
                    }.fixedSize()
                }.frame(height: 27)
            }
        }
        .animation(reduced ? nil : .easeOut(duration: 0.2), value: appState.feedback?.recipe.id)
    }
}
