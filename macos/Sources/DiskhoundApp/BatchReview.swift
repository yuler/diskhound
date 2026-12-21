import SwiftUI
import DiskhoundCore

extension AppState {
    func startBatch(_ batch: [CleanupRecipe]) {
        guard running.isEmpty, let first = batch.first, batch.allSatisfy(recipes.contains) else { return }
        cleanupQueue = Array(batch.dropFirst())
        runCleanup(first)
    }

    func refreshRecipeEstimates() async {
        let currentRecipes = recipes
        let sizes = await Task.detached(priority: .utility) {
            var map: [String: Int64] = [:]
            for path in Set(currentRecipes.flatMap { DirectoryScanner.distinctRoots($0.targetPaths) }) {
                let (size, status) = DirectoryScanner.measurement(atPath: path)
                if status == .available { map[path] = size }
            }
            return map
        }.value
        guard recipes == currentRecipes else { return }
        rootSizes = sizes
        recipeEstimates = [:]
        for r in recipes {
            let paths = DirectoryScanner.distinctRoots(r.targetPaths)
            let values = paths.compactMap { sizes[$0] }
            if !paths.isEmpty && paths.count == values.count { recipeEstimates[r.id] = values.reduce(0, +) }
        }
    }

    func estimate(_ batch: [CleanupRecipe]) -> String {
        let known = batch.filter { recipeEstimates[$0.id] != nil && !isPartialPruneRecipe($0) }
        let roots = DirectoryScanner.distinctRoots(known.flatMap(\.targetPaths))
        let bytes = roots.compactMap { rootSizes[$0] }.reduce(0, +)
        let missing = batch.count - known.count
        return formatHuman(bytes) + (missing == 0 ? "" : l10n.t(" + \(missing) unknown", " + \(missing) 项未知"))
    }
}

struct BatchReview: View {
    @Bindable var appState: AppState
    let recipes: [CleanupRecipe]
    let approve: () -> Void
    @State private var accepted = Set<String>()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let l = appState.l10n
        let extra = Set(recipes.filter { $0.risk != .safe || !CleanupRecipe.defaultRecipes.contains($0) }.map(\.id))
        let changed = !recipes.allSatisfy(appState.recipes.contains)
        VStack(alignment: .leading, spacing: 12) {
            Text(l.t("Review commands in execution order", "按执行顺序检查命令")).font(.headline)
            ScrollView {
                ForEach(recipes) { recipe in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(recipe.name).bold()
                        Text(recipe.description).font(.callout)
                        Text(recipe.command).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                        if extra.contains(recipe.id) {
                            Toggle(l.t("I approve this command", "确认执行此命令"), isOn: Binding(
                                get: { accepted.contains(recipe.id) },
                                set: { if $0 { accepted.insert(recipe.id) } else { accepted.remove(recipe.id) } }))
                        }
                        Divider()
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            if changed { Text(l.t("Recipes changed. Review again.", "方案已更改，请重新检查。")).foregroundStyle(.red) }
            HStack {
                Text(appState.estimate(recipes))
                Spacer()
                Button(l.t("Cancel", "取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(l.t("Run selected", "执行所选方案"), role: .destructive, action: approve)
                    .disabled(changed || !extra.isSubset(of: accepted) || !appState.running.isEmpty)
            }
        }.padding(22).frame(width: 520, height: 410)
    }
}

struct CleanupSummary: View {
    @Bindable var appState: AppState
    let result: CleanupRunResult
    var body: some View {
        let l = appState.l10n
        HStack {
            VStack(alignment: .leading) {
                Text(result.recipe.name + " · " + (appState.stopped.contains(result.recipe.id) ?
                    l.t("Stopped", "已停止") : "Exit \(result.exitCode)"))
                Text(l.t("Volume change", "卷可用空间变化") + " · " +
                     appState.formatHuman(result.beforeHardAvailableBytes) + " → " +
                     appState.formatHuman(result.afterHardAvailableBytes)).font(.caption)
            }
            Spacer()
            Text(appState.formatSignedDelta(result.freedBytes)).font(.title3.monospacedDigit())
            Button { appState.lastRun = nil } label: { Image(systemName: "xmark") }.buttonStyle(.plain)
        }.padding(10).background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
    }
}
