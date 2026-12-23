import SwiftUI

public enum TrajectoryRange: String, CaseIterable, Identifiable {
    case day = "24h"
    case week = "7d"
    case month = "30d"

    public var id: String { rawValue }
    public var hours: Double {
        switch self {
        case .day: return 24
        case .week: return 24 * 7
        case .month: return 24 * 30
        }
    }
}

public enum AppTheme: String, CaseIterable, Identifiable, Sendable {
    case system
    case dark
    case light

    public var id: String { rawValue }

    public var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .dark: return .dark
        case .light: return .light
        }
    }

    public var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .dark: return NSAppearance(named: .darkAqua)
        case .light: return NSAppearance(named: .aqua)
        }
    }
}

public enum CapacityUnitMode: String, CaseIterable, Identifiable {
    case decimal = "GB (1000)"
    case binary = "GiB (1024)"

    public var id: String { rawValue }
}

public enum InterfaceLanguage: String, CaseIterable, Identifiable, Sendable {
    case system = "system"
    case english = "English"
    case chinese = "简体中文"

    public var id: String { rawValue }

    public var resolved: InterfaceLanguage {
        self == .system ? Self.systemDefault() : self
    }

    public static func systemDefault(preferredLanguages: [String] = Locale.preferredLanguages) -> InterfaceLanguage {
        guard let first = preferredLanguages.first?.lowercased() else {
            return .english
        }
        return first.hasPrefix("zh") ? .chinese : .english
    }
}
