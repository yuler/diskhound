import SwiftUI
import DiskhoundCore

// MARK: - 03c Custom Playbook Editor Sheet

struct PlaybookEditorDraft: Identifiable {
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

struct PlaybookEditorSheet: View {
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
