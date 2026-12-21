import SwiftUI
import DiskhoundCore

extension AppState {
    var smartSummary: String {
        let l = l10n
        if level == .critical { return l.t("Critical space. Review cleanups.", "空间紧张，查看清理方案。") }
        if let d = directoryDeltas.first(where: { $0.hasBaseline && $0.delta24hBytes > 0 }) {
            let change = formatSignedDelta(d.delta24hBytes)
            return l.t("Largest observed growth · \(d.label) \(change)", "监控目录中增长最多 · \(d.label) \(change)")
        }
        if level == .warning { return l.t("Low space. Inspect directories.", "可用空间偏低，检查目录。") }
        return l.t("Review monitored directories", "查看监控目录")
    }
}
