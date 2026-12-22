import Foundation
import XCTest
@testable import DiskhoundCore

final class CleanupTests: XCTestCase {
    private func recipe(_ command: String) -> CleanupRecipe {
        var recipe = CleanupRecipe.defaultRecipes[0]
        recipe.command = command
        return recipe
    }

    func testConcurrentOutput() {
        let result = CleanupExecutor.run(recipe: recipe("head -c 524288 /dev/zero >&2; printf done"))
        XCTAssertEqual(result.exitCode, 0)
        XCTAssertEqual(result.stdout, "done")
        XCTAssertEqual(result.stderr.utf8.count, 524288)
    }

    func testStopBeforeLaunch() {
        let control = CleanupControl()
        control.stop()
        let result = CleanupExecutor.run(recipe: recipe("printf unexpected"), control: control)
        XCTAssertNotEqual(result.exitCode, 0)
        XCTAssertEqual(result.stdout, "")
    }

    func testStopDoesNotBlockAnotherRecipe() async throws {
        let control = CleanupControl()
        let marker = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: marker) }
        let slow = recipe("touch '\(marker.path)'; sleep 8; printf unexpected")
        let task = Task.detached { CleanupExecutor.run(recipe: slow, control: control) }
        defer { control.stop() }
        for _ in 0..<100 where !FileManager.default.fileExists(atPath: marker.path) {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: marker.path))
        let quick = CleanupExecutor.run(recipe: recipe("printf done"))
        XCTAssertEqual(quick.stdout, "done")
        control.stop()
        let stopped = await task.value
        XCTAssertNotEqual(stopped.exitCode, 0)
        XCTAssertLessThan(stopped.durationSeconds, 4)
        XCTAssertEqual(stopped.stdout, "")
    }
}
