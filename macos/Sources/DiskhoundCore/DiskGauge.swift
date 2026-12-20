import Foundation

/// Color zone for a segment or current disk state on the 10-segment threshold-anchored gauge.
public enum DiskGaugeZone: String, Sendable, Codable, Equatable {
    case ok
    case warning
    case critical

    public init(level: DiskAlertLevel) {
        switch level {
        case .ok: self = .ok
        case .warning: self = .warning
        case .critical: self = .critical
        }
    }
}

/// Threshold-anchored 10-segment gauge model (7 green + 2 yellow + 1 red).
///
/// Maps disk usage onto a normalized [0.0, 1.0] arc progress anchored at `warningGB` and `criticalGB`:
/// - `[0.0, 0.7]` (7 segments): Green zone (`hardAvailableGB > warningGB`)
/// - `(0.7, 0.9]` (2 segments): Yellow zone (`criticalGB < hardAvailableGB <= warningGB`)
/// - `(0.9, 1.0]` (1 segment):  Red zone (`hardAvailableGB <= criticalGB`)
public struct DiskGaugeState: Sendable, Equatable {
    public static let totalSegments = 10
    public static let greenSegments = 7
    public static let yellowSegments = 2
    public static let redSegments = 1

    public static let greenEnd: Double = Double(greenSegments) / Double(totalSegments)                     // 0.70
    public static let yellowEnd: Double = Double(greenSegments + yellowSegments) / Double(totalSegments)   // 0.90

    /// Normalized clockwise progress in `[0.0, 1.0]` used for both the 10-segment arc and center pointer angle.
    public let progress: Double
    /// Alert level classified using the same thresholds as `AlertEvaluator`.
    public let level: DiskAlertLevel
    /// Active zone corresponding to `level`.
    public var activeZone: DiskGaugeZone { DiskGaugeZone(level: level) }

    public init(progress: Double, level: DiskAlertLevel) {
        self.progress = min(1.0, max(0.0, progress.isFinite ? progress : 0.0))
        self.level = level
    }

    public static let empty = DiskGaugeState(progress: 0.0, level: .ok)

    /// Returns the static zone color assigned to segment `index` (`0..<10`).
    public static func zone(forSegment index: Int) -> DiskGaugeZone {
        if index < greenSegments { return .ok }
        if index < greenSegments + yellowSegments { return .warning }
        return .critical
    }

    /// Returns the fractional fill `[0.0, 1.0]` for segment `index` (`0..<10`).
    public func fillFraction(forSegment index: Int) -> Double {
        guard index >= 0 && index < Self.totalSegments else { return 0.0 }
        let start = Double(index) / Double(Self.totalSegments)
        let end = Double(index + 1) / Double(Self.totalSegments)
        if progress <= start { return 0.0 }
        if progress >= end { return 1.0 }
        return (progress - start) / (end - start)
    }

    /// Evaluates the threshold-anchored gauge state from a `DiskSnapshot` and `DiskhoundConfig`.
    public static func evaluate(snapshot: DiskSnapshot?, config: DiskhoundConfig) -> DiskGaugeState {
        guard let snapshot else { return .empty }
        return evaluate(
            totalGB: snapshot.totalGB,
            hardAvailableGB: snapshot.hardAvailableGB,
            warningGB: config.warningGB,
            criticalGB: config.criticalGB
        )
    }

    /// Evaluates the threshold-anchored gauge state from GB values.
    public static func evaluate(
        totalGB: Double,
        hardAvailableGB: Double,
        warningGB: Double,
        criticalGB: Double
    ) -> DiskGaugeState {
        guard totalGB > 0, totalGB.isFinite, hardAvailableGB.isFinite else {
            return .empty
        }

        let avail = min(totalGB, max(0.0, hardAvailableGB))
        let crit = max(0.0, criticalGB.isFinite ? criticalGB : 0.0)
        let warn = max(crit, warningGB.isFinite ? warningGB : crit)
        let level = AlertEvaluator.classify(hardAvailableGB: avail, warningGB: warn, criticalGB: crit)

        let progress: Double
        if avail > warn {
            // Green zone: [0.0, 0.70]
            let greenSpan = totalGB - warn
            if greenSpan > 0 {
                let usedBeforeWarn = max(0.0, totalGB - avail)
                let t = min(1.0, max(0.0, usedBeforeWarn / greenSpan))
                progress = t * greenEnd
            } else {
                progress = 0.0
            }
        } else if avail > crit {
            // Yellow zone: [0.70, 0.90]
            let yellowSpan = warn - crit
            if yellowSpan > 0 {
                let t = min(1.0, max(0.0, (warn - avail) / yellowSpan))
                progress = greenEnd + t * (yellowEnd - greenEnd)
            } else {
                progress = greenEnd
            }
        } else {
            // Red zone: [0.90, 1.00]
            if crit > 0 {
                let t = min(1.0, max(0.0, (crit - avail) / crit))
                progress = yellowEnd + t * (1.0 - yellowEnd)
            } else {
                progress = 1.0
            }
        }

        return DiskGaugeState(progress: progress, level: level)
    }
}
