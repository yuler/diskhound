import DiskhoundSync
import Foundation
import os
import UserNotifications
import XCTest
@testable import DiskhoundIOS

final class DiskhoundIOSTests: XCTestCase {
    // MARK: - NotificationPayloadDecryptor E2EE Tests

    func testNotificationPayloadDecryptorRoundTripDictionaryAndJSON() throws {
        let vaultKey = VaultKey.generate()
        let keys = vaultKey.deriveKeys()
        let signingKey = DeviceSigningKey.generate()
        let hostId = "host-macbook-pro"

        let creds = IOSVaultCredentials(
            vaultKeyBase64URL: vaultKey.base64URLString,
            deviceId: "ios-client-1",
            relayToken: "tok_test",
            signingKeyBase64URL: signingKey.base64URLString,
            relayURL: DiskhoundSharedConstants.officialRelayURL
        )

        let payload = PushAlertPayload(
            deviceId: hostId,
            hostName: "MacBook Pro",
            title: "Critical: 8.4 GB Free",
            body: "Xcode DerivedData grew +14.2 GB in 10m.",
            level: .critical,
            eventType: "spike",
            timestamp: Date(timeIntervalSince1970: 1_750_000_000),
            quickActions: [
                PushQuickActionHint(recipeId: "xcode-derived-data", name: "Clear DerivedData"),
                PushQuickActionHint(recipeId: "homebrew-cache", name: "Brew Cleanup"),
                PushQuickActionHint(recipeId: "extra-third", name: "Should Be Truncated"),
            ]
        )

        let envelope = try VaultCrypto.encryptJSON(
            payload,
            keys: keys,
            deviceId: hostId,
            payloadType: .push
        )

        // 1. Dictionary form matching relay APNs payload (`custom.enc`)
        let dictUserInfo: [AnyHashable: Any] = [
            "custom": [
                "enc": [
                    "nonce": envelope.nonce,
                    "ciphertext": envelope.ciphertext,
                    "tag": envelope.tag,
                    "aad": envelope.aad,
                ]
            ]
        ]

        let dictResult = try NotificationPayloadDecryptor.decrypt(
            userInfo: dictUserInfo,
            credentials: creds
        )
        XCTAssertEqual(dictResult.payload, payload)
        XCTAssertEqual(dictResult.interruptionLevel, .timeSensitive)
        XCTAssertEqual(dictResult.quickActions.count, 2)
        XCTAssertEqual(dictResult.quickActions.map(\.recipeId), ["xcode-derived-data", "homebrew-cache"])

        // 2. Base64-encoded JSON string form
        let jsonData = try DiskhoundJSON.makeEncoder().encode(envelope)
        let base64UserInfo: [AnyHashable: Any] = [
            "custom": [
                "enc": jsonData.base64EncodedString()
            ]
        ]
        let base64Result = try NotificationPayloadDecryptor.decrypt(
            userInfo: base64UserInfo,
            credentials: creds
        )
        XCTAssertEqual(base64Result.payload.title, payload.title)
        XCTAssertEqual(base64Result.interruptionLevel, .timeSensitive)
    }

    func testNotificationPayloadDecryptorRejectsWrongKeyAndTamperedAAD() throws {
        let vaultKey = VaultKey.generate()
        let wrongKey = VaultKey.generate()
        let keys = vaultKey.deriveKeys()
        let hostId = "host-studio"

        let payload = PushAlertPayload(
            deviceId: hostId,
            hostName: "Mac Studio",
            title: "Warning: 22 GB Free",
            body: "Low disk space detected.",
            level: .warning,
            eventType: "alert",
            timestamp: Date(timeIntervalSince1970: 1_750_000_100),
            quickActions: []
        )

        let envelope = try VaultCrypto.encryptJSON(
            payload,
            keys: keys,
            deviceId: hostId,
            payloadType: .push
        )

        let wrongCreds = IOSVaultCredentials(
            vaultKeyBase64URL: wrongKey.base64URLString,
            deviceId: "ios-client-1",
            relayToken: "tok_test",
            signingKeyBase64URL: DeviceSigningKey.generate().base64URLString,
            relayURL: DiskhoundSharedConstants.officialRelayURL
        )
        let userInfo: [AnyHashable: Any] = [
            "custom": [
                "enc": [
                    "v": envelope.v,
                    "nonce": envelope.nonce,
                    "ciphertext": envelope.ciphertext,
                    "tag": envelope.tag,
                    "aad": envelope.aad,
                ]
            ]
        ]

        XCTAssertThrowsError(
            try NotificationPayloadDecryptor.decrypt(userInfo: userInfo, credentials: wrongCreds)
        )

        // Tamper AAD to point to another deviceId while keeping the same vaultId
        let tamperedEnvelope = EncryptedEnvelope(
            v: envelope.v,
            nonce: envelope.nonce,
            ciphertext: envelope.ciphertext,
            tag: envelope.tag,
            aad: "\(keys.vaultId)|other-host|push|v1"
        )
        XCTAssertThrowsError(
            try NotificationPayloadDecryptor.decrypt(envelope: tamperedEnvelope, keys: keys)
        )
    }

    // MARK: - QuickActionFilter Tests

    func testQuickActionFilterEnforcesMaxTwoBuiltInSafeRecipes() {
        let recipes: [RemoteCleanupMetadata] = [
            RemoteCleanupMetadata(
                id: "custom-safe",
                name: "Custom Script",
                description: "User custom recipe",
                risk: .safe,
                estimatedReclaimableBytes: 5_000_000_000,
                allowRemote: true,
                isCustom: true,
                pinnedQuickAction: true
            ),
            RemoteCleanupMetadata(
                id: "moderate-builtin",
                name: "Docker Prune",
                description: "Prune unused images",
                risk: .moderate,
                estimatedReclaimableBytes: 10_000_000_000,
                allowRemote: true,
                isCustom: false,
                pinnedQuickAction: true
            ),
            RemoteCleanupMetadata(
                id: "caution-builtin",
                name: "Reset Simulators",
                description: "Erase simulator data",
                risk: .caution,
                estimatedReclaimableBytes: 12_000_000_000,
                allowRemote: true,
                isCustom: false,
                pinnedQuickAction: true
            ),
            RemoteCleanupMetadata(
                id: "safe-disallowed",
                name: "Disabled Safe",
                description: "Not remote enabled",
                risk: .safe,
                estimatedReclaimableBytes: 1_000_000_000,
                allowRemote: false,
                isCustom: false,
                pinnedQuickAction: true
            ),
            RemoteCleanupMetadata(
                id: "safe-1",
                name: "DerivedData",
                description: "Clear Xcode DerivedData",
                risk: .safe,
                estimatedReclaimableBytes: 8_000_000_000,
                allowRemote: true,
                isCustom: false,
                pinnedQuickAction: true
            ),
            RemoteCleanupMetadata(
                id: "safe-2",
                name: "Homebrew Cache",
                description: "Clean Homebrew downloads",
                risk: .safe,
                estimatedReclaimableBytes: 2_000_000_000,
                allowRemote: true,
                isCustom: false,
                pinnedQuickAction: true
            ),
            RemoteCleanupMetadata(
                id: "safe-3",
                name: "SwiftPM Cache",
                description: "Clean SwiftPM cache",
                risk: .safe,
                estimatedReclaimableBytes: 3_000_000_000,
                allowRemote: true,
                isCustom: false,
                pinnedQuickAction: true
            ),
        ]

        let filtered = QuickActionFilter.eligibleQuickActions(from: recipes)
        XCTAssertEqual(filtered.map(\.id), ["safe-1", "safe-2"])

        let actions = QuickActionFilter.makeNotificationActions(
            from: filtered.map { PushQuickActionHint(recipeId: $0.id, name: $0.name) }
        )
        XCTAssertEqual(actions.count, 2)
        XCTAssertTrue(actions.allSatisfy { $0.options.contains(.authenticationRequired) })
        XCTAssertEqual(
            QuickActionFilter.recipeId(fromActionIdentifier: actions[0].identifier),
            "safe-1"
        )
    }

    // MARK: - Host Severity Sorting Tests

    func testHostSortingOrdersCriticalWarningOkOffline() {
        let now = Date()
        func makeHost(id: String, name: String, online: Bool, level: AlertSeverityLevel, freeGB: UInt64) -> CachedHostState {
            CachedHostState(
                deviceId: id,
                online: online,
                lastSeen: now,
                alwaysOn: false,
                snapshot: SnapshotPayload(
                    timestamp: now,
                    hostName: name,
                    osName: "macOS 15",
                    volumePath: "/",
                    totalBytes: 1_000_000_000_000,
                    hardAvailableBytes: freeGB * 1_000_000_000,
                    purgeableBytes: 1_000_000_000,
                    vmSwapUsedBytes: 500_000_000,
                    vmSwapTotalBytes: 4_000_000_000,
                    apfsSnapshotCount: 1,
                    alertLevel: level,
                    remoteControlEnabled: true,
                    alwaysOn: false
                ),
                bundle: nil,
                telemetryUpdatedAt: now
            )
        }

        let input = [
            makeHost(id: "offline-crit", name: "Sleeping Mac", online: false, level: .critical, freeGB: 2),
            makeHost(id: "ok-high", name: "Mac Studio", online: true, level: .ok, freeGB: 250),
            makeHost(id: "warn-1", name: "Mac mini", online: true, level: .warning, freeGB: 30),
            makeHost(id: "crit-low", name: "Build Runner", online: true, level: .critical, freeGB: 4),
            makeHost(id: "crit-mid", name: "MacBook Pro", online: true, level: .critical, freeGB: 9),
        ]

        let sorted = HostFormatting.sortHosts(input)
        XCTAssertEqual(
            sorted.map(\.deviceId),
            ["crit-low", "crit-mid", "warn-1", "ok-high", "offline-crit"]
        )
    }

    // MARK: - SharedVaultStore & Biometric Policy Tests

    func testSharedVaultCacheAndInMemoryStoreRoundTrip() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("diskhound-ios-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = InMemoryIOSVaultStore()
        XCTAssertNil(try store.load())

        let creds = IOSVaultCredentials(
            vaultKeyBase64URL: VaultKey.generate().base64URLString,
            deviceId: "iphone-test",
            relayToken: "tok_abc",
            signingKeyBase64URL: DeviceSigningKey.generate().base64URLString,
            relayURL: "https://relay.example.com",
            iCloudKeychainSync: false,
            pinnedQuickActionIds: ["xcode-derived-data"]
        )
        try store.save(creds)
        XCTAssertEqual(try store.load(), creds)

        let cache = SharedVaultCache(directoryURL: tempDir)
        let host = CachedHostState(
            deviceId: "mac-1",
            online: true,
            lastSeen: Date(timeIntervalSince1970: 1_750_000_000),
            alwaysOn: true,
            snapshot: nil,
            bundle: nil,
            telemetryUpdatedAt: nil
        )
        let snapshot = CachedVaultSnapshot(
            vaultId: "vault-123",
            updatedAt: Date(timeIntervalSince1970: 1_750_000_000),
            hosts: [host]
        )
        try cache.save(snapshot)
        XCTAssertEqual(cache.load(), snapshot)

        cache.clear()
        XCTAssertNil(cache.load())
    }

    func testBiometricAuthPolicyGatesCustomAndModerateOrCautionRecipes() {
        let safeBuiltIn = RemoteCleanupMetadata(
            id: "derived-data",
            name: "DerivedData",
            description: "Safe built-in",
            risk: .safe,
            estimatedReclaimableBytes: nil,
            allowRemote: true,
            isCustom: false,
            pinnedQuickAction: true
        )
        let safeCustom = RemoteCleanupMetadata(
            id: "custom-1",
            name: "Custom Safe",
            description: "User script",
            risk: .safe,
            estimatedReclaimableBytes: nil,
            allowRemote: true,
            isCustom: true,
            pinnedQuickAction: false
        )
        let moderateBuiltIn = RemoteCleanupMetadata(
            id: "docker-prune",
            name: "Docker Prune",
            description: "Moderate built-in",
            risk: .moderate,
            estimatedReclaimableBytes: nil,
            allowRemote: true,
            isCustom: false,
            pinnedQuickAction: false
        )
        let cautionBuiltIn = RemoteCleanupMetadata(
            id: "sim-erase",
            name: "Erase Simulators",
            description: "Caution built-in",
            risk: .caution,
            estimatedReclaimableBytes: nil,
            allowRemote: true,
            isCustom: false,
            pinnedQuickAction: false
        )

        XCTAssertFalse(BiometricAuthPolicy.requiresBiometricAuth(for: safeBuiltIn))
        XCTAssertTrue(BiometricAuthPolicy.requiresBiometricAuth(for: safeCustom))
        XCTAssertTrue(BiometricAuthPolicy.requiresBiometricAuth(for: moderateBuiltIn))
        XCTAssertTrue(BiometricAuthPolicy.requiresBiometricAuth(for: cautionBuiltIn))
    }

    func testNotificationPayloadDecryptorScopesKnownRecipesByDevice() throws {
        let vaultKey = VaultKey.generate()
        let keys = vaultKey.deriveKeys()
        let payload = PushAlertPayload(
            deviceId: "host-b",
            hostName: "Host B",
            title: "Warning: 15 GB Free",
            body: "Low disk space.",
            level: .warning,
            eventType: "alert",
            timestamp: Date(timeIntervalSince1970: 1_750_000_200),
            quickActions: [
                PushQuickActionHint(recipeId: "homebrew-cache", name: "Brew Cleanup"),
            ]
        )
        let envelope = try VaultCrypto.encryptJSON(
            payload,
            keys: keys,
            deviceId: "host-b",
            payloadType: .push
        )

        let recipesByDevice: [String: [RemoteCleanupMetadata]] = [
            "host-a": [
                RemoteCleanupMetadata(
                    id: "homebrew-cache",
                    name: "Brew Cleanup",
                    description: "Allowed on Host A",
                    risk: .safe,
                    estimatedReclaimableBytes: nil,
                    allowRemote: true,
                    isCustom: false,
                    pinnedQuickAction: true
                ),
            ],
            "host-b": [
                RemoteCleanupMetadata(
                    id: "homebrew-cache",
                    name: "Brew Cleanup",
                    description: "Disallowed on Host B",
                    risk: .safe,
                    estimatedReclaimableBytes: nil,
                    allowRemote: false,
                    isCustom: false,
                    pinnedQuickAction: false
                ),
            ],
        ]

        let result = try NotificationPayloadDecryptor.decrypt(
            envelope: envelope,
            keys: keys,
            knownRecipesByDevice: recipesByDevice
        )
        XCTAssertTrue(result.quickActions.isEmpty)
    }

    @MainActor
    func testHandleNotificationQuickActionDoesNotFallbackToDifferentHost() async {
        final class CountingTransport: IOSRelayTransport, Sendable {
            let count = OSAllocatedUnfairLock(initialState: 0)
            func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
                count.withLock { $0 += 1 }
                let response = HTTPURLResponse(
                    url: request.url!,
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: nil
                )!
                return (Data(), response)
            }
        }

        let transport = CountingTransport()
        let creds = IOSVaultCredentials(
            vaultKeyBase64URL: VaultKey.generate().base64URLString,
            deviceId: "ios-client-1",
            relayToken: "tok_test",
            signingKeyBase64URL: DeviceSigningKey.generate().base64URLString,
            relayURL: DiskhoundSharedConstants.officialRelayURL
        )
        let model = VaultAppModel(
            store: InMemoryIOSVaultStore(initial: creds),
            client: IOSRelayClient(transport: transport)
        )
        model.credentials = creds
        model.hosts = [
            HostDeviceViewModel(
                from: CachedHostState(
                    deviceId: "other-online-host",
                    online: true,
                    lastSeen: Date(),
                    alwaysOn: true,
                    snapshot: nil,
                    bundle: nil,
                    telemetryUpdatedAt: nil
                )
            )
        ]

        await model.handleNotificationQuickAction(recipeId: "homebrew-cache", hostId: "missing-host")
        XCTAssertEqual(transport.count.withLock { $0 }, 0)
        XCTAssertTrue(model.activeCommands.isEmpty)
    }
}
