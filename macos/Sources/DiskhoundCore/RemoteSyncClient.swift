import DiskhoundSync
import Foundation

// MARK: - Errors & Transport

public enum RemoteSyncError: Error, LocalizedError, Sendable {
    case notPaired
    case invalidRelayURL(String)
    case httpError(statusCode: Int, message: String)
    case invalidResponse

    public var errorDescription: String? {
        switch self {
        case .notPaired:
            return "Host is not paired to a remote vault."
        case .invalidRelayURL(let raw):
            return "Invalid relay URL: \(raw)"
        case .httpError(let statusCode, let message):
            return "Relay HTTP \(statusCode): \(message)"
        case .invalidResponse:
            return "Unexpected response from relay server."
        }
    }
}

public protocol RemoteSyncTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public struct URLSessionRemoteSyncTransport: RemoteSyncTransport, Sendable {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw RemoteSyncError.invalidResponse
        }
        return (data, http)
    }
}

// MARK: - Relay Wire DTOs

public struct CreateVaultResponse: Sendable, Codable, Equatable {
    public let vaultId: String
    public let deviceId: String
    public let role: DeviceRole
    public let relayToken: String
}

public struct CreateJoinTokenResponse: Sendable, Codable, Equatable {
    public let joinToken: String
    public let expiresAt: String
}

public struct RevokeDeviceResponse: Sendable, Codable, Equatable {
    public let revoked: Bool
    public let deviceId: String
}

public struct RelayDeviceView: Sendable, Codable, Equatable {
    public let deviceId: String
    public let role: DeviceRole
    public let signPub: String
    public let alwaysOn: Bool
    public let online: Bool
    public let lastSeen: String
}

public struct VaultStateResponse: Sendable, Codable, Equatable {
    public let vaultId: String
    public let serverTime: String
    public let devices: [RelayDeviceView]
}

public struct RelayPushEnvelopeBody: Sendable, Codable, Equatable {
    public let ciphertext: String
    public let nonce: String
    public let tag: String
    public let aad: String

    public init(envelope: EncryptedEnvelope) {
        self.ciphertext = envelope.ciphertext
        self.nonce = envelope.nonce
        self.tag = envelope.tag
        self.aad = envelope.aad
    }
}

public struct RelayPushNotificationBody: Sendable, Codable, Equatable {
    public let interruptionLevel: String
    public let collapseId: String?
    public let envelope: RelayPushEnvelopeBody

    public init(interruptionLevel: String, collapseId: String? = nil, envelope: EncryptedEnvelope) {
        self.interruptionLevel = interruptionLevel
        self.collapseId = collapseId
        self.envelope = RelayPushEnvelopeBody(envelope: envelope)
    }
}

// MARK: - HTTP & WebSocket Client

public struct RemoteSyncHTTPClient: Sendable {
    private let transport: any RemoteSyncTransport

    public init(transport: any RemoteSyncTransport = URLSessionRemoteSyncTransport()) {
        self.transport = transport
    }

    public func createVault(
        relayURL: String,
        vaultId: String,
        deviceId: String,
        signPub: String,
        alwaysOn: Bool
    ) async throws -> CreateVaultResponse {
        struct Body: Encodable {
            let vaultId: String
            let deviceId: String
            let role: DeviceRole
            let signPub: String
            let alwaysOn: Bool
        }
        return try await requestJSON(
            baseURL: relayURL,
            path: "/v1/vaults",
            method: "POST",
            bearerToken: nil,
            body: Body(vaultId: vaultId, deviceId: deviceId, role: .host, signPub: signPub, alwaysOn: alwaysOn),
            responseType: CreateVaultResponse.self
        )
    }

    public func createJoinToken(
        relayURL: String,
        vaultId: String,
        relayToken: String,
        ttlSeconds: Int = 600
    ) async throws -> CreateJoinTokenResponse {
        struct Body: Encodable { let ttlSeconds: Int }
        return try await requestJSON(
            baseURL: relayURL,
            path: "/v1/vaults/\(vaultId)/join-tokens",
            method: "POST",
            bearerToken: relayToken,
            body: Body(ttlSeconds: ttlSeconds),
            responseType: CreateJoinTokenResponse.self
        )
    }

    public func registerDevice(
        relayURL: String,
        vaultId: String,
        joinToken: String,
        deviceId: String,
        signPub: String,
        alwaysOn: Bool
    ) async throws -> CreateVaultResponse {
        struct Body: Encodable {
            let joinToken: String
            let deviceId: String
            let role: DeviceRole
            let signPub: String
            let alwaysOn: Bool
        }
        return try await requestJSON(
            baseURL: relayURL,
            path: "/v1/vaults/\(vaultId)/devices",
            method: "POST",
            bearerToken: nil,
            body: Body(joinToken: joinToken, deviceId: deviceId, role: .host, signPub: signPub, alwaysOn: alwaysOn),
            responseType: CreateVaultResponse.self
        )
    }

    public func revokeDevice(
        relayURL: String,
        deviceId: String,
        relayToken: String
    ) async throws -> RevokeDeviceResponse {
        try await requestJSON(
            baseURL: relayURL,
            path: "/v1/devices/\(deviceId)",
            method: "DELETE",
            bearerToken: relayToken,
            body: Optional<Int>.none,
            responseType: RevokeDeviceResponse.self
        )
    }

    public func fetchVaultState(
        relayURL: String,
        vaultId: String,
        relayToken: String
    ) async throws -> VaultStateResponse {
        try await requestJSON(
            baseURL: relayURL,
            path: "/v1/vaults/\(vaultId)/state",
            method: "GET",
            bearerToken: relayToken,
            body: Optional<Int>.none,
            responseType: VaultStateResponse.self
        )
    }

    public func upsertTelemetry(
        relayURL: String,
        deviceId: String,
        relayToken: String,
        snapshotBlob: String,
        bundleBlob: String?,
        alwaysOn: Bool
    ) async throws {
        struct Body: Encodable {
            let snapshotBlob: String
            let bundleBlob: String?
            let alwaysOn: Bool
        }
        struct Resp: Decodable { let updatedAt: String }
        _ = try await requestJSON(
            baseURL: relayURL,
            path: "/v1/hosts/\(deviceId)/telemetry",
            method: "PUT",
            bearerToken: relayToken,
            body: Body(snapshotBlob: snapshotBlob, bundleBlob: bundleBlob, alwaysOn: alwaysOn),
            responseType: Resp.self
        )
    }

    public func postEvent(
        relayURL: String,
        deviceId: String,
        relayToken: String,
        eventId: String,
        eventBlob: String,
        createdAt: String,
        push: RelayPushNotificationBody?
    ) async throws {
        struct Body: Encodable {
            let eventId: String
            let eventBlob: String
            let createdAt: String
            let push: RelayPushNotificationBody?
        }
        struct Resp: Decodable { let eventId: String }
        _ = try await requestJSON(
            baseURL: relayURL,
            path: "/v1/hosts/\(deviceId)/events",
            method: "POST",
            bearerToken: relayToken,
            body: Body(eventId: eventId, eventBlob: eventBlob, createdAt: createdAt, push: push),
            responseType: Resp.self
        )
    }

    public static func buildWebSocketRequest(relayURL: String, relayToken: String) throws -> URLRequest {
        let base = try normalizedBaseURL(relayURL)
        guard var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else {
            throw RemoteSyncError.invalidRelayURL(relayURL)
        }
        switch components.scheme?.lowercased() {
        case "https": components.scheme = "wss"
        case "http": components.scheme = "ws"
        case "wss", "ws": break
        default: throw RemoteSyncError.invalidRelayURL(relayURL)
        }
        let trimmedPath = components.path.hasSuffix("/") ? String(components.path.dropLast()) : components.path
        components.path = trimmedPath + "/v1/ws"
        guard let wsURL = components.url else {
            throw RemoteSyncError.invalidRelayURL(relayURL)
        }
        var request = URLRequest(url: wsURL)
        request.setValue("Bearer \(relayToken)", forHTTPHeaderField: "Authorization")
        return request
    }

    public static func normalizedBaseURL(_ raw: String) throws -> URL {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              let host = url.host, !host.isEmpty else {
            throw RemoteSyncError.invalidRelayURL(raw)
        }
        return url
    }

    private func requestJSON<Req: Encodable, Resp: Decodable>(
        baseURL: String,
        path: String,
        method: String,
        bearerToken: String?,
        body: Req?,
        responseType: Resp.Type
    ) async throws -> Resp {
        let base = try Self.normalizedBaseURL(baseURL)
        let baseString = base.absoluteString.hasSuffix("/")
            ? String(base.absoluteString.dropLast())
            : base.absoluteString
        guard let url = URL(string: baseString + path) else {
            throw RemoteSyncError.invalidRelayURL(baseURL)
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 20
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let bearerToken {
            req.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try DiskhoundJSON.makeEncoder().encode(body)
        }
        let (data, http) = try await transport.send(req)
        guard (200..<300).contains(http.statusCode) else {
            let msg = String(data: data, encoding: .utf8) ?? HTTPURLResponse.localizedString(forStatusCode: http.statusCode)
            throw RemoteSyncError.httpError(statusCode: http.statusCode, message: msg)
        }
        return try DiskhoundJSON.makeDecoder().decode(Resp.self, from: data)
    }
}
