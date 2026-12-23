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
        service?.configStore.paths.cleanupFile ?? DiskhoundPaths.default.cleanupFile
    }

    func openCleanupConfigFile() {
        try? service?.configStore.ensureDefaultsExist()
        NSWorkspace.shared.open(cleanupFileURL)
    }

    func revealCleanupConfigInFinder() {
        try? service?.configStore.ensureDefaultsExist()
        NSWorkspace.shared.activateFileViewerSelecting([cleanupFileURL])
    }

    func reloadRecipesFromDisk() {
        guard let service else { return }
        let latest = service.configStore.loadRecipes()
        if latest != recipes {
            recipes = latest
        }
    }

    func saveRecipe(_ recipe: CleanupRecipe) {
        guard let service else { return }
        var updated = recipes
        if let idx = updated.firstIndex(where: { $0.id == recipe.id }) {
            updated[idx] = recipe
        } else {
            updated.append(recipe)
        }
        do {
            try service.configStore.saveRecipes(updated)
            self.recipes = updated
            self.lastError = nil
        } catch {
            self.lastError = error.localizedDescription
        }
    }

    func deleteRecipe(id: String) {
        guard let service else { return }
        var updated = recipes
        updated.removeAll { $0.id == id }
        do {
            try service.configStore.saveRecipes(updated)
            self.recipes = updated
            self.lastError = nil
        } catch {
            self.lastError = error.localizedDescription
        }
    }
}
