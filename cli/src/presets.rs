#[cfg(not(target_os = "macos"))]
use std::env;
#[cfg(not(target_os = "macos"))]
use std::fs;
#[cfg(not(target_os = "macos"))]
use std::path::Path;

use serde::{Deserialize, Serialize};

use crate::config::{CleanupRecipe, CleanupRisk, WatchKind, WatchedDirectory};

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct WatchPreset {
    pub id: String,
    pub name: String,
    pub description: String,
    pub entries: Vec<WatchedDirectory>,
}

impl WatchPreset {
    pub fn all() -> Vec<Self> {
        #[cfg(target_os = "macos")]
        {
            macos_watch_presets()
        }
        #[cfg(not(target_os = "macos"))]
        {
            linux_watch_presets()
        }
    }

    pub fn find(id: &str) -> Option<Self> {
        Self::all().into_iter().find(|p| p.id == id)
    }
}

pub fn default_watched_directories() -> Vec<WatchedDirectory> {
    #[cfg(target_os = "macos")]
    {
        vec![
            WatchedDirectory::folder("Downloads", "~/Downloads"),
            WatchedDirectory::folder("Trash", "~/.Trash"),
            WatchedDirectory::folder("Desktop", "~/Desktop"),
            WatchedDirectory::folder("Movies", "~/Movies"),
        ]
    }
    #[cfg(not(target_os = "macos"))]
    {
        let mut dirs = vec![
            WatchedDirectory::folder("Downloads", "~/Downloads"),
            WatchedDirectory::folder("Trash", "~/.local/share/Trash"),
            WatchedDirectory::folder("User Cache", "~/.cache"),
        ];
        if fs::read_dir("/var/log").is_ok() {
            dirs.push(WatchedDirectory {
                label: "System Logs".to_string(),
                path: "/var/log".to_string(),
                kind: WatchKind::Log,
                warn_mb: Some(1024),
            });
        }
        dirs
    }
}

pub fn legacy_macos_directories() -> Vec<WatchedDirectory> {
    vec![
        WatchedDirectory::folder("Xcode DerivedData", "~/Library/Developer/Xcode/DerivedData"),
        WatchedDirectory::folder(
            "CoreSimulator Devices",
            "~/Library/Developer/CoreSimulator/Devices",
        ),
        WatchedDirectory::folder("User Caches", "~/Library/Caches"),
        WatchedDirectory::folder("Homebrew Cache", "~/Library/Caches/Homebrew"),
        WatchedDirectory::folder("pnpm Store", "~/Library/pnpm/store"),
        WatchedDirectory::folder("npm Cache", "~/.npm"),
        WatchedDirectory::folder("Cargo Cache", "~/.cargo"),
        WatchedDirectory::folder("Docker / Colima", "~/.colima"),
        WatchedDirectory::folder(
            "Docker Desktop",
            "~/Library/Containers/com.docker.docker/Data",
        ),
        WatchedDirectory::folder("GitHub Runner (_work)", "~/actions-runner/_work"),
        WatchedDirectory::folder("Downloads", "~/Downloads"),
        WatchedDirectory::folder("Logs", "~/Library/Logs"),
        WatchedDirectory::folder("Trash", "~/.Trash"),
    ]
}

pub fn default_cleanup_recipes() -> Vec<CleanupRecipe> {
    #[cfg(target_os = "macos")]
    {
        macos_default_recipes()
    }
    #[cfg(not(target_os = "macos"))]
    {
        linux_default_recipes()
    }
}

#[cfg(target_os = "macos")]
fn macos_watch_presets() -> Vec<WatchPreset> {
    vec![
        WatchPreset {
            id: "dev-build".into(),
            name: "Dev & Build Caches".into(),
            description: "Xcode, Simulator, Homebrew, npm, pnpm, Cargo, Bun, and Go build caches."
                .into(),
            entries: vec![
                WatchedDirectory::folder(
                    "Xcode DerivedData",
                    "~/Library/Developer/Xcode/DerivedData",
                ),
                WatchedDirectory::folder(
                    "Simulator Caches",
                    "~/Library/Developer/CoreSimulator/Caches",
                ),
                WatchedDirectory::folder("Homebrew Cache", "~/Library/Caches/Homebrew"),
                WatchedDirectory::folder("pnpm Store", "~/Library/pnpm/store"),
                WatchedDirectory::folder("npm Cache", "~/.npm"),
                WatchedDirectory::folder("Cargo Cache", "~/.cargo"),
                WatchedDirectory::folder("Bun Cache", "~/.bun"),
                WatchedDirectory::folder("Go Build Cache", "~/Library/Caches/go-build"),
            ],
        },
        WatchPreset {
            id: "ai-agents".into(),
            name: "AI Agents & CLI Tools".into(),
            description:
                "Local agent binaries, chat stores, and agent logs (~/.codex, ~/.cursor, ~/.local/bin, ~/.gemini)."
                    .into(),
            entries: vec![
                WatchedDirectory {
                    label: "Codex Data & Logs".into(),
                    path: "~/.codex".into(),
                    kind: WatchKind::Log,
                    warn_mb: Some(500),
                },
                WatchedDirectory::folder("Cursor State", "~/.cursor"),
                WatchedDirectory {
                    label: "Local Binaries".into(),
                    path: "~/.local/bin".into(),
                    kind: WatchKind::Folder,
                    warn_mb: Some(1024),
                },
                WatchedDirectory::folder("Gemini CLI Data", "~/.gemini"),
            ],
        },
        WatchPreset {
            id: "app-caches".into(),
            name: "App & Updater Caches".into(),
            description:
                "User application caches (including Electron/ShipIt updaters and browser caches)."
                    .into(),
            entries: vec![
                WatchedDirectory {
                    label: "User Caches".into(),
                    path: "~/Library/Caches".into(),
                    kind: WatchKind::Folder,
                    warn_mb: Some(4096),
                },
                WatchedDirectory {
                    label: "Google Caches".into(),
                    path: "~/Library/Caches/Google".into(),
                    kind: WatchKind::Folder,
                    warn_mb: Some(1024),
                },
            ],
        },
        WatchPreset {
            id: "logs".into(),
            name: "Key Logs".into(),
            description: "System user logs and AI agent logs with size warning thresholds.".into(),
            entries: vec![
                WatchedDirectory {
                    label: "User Logs".into(),
                    path: "~/Library/Logs".into(),
                    kind: WatchKind::Log,
                    warn_mb: Some(500),
                },
                WatchedDirectory {
                    label: "Codex Data & Logs".into(),
                    path: "~/.codex".into(),
                    kind: WatchKind::Log,
                    warn_mb: Some(500),
                },
            ],
        },
    ]
}

#[cfg(not(target_os = "macos"))]
fn linux_watch_presets() -> Vec<WatchPreset> {
    vec![
        WatchPreset {
            id: "dev-build".into(),
            name: "Dev & Build Caches".into(),
            description: "Cargo, npm, pnpm, Bun, Go, and pip caches.".into(),
            entries: vec![
                WatchedDirectory::folder("Cargo Cache", "~/.cargo"),
                WatchedDirectory::folder("npm Cache", "~/.npm"),
                WatchedDirectory::folder("pnpm Store", "~/.local/share/pnpm/store"),
                WatchedDirectory::folder("Bun Cache", "~/.bun"),
                WatchedDirectory::folder("Go Build Cache", "~/.cache/go-build"),
                WatchedDirectory::folder("pip Cache", "~/.cache/pip"),
            ],
        },
        WatchPreset {
            id: "ai-agents".into(),
            name: "AI Agents & CLI Tools".into(),
            description: "Local agent binaries, chat stores, and agent logs (~/.codex, ~/.cursor, ~/.local/bin, ~/.gemini).".into(),
            entries: vec![
                WatchedDirectory {
                    label: "Codex Data & Logs".into(),
                    path: "~/.codex".into(),
                    kind: WatchKind::Log,
                    warn_mb: Some(500),
                },
                WatchedDirectory::folder("Cursor State", "~/.cursor"),
                WatchedDirectory {
                    label: "Local Binaries".into(),
                    path: "~/.local/bin".into(),
                    kind: WatchKind::Folder,
                    warn_mb: Some(1024),
                },
                WatchedDirectory::folder("Gemini CLI Data", "~/.gemini"),
            ],
        },
        WatchPreset {
            id: "app-caches".into(),
            name: "App & Package Caches".into(),
            description: "XDG user caches and Arch AUR helper build caches.".into(),
            entries: vec![
                WatchedDirectory {
                    label: "User Cache".into(),
                    path: "~/.cache".into(),
                    kind: WatchKind::Folder,
                    warn_mb: Some(4096),
                },
                WatchedDirectory::folder("yay Cache", "~/.cache/yay"),
                WatchedDirectory::folder("paru Cache", "~/.cache/paru"),
            ],
        },
        WatchPreset {
            id: "logs".into(),
            name: "Key Logs".into(),
            description: "System logs and AI agent logs with size warning thresholds.".into(),
            entries: vec![
                WatchedDirectory {
                    label: "System Logs".into(),
                    path: "/var/log".into(),
                    kind: WatchKind::Log,
                    warn_mb: Some(1024),
                },
                WatchedDirectory {
                    label: "Codex Data & Logs".into(),
                    path: "~/.codex".into(),
                    kind: WatchKind::Log,
                    warn_mb: Some(500),
                },
            ],
        },
    ]
}

#[cfg(target_os = "macos")]
fn macos_default_recipes() -> Vec<CleanupRecipe> {
    vec![
        CleanupRecipe::new(
            "xcode-derived-data",
            "Clean Xcode DerivedData",
            "Remove Xcode intermediate build artifacts (safe to rebuild).",
            "rm -rf ~/Library/Developer/Xcode/DerivedData/*",
            vec!["~/Library/Developer/Xcode/DerivedData"],
            CleanupRisk::Safe,
        ),
        CleanupRecipe::new(
            "homebrew-cache",
            "Prune Homebrew Cache",
            "Remove old Homebrew downloads and outdated formula versions.",
            "brew cleanup --prune=all -s",
            vec!["~/Library/Caches/Homebrew"],
            CleanupRisk::Safe,
        ),
        CleanupRecipe::new(
            "pnpm-store-prune",
            "Prune pnpm Store",
            "Remove unreferenced packages from the global pnpm store (packages used by active projects remain).",
            "pnpm store prune",
            vec!["~/Library/pnpm/store"],
            CleanupRisk::Safe,
        ),
        CleanupRecipe::new(
            "npm-cache-clean",
            "Clean npm Cache",
            "Clear npm's download cache, npx cache, and legacy cache folders.",
            "npm cache clean --force && rm -rf ~/.npm/_npx ~/.npm/content-v2 ~/.npm/index-v5 ~/.npm/node-sass",
            vec!["~/.npm"],
            CleanupRisk::Safe,
        ),
        CleanupRecipe::new(
            "ios-simulator-caches",
            "Clean iOS Simulator Caches",
            "Delete unavailable simulator runtimes and clear CoreSimulator caches.",
            "xcrun simctl delete unavailable && rm -rf ~/Library/Developer/CoreSimulator/Caches/*",
            vec!["~/Library/Developer/CoreSimulator/Caches"],
            CleanupRisk::Safe,
        ),
        CleanupRecipe::new(
            "google-caches",
            "Clean Google & Chrome Caches",
            "Clear Google and Chrome rebuildable browser caches.",
            "rm -rf ~/Library/Caches/Google/*",
            vec!["~/Library/Caches/Google"],
            CleanupRisk::Safe,
        ),
        CleanupRecipe::new(
            "go-build-cache",
            "Clean Go Build Cache",
            "Remove Go compiler build cache (safe to rebuild).",
            "go clean -cache",
            vec!["~/Library/Caches/go-build"],
            CleanupRisk::Safe,
        ),
        CleanupRecipe::new(
            "mise-prune-cache",
            "Prune mise Tools & Cache",
            "Remove unused mise tool versions and clear mise download cache.",
            "mise prune -y && rm -rf ~/Library/Caches/mise/*",
            vec!["~/Library/Caches/mise"],
            CleanupRisk::Safe,
        ),
        CleanupRecipe::new(
            "gradle-caches",
            "Clean Gradle Caches",
            "Remove Gradle downloaded dependency and build caches.",
            "rm -rf ~/.gradle/caches/*",
            vec!["~/.gradle/caches"],
            CleanupRisk::Safe,
        ),
        CleanupRecipe::new(
            "old-user-logs",
            "Clean Old User Logs (>30d)",
            "Delete log files older than 30 days in ~/Library/Logs.",
            "find ~/Library/Logs -type f -mtime +30 -delete",
            vec!["~/Library/Logs"],
            CleanupRisk::Safe,
        ),
        CleanupRecipe::new(
            "ios-simulator-shutdown",
            "Shutdown All iOS Simulators",
            "Stop running iOS Simulator processes to reclaim memory and swap.",
            "xcrun simctl shutdown all",
            vec![],
            CleanupRisk::Safe,
        ),
        CleanupRecipe::new(
            "tm-local-snapshots",
            "Thin Time Machine Local Snapshots",
            "Ask APFS to reclaim purgeable local Time Machine snapshots (up to 20 GB).",
            "tmutil thinlocalsnapshots / 21474836480 4",
            vec![],
            CleanupRisk::Safe,
        ),
        CleanupRecipe::new(
            "docker-prune",
            "Prune Unused Docker Data",
            "Remove stopped containers, dangling images, and unused build cache.",
            "docker system prune -af",
            vec!["~/.colima", "~/Library/Containers/com.docker.docker/Data"],
            CleanupRisk::Moderate,
        ),
        CleanupRecipe::new(
            "gh-runner-work",
            "Clean GitHub Runner _work",
            "Clear stale build workspaces in ~/actions-runner/_work (ensure no job is running).",
            "rm -rf ~/actions-runner/_work/*",
            vec!["~/actions-runner/_work"],
            CleanupRisk::Caution,
        ),
    ]
}

#[cfg(not(target_os = "macos"))]
fn linux_default_recipes() -> Vec<CleanupRecipe> {
    let mut recipes = Vec::new();

    if command_exists("paccache") {
        recipes.push(CleanupRecipe::new(
            "pacman-cache",
            "Prune Pacman Package Cache",
            "Remove old cached pacman packages, keeping the latest 2 versions.",
            "sudo paccache -rk2",
            vec!["/var/cache/pacman/pkg"],
            CleanupRisk::Safe,
        ));
    } else if command_exists("pacman") {
        recipes.push(CleanupRecipe::new(
            "pacman-cache",
            "Clean Pacman Package Cache",
            "Remove uninstalled packages from /var/cache/pacman/pkg.",
            "sudo pacman -Sc --noconfirm",
            vec!["/var/cache/pacman/pkg"],
            CleanupRisk::Safe,
        ));
    }

    if command_exists("yay") {
        recipes.push(CleanupRecipe::new(
            "yay-cache",
            "Clean yay AUR Cache",
            "Remove cached AUR build artifacts and untracked sources in ~/.cache/yay.",
            "yay -Sca --noconfirm",
            vec!["~/.cache/yay"],
            CleanupRisk::Safe,
        ));
    }

    if command_exists("paru") {
        recipes.push(CleanupRecipe::new(
            "paru-cache",
            "Clean paru AUR Cache",
            "Remove cached AUR build artifacts in ~/.cache/paru.",
            "paru -Sca --noconfirm",
            vec!["~/.cache/paru"],
            CleanupRisk::Safe,
        ));
    }

    if command_exists("journalctl") {
        recipes.push(CleanupRecipe::new(
            "journald-vacuum",
            "Vacuum systemd Journal (>7d)",
            "Retain only the last 7 days of systemd journal logs.",
            "sudo journalctl --vacuum-time=7d",
            vec!["/var/log/journal"],
            CleanupRisk::Safe,
        ));
    }

    if command_exists("cargo") {
        recipes.push(CleanupRecipe::new(
            "cargo-cache",
            "Clean Cargo Registry & Git Cache",
            "Remove cached crate tarballs and git checkouts in ~/.cargo (safe to redownload).",
            "rm -rf ~/.cargo/registry/cache/* ~/.cargo/git/checkouts/*",
            vec!["~/.cargo/registry/cache", "~/.cargo/git/checkouts"],
            CleanupRisk::Safe,
        ));
    }

    if command_exists("npm") {
        recipes.push(CleanupRecipe::new(
            "npm-cache-clean",
            "Clean npm Cache",
            "Clear npm's download cache and npx cache.",
            "npm cache clean --force && rm -rf ~/.npm/_npx",
            vec!["~/.npm"],
            CleanupRisk::Safe,
        ));
    }

    if command_exists("bun") {
        recipes.push(CleanupRecipe::new(
            "bun-cache-clean",
            "Clean Bun Install Cache",
            "Remove Bun's global package install cache.",
            "bun pm cache rm",
            vec!["~/.bun/install/cache"],
            CleanupRisk::Safe,
        ));
    }

    if command_exists("pip") || command_exists("pip3") {
        let pip_cmd = if command_exists("pip3") {
            "pip3 cache purge"
        } else {
            "pip cache purge"
        };
        recipes.push(CleanupRecipe::new(
            "pip-cache-purge",
            "Purge pip Cache",
            "Remove downloaded wheel and source caches from ~/.cache/pip.",
            pip_cmd,
            vec!["~/.cache/pip"],
            CleanupRisk::Safe,
        ));
    }

    if command_exists("docker") {
        recipes.push(CleanupRecipe::new(
            "docker-prune",
            "Prune Unused Docker Data",
            "Remove stopped containers, dangling images, and unused build cache.",
            "docker system prune -af",
            vec![],
            CleanupRisk::Moderate,
        ));
    }

    recipes
}

#[cfg(not(target_os = "macos"))]
pub fn command_exists(bin: &str) -> bool {
    let existing = env::var("PATH").unwrap_or_default();
    let enriched =
        crate::cleanup::CleanupExecutor::enriched_path(&existing, &crate::paths::real_home_dir());
    env::split_paths(&enriched).any(|dir| {
        let candidate = dir.join(bin);
        is_executable(&candidate)
    })
}

#[cfg(not(target_os = "macos"))]
fn is_executable(path: &Path) -> bool {
    use std::os::unix::fs::PermissionsExt;
    fs::metadata(path)
        .map(|m| m.is_file() && (m.permissions().mode() & 0o111 != 0))
        .unwrap_or(false)
}
