import SwiftUI
import AppKit
import DiskhoundCore

struct CleanupsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var appState: AppState

    @State private var pendingRecipe: CleanupRecipe?
    @State private var chosen = Set<String>()
    @State private var review: [CleanupRecipe] = []
    @State private var filter = 0
    @State private var expanded: Set<String> = []
    @State private var hovered: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let t = ThemeTokens.vercel(for: colorScheme)
        let l = appState.l10n
        let customCount = appState.recipes.filter { appState.isCustomRecipe($0) }.count
        let builtInCount = appState.recipes.count - customCount

        VStack(alignment: .leading, spacing: 14) {
            // Header
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(l.t("Cleanup Playbooks", "清理方案"))
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(t.fg)
                    Text(l.t("\(builtInCount) built-in · \(customCount) custom · \(appState.running.count) running",
                             "\(builtInCount) 个内置 · \(customCount) 个自定义 · \(appState.running.count) 个运行中"))
                        .font(.system(size: 11))
                        .foregroundStyle(t.dim)
                }

                Spacer()

                HStack(spacing: 6) {
                    Button {
                        Task { await appState.refreshRecipeEstimates() }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 10.5))
                            Text(l.t("Refresh", "刷新"))
                        }
                    }
                    .buttonStyle(VercelButtonStyle(variant: .secondary, compact: true))

                    Menu {
                        Button(l.t("Open TOML", "打开 TOML")) {
                            NSWorkspace.shared.open(appState.configDirectoryURL.appendingPathComponent("recipes.toml"))
                        }
                    } label: { Image(systemName: "ellipsis.circle") }.frame(width: 46)

                    Button {
                        appState.editingRecipe = PlaybookEditorDraft.newDraft()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "plus")
                                .font(.system(size: 10.5, weight: .semibold))
                            Text(l.t("New Playbook", "新建方案"))
                        }
                    }
                    .buttonStyle(VercelButtonStyle(variant: .primary, compact: true))
                }
            }

            HStack {
                Picker("", selection: $filter) {
                    ForEach(Array(filters.enumerated()), id: \.offset) { Text($0.element).tag($0.offset) }
                }.labelsHidden().frame(width: 140)
                TextField(l.t("Find playbook", "搜索清理方案"), text: $appState.cleanupQuery)
                    .textFieldStyle(.roundedBorder)
                if let id = appState.running.keys.first {
                    Button(l.t("Stop queue", "停止队列")) { appState.stopCleanup(id) }
                }
            }
            if let result = appState.lastRun, appState.running.isEmpty {
                CleanupSummary(appState: appState, result: result)
                    .transition(reduceMotion ? .identity : .opacity.combined(with: .move(edge: .top)))
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(filtered) { recipe in
                        if recipe.id != appState.recipes.first?.id { HairlineDivider() }
                        recipeRow(recipe, t: t, l: l)
                    }
                }
                .background(t.surface)
                .clipShape(RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(t.line))
            }

            HStack {
                let batch = appState.recipes.filter { chosen.contains($0.id) }
                Text(l.t("Selected", "已选") + " · \(batch.count)")
                Spacer()
                Text(l.t("Estimated", "预计释放") + " " + appState.estimate(batch))
                Button(l.t("Review…", "检查并运行…")) { review = batch }
                    .disabled(batch.isEmpty || !appState.running.isEmpty)
                    .buttonStyle(.borderedProminent)
            }
            .sheet(isPresented: Binding(get: { !review.isEmpty }, set: { if !$0 { review = [] } })) {
                BatchReview(appState: appState, recipes: review) {
                    let approved = review
                    review = []
                    chosen.removeAll()
                    appState.startBatch(approved)
                }
            }
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.6), value: appState.running.isEmpty)
        .padding(.horizontal, 22)
        .padding(.vertical, 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(t.win)
        .confirmationDialog(
            l.t("Run Cleanup Playbook?", "运行清理方案？"),
            isPresented: Binding(
                get: { pendingRecipe != nil },
                set: { if !$0 { pendingRecipe = nil } }
            ),
            presenting: pendingRecipe
        ) { recipe in
            Button(l.t("Run \(recipe.name)", "运行 \(recipe.name)"), role: recipe.risk == .caution ? .destructive : .none) {
                appState.runCleanup(recipe)
                pendingRecipe = nil
            }
            Button(l.t("Cancel", "取消"), role: .cancel) {
                pendingRecipe = nil
            }
        } message: { recipe in
            Text(l.t("This will execute:\n\(recipe.command)", "将执行以下命令：\n\(recipe.command)"))
        }
        .sheet(item: $appState.editingRecipe) { draft in
            PlaybookEditorSheet(
                l10n: l,
                draft: draft,
                onSave: { recipe in
                    appState.saveRecipe(recipe)
                    appState.editingRecipe = nil
                },
                onDelete: draft.isNew ? nil : {
                    appState.deleteRecipe(id: draft.id)
                    appState.editingRecipe = nil
                },
                onCancel: {
                    appState.editingRecipe = nil
                }
            )
        }
    }

    private func recipeRow(_ recipe: CleanupRecipe, t: ThemeTokens, l: L10n) -> some View {
        let id = recipe.id
        let active = appState.running[id] != nil
        let open = expanded.contains(id)
        let result = appState.results[id].flatMap { $0.recipe == recipe ? $0 : nil }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Toggle("", isOn: Binding(get: { chosen.contains(id) }, set: { enabled in
                    if enabled { chosen.insert(id) } else { chosen.remove(id) }
                })).labelsHidden().accessibilityLabel(recipe.name).disabled(!appState.running.isEmpty)
                Button {
                    if open { expanded.remove(id) } else { expanded.insert(id) }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .rotationEffect(.degrees(open ? 90 : 0))
                            .foregroundStyle(t.dim)
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text(recipe.name).font(.system(size: 13, weight: .semibold))
                                RiskBadge(risk: recipe.risk, l10n: l)
                                if appState.isCustomRecipe(recipe) {
                                    Text(l.t("Custom", "自定义")).font(.caption).foregroundStyle(t.accent)
                                }
                            }
                            Text(recipe.description.isEmpty ? recipe.command : recipe.description)
                                .font(.system(size: 11)).foregroundStyle(t.dim)
                        }
                        .lineLimit(open ? nil : 1)
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(l.t("Show command and output", "查看命令和输出"))

                Group {
                    if active {
                        ProgressView().controlSize(.mini)
                        Text(appState.stopping.contains(id) ? l.t("Stopping…", "停止中…") : l.t("Running…", "运行中…"))
                    } else if let result {
                        if appState.stopped.contains(id) {
                            Text(l.t("Stopped", "已停止"))
                        } else if result.exitCode != 0 {
                            Text(l.t("Failed", "失败")).foregroundStyle(t.crit)
                        } else {
                            Label(l.t("Done", "完成"), systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        }
                    } else if let bytes = appState.recipeEstimates[id], bytes > 0 {
                        Text((appState.isPartialPruneRecipe(recipe) ? l.t("Total ", "总计 ") : "") + appState.formatHuman(bytes))
                    } else {
                        Text("—")
                    }
                }
                .font(.system(size: 11, weight: .medium)).monospacedDigit()
                .foregroundStyle(t.dim).fixedSize()

                Button { appState.editingRecipe = PlaybookEditorDraft(recipe: recipe) } label: {
                    Image(systemName: "pencil")
                }
                .buttonStyle(VercelButtonStyle(iconOnly: true))
                .disabled(active)
                .help(l.t("Edit Playbook", "编辑方案"))

                Button {
                    if active { appState.stopCleanup(id) } else { pendingRecipe = recipe }
                } label: {
                    Label(active ? l.t("Stop", "停止") : l.t("Run", "运行"),
                          systemImage: active ? "stop.fill" : "play.fill").frame(width: 48)
                }
                .buttonStyle(VercelButtonStyle(variant: active ? .destructive : .primary))
                .disabled(appState.stopping.contains(id) || (!active && !appState.running.isEmpty))
            }

            if open {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("$ " + recipe.command).textSelection(.enabled)
                        Spacer()
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(recipe.command, forType: .string)
                        } label: { Image(systemName: "doc.on.doc") }
                        .buttonStyle(VercelButtonStyle(iconOnly: true))
                        .help(l.t("Copy Command", "复制命令"))
                    }
                    if let result {
                        let delta = appState.formatSignedDelta(result.freedBytes)
                        Text(l.t("Exit \(result.exitCode) · Volume change \(delta)", "退出码 \(result.exitCode) · 卷可用空间变化 \(delta)") + String(format: " · %.1fs", result.durationSeconds))
                            .foregroundStyle(t.dim)
                        if !result.stdout.isEmpty {
                            Text(verbatim: result.stdout).foregroundStyle(t.fg).textSelection(.enabled)
                        }
                        if !result.stderr.isEmpty {
                            Text(verbatim: result.stderr).foregroundStyle(t.crit).textSelection(.enabled)
                        }
                    }
                }
                .font(.system(size: 11, design: .monospaced))
                .padding(10).background(t.codeBg, in: RoundedRectangle(cornerRadius: 6))
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(active ? t.accentSoft : hovered == id ? t.surfaceStrong : Color.clear)
        .onHover { inside in
            if inside { hovered = id } else if hovered == id { hovered = nil }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: open)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: active)
    }
}

// See PlaybookEditor.swift for the custom recipe editor.
private struct RiskBadge: View {
    @Environment(\.colorScheme) private var colorScheme
    let risk: CleanupRisk
    let l10n: L10n

    var body: some View {
        let t = ThemeTokens.vercel(for: colorScheme)
        let fg: Color = {
            switch risk {
            case .safe: return t.dim
            case .moderate: return t.warn
            case .caution: return t.crit
            }
        }()
        let bg: Color = {
            switch risk {
            case .safe: return t.surfaceStrong
            case .moderate: return t.warnSoft
            case .caution: return t.critSoft
            }
        }()

        Text(l10n.riskBadge(risk))
            .font(.system(size: 9.5, weight: .semibold))
            .tracking(0.4)
            .foregroundStyle(fg)
            .padding(.horizontal, 6)
            .frame(height: 18)
            .background(bg, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    }
}

extension CleanupsView {
    private var filters: [String] {
        appState.l10n.isChinese ? ["全部", "推荐", "安全", "谨慎", "自定义", "最近执行", "维护"] :
            ["All", "Recommended", "Safe", "Caution", "Custom", "Recent", "Maintenance"]
    }

    private var filtered: [CleanupRecipe] {
        appState.recipes.filter { r in
            guard appState.cleanupQuery.isEmpty || r.name.localizedCaseInsensitiveContains(appState.cleanupQuery) else { return false }
            switch filter {
            case 1: return r.risk == .safe && CleanupRecipe.defaultRecipes.contains(r) && (appState.recipeEstimates[r.id] ?? 0) > 0
            case 2: return r.risk == .safe
            case 3: return r.risk != .safe
            case 4: return appState.isCustomRecipe(r)
            case 5: return appState.results[r.id] != nil
            case 6: return r.targetPaths.isEmpty
            default: return true
            }
        }
    }
}
