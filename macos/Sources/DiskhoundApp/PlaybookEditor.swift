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
            risk: .caution
        )
    }

    func toRecipe() -> CleanupRecipe {
        let paths = targetPathsText
            .split(whereSeparator: { $0 == "," || $0 == "\n" })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return CleanupRecipe(
            id: id,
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

    @State private var deleting = false

    var body: some View {
        let t = ThemeTokens.vercel(for: colorScheme)
        let l = l10n
        VStack(alignment: .leading, spacing: 11) {
            Text(draft.isNew ? l.t("New cleanup", "新建方案") : l.t("Edit cleanup", "编辑方案"))
                .font(.system(size: 14, weight: .semibold))
            field(l.t("Name", "名称"), l.t("Cleanup name", "方案名称"), $draft.name)
            field(l.t("Description", "说明"), l.t("What will change?", "描述清理内容"), $draft.description)
            field(l.t("Custom command", "自定义命令"), l.t("Shell command", "输入清理命令"), $draft.command)
            field(l.t("Target paths", "目标路径"), l.t("Optional, comma-separated", "可选，多个路径用逗号分隔"), $draft.targetPathsText)
            HStack {
                Text(l.t("Risk", "风险等级")).foregroundStyle(.secondary)
                Spacer()
                VercelValueGroup(
                    items: [CleanupRisk.safe, .moderate, .caution],
                    selection: $draft.risk,
                    compact: true,
                    help: { l.risk($0) }
                ) { risk in
                    HStack(spacing: 4) {
                        Image(systemName: riskIcon(risk))
                        Text(l.risk(risk))
                    }
                }
            }
            HStack {
                if onDelete != nil {
                    Button(l.t("Delete", "删除")) { deleting = true }
                        .buttonStyle(VercelButtonStyle(variant: .destructive))
                }
                Spacer()
                Button(l.t("Cancel", "取消"), action: onCancel)
                    .buttonStyle(VercelButtonStyle()).keyboardShortcut(.cancelAction)
                Button(l.t("Save", "保存")) { onSave(draft.toRecipe()) }
                    .buttonStyle(VercelButtonStyle(variant: .primary)).disabled(!canSave)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .font(.system(size: 12)).padding(20).frame(width: 384).background(t.win)
        .alert(l.t("Delete this cleanup?", "删除此方案？"), isPresented: $deleting) {
            Button(l.t("Delete", "删除"), role: .destructive) { onDelete?() }
            Button(l.t("Cancel", "取消"), role: .cancel) {}
        }
    }

    private func riskIcon(_ risk: CleanupRisk) -> String {
        switch risk {
        case .safe: "checkmark.shield"
        case .moderate: "exclamationmark.shield"
        case .caution: "exclamationmark.triangle"
        }
    }

    private func field(_ title: String, _ hint: String, _ value: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).foregroundStyle(.secondary)
            TextField(hint, text: value).textFieldStyle(.roundedBorder).accessibilityLabel(title)
        }
    }
}
