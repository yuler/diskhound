import Foundation

public enum PairingURIError: Error, Sendable, Equatable {
    case invalidURI
    case invalidScheme(String?)
    case invalidHost(String?)
    case missingParameter(String)
    case unsupportedVersion(String)
    case invalidRelayURL(String)
    case invalidVaultKey
    case invalidJoinToken
}

/// Bidirectional pairing URI payload encoded as:
/// `diskhound://pair?v=1&relay=<url>&k=<base64url(vaultKey)>&t=<shortLivedJoinToken>`
public struct PairingPayload: Sendable, Equatable {
    public static let scheme = "diskhound"
    public static let host = "pair"
    public static let supportedVersion = 1

    public let version: Int
    public let relayURL: URL
    public let vaultKey: VaultKey
    public let joinToken: String

    public init(
        version: Int = supportedVersion,
        relayURL: URL,
        vaultKey: VaultKey,
        joinToken: String
    ) throws {
        guard version == Self.supportedVersion else {
            throw PairingURIError.unsupportedVersion(String(version))
        }
        try Self.validateRelayURL(relayURL)
        try Self.validateJoinToken(joinToken)
        self.version = version
        self.relayURL = relayURL
        self.vaultKey = vaultKey
        self.joinToken = joinToken
    }

    public func encodeURI() -> String {
        var components = URLComponents()
        components.scheme = Self.scheme
        components.host = Self.host
        components.queryItems = [
            URLQueryItem(name: "v", value: String(version)),
            URLQueryItem(name: "relay", value: relayURL.absoluteString),
            URLQueryItem(name: "k", value: vaultKey.base64URLString),
            URLQueryItem(name: "t", value: joinToken),
        ]
        return components.string ?? ""
    }

    public static func decodeURI(_ uriString: String) throws -> PairingPayload {
        let trimmed = uriString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmed) else {
            throw PairingURIError.invalidURI
        }
        guard components.scheme?.lowercased() == scheme else {
            throw PairingURIError.invalidScheme(components.scheme)
        }
        guard components.host?.lowercased() == host else {
            throw PairingURIError.invalidHost(components.host)
        }

        let items = components.queryItems ?? []
        func required(_ name: String) throws -> String {
            guard let value = items.first(where: { $0.name == name })?.value, !value.isEmpty else {
                throw PairingURIError.missingParameter(name)
            }
            return value
        }

        let versionRaw = try required("v")
        guard let version = Int(versionRaw), version == supportedVersion else {
            throw PairingURIError.unsupportedVersion(versionRaw)
        }

        let relayRaw = try required("relay")
        guard let relayURL = URL(string: relayRaw) else {
            throw PairingURIError.invalidRelayURL(relayRaw)
        }
        try validateRelayURL(relayURL)

        let keyRaw = try required("k")
        let vaultKey: VaultKey
        do {
            vaultKey = try VaultKey(base64URL: keyRaw)
        } catch {
            throw PairingURIError.invalidVaultKey
        }

        let joinToken = try required("t")
        try validateJoinToken(joinToken)

        return try PairingPayload(
            version: version,
            relayURL: relayURL,
            vaultKey: vaultKey,
            joinToken: joinToken
        )
    }

    private static func validateRelayURL(_ url: URL) throws {
        guard
            let scheme = url.scheme?.lowercased(),
            scheme == "https" || scheme == "http",
            let host = url.host,
            !host.isEmpty
        else {
            throw PairingURIError.invalidRelayURL(url.absoluteString)
        }
    }

    private static func validateJoinToken(_ token: String) throws {
        guard
            !token.isEmpty,
            token.rangeOfCharacter(from: .whitespacesAndNewlines) == nil
        else {
            throw PairingURIError.invalidJoinToken
        }
    }
}
