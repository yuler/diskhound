import Foundation
import XCTest
@testable import DiskhoundCore

final class CleanupEstimateTests: XCTestCase {
    func testHomebrewDryRun() {
        XCTAssertEqual(CleanupEstimate.brewSummary("==> This operation would free approximately 1.2GB of disk space."),
                       .bytes(1_200_000_000))
        XCTAssertEqual(CleanupEstimate.brewSummary("\n"), .bytes(0))
        XCTAssertEqual(CleanupEstimate.brewSummary("unexpected output"), .unknown)
    }

    func testUnsupportedAndEditedRecipes() async throws {
        for id in ["pnpm-store-prune", "docker-prune", "homebrew-cache"] {
            var recipe = try XCTUnwrap(CleanupRecipe.defaultRecipes.first { $0.id == id })
            if id == "homebrew-cache" { recipe.command = "echo custom" }
            let estimate = await CleanupEstimate.measure(recipe)
            XCTAssertEqual(estimate, .unknown)
        }
    }

    func testGlobAndLogScope() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let nested = root.appendingPathComponent("dir")
        try fm.createDirectory(at: nested, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let file = nested.appendingPathComponent(".nested")
        try Data(repeating: 1, count: 8192).write(to: file)
        let size = try XCTUnwrap(file.resourceValues(forKeys: [.fileAllocatedSizeKey]).fileAllocatedSize)
        XCTAssertGreaterThan(size, 0)
        let hidden = root.appendingPathComponent(".hidden")
        try fm.copyItem(at: file, to: hidden)
        let hiddenDir = root.appendingPathComponent(".dir")
        try fm.createDirectory(at: hiddenDir, withIntermediateDirectories: true)
        try fm.copyItem(at: file, to: hiddenDir.appendingPathComponent("excluded"))
        try fm.createSymbolicLink(at: root.appendingPathComponent("link"), withDestinationURL: hidden)
        try fm.setAttributes([.modificationDate: Date.distantPast], ofItemAtPath: file.path)
        XCTAssertEqual(CleanupEstimate.scan(root.path, glob: true), .bytes(Int64(size)))
        XCTAssertEqual(CleanupEstimate.scan(root.path, glob: false, olderThan: Date().addingTimeInterval(-86400)),
                       .bytes(Int64(size)))
        try fm.linkItem(at: file, to: root.appendingPathComponent("hardlink"))
        XCTAssertEqual(CleanupEstimate.scan(root.path, glob: true), .bytes(0))
    }
}
