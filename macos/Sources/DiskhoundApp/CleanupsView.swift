import SwiftUI
import AppKit
import DiskhoundCore

/// Row 03: Cleanup Playbooks — 1:1 2-column compact Grid + Result Sheet (03b) + Custom Editor Sheet (03c).
struct CleanupsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var appState: AppState

    @State private var pendingRecipe: CleanupRecipe?
    @State private var runningRecipeID: String?
    @State private var lastResult: CleanupRunResult?
    @State private var editingRecipe: PlaybookEditorDraft?

    private let columns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12),
    ]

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
                    Text(l.t(
                        "\(appState.recipes.count) playbooks (\(builtInCount) built-in · \(customCount) custom) · ~/.config/diskhound/recipes.toml",
                        "共 \(appState.recipes.count) 个方案（\(builtInCount) 个内置 · \(customCount) 个自定义）· ~/.config/diskhound/recipes.toml"
                    ))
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

                    Button {
                        let url = appState.configDirectoryURL.appendingPathComponent("recipes.toml")
                        NSWorkspace.shared.open(url)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "folder")
                                .font(.system(size: 10.5))
                            Text(l.t("Open TOML", "打开 TOML"))
                        }
                    }
                    .buttonStyle(VercelButtonStyle(variant: .secondary, compact: true))

                    Button {
                        editingRecipe = PlaybookEditorDraft.newDraft()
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

            // 2-Column Compact Grid
            ScrollView {
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(appState.recipes) { recipe in
                        recipeCard(recipe, t: t, l: l)
                    }
                }
                .padding(.bottom, 4)
            }

            // Footer summary bar
            HStack {
                HStack(spacing: 4) {
                    Text(l.t("Total reclaimable estimate:", "预计可释放总计："))
                        .foregroundStyle(t.dim)
                    Text(appState.formatHuman(appState.totalReclaimableEstimateBytes))
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(t.fg)
                }
                Spacer()
                Text(l.t("Click edit on any playbook to customize command or target paths", "点击任意方案的编辑按钮可自定义命令或目标路径"))
                    .foregroundStyle(t.dim)
            }
            .font(.system(size: 11))
            .padding(.horizontal, 2)
        }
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
                let target = recipe
                pendingRecipe = nil
                runningRecipeID = target.id
                Task {
                    let result = await appState.runCleanup(target)
                    runningRecipeID = nil
                    lastResult = result
                }
            }
            Button(l.t("Cancel", "取消"), role: .cancel) {
                pendingRecipe = nil
            }
        } message: { recipe in
            Text(l.t("This will execute:\n\(recipe.command)", "将执行以下命令：\n\(recipe.command)"))
        }
        .sheet(item: Binding(
            get: { lastResult.map { CleanupResultBox(result: $0) } },
            set: { if $0 == nil { lastResult = nil } }
        )) { box in
            CleanupResultSheet(appState: appState, result: box.result) {
                lastResult = nil
            }
        }
        .sheet(item: $editingRecipe) { draft in
            PlaybookEditorSheet(
                l10n: l,
                draft: draft,
                onSave: { recipe in
                    appState.saveRecipe(recipe)
                    editingRecipe = nil
                },
                onDelete: draft.isNew ? nil : {
                    appState.deleteRecipe(id: draft.id)
                    editingRecipe = nil
                },
                onCancel: {
                    editingRecipe = nil
                }
            )
        }
    }

    private func recipeCard(_ recipe: CleanupRecipe, t: ThemeTokens, l: L10n) -> some View {
        VercelCard(padding: EdgeInsets(top: 13, leading: 14, bottom: 13, trailing: 14)) {
            VStack(alignment: .leading, spacing: 8) {
                // Row 1: Title + Risk + Custom + Estimate
                HStack(spacing: 6) {
                    Text(recipe.name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(t.fg)
                        .lineLimit(1)

                    RiskBadge(risk: recipe.risk, l10n: l)

                    if appState.isCustomRecipe(recipe) {
                        Text(l.t("CUSTOM", "自定义"))
                            .font(.system(size: 9.5, weight: .semibold))
                            .tracking(0.4)
                            .foregroundStyle(t.accent)
                            .padding(.horizontal, 6)
                            .frame(height: 18)
                            .background(t.accentSoft, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }

                    Spacer(minLength: 4)

                    if let est = appState.recipeEstimates[recipe.id], est > 0 {
                        if appState.isPartialPruneRecipe(recipe) {
                            Text(l.t("Total \(appState.formatHuman(est))", "总计 \(appState.formatHuman(est))"))
                                .font(.system(size: 11, design: .monospaced))
                                .monospacedDigit()
                                .foregroundStyle(t.dim)
                        } else {
                            Text(appState.formatHuman(est))
                                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                .monospacedDigit()
                                .foregroundStyle(t.fg)
                        }
                    } else {
                        Text("--")
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(t.dim)
                    }
                }

                // Row 2: Description
                Text(recipe.description.isEmpty ? l.t("No description", "暂无描述") : recipe.description)
                    .font(.system(size: 11))
                    .foregroundStyle(t.dim)
                    .lineLimit(2)

                // Row 3: Command preview
                Text(recipe.command)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(t.dim)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(t.codeBg, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .strokeBorder(t.line, lineWidth: 1)
                    )

                // Row 4: Actions
                HStack {
                    HStack(spacing: 5) {
                        Button {
                            editingRecipe = PlaybookEditorDraft(recipe: recipe)
                        } label: {
                            Image(systemName: "pencil")
                                .font(.system(size: 10.5, weight: .medium))
                        }
                        .buttonStyle(VercelButtonStyle(variant: .secondary, compact: true, iconOnly: true))
                        .help(l.t("Edit Playbook", "编辑方案"))

                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(recipe.command, forType: .string)
                        } label: {
                            Image(systemName: "doc.on.doc")
                                .font(.system(size: 10.5, weight: .medium))
                        }
                        .buttonStyle(VercelButtonStyle(variant: .secondary, compact: true, iconOnly: true))
                        .help(l.t("Copy Command", "复制命令"))
                    }

                    Spacer()

                    Button {
                        pendingRecipe = recipe
                    } label: {
                        HStack(spacing: 4) {
                            if runningRecipeID == recipe.id {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 9))
                            }
                            Text(runningRecipeID == recipe.id ? l.t("Running", "运行中") : l.t("Run", "运行"))
                        }
                    }
                    .buttonStyle(VercelButtonStyle(variant: .primary, compact: true))
                    .disabled(runningRecipeID != nil)
                }
                .padding(.top, 2)
            }
        }
    }
}

// MARK: - 03b Result Sheet

private struct CleanupResultBox: Identifiable {
    let id = UUID()
    let result: CleanupRunResult
}

private struct CleanupResultSheet: View {
    @Environment(\.colorScheme) private var colorScheme
    let appState: AppState
    let result: CleanupRunResult
    let onDismiss: () -> Void

    var body: some View {
        let t = ThemeTokens.vercel(for: colorScheme)
        let l = appState.l10n
        let logText = buildLogText(l: l)

        VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .center) {
                HStack(spacing: 9) {
                    Image(systemName: result.exitCode == 0 ? "checkmark" : "xmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(result.exitCode == 0 ? t.fg : t.crit)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(result.recipe.name) · \(result.exitCode == 0 ? l.t("Completed", "已完成") : l.t("Failed", "失败"))")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(t.fg)
                        Text(l.t(
                            "Exit \(result.exitCode) · Took \(String(format: "%.1fs", result.durationSeconds))",
                            "退出码 \(result.exitCode) · 耗时 \(String(format: "%.1f", result.durationSeconds)) 秒"
                        ))
                            .font(.system(size: 11))
                            .foregroundStyle(t.dim)
                    }
                }
                Spacer()
                Text(l.t("FREED \(appState.formatSignedDelta(result.freedBytes))", "已释放 \(appState.formatSignedDelta(result.freedBytes))"))
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(t.dim)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(t.surfaceStrong, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            }

            ScrollView {
                Text(logText)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(t.fg)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
            .frame(minHeight: 150, maxHeight: 260)
            .background(t.codeBg, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(t.line, lineWidth: 1)
            )

            HStack {
                if let snap = appState.snapshot {
                    Text(l.t("Hard Available: \(appState.formatCompact(snap.hardAvailableBytes))", "真实可用：\(appState.formatCompact(snap.hardAvailableBytes))"))
                        .font(.system(size: 11))
                        .foregroundStyle(t.dim)
                }
                Spacer()
                HStack(spacing: 8) {
                    Button(l.t("Copy Log", "复制日志")) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(logText, forType: .string)
                    }
                    .buttonStyle(VercelButtonStyle(variant: .secondary, compact: true))

                    Button(l.t("Done", "完成")) {
                        onDismiss()
                    }
                    .buttonStyle(VercelButtonStyle(variant: .primary, compact: true))
                }
            }
        }
        .padding(20)
        .frame(width: 500)
        .background(t.win)
    }

    private func buildLogText(l: L10n) -> String {
        var parts = ["$ \(result.recipe.command)"]
        let out = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        let err = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        if !out.isEmpty { parts.append(out) }
        if !err.isEmpty { parts.append("[stderr]\n\(err)") }
        if out.isEmpty && err.isEmpty { parts.append(l.t("(no output)", "（无输出）")) }
        return parts.joined(separator: "\n")
    }
}

// MARK: - 03c Custom Playbook Editor Sheet

private struct PlaybookEditorDraft: Identifiable {
    let id: String
    let isNew: Bool
    var name: String
    var description: String
    var command: String
    var targetPathsText: String
    var risk: CleanupRisk

    init(recipe: CleanupRecipe) {
        self.id = recipe.id
        self.isNew = false
        self.name = recipe.name
        self.description = recipe.description
        self.command = recipe.command
        self.targetPathsText = recipe.targetPaths.joined(separator: ", ")
        self.risk = recipe.risk
    }

    init(id: String, isNew: Bool, name: String, description: String, command: String, targetPathsText: String, risk: CleanupRisk) {
        self.id = id
        self.isNew = isNew
        self.name = name
        self.description = description
        self.command = command
        self.targetPathsText = targetPathsText
        self.risk = risk
    }

    static func newDraft() -> PlaybookEditorDraft {
        PlaybookEditorDraft(
            id: "custom-\(UUID().uuidString.prefix(8).lowercased())",
            isNew: true,
            name: "",
            description: "",
            command: "",
            targetPathsText: "",
            risk: .safe
        )
    }

    func toRecipe() -> CleanupRecipe {
        let paths = targetPathsText
            .split(whereSeparator: { $0 == "," || $0 == "\n" })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanID: String = {
            if !isNew { return id }
            let slug = cleanName.lowercased()
                .replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression)
                .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
            return slug.isEmpty ? id : "custom-\(slug)"
        }()

        return CleanupRecipe(
            id: cleanID,
            name: cleanName,
            description: description.trimmingCharacters(in: .whitespacesAndNewlines),
            command: command.trimmingCharacters(in: .whitespacesAndNewlines),
            targetPaths: paths,
            risk: risk
        )
    }
}

private struct PlaybookEditorSheet: View {
    @Environment(\.colorScheme) private var colorScheme
    let l10n: L10n
    @State var draft: PlaybookEditorDraft
    let onSave: (CleanupRecipe) -> Void
    let onDelete: (() -> Void)?
    let onCancel: () -> Void

    private var canSave: Bool {
        !draft.name.trimmingCharacters(in: .whitespaces).isEmpty &&
        !draft.command.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        let t = ThemeTokens.vercel(for: colorScheme)
        let l = l10n

        VStack(alignment: .leading, spacing: 13) {
            VStack(alignment: .leading, spacing: 2) {
                Text(draft.isNew ? l.t("New Custom Playbook", "新建自定义方案") : l.t("Edit Playbook", "编辑方案"))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(t.fg)
                Text(l.t("Writes directly to ~/.config/diskhound/recipes.toml", "直接写入 ~/.config/diskhound/recipes.toml"))
                    .font(.system(size: 11))
                    .foregroundStyle(t.dim)
            }

            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 5) {
                    KickerText(l.t("Playbook Name", "方案名称"))
                    TextField(l.t("e.g. pnpm Store Prune", "例如：pnpm 缓存清理"), text: $draft.name)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .padding(.horizontal, 9)
                        .frame(height: 28)
                        .background(t.codeBg, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(t.line, lineWidth: 1))
                }

                VStack(alignment: .leading, spacing: 5) {
                    KickerText(l.t("Risk Level", "风险等级"))
                    VercelSegmentedControl(
                        items: CleanupRisk.allCases,
                        selection: $draft.risk,
                        title: { l.risk($0) },
                        compact: true
                    )
                }
            }

            VStack(alignment: .leading, spacing: 5) {
                KickerText(l.t("Description", "描述"))
                TextField(l.t("Short explanation of what gets cleaned", "简要说明清理内容"), text: $draft.description)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .padding(.horizontal, 9)
                    .frame(height: 28)
                    .background(t.codeBg, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(t.line, lineWidth: 1))
            }

            VStack(alignment: .leading, spacing: 5) {
                KickerText(l.t("Cleanup Command", "清理命令"))
                TextField(l.t("e.g. pnpm store prune", "例如：pnpm store prune"), text: $draft.command)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5, design: .monospaced))
                    .padding(.horizontal, 9)
                    .frame(height: 28)
                    .background(t.codeBg, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(t.line, lineWidth: 1))
            }

            VStack(alignment: .leading, spacing: 5) {
                KickerText(l.t("Target Paths for Size Estimate (optional, comma-separated)", "用于估算大小的目标路径（可选，逗号分隔）"))
                TextField(l.t("e.g. ~/Library/pnpm/store", "例如：~/Library/pnpm/store"), text: $draft.targetPathsText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5, design: .monospaced))
                    .padding(.horizontal, 9)
                    .frame(height: 28)
                    .background(t.codeBg, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(t.line, lineWidth: 1))
            }

            HStack {
                if let onDelete {
                    Button {
                        onDelete()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "trash")
                                .font(.system(size: 10.5))
                            Text(l.t("Delete", "删除"))
                        }
                    }
                    .buttonStyle(VercelButtonStyle(variant: .destructive, compact: true))
                }

                Spacer()

                HStack(spacing: 8) {
                    Button(l.t("Cancel", "取消")) {
                        onCancel()
                    }
                    .buttonStyle(VercelButtonStyle(variant: .secondary, compact: true))

                    Button {
                        onSave(draft.toRecipe())
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "checkmark")
                                .font(.system(size: 10.5, weight: .semibold))
                            Text(l.t("Save Playbook", "保存方案"))
                        }
                    }
                    .buttonStyle(VercelButtonStyle(variant: .primary, compact: true))
                    .disabled(!canSave)
                }
            }
            .padding(.top, 4)
        }
        .padding(20)
        .frame(width: 520)
        .background(t.win)
    }
}

extension CleanupRisk: Identifiable {
    public var id: String { rawValue }
}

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
