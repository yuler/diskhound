import Foundation

public enum CleanupEstimate: Equatable, Sendable {
    case unknown
    case bytes(Int64)

    public static func measure(_ recipe: CleanupRecipe) async -> Self {
        // Never execute user commands or infer deletion scope from custom target paths.
        guard CleanupRecipe.defaultRecipes.contains(recipe), !Task.isCancelled else { return .unknown }
        switch recipe.id {
        case "homebrew-cache":
            let control = CleanupControl()
            return await withTaskCancellationHandler {
                var preview = recipe
                preview.command = "HOMEBREW_NO_AUTO_UPDATE=1 exec brew cleanup --dry-run --prune=all -s"
                let result = CleanupExecutor.run(recipe: preview, control: control)
                guard result.exitCode == 0 else { return .unknown }
                return brewSummary(result.stdout + "\n" + result.stderr)
            } onCancel: {
                control.stop()
            }
        case "npm-cache-clean":
            // Only the explicit rm targets are independent of npm's cache configuration.
            let root = DiskhoundPaths.expandTilde("~/.npm")
            var total: Int64 = 0
            for name in ["_npx", "content-v2", "index-v5", "node-sass"] {
                guard case let .bytes(size) = scan(root + "/" + name, glob: false) else { return .unknown }
                total += size
            }
            return total > 0 ? .bytes(total) : .unknown
        case "go-build-cache":
            let path = ProcessInfo.processInfo.environment["GOCACHE"] ?? DiskhoundPaths.expandTilde(recipe.targetPaths[0])
            guard path.hasPrefix("/") else { return .unknown }
            return scan(path, glob: false)
        case "old-user-logs":
            return scan(DiskhoundPaths.expandTilde(recipe.targetPaths[0]), glob: false,
                        olderThan: Date().addingTimeInterval(-30 * 86400))
        default:
            guard let path = recipe.targetPaths.first, recipe.command.hasSuffix("rm -rf \(path)/*") else {
                return .unknown
            }
            return scan(DiskhoundPaths.expandTilde(path), glob: true)
        }
    }

    static func brewSummary(_ output: String) -> Self {
        if output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .bytes(0) }
        guard let match = output.firstMatch(of: /would free approximately ([0-9.]+)\s*([KMGT]?)B of disk space/),
              let value = Double(match.1),
              let power = ["", "K", "M", "G", "T"].firstIndex(of: String(match.2)),
              let bytes = Int64(exactly: (value * pow(1000.0, Double(power))).rounded()) else { return .unknown }
        return .bytes(bytes)
    }

    static func scan(_ path: String, glob: Bool, olderThan: Date? = nil) -> Self {
        var root = stat()
        guard lstat(path, &root) == 0 else { return errno == ENOENT ? .bytes(0) : .unknown }
        guard root.st_mode & S_IFMT == S_IFDIR else { return .unknown }
        var failed = false
        guard let entries = FileManager.default.enumerator(
            at: URL(fileURLWithPath: path, isDirectory: true), includingPropertiesForKeys: [],
            errorHandler: { _, _ in failed = true; return false }
        ) else { return .unknown }

        var total: Int64 = 0
        for case let url as URL in entries {
            if Task.isCancelled { return .unknown }
            // Shell * excludes dotfiles only at the top level.
            if glob && entries.level == 1 && url.lastPathComponent.hasPrefix(".") {
                if url.hasDirectoryPath { entries.skipDescendants() }
                continue
            }
            var item = stat()
            guard lstat(url.path, &item) == 0 else { return .unknown }
            // Shared hard links may remain after removal. Never follow symlinks.
            guard item.st_mode & S_IFMT == S_IFREG, item.st_nlink == 1 else { continue }
            if let olderThan, Double(item.st_mtimespec.tv_sec) >= olderThan.timeIntervalSince1970 { continue }
            total += item.st_blocks * 512
        }
        return failed ? .unknown : .bytes(total)
    }
}
