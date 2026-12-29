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
        do {
            let items = try await cli.runJSON(["clean", "--json"], as: [CleanupItemResponse].self)
            let latest = items.map(\.recipe)
            let changed = latest != recipes
            if changed {
                recipes = latest
                let validIDs = Set(latest.map(\.id))
                cleanupEstimates = cleanupEstimates.filter { validIDs.contains($0.key) }
            }
        } catch {
            self.lastError = error.localizedDescription
        }
    }

    func refreshCleanupEstimates() async {
        // Measure what will be on disk once queued edits land.
        await flushPendingWrites()
        guard !Task.isCancelled else { return }
        do {
            let items = try await cli.runJSON(["clean", "--estimate", "--json"], as: [CleanupItemResponse].self)
            // Estimating is slow and the CLI run ignores cancellation. Never let a stale
            // result overwrite newer recipe edits or estimates.
            guard !Task.isCancelled else { return }
            var nextEstimates: [String: CleanupEstimate] = [:]
            for item in items where recipes.contains(item.recipe) {
                nextEstimates[item.recipe.id] = CleanupEstimate(estimatedBytes: item.estimatedBytes)
            }
            cleanupEstimates = nextEstimates
        } catch {
            self.lastError = error.localizedDescription
        }
    }

    @discardableResult
    func saveRecipe(_ recipe: CleanupRecipe) -> Task<Void, Never> {
        var updated = recipes
        if let idx = updated.firstIndex(where: { $0.id == recipe.id }) {
            updated[idx] = recipe
        } else {
            updated.append(recipe)
        }
        return persistRecipes(updated)
    }

    @discardableResult
    func deleteRecipe(id: String) -> Task<Void, Never> {
        var updated = recipes
        updated.removeAll { $0.id == id }
        return persistRecipes(updated)
    }

    @discardableResult
    private func persistRecipes(_ updated: [CleanupRecipe]) -> Task<Void, Never> {
        self.recipes = updated
        return enqueueWrite { [weak self] in
            guard let self else { return }
            do {
                let data = try CLIJSONCoding.makeEncoder().encode(updated)
                _ = try await self.cli.run(["clean", "--save-json", "--json"], stdin: data)
                self.lastError = nil
                await self.reloadRecipesFromDisk()
                await self.notifyDaemonReload()
            } catch {
                self.lastError = error.localizedDescription
            }
        }
    }
}
