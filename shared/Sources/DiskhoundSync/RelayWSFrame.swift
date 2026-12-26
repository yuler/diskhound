import Foundation

/// Typed WebSocket frame envelope shared by the relay, macOS host agents, and iOS clients.
public enum RelayWSFrame: Sendable, Equatable {
    case commandDispatch(commandId: String, targetDeviceId: String, envelope: EncryptedEnvelope)
    case commandCancel(commandId: String, targetDeviceId: String)
    case commandAck(commandId: String, deviceId: String, timestamp: Date)
    case commandProgress(commandId: String, deviceId: String, envelope: EncryptedEnvelope)
    case commandResult(commandId: String, deviceId: String, status: CommandRunState, envelope: EncryptedEnvelope)
    case presenceChanged(deviceId: String, online: Bool, lastSeen: Date)
    case telemetryUpdated(deviceId: String, updatedAt: Date)
    case ping(timestamp: Date)
    case pong(timestamp: Date)
}

extension RelayWSFrame: Codable {
    private enum CodingKeys: String, CodingKey {
        case type
        case commandId
        case targetDeviceId
        case deviceId
        case envelope
        case status
        case online
        case lastSeen
        case updatedAt
        case timestamp
    }

    private enum FrameType: String, Codable {
        case commandDispatch = "command.dispatch"
        case commandCancel = "command.cancel"
        case commandAck = "command.ack"
        case commandProgress = "command.progress"
        case commandResult = "command.result"
        case presenceChanged = "presence.changed"
        case telemetryUpdated = "telemetry.updated"
        case ping
        case pong
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decode(FrameType.self, forKey: .type)
        switch type {
        case .commandDispatch:
            self = .commandDispatch(
                commandId: try container.decode(String.self, forKey: .commandId),
                targetDeviceId: try container.decode(String.self, forKey: .targetDeviceId),
                envelope: try container.decode(EncryptedEnvelope.self, forKey: .envelope)
            )
        case .commandCancel:
            self = .commandCancel(
                commandId: try container.decode(String.self, forKey: .commandId),
                targetDeviceId: try container.decode(String.self, forKey: .targetDeviceId)
            )
        case .commandAck:
            self = .commandAck(
                commandId: try container.decode(String.self, forKey: .commandId),
                deviceId: try container.decode(String.self, forKey: .deviceId),
                timestamp: try container.decode(Date.self, forKey: .timestamp)
            )
        case .commandProgress:
            self = .commandProgress(
                commandId: try container.decode(String.self, forKey: .commandId),
                deviceId: try container.decode(String.self, forKey: .deviceId),
                envelope: try container.decode(EncryptedEnvelope.self, forKey: .envelope)
            )
        case .commandResult:
            self = .commandResult(
                commandId: try container.decode(String.self, forKey: .commandId),
                deviceId: try container.decode(String.self, forKey: .deviceId),
                status: try container.decode(CommandRunState.self, forKey: .status),
                envelope: try container.decode(EncryptedEnvelope.self, forKey: .envelope)
            )
        case .presenceChanged:
            self = .presenceChanged(
                deviceId: try container.decode(String.self, forKey: .deviceId),
                online: try container.decode(Bool.self, forKey: .online),
                lastSeen: try container.decode(Date.self, forKey: .lastSeen)
            )
        case .telemetryUpdated:
            self = .telemetryUpdated(
                deviceId: try container.decode(String.self, forKey: .deviceId),
                updatedAt: try container.decode(Date.self, forKey: .updatedAt)
            )
        case .ping:
            self = .ping(timestamp: try container.decode(Date.self, forKey: .timestamp))
        case .pong:
            self = .pong(timestamp: try container.decode(Date.self, forKey: .timestamp))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .commandDispatch(commandId, targetDeviceId, envelope):
            try container.encode(FrameType.commandDispatch, forKey: .type)
            try container.encode(commandId, forKey: .commandId)
            try container.encode(targetDeviceId, forKey: .targetDeviceId)
            try container.encode(envelope, forKey: .envelope)
        case let .commandCancel(commandId, targetDeviceId):
            try container.encode(FrameType.commandCancel, forKey: .type)
            try container.encode(commandId, forKey: .commandId)
            try container.encode(targetDeviceId, forKey: .targetDeviceId)
        case let .commandAck(commandId, deviceId, timestamp):
            try container.encode(FrameType.commandAck, forKey: .type)
            try container.encode(commandId, forKey: .commandId)
            try container.encode(deviceId, forKey: .deviceId)
            try container.encode(timestamp, forKey: .timestamp)
        case let .commandProgress(commandId, deviceId, envelope):
            try container.encode(FrameType.commandProgress, forKey: .type)
            try container.encode(commandId, forKey: .commandId)
            try container.encode(deviceId, forKey: .deviceId)
            try container.encode(envelope, forKey: .envelope)
        case let .commandResult(commandId, deviceId, status, envelope):
            try container.encode(FrameType.commandResult, forKey: .type)
            try container.encode(commandId, forKey: .commandId)
            try container.encode(deviceId, forKey: .deviceId)
            try container.encode(status, forKey: .status)
            try container.encode(envelope, forKey: .envelope)
        case let .presenceChanged(deviceId, online, lastSeen):
            try container.encode(FrameType.presenceChanged, forKey: .type)
            try container.encode(deviceId, forKey: .deviceId)
            try container.encode(online, forKey: .online)
            try container.encode(lastSeen, forKey: .lastSeen)
        case let .telemetryUpdated(deviceId, updatedAt):
            try container.encode(FrameType.telemetryUpdated, forKey: .type)
            try container.encode(deviceId, forKey: .deviceId)
            try container.encode(updatedAt, forKey: .updatedAt)
        case let .ping(timestamp):
            try container.encode(FrameType.ping, forKey: .type)
            try container.encode(timestamp, forKey: .timestamp)
        case let .pong(timestamp):
            try container.encode(FrameType.pong, forKey: .type)
            try container.encode(timestamp, forKey: .timestamp)
        }
    }
}
