import Foundation

extension HistoryStore {
    public func recordCleanup(_ result: CleanupRunResult, stopped: Bool = false) throws {
        let status = stopped ? "stopped" : (result.exitCode == 0 ? "success" : "failed")
        let detail = String(format: "Exit %d · %.1f s · %@ → %@", result.exitCode, result.durationSeconds,
                            ByteFormatting.human(result.beforeHardAvailableBytes),
                            ByteFormatting.human(result.afterHardAvailableBytes))
        try recordAlertEvent(AlertRecord(timestamp: Date(), level: "cleanup." + status,
            title: result.recipe.name, body: detail, delivered: status == "success", errorMessage: nil))
    }
}

public struct CapacityForecast: Sendable {
    public let hourlyLossGB: Double
    public let hoursRemaining: Double

    public static func estimate(_ samples: [DiskSnapshot], criticalGB: Double, now: Date = Date()) -> Self? {
        guard let last = samples.last, now.timeIntervalSince(last.timestamp) < 3600,
              last.hardAvailableGB > criticalGB else { return nil }
        var buckets: [Int: DiskSnapshot] = [:]
        for sample in samples where sample.volumePath == last.volumePath {
            let hours = last.timestamp.timeIntervalSince(sample.timestamp) / 3600
            if hours >= 0 && hours <= 24.5 { buckets[Int(hours.rounded())] = sample }
        }
        var losses: [Double] = []
        for start in [0, 8, 16] {
            guard let older = buckets[start + 8], let newer = buckets[start],
                  older.hardAvailableBytes > newer.hardAvailableBytes else { return nil }
            for index in start..<(start + 8) {
                guard let a = buckets[index], let b = buckets[index + 1] else { continue }
                let interval = a.timestamp.timeIntervalSince(b.timestamp) / 3600
                guard interval >= 0.5 else { continue }
                losses.append((b.hardAvailableGB - a.hardAvailableGB) / interval)
            }
        }
        guard losses.count >= 18 else { return nil }
        let median = losses.sorted()[losses.count / 2]
        guard median > 0, losses.filter({ abs($0 - median) <= median }).count * 4 >= losses.count * 3 else { return nil }
        return Self(hourlyLossGB: median, hoursRemaining: (last.hardAvailableGB - criticalGB) / median)
    }
}
