import Foundation
import CryptoKit

let url = URL(fileURLWithPath: CommandLine.arguments[1])
let signature = try String(contentsOf: url, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
let file = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2]))
guard let key = Data(base64Encoded: ProcessInfo.processInfo.environment["SPARKLE_PUBLIC_KEY"] ?? ""),
      let bytes = Data(base64Encoded: signature),
      try Curve25519.Signing.PublicKey(rawRepresentation: key).isValidSignature(bytes, for: file) else {
    fatalError("Sparkle key mismatch")
}
