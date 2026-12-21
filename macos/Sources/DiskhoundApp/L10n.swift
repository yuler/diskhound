import Foundation
import DiskhoundCore

/// Lightweight live localization helper driven by `AppState.interfaceLanguage`.
struct L10n: Sendable {
    let language: InterfaceLanguage

    var isChinese: Bool { language == .chinese }

    func t(_ en: String, _ zh: String) -> String {
        isChinese ? zh : en
    }

    func tab(_ tab: MainTab) -> String {
        switch tab {
        case .home: return t("Overview", "概览")
        case .explorer: return t("Explorer", "目录")
        case .activity: return t("Activity", "活动")
        case .cleanups: return t("Cleanups", "清理")
        }
    }

    func appearance(_ mode: AppearanceMode) -> String {
        switch mode {
        case .system: return t("System", "跟随系统")
        case .light: return t("Light", "浅色")
        case .dark: return t("Dark", "深色")
        }
    }

    func alertLevel(_ level: DiskAlertLevel) -> String {
        switch level {
        case .ok: return t("Healthy", "健康")
        case .warning: return t("Warning", "警告")
        case .critical: return t("Critical", "严重")
        }
    }

    func risk(_ risk: CleanupRisk) -> String {
        switch risk {
        case .safe: return t("Safe", "安全")
        case .moderate: return t("Moderate", "中等")
        case .caution: return t("Caution", "谨慎")
        }
    }

    func riskBadge(_ risk: CleanupRisk) -> String {
        isChinese ? self.risk(risk) : risk.rawValue.uppercased()
    }
}

extension L10n {
    func scanStatus(_ status: ScanStatus) -> String {
        switch status {
        case .available: t("Available", "正常")
        case .missing: t("Path missing", "路径不存在")
        case .denied: t("Permission denied", "权限不足")
        case .partial: t("Partial scan", "扫描不完整")
        case .failed: t("Scan failed", "扫描失败")
        }
    }
}
