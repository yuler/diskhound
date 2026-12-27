import Foundation
import XCTest
@testable import DiskhoundSync

final class ModelsCodingTests: XCTestCase {
    private let encoder = DiskhoundJSON.makeEncoder()
    private let decoder = DiskhoundJSON.makeDecoder()
    private let sampleDate = Date(timeIntervalSince1970: 1_760_000_000.250)

    private func assertRoundTrip<T: Codable & Equatable>(_ value: T) throws {
        let data = try encoder.encode(value)
        let decoded = try decoder.decode(T.self, from: data)
        XCTAssertEqual(decoded, value)
    }

    func testTelemetryAndBundleRoundTrip() throws {
        let snapshot = SnapshotPayload(
            timestamp: sampleDate,
            hostName: "MacBook Pro",
            osName: "macOS 15.3",
            volumePath: "/",
            totalBytes: 500_000_000_000,
            hardAvailableBytes: 42_000_000_000,
            purgeableBytes: 12_000_000_000,
            vmSwapUsedBytes: 1_073_741_824,
            vmSwapTotalBytes: 2_147_483_648,
            apfsSnapshotCount: 2,
            alertLevel: .ok,
            remoteControlEnabled: true,
            alwaysOn: false
        )
        try assertRoundTrip(snapshot)

        let bundle = DetailBundle(
            generatedAt: sampleDate,
            history24h: [
                HistoryPoint(
                    timestamp: sampleDate,
                    hardAvailableBytes: 42_000_000_000,
                    purgeableBytes: 12_000_000_000,
                    vmSwapUsedBytes: 1_073_741_824
                )
            ],
            history7d: [
                HistoryPoint(
                    timestamp: sampleDate.addingTimeInterval(-86_400),
                    hardAvailableBytes: 55_000_000_000,
                    purgeableBytes: 8_000_000_000,
                    vmSwapUsedBytes: 536_870_912
                )
            ],
            watchedDirectories: [
                WatchedDirectorySummary(
                    label: "Xcode DerivedData",
                    path: "~/Library/Developer/Xcode/DerivedData",
                    currentBytes: 18_000_000_000,
                    delta24hBytes: 4_500_000_000,
                    kind: "cache"
                )
            ],
            cleanups: [
                RemoteCleanupMetadata(
                    id: "xcode-derived-data",
                    name: "Xcode DerivedData",
                    description: "Remove cached Xcode build intermediates",
                    risk: .safe,
                    estimatedReclaimableBytes: 18_000_000_000,
                    allowRemote: true,
                    isCustom: false,
                    pinnedQuickAction: true
                )
            ]
        )
        try assertRoundTrip(bundle)

        // Ensure wire JSON never carries a shell command field.
        let bundleJSON = String(decoding: try encoder.encode(bundle), as: UTF8.self)
        XCTAssertFalse(bundleJSON.contains("\"command\""))
    }

    func testEventsCommandsAndPushRoundTrip() throws {
        let event = EventPayload(
            id: "evt-1",
            timestamp: sampleDate,
            type: "spike",
            severity: .critical,
            title: "Sudden Disk Drop",
            summary: "Free space dropped by 14 GB in 10 minutes",
            attributionSummary: "Xcode DerivedData (+11.2 GB)"
        )
        try assertRoundTrip(event)

        let command = CommandPayload(
            commandId: "cmd-1",
            targetDeviceId: "host-1",
            action: .cleanupRun,
            recipeId: "xcode-derived-data",
            issuedAt: sampleDate,
            expiresAt: sampleDate.addingTimeInterval(60)
        )
        try assertRoundTrip(command)

        let result = CommandResult(
            commandId: "cmd-1",
            state: .succeeded,
            exitCode: 0,
            reclaimedBytes: 15_000_000_000,
            durationSeconds: 4.2,
            message: "Cleared DerivedData",
            updatedAt: sampleDate
        )
        try assertRoundTrip(result)

        let push = PushAlertPayload(
            deviceId: "host-1",
            hostName: "Mac mini",
            title: "Low Disk Space",
            body: "Only 8.4 GB available on /",
            level: .critical,
            eventType: "alert",
            timestamp: sampleDate,
            quickActions: [
                PushQuickActionHint(recipeId: "xcode-derived-data", name: "Clean DerivedData")
            ]
        )
        try assertRoundTrip(push)
    }

    func testWebSocketFramesRoundTrip() throws {
        let envelope = EncryptedEnvelope(
            v: 1,
            nonce: "AAAAAAAAAAAAAAAA",
            ciphertext: "BBBB",
            tag: "CCCCCCCCCCCCCCCCCCCCCC",
            aad: "vault|host-1|command|v1"
        )

        let frames: [RelayWSFrame] = [
            .commandDispatch(commandId: "c1", targetDeviceId: "h1", envelope: envelope),
            .commandCancel(commandId: "c1", targetDeviceId: "h1"),
            .commandAck(commandId: "c1", deviceId: "h1", timestamp: sampleDate),
            .commandProgress(commandId: "c1", deviceId: "h1", envelope: envelope),
            .commandResult(commandId: "c1", deviceId: "h1", status: .succeeded, envelope: envelope),
            .presenceChanged(deviceId: "h1", online: true, lastSeen: sampleDate),
            .telemetryUpdated(deviceId: "h1", updatedAt: sampleDate),
            .ping(timestamp: sampleDate),
            .pong(timestamp: sampleDate),
        ]

        for frame in frames {
            try assertRoundTrip(frame)
        }
    }

    func testWholeAndFractionalSecondISO8601DateDecodes() throws {
        let wholeJSON = #"{"timestamp":"2026-06-01T12:00:00Z","type":"ping"}"#
        let wholeFrame = try decoder.decode(RelayWSFrame.self, from: Data(wholeJSON.utf8))
        if case let .ping(ts) = wholeFrame {
            XCTAssertGreaterThan(ts.timeIntervalSince1970, 0)
        } else {
            XCTFail("Expected ping frame")
        }

        let fracJSON = #"{"timestamp":"2026-06-01T12:00:00.123Z","type":"pong"}"#
        let fracFrame = try decoder.decode(RelayWSFrame.self, from: Data(fracJSON.utf8))
        if case let .pong(ts) = fracFrame {
            XCTAssertGreaterThan(ts.timeIntervalSince1970, 0)
        } else {
            XCTFail("Expected pong frame")
        }
    }
}
