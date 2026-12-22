import SwiftUI
import DiskhoundCore

struct CleanupsView: View {
    @Bindable var appState: AppState
    @State private var pending: CleanupRecipe?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduced

    // Keep the board's first four cards, then expose all other configured recipes by scrolling.
    private var recipes: [CleanupRecipe] {
        let first = ["homebrew-cache", "xcode-derived-data", "pnpm-store-prune", "ios-simulator-caches"]
        return first.compactMap { id in appState.recipes.first { $0.id == id } }
            + appState.recipes.filter { !first.contains($0.id) }
    }

    var body: some View {
        let l = appState.l10n
        VStack(spacing: 9) {
            HStack {
                Text(l.t("Clear caches", "清理缓存")).font(.system(size: 14, weight: .semibold))
                Spacer()
                Button { appState.editingRecipe = .newDraft() } label: {
                    Label(l.t("New cleanup", "新建方案"), systemImage: "plus")
                }.buttonStyle(VercelButtonStyle()).disabled(appState.running != nil)
            }
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10) {
                    ForEach(recipes) { recipe in card(recipe) }
                }
            }.scrollIndicators(.never)
        }
        .alert(l.t("Run cleanup?", "确认清理？"), isPresented: Binding(
            get: { pending != nil }, set: { if !$0 { pending = nil } }
        ), presenting: pending) { recipe in
            Button(l.t("Cancel", "取消"), role: .cancel) {}
            Button(l.t("Run", "执行"), role: .destructive) { appState.runCleanup(recipe) }
        } message: { recipe in
            let info = description(for: recipe)
            Text([info.title, info.detail, info.custom ? recipe.command : ""].joined(separator: "\n"))
        }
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

    private func card(_ recipe: CleanupRecipe) -> some View {
        let l = appState.l10n
        let t = ThemeTokens.vercel(for: scheme)
        let info = description(for: recipe)
        let symbols = ["xcode-derived-data": "slider.horizontal.3", "pnpm-store-prune": "doc", "ios-simulator-caches": "sun.max"]
        return VercelCard(padding: EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14)) {
            VStack(alignment: .leading, spacing: 6) {
                Label(info.title, systemImage: symbols[recipe.id] ?? "folder")
                    .font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(info.detail).font(.system(size: 11.5)).lineLimit(2).foregroundStyle(t.dim).help(info.detail)
                Spacer(minLength: 0)
                HStack {
                    if info.custom {
                        Button(l.t("Edit", "编辑")) { appState.editingRecipe = .init(recipe: recipe) }
                            .buttonStyle(.plain).disabled(appState.running != nil)
                    }
                    if recipe.risk != .safe { Text(l.risk(recipe.risk)).foregroundStyle(t.warn) }
                    Spacer()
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
                }.frame(height: 26)
            }
            .frame(height: 82)
            .animation(reduced ? nil : .easeOut(duration: 0.2), value: appState.feedback?.recipe.id)
        }
    }
}
