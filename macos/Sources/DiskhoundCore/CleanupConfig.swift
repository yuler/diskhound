import Foundation

public enum CleanupRisk: String, Sendable, Codable, CaseIterable {
    case safe
    case moderate
    case caution
}

public enum CleanupEstimate: Sendable, Equatable {
    case unknown
    case bytes(Int64)

    public init(recipe: CleanupRecipe, estimatedBytes: Int64) {
        if recipe.targetPaths.isEmpty {
            self = .unknown
        } else {
            self = .bytes(estimatedBytes)
        }
    }
}

public struct CleanupRunResult: Sendable, Codable, Equatable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String
    public let durationSeconds: Double

    public var succeeded: Bool { exitCode == 0 }

    public init(exitCode: Int32, stdout: String, stderr: String, durationSeconds: Double) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
        self.durationSeconds = durationSeconds
    }
}

public struct CleanupRecipe: Sendable, Codable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var description: String
    public var command: String
    public var targetPaths: [String]
    public var risk: CleanupRisk
    /// Explicit remote execution override. When `nil`, built-in `.safe` recipes default to `true`;
    /// built-in `.moderate`/`.caution` and all custom recipes default to `false`.
    public var allowRemote: Bool?
    /// Whether this recipe is pinned as an iOS lock-screen quick action (only valid for built-in `.safe` recipes).
    public var pinnedQuickAction: Bool

    public init(
        id: String,
        name: String,
        description: String,
        command: String,
        targetPaths: [String] = [],
        risk: CleanupRisk = .safe,
        allowRemote: Bool? = nil,
        pinnedQuickAction: Bool = false
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.command = command
        self.targetPaths = targetPaths
        self.risk = risk
        self.allowRemote = allowRemote
        self.pinnedQuickAction = pinnedQuickAction
    }

    /// True when this recipe matches an unmodified built-in default recipe (ignoring remote policy flags).
    public var isBuiltInDefault: Bool {
        CleanupRecipe.defaultRecipes.contains { builtIn in
            builtIn.id == id &&
            builtIn.name == name &&
            builtIn.description == description &&
            builtIn.command == command &&
            builtIn.targetPaths == targetPaths &&
            builtIn.risk == risk
        }
    }

    public func effectiveAllowRemote(isCustom: Bool) -> Bool {
        if let allowRemote {
            return allowRemote
        }
        return !isCustom && risk == .safe
    }

    public func canPinQuickAction(isCustom: Bool) -> Bool {
        !isCustom && risk == .safe
    }

    public static let defaultRecipes: [CleanupRecipe] = [
        CleanupRecipe(
            id: "xcode-derived-data",
            name: "Clean Xcode DerivedData",
            description: "Remove Xcode intermediate build artifacts (safe to rebuild).",
            command: "rm -rf ~/Library/Developer/Xcode/DerivedData/*",
            targetPaths: ["~/Library/Developer/Xcode/DerivedData"],
            risk: .safe
        ),
        CleanupRecipe(
            id: "homebrew-cache",
            name: "Prune Homebrew Cache",
            description: "Remove old Homebrew downloads and outdated formula versions.",
            command: "brew cleanup --prune=all -s",
            targetPaths: ["~/Library/Caches/Homebrew"],
            risk: .safe
        ),
        CleanupRecipe(
            id: "pnpm-store-prune",
            name: "Prune pnpm Store",
            description: "Remove unreferenced packages from the global pnpm store (packages used by active projects remain).",
            command: "pnpm store prune",
            targetPaths: ["~/Library/pnpm/store"],
            risk: .safe
        ),
        CleanupRecipe(
            id: "npm-cache-clean",
            name: "Clean npm Cache",
            description: "Clear npm's download cache, npx cache, and legacy cache folders.",
            command: "npm cache clean --force && rm -rf ~/.npm/_npx ~/.npm/content-v2 ~/.npm/index-v5 ~/.npm/node-sass",
            targetPaths: ["~/.npm"],
            risk: .safe
        ),
        CleanupRecipe(
            id: "ios-simulator-caches",
            name: "Clean iOS Simulator Caches",
            description: "Delete unavailable simulator runtimes and clear CoreSimulator caches.",
            command: "xcrun simctl delete unavailable && rm -rf ~/Library/Developer/CoreSimulator/Caches/*",
            targetPaths: ["~/Library/Developer/CoreSimulator/Caches"],
            risk: .safe
        ),
        CleanupRecipe(
            id: "google-caches",
            name: "Clean Google & Chrome Caches",
            description: "Clear Google and Chrome rebuildable browser caches.",
            command: "rm -rf ~/Library/Caches/Google/*",
            targetPaths: ["~/Library/Caches/Google"],
            risk: .safe
        ),
        CleanupRecipe(
            id: "go-build-cache",
            name: "Clean Go Build Cache",
            description: "Remove Go compiler build cache (safe to rebuild).",
            command: "go clean -cache",
            targetPaths: ["~/Library/Caches/go-build"],
            risk: .safe
        ),
        CleanupRecipe(
            id: "mise-prune-cache",
            name: "Prune mise Tools & Cache",
            description: "Remove unused mise tool versions and clear mise download cache.",
            command: "mise prune -y && rm -rf ~/Library/Caches/mise/*",
            targetPaths: ["~/Library/Caches/mise"],
            risk: .safe
        ),
        CleanupRecipe(
            id: "gradle-caches",
            name: "Clean Gradle Caches",
            description: "Remove Gradle downloaded dependency and build caches.",
            command: "rm -rf ~/.gradle/caches/*",
            targetPaths: ["~/.gradle/caches"],
            risk: .safe
        ),
        CleanupRecipe(
            id: "old-user-logs",
            name: "Clean Old User Logs (>30d)",
            description: "Delete log files older than 30 days in ~/Library/Logs.",
            command: "find ~/Library/Logs -type f -mtime +30 -delete",
            targetPaths: ["~/Library/Logs"],
            risk: .safe
        ),
        CleanupRecipe(
            id: "ios-simulator-shutdown",
            name: "Shutdown All iOS Simulators",
            description: "Stop running iOS Simulator processes to reclaim memory and swap.",
            command: "xcrun simctl shutdown all",
            targetPaths: [],
            risk: .safe
        ),
        CleanupRecipe(
            id: "tm-local-snapshots",
            name: "Thin Time Machine Local Snapshots",
            description: "Ask APFS to reclaim purgeable local Time Machine snapshots (up to 20 GB).",
            command: "tmutil thinlocalsnapshots / 21474836480 4",
            targetPaths: [],
            risk: .safe
        ),
        CleanupRecipe(
            id: "docker-prune",
            name: "Prune Unused Docker Data",
            description: "Remove stopped containers, dangling images, and unused build cache.",
            command: "docker system prune -af",
            targetPaths: ["~/.colima", "~/Library/Containers/com.docker.docker/Data"],
            risk: .moderate
        ),
        CleanupRecipe(
            id: "gh-runner-work",
            name: "Clean GitHub Runner _work",
            description: "Clear stale build workspaces in ~/actions-runner/_work (ensure no job is running).",
            command: "rm -rf ~/actions-runner/_work/*",
            targetPaths: ["~/actions-runner/_work"],
            risk: .caution
        ),
    ]
}
