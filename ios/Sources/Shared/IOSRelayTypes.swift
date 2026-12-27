import DiskhoundSync
import Foundation

// MARK: - Errors & Transport

public enum IOSRelayError: Error, LocalizedError, Sendable, Equatable {
    case invalidURL(String)
    case invalidResponse
    case hostOffline
    case httpError(statusCode: Int, code: String?, message: String)
    case cryptoFailure(String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL(let raw):
            return "Invalid relay URL: \(raw)"
        case .invalidResponse:
            return "Unexpected response from relay."
        case .hostOffline:
            return "Host is offline. Remote cleanups are never queued."
        case .httpError(let statusCode, let code, let message):
            if let code, !code.isEmpty {
                return "Relay error (\(statusCode) \(code)): \(message)"
            }
            return "Relay error (\(statusCode)): \(message)"
        case .cryptoFailure(let detail):
            return "End-to-end encryption error: \(detail)"
        }
    }
}

public protocol IOSRelayTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public struct URLSessionIOSRelayTransport: IOSRelayTransport, Sendable {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw IOSRelayError.invalidResponse
        }
        return (data, http)
    }
}

// MARK: - Wire DTOs

public struct RelayVaultRegistrationResponse: Sendable, Codable, Equatable {
    public let vaultId: String
    public let deviceId: String
    public let role: DeviceRole
    public let relayToken: String
}

public struct RelayJoinTokenResponse: Sendable, Codable, Equatable {
    public let joinToken: String
    public let expiresAt: String
}

public struct RelayRevokeResponse: Sendable, Codable, Equatable {
    public let revoked: Bool
    public let deviceId: String
}

public struct RelayDeviceStateDTO: Sendable, Codable, Equatable, Identifiable {
    public var id: String { deviceId }
    public let deviceId: String
    public let role: DeviceRole
    public let signPub: String
    public let alwaysOn: Bool
    public let online: Bool
    public let lastSeen: Date
    public let snapshotBlob: String?
    public let bundleBlob: String?
    public let telemetryUpdatedAt: Date?
}

public struct RelayVaultStateResponse: Sendable, Codable, Equatable {
    public let vaultId: String
    public let serverTime: Date
    public let devices: [RelayDeviceStateDTO]
}

public struct RelayEventRecordDTO: Sendable, Codable, Equatable {
    public let eventId: String
    public let vaultId: String
    public let deviceId: String
    public let eventBlob: String
    public let createdAt: Date
}

public struct RelayEventsResponse: Sendable, Codable, Equatable {
    public let vaultId: String
    public let events: [RelayEventRecordDTO]
    public let nextCursor: String?
}

public struct RelayPushTokenResponse: Sendable, Codable, Equatable {
    public let deviceId: String
    public let apnsEnv: String
    public let updatedAt: String
}

public struct RelayCommandDispatchResponse: Sendable, Codable, Equatable {
    public let commandId: String
    public let status: String
}

struct RelayErrorBody: Decodable {
    let error: String?
    let message: String?
}

// MARK: - Decrypted Domain Results

public struct DecryptedVaultState: Sendable, Equatable {
    public let vaultId: String
    public let serverTime: Date
    public let hosts: [CachedHostState]
    public let allDevices: [RelayDeviceStateDTO]
}

public struct DecryptedEvent: Sendable, Equatable, Identifiable {
    public var id: String { eventId }
    public let eventId: String
    public let deviceId: String
    public let createdAt: Date
    public let payload: EventPayload
}

public enum APNsEnvironment: String, Sendable, Codable {
    case production
    case sandbox
}
