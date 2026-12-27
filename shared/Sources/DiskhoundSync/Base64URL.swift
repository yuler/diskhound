import Foundation

/// RFC 4648 Section 5 URL-safe Base64 encoding and decoding without padding (`=`).
public enum Base64URL {
    private static let hexDigits: [UInt8] = Array("0123456789abcdef".utf8)

    /// Encodes raw bytes to unpadded base64url.
    public static func encode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// Decodes an unpadded (or padded) base64url string into raw bytes.
    /// Returns `nil` if the input contains invalid characters or invalid length.
    public static func decode(_ string: String) -> Data? {
        guard !string.isEmpty else {
            return Data()
        }
        // Reject standard base64 characters that are invalid in strict base64url.
        if string.contains("+") || string.contains("/") || string.contains("=") {
            return nil
        }
        let remainder = string.count % 4
        if remainder == 1 {
            return nil
        }
        var base64 = string
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        if remainder > 0 {
            base64.append(String(repeating: "=", count: 4 - remainder))
        }
        return Data(base64Encoded: base64)
    }

    /// Encodes bytes as a lowercase hexadecimal string.
    public static func hexEncode(_ data: Data) -> String {
        var bytes = [UInt8]()
        bytes.reserveCapacity(data.count * 2)
        for byte in data {
            bytes.append(hexDigits[Int(byte >> 4)])
            bytes.append(hexDigits[Int(byte & 0x0F)])
        }
        return String(decoding: bytes, as: UTF8.self)
    }
}
