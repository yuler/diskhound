import Foundation

public enum ByteFormatting {
    public static let bytesPerGB: Double = 1_073_741_824.0 // GiB (matches df -h)
    public static let bytesPerMB: Double = 1_048_576.0
    public static let bytesPerKB: Double = 1_024.0

    public static func toGB(_ bytes: Int64) -> Double {
        Double(bytes) / bytesPerGB
    }

    public static func fromGB(_ gb: Double) -> Int64 {
        Int64((gb * bytesPerGB).rounded())
    }

    /// Compact string for menu bar, e.g. "2.6G", "512M"
    public static func compact(_ bytes: Int64) -> String {
        let absBytes = Double(abs(bytes))
        let sign = bytes < 0 ? "-" : ""
        if absBytes >= bytesPerGB {
            let val = absBytes / bytesPerGB
            if val >= 100 {
                return String(format: "%@%.0fG", sign, val)
            }
            return String(format: "%@%.1fG", sign, val)
        } else if absBytes >= bytesPerMB {
            return String(format: "%@%.0fM", sign, absBytes / bytesPerMB)
        } else if absBytes >= bytesPerKB {
            return String(format: "%@%.0fK", sign, absBytes / bytesPerKB)
        }
        return "\(bytes)B"
    }

    /// Human-readable string, e.g. "2.64 GB", "512.0 MB"
    public static func human(_ bytes: Int64) -> String {
        let absBytes = Double(abs(bytes))
        let sign = bytes < 0 ? "-" : ""
        if absBytes >= bytesPerGB {
            return String(format: "%@%.2f GB", sign, absBytes / bytesPerGB)
        } else if absBytes >= bytesPerMB {
            return String(format: "%@%.1f MB", sign, absBytes / bytesPerMB)
        } else if absBytes >= bytesPerKB {
            return String(format: "%@%.0f KB", sign, absBytes / bytesPerKB)
        }
        return "\(bytes) B"
    }

    /// Signed delta string, e.g. "+1.42 GB", "-320.5 MB", "0 B"
    public static func signedDelta(_ bytes: Int64) -> String {
        if bytes == 0 { return "0 B" }
        let prefix = bytes > 0 ? "+" : ""
        return prefix + human(bytes)
    }
}
