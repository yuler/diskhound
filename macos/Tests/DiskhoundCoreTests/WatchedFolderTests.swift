import Foundation
import XCTest
@testable import DiskhoundCore

final class WatchedFolderTests: XCTestCase {
    private func temporaryPaths() -> DiskhoundPaths {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return DiskhoundPaths(configDirectory: dir, dataDirectory: dir)
    }

    func testOnlyUnmodifiedLegacyDefaultsMigrate() throws {
        let paths = temporaryPaths()
        let store = ConfigStore(paths: paths)
        let defaults = DiskhoundConfig.defaultWatchedDirectories
        XCTAssertEqual(defaults.map(\.path), ["~/Downloads", "~/.Trash", "~/Desktop", "~/Movies"])
        let legacy = DiskhoundConfig.legacyDirectories
        func reload(_ folders: [WatchedDirectory], version: Int?) throws -> [WatchedDirectory] {
            try store.saveConfig(DiskhoundConfig(watchedDirectories: folders))
            let text = try String(contentsOf: paths.configFile, encoding: .utf8)
            try text.replacingOccurrences(of: "watched_defaults_version = 3\n",
                with: version.map { "watched_defaults_version = \($0)\n" } ?? "")
                .write(to: paths.configFile, atomically: true, encoding: .utf8)
            return store.loadConfig().watchedDirectories
        }
        let withoutTrash = Array(legacy.dropLast())
        XCTAssertEqual(try reload(legacy, version: 2), defaults)
        XCTAssertEqual(try reload(withoutTrash, version: nil), defaults)
        XCTAssertEqual(try reload(withoutTrash, version: 2), withoutTrash)
        XCTAssertEqual(try reload(legacy, version: 3), legacy)
        XCTAssertEqual(try reload([], version: 2), [])
        XCTAssertEqual(try reload([], version: 3), [])
    }

    func testExcludedFoldersAreNeitherScannedNorShownFromHistory() async throws {
        let paths = temporaryPaths()
        let service = try WatchdogService(paths: paths)
        let folder = WatchedDirectory(label: "Test", path: paths.configFile.deletingLastPathComponent().path)
        try service.configStore.saveConfig(DiskhoundConfig(watchedDirectories: [folder]))
        func scan(_ allowed: Set<String>) async throws -> [DirectoryDelta] {
            try await service.performTick(forceDirectoryScan: true, evaluateAlerts: false, allowedPaths: allowed).directoryDeltas
        }
        let first = try await scan([])
        XCTAssertTrue(first.isEmpty)
        XCTAssertTrue(try service.historyStore.fetchDirectoryDeltas().isEmpty)
        let second = try await scan([folder.path])
        XCTAssertEqual(second.map(\.id), [folder.id])
        let third = try await scan([])
        XCTAssertTrue(third.isEmpty)
        XCTAssertEqual(try service.historyStore.fetchDirectoryDeltas(), second)
    }
}
