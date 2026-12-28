import AppKit
import DiskhoundCore
import Foundation

/// Watches `~/.config/diskhound` for external edits (including atomic saves) and invokes `onChange` on the main actor.
@MainActor
final class ConfigDirectoryWatcher {
    private var fileDescriptor: Int32 = -1
    private var source: DispatchSourceFileSystemObject?
    private var debounceTask: Task<Void, Never>?
    private let onChange: @MainActor () -> Void

    init(directory: URL, onChange: @escaping @MainActor () -> Void) {
        self.onChange = onChange
        startWatching(directory: directory)
    }

    private func startWatching(directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fd = open(directory.path, O_EVTONLY)
        guard fd >= 0 else { return }
        fileDescriptor = fd

        let dispatchSource = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .delete, .extend, .attrib],
            queue: .global(qos: .utility)
        )
        dispatchSource.setEventHandler { [weak self] in
            Task { @MainActor [weak self] in
                self?.scheduleReload()
            }
        }
        dispatchSource.setCancelHandler { [fd] in
            close(fd)
        }
        source = dispatchSource
        dispatchSource.resume()
    }

    private func scheduleReload() {
        debounceTask?.cancel()
        debounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            self?.onChange()
        }
    }

    deinit {
        debounceTask?.cancel()
        source?.cancel()
    }
}

extension AppState {
    var cleanupFileURL: URL {
        paths.cleanupFile
    }

    func openCleanupConfigFile() {
        Task {
            _ = try? await cli.run(["config", "--json"])
            NSWorkspace.shared.open(cleanupFileURL)
        }
    }

    func revealCleanupConfigInFinder() {
        Task {
            _ = try? await cli.run(["config", "--json"])
            NSWorkspace.shared.activateFileViewerSelecting([cleanupFileURL])
        }
    }

    func reloadRecipesFromDisk() async {
        guard let items = try? await cli.runJSON(["clean", "--json"], as: [CleanupItemResponse].self) else {
            return
        }
        let latest = items.map(\.recipe)
        if latest != recipes {
            recipes = latest
        }
        var nextEstimates: [String: CleanupEstimate] = [:]
        for item in items {
            nextEstimates[item.recipe.id] = CleanupEstimate(
                recipe: item.recipe,
                estimatedBytes: item.estimatedBytes
            )
        }
        cleanupEstimates = nextEstimates
    }

    func saveRecipe(_ recipe: CleanupRecipe) {
        var updated = recipes
        if let idx = updated.firstIndex(where: { $0.id == recipe.id }) {
            updated[idx] = recipe
        } else {
            updated.append(recipe)
        }
        persistRecipes(updated)
    }

    func deleteRecipe(id: String) {
        var updated = recipes
        updated.removeAll { $0.id == id }
        persistRecipes(updated)
    }

    private func persistRecipes(_ updated: [CleanupRecipe]) {
        self.recipes = updated
        Task {
            do {
                let data = try CLIJSONCoding.makeEncoder().encode(updated)
                _ = try await cli.run(["clean", "--save-json", "--json"], stdin: data)
                self.lastError = nil
                await reloadRecipesFromDisk()
                await notifyDaemonReload()
            } catch {
                self.lastError = error.localizedDescription
            }
        }
    }
}
