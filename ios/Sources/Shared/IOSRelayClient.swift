import DiskhoundSync
import Foundation

// Relay errors, transport protocol, and wire/domain DTOs live in `IOSRelayTypes.swift`.

// MARK: - Relay HTTP + WebSocket Client

public struct IOSRelayClient: Sendable {
    private let transport: any IOSRelayTransport
    private let session: URLSession

    public init(
        transport: any IOSRelayTransport = URLSessionIOSRelayTransport(),
        session: URLSession = .shared
    ) {
        self.transport = transport
        self.session = session
    }

    // MARK: Pairing & Device Management

    public func createVault(
        relayURL: String,
        vaultKey: VaultKey,
        deviceId: String,
        signingKey: DeviceSigningKey
    ) async throws -> RelayVaultRegistrationResponse {
        struct Body: Encodable {
            let vaultId: String
            let deviceId: String
            let role: DeviceRole
            let signPub: String
            let alwaysOn: Bool
        }
        let keys = vaultKey.deriveKeys()
        let url = try makeEndpointURL(base: relayURL, path: "/v1/vaults")
        let body = Body(
            vaultId: keys.vaultId,
            deviceId: deviceId,
            role: .client,
            signPub: signingKey.verifyingKey.base64URLString,
            alwaysOn: false
        )
        return try await sendJSON(method: "POST", url: url, bearerToken: nil, body: body)
    }

    public func createJoinToken(
        credentials: IOSVaultCredentials,
        ttlSeconds: Int = 600
    ) async throws -> RelayJoinTokenResponse {
        struct Body: Encodable {
            let ttlSeconds: Int
        }
        let keys = try credentials.derivedKeys()
        let url = try makeEndpointURL(base: credentials.relayURL, path: "/v1/vaults/\(keys.vaultId)/join-tokens")
        return try await sendJSON(
            method: "POST",
            url: url,
            bearerToken: credentials.relayToken,
            body: Body(ttlSeconds: ttlSeconds)
        )
    }

    public func registerDevice(
        relayURL: String,
        vaultKey: VaultKey,
        joinToken: String,
        deviceId: String,
        signingKey: DeviceSigningKey
    ) async throws -> RelayVaultRegistrationResponse {
        struct Body: Encodable {
            let joinToken: String
            let deviceId: String
            let role: DeviceRole
            let signPub: String
            let alwaysOn: Bool
        }
        let keys = vaultKey.deriveKeys()
        let url = try makeEndpointURL(base: relayURL, path: "/v1/vaults/\(keys.vaultId)/devices")
        let body = Body(
            joinToken: joinToken,
            deviceId: deviceId,
            role: .client,
            signPub: signingKey.verifyingKey.base64URLString,
            alwaysOn: false
        )
        return try await sendJSON(method: "POST", url: url, bearerToken: nil, body: body)
    }

    public func revokeDevice(
        credentials: IOSVaultCredentials,
        targetDeviceId: String
    ) async throws -> RelayRevokeResponse {
        let encodedId = targetDeviceId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? targetDeviceId
        let url = try makeEndpointURL(base: credentials.relayURL, path: "/v1/devices/\(encodedId)")
        return try await sendEmpty(method: "DELETE", url: url, bearerToken: credentials.relayToken)
    }

    // MARK: State & Events (E2EE Decryption)

    public func fetchVaultState(credentials: IOSVaultCredentials) async throws -> DecryptedVaultState {
        let keys = try credentials.derivedKeys()
        let url = try makeEndpointURL(base: credentials.relayURL, path: "/v1/vaults/\(keys.vaultId)/state")
        let response: RelayVaultStateResponse = try await sendEmpty(
            method: "GET",
            url: url,
            bearerToken: credentials.relayToken
        )

        let decoder = DiskhoundJSON.makeDecoder()
        let hosts: [CachedHostState] = response.devices
            .filter { $0.role == .host }
            .map { device in
                let snapshot = decryptBlob(
                    SnapshotPayload.self,
                    blob: device.snapshotBlob,
                    keys: keys,
                    deviceId: device.deviceId,
                    payloadType: .snapshot,
                    decoder: decoder
                )
                let bundle = decryptBlob(
                    DetailBundle.self,
                    blob: device.bundleBlob,
                    keys: keys,
                    deviceId: device.deviceId,
                    payloadType: .bundle,
                    decoder: decoder
                )
                return CachedHostState(
                    deviceId: device.deviceId,
                    online: device.online,
                    lastSeen: device.lastSeen,
                    alwaysOn: device.alwaysOn,
                    snapshot: snapshot,
                    bundle: bundle,
                    telemetryUpdatedAt: device.telemetryUpdatedAt
                )
            }

        return DecryptedVaultState(
            vaultId: response.vaultId,
            serverTime: response.serverTime,
            hosts: HostFormatting.sortHosts(hosts),
            allDevices: response.devices
        )
    }

    public func fetchEvents(
        credentials: IOSVaultCredentials,
        deviceId: String? = nil,
        since: String? = nil,
        limit: Int = 50
    ) async throws -> [DecryptedEvent] {
        let keys = try credentials.derivedKeys()
        var queryItems = [URLQueryItem(name: "limit", value: String(limit))]
        if let deviceId, !deviceId.isEmpty {
            queryItems.append(URLQueryItem(name: "deviceId", value: deviceId))
        }
        if let since, !since.isEmpty {
            queryItems.append(URLQueryItem(name: "since", value: since))
        }
        let url = try makeEndpointURL(
            base: credentials.relayURL,
            path: "/v1/vaults/\(keys.vaultId)/events",
            queryItems: queryItems
        )
        let response: RelayEventsResponse = try await sendEmpty(
            method: "GET",
            url: url,
            bearerToken: credentials.relayToken
        )

        let decoder = DiskhoundJSON.makeDecoder()
        return response.events.compactMap { record in
            guard let payload = decryptBlob(
                EventPayload.self,
                blob: record.eventBlob,
                keys: keys,
                deviceId: record.deviceId,
                payloadType: .event,
                decoder: decoder
            ) else {
                return nil
            }
            return DecryptedEvent(
                eventId: record.eventId,
                deviceId: record.deviceId,
                createdAt: record.createdAt,
                payload: payload
            )
        }
    }

    // MARK: APNs Push Token

    public func upsertPushToken(
        credentials: IOSVaultCredentials,
        apnsToken: String,
        apnsEnv: APNsEnvironment
    ) async throws -> RelayPushTokenResponse {
        struct Body: Encodable {
            let apnsToken: String
            let apnsEnv: String
        }
        let encodedId = credentials.deviceId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)
            ?? credentials.deviceId
        let url = try makeEndpointURL(base: credentials.relayURL, path: "/v1/clients/\(encodedId)/push-token")
        return try await sendJSON(
            method: "PUT",
            url: url,
            bearerToken: credentials.relayToken,
            body: Body(apnsToken: apnsToken, apnsEnv: apnsEnv.rawValue)
        )
    }

    // MARK: Signed E2EE Commands & Cancellation

    public func dispatchCommand(
        credentials: IOSVaultCredentials,
        targetDeviceId: String,
        action: CommandAction,
        recipeId: String? = nil,
        commandId: String = UUID().uuidString.lowercased()
    ) async throws -> RelayCommandDispatchResponse {
        struct Body: Encodable {
            let commandId: String
            let envelope: EncryptedEnvelope
            let expiresAt: Date
        }

        let keys = try credentials.derivedKeys()
        let signingKey = try credentials.signingKey()
        let now = Date()
        let expiresAt = now.addingTimeInterval(60)
        let command = CommandPayload(
            commandId: commandId,
            targetDeviceId: targetDeviceId,
            action: action,
            recipeId: recipeId,
            issuedAt: now,
            expiresAt: expiresAt
        )

        let envelope: EncryptedEnvelope
        do {
            let signed = try SignedCommandEnvelope.sign(
                command,
                signerDeviceId: credentials.deviceId,
                signingKey: signingKey
            )
            envelope = try VaultCrypto.encryptJSON(
                signed,
                keys: keys,
                deviceId: targetDeviceId,
                payloadType: .command
            )
        } catch {
            throw IOSRelayError.cryptoFailure(error.localizedDescription)
        }

        let encodedId = targetDeviceId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? targetDeviceId
        let url = try makeEndpointURL(base: credentials.relayURL, path: "/v1/hosts/\(encodedId)/commands")
        return try await sendJSON(
            method: "POST",
            url: url,
            bearerToken: credentials.relayToken,
            body: Body(commandId: commandId, envelope: envelope, expiresAt: expiresAt)
        )
    }

    public func cancelCommand(
        credentials: IOSVaultCredentials,
        targetDeviceId: String,
        commandId: String
    ) async throws -> RelayCommandDispatchResponse {
        let hostId = targetDeviceId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? targetDeviceId
        let cmdId = commandId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? commandId
        let url = try makeEndpointURL(
            base: credentials.relayURL,
            path: "/v1/hosts/\(hostId)/commands/\(cmdId)/cancel"
        )
        return try await sendEmpty(method: "POST", url: url, bearerToken: credentials.relayToken)
    }

    // MARK: Persistent WebSocket Stream

    public func makeWebSocketStream(credentials: IOSVaultCredentials) throws -> AsyncStream<RelayWSFrame> {
        let wsURL = try makeWebSocketURL(base: credentials.relayURL)
        var request = URLRequest(url: wsURL)
        request.setValue("Bearer \(credentials.relayToken)", forHTTPHeaderField: "Authorization")
        let socket = session.webSocketTask(with: request)

        return AsyncStream { continuation in
            let receiveTask = Task {
                socket.resume()
                let decoder = DiskhoundJSON.makeDecoder()
                let encoder = DiskhoundJSON.makeEncoder()
                while !Task.isCancelled {
                    do {
                        let message = try await socket.receive()
                        let data: Data
                        switch message {
                        case .string(let text):
                            data = Data(text.utf8)
                        case .data(let raw):
                            data = raw
                        @unknown default:
                            continue
                        }
                        guard let frame = try? decoder.decode(RelayWSFrame.self, from: data) else {
                            continue
                        }
                        if case .ping = frame {
                            if let pongData = try? encoder.encode(RelayWSFrame.pong(timestamp: Date())),
                               let pongText = String(data: pongData, encoding: .utf8) {
                                try? await socket.send(.string(pongText))
                            }
                            continue
                        }
                        continuation.yield(frame)
                    } catch {
                        break
                    }
                }
                continuation.finish()
            }

            continuation.onTermination = { _ in
                receiveTask.cancel()
                socket.cancel(with: .normalClosure, reason: nil)
            }
        }
    }

    // MARK: Private Helpers

    private func decryptBlob<T: Decodable>(
        _ type: T.Type,
        blob: String?,
        keys: DerivedVaultKeys,
        deviceId: String,
        payloadType: PayloadType,
        decoder: JSONDecoder
    ) -> T? {
        guard let blob, let data = blob.data(using: .utf8),
              let envelope = try? decoder.decode(EncryptedEnvelope.self, from: data) else {
            return nil
        }
        return try? VaultCrypto.decryptJSON(
            type,
            from: envelope,
            keys: keys,
            deviceId: deviceId,
            payloadType: payloadType
        )
    }

    private func sendJSON<Body: Encodable, Response: Decodable>(
        method: String,
        url: URL,
        bearerToken: String?,
        body: Body
    ) async throws -> Response {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let bearerToken {
            request.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try DiskhoundJSON.makeEncoder().encode(body)
        return try await execute(request)
    }

    private func sendEmpty<Response: Decodable>(
        method: String,
        url: URL,
        bearerToken: String?
    ) async throws -> Response {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let bearerToken {
            request.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        }
        return try await execute(request)
    }

    private func execute<Response: Decodable>(_ request: URLRequest) async throws -> Response {
        let (data, http) = try await transport.send(request)
        guard (200 ..< 300).contains(http.statusCode) else {
            let parsed = try? JSONDecoder().decode(RelayErrorBody.self, from: data)
            if http.statusCode == 409 && parsed?.error == "HOST_OFFLINE" {
                throw IOSRelayError.hostOffline
            }
            let message = parsed?.message ?? parsed?.error ?? HTTPURLResponse.localizedString(forStatusCode: http.statusCode)
            throw IOSRelayError.httpError(statusCode: http.statusCode, code: parsed?.error, message: message)
        }
        return try DiskhoundJSON.makeDecoder().decode(Response.self, from: data)
    }

    private func makeEndpointURL(
        base: String,
        path: String,
        queryItems: [URLQueryItem] = []
    ) throws -> URL {
        let trimmed = base.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard var components = URLComponents(string: trimmed) else {
            throw IOSRelayError.invalidURL(base)
        }
        components.path = (components.path.isEmpty ? "" : components.path) + path
        if !queryItems.isEmpty {
            components.queryItems = queryItems
        }
        guard let url = components.url else {
            throw IOSRelayError.invalidURL(base)
        }
        return url
    }

    private func makeWebSocketURL(base: String) throws -> URL {
        let httpURL = try makeEndpointURL(base: base, path: "/v1/ws")
        guard var components = URLComponents(url: httpURL, resolvingAgainstBaseURL: false) else {
            throw IOSRelayError.invalidURL(base)
        }
        if components.scheme == "https" {
            components.scheme = "wss"
        } else if components.scheme == "http" {
            components.scheme = "ws"
        }
        guard let url = components.url else {
            throw IOSRelayError.invalidURL(base)
        }
        return url
    }
}
