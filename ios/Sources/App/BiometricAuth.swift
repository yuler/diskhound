import DiskhoundSync
import Foundation
import LocalAuthentication

// MARK: - Biometric Gating Policy

public enum BiometricAuthPolicy {
    /// Custom recipes and built-in `.moderate` / `.caution` recipes require Face ID / Touch ID
    /// (or device passcode fallback) before dispatching a remote cleanup command.
    /// Built-in `.safe` recipes only require the in-app confirmation sheet.
    public static func requiresBiometricAuth(for recipe: RemoteCleanupMetadata) -> Bool {
        recipe.isCustom || recipe.risk != .safe
    }
}

// MARK: - Authenticator Protocol & Implementation

public enum BiometricAuthError: Error, LocalizedError, Sendable, Equatable {
    case unavailable(String)
    case canceled
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .unavailable(let reason):
            return "Authentication unavailable: \(reason)"
        case .canceled:
            return "Authentication was canceled."
        case .failed(let reason):
            return "Authentication failed: \(reason)"
        }
    }
}

public protocol BiometricAuthenticating: Sendable {
    func authenticate(reason: String) async throws
}

public struct LocalBiometricAuthenticator: BiometricAuthenticating, Sendable {
    public init() {}

    public func authenticate(reason: String) async throws {
        let context = LAContext()
        var authError: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &authError) else {
            throw BiometricAuthError.unavailable(authError?.localizedDescription ?? "No device authentication enrolled.")
        }

        do {
            let success = try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
            if !success {
                throw BiometricAuthError.failed("Identity could not be verified.")
            }
        } catch let error as LAError {
            switch error.code {
            case .userCancel, .systemCancel, .appCancel:
                throw BiometricAuthError.canceled
            default:
                throw BiometricAuthError.failed(error.localizedDescription)
            }
        } catch let error as BiometricAuthError {
            throw error
        } catch {
            throw BiometricAuthError.failed(error.localizedDescription)
        }
    }
}
