import SwiftUI
import AppKit
import DiskhoundCore

/// Vercel Monochrome Hairline design tokens extracted 1:1 from prototypes/v1-liquid-glass/screens.css.
/// Designed so additional palettes (Linear, Apple, Notion, Cursor, Grok) can be added later cleanly.
struct ThemeTokens {
    let win: Color
    let surface: Color
    let surfaceStrong: Color
    let fg: Color
    let dim: Color
    let line: Color
    let lineStrong: Color
    let btnBg: Color
    let btnFg: Color
    let btnSecBg: Color
    let btnSecFg: Color
    let btnSecLine: Color
    let accent: Color
    let accentSoft: Color
    let chartStroke: Color
    let chartFill: Color
    let track: Color
    let fill: Color
    let codeBg: Color
    let warn: Color
    let warnSoft: Color
    let crit: Color
    let critSoft: Color

    let radiusWin: CGFloat = 10
    let radiusCard: CGFloat = 8
    let radiusBtn: CGFloat = 6

    static func vercel(for colorScheme: ColorScheme) -> ThemeTokens {
        switch colorScheme {
        case .dark:
            return ThemeTokens(
                win: Color(hex: 0x0A0A0A),
                surface: Color(hex: 0x111111),
                surfaceStrong: Color(hex: 0x1A1A1A),
                fg: Color(hex: 0xEDEDED),
                dim: Color(hex: 0x888888),
                line: Color.white.opacity(0.11),
                lineStrong: Color.white.opacity(0.20),
                btnBg: Color.white,
                btnFg: Color.black,
                btnSecBg: Color(hex: 0x0A0A0A),
                btnSecFg: Color(hex: 0xEDEDED),
                btnSecLine: Color.white.opacity(0.16),
                accent: Color(hex: 0xEDEDED),
                accentSoft: Color.white.opacity(0.09),
                chartStroke: Color(hex: 0xEDEDED),
                chartFill: Color(hex: 0xEDEDED).opacity(0.07),
                track: Color.white.opacity(0.12),
                fill: Color(hex: 0xEDEDED),
                codeBg: Color(hex: 0x050505),
                warn: Color(hex: 0xF5A623),
                warnSoft: Color(hex: 0xF5A623).opacity(0.14),
                crit: Color(hex: 0xEE0000),
                critSoft: Color(hex: 0xEE0000).opacity(0.14)
            )
        default:
            return ThemeTokens(
                win: Color.white,
                surface: Color(hex: 0xFAFAFA),
                surfaceStrong: Color(hex: 0xF2F2F2),
                fg: Color(hex: 0x171717),
                dim: Color(hex: 0x666666),
                line: Color.black.opacity(0.09),
                lineStrong: Color.black.opacity(0.16),
                btnBg: Color(hex: 0x171717),
                btnFg: Color.white,
                btnSecBg: Color.white,
                btnSecFg: Color(hex: 0x171717),
                btnSecLine: Color.black.opacity(0.15),
                accent: Color(hex: 0x171717),
                accentSoft: Color.black.opacity(0.06),
                chartStroke: Color(hex: 0x171717),
                chartFill: Color.black.opacity(0.05),
                track: Color.black.opacity(0.09),
                fill: Color(hex: 0x171717),
                codeBg: Color(hex: 0xF5F5F5),
                warn: Color(hex: 0xAB570A),
                warnSoft: Color(hex: 0xF5A623).opacity(0.12),
                crit: Color(hex: 0xCA0000),
                critSoft: Color(hex: 0xCA0000).opacity(0.08)
            )
        }
    }
}

extension Color {
    init(hex: UInt32, opacity: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: opacity)
    }
}

// MARK: - Shared Primitive Components

struct VercelCard<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    var padding: EdgeInsets = EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16)
    @ViewBuilder let content: () -> Content

    var body: some View {
        let t = ThemeTokens.vercel(for: colorScheme)
        content()
            .padding(padding)
            .background(t.surface, in: RoundedRectangle(cornerRadius: t.radiusCard, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: t.radiusCard, style: .continuous)
                    .strokeBorder(t.line, lineWidth: 1)
            )
    }
}

enum VercelButtonVariant {
    case primary
    case secondary
    case destructive
}

struct VercelButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    var variant: VercelButtonVariant = .secondary
    var compact: Bool = true
    var iconOnly: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        let t = ThemeTokens.vercel(for: colorScheme)
        let height: CGFloat = compact ? 24 : 28
        let bg: Color = {
            switch variant {
            case .primary: return t.btnBg
            case .secondary, .destructive: return t.btnSecBg
            }
        }()
        let fg: Color = {
            switch variant {
            case .primary: return t.btnFg
            case .secondary: return t.btnSecFg
            case .destructive: return t.crit
            }
        }()
        let border: Color = {
            switch variant {
            case .primary: return .clear
            case .secondary, .destructive: return t.btnSecLine
            }
        }()

        configuration.label
            .font(.system(size: compact ? 11 : 12, weight: variant == .primary ? .semibold : .medium))
            .foregroundStyle(fg)
            .frame(minWidth: iconOnly ? height : nil, minHeight: height)
            .padding(.horizontal, iconOnly ? 0 : (compact ? 9 : 11))
            .background(bg, in: RoundedRectangle(cornerRadius: t.radiusBtn, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: t.radiusBtn, style: .continuous)
                    .strokeBorder(border, lineWidth: variant == .primary ? 0 : 1)
            )
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
            .opacity(isEnabled ? (configuration.isPressed ? 0.78 : 1.0) : 0.45)
            .contentShape(Rectangle())
    }
}

struct VercelSegmentedControl<Item: Hashable & Identifiable>: View {
    @Environment(\.colorScheme) private var colorScheme
    let items: [Item]
    @Namespace private var indicator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var selection: Item
    let title: (Item) -> String
    var compact: Bool = false

    var body: some View {
        let t = ThemeTokens.vercel(for: colorScheme)
        HStack(spacing: 2) {
            ForEach(items) { item in
                let isSelected = selection == item
                Button {
                    selection = item
                } label: {
                    Text(title(item))
                        .font(.system(size: compact ? 11 : 12, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? t.fg : t.dim)
                        .frame(height: compact ? 21 : 24)
                        .padding(.horizontal, compact ? 9 : 11)
                        .background {
                            if isSelected {
                                RoundedRectangle(cornerRadius: t.radiusBtn, style: .continuous)
                                    .fill(t.surfaceStrong)
                                    .matchedGeometryEffect(id: "selected", in: indicator)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: selection)
        .padding(2)
        .background(t.surface, in: RoundedRectangle(cornerRadius: t.radiusBtn + 2, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: t.radiusBtn + 2, style: .continuous)
                .strokeBorder(t.line, lineWidth: 1)
        )
    }
}

struct KickerText: View {
    @Environment(\.colorScheme) private var colorScheme
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        let t = ThemeTokens.vercel(for: colorScheme)
        Text(text.uppercased())
            .font(.system(size: 10, weight: .semibold))
            .tracking(0.6)
            .foregroundStyle(t.dim)
    }
}

enum DiskVisualScale {
    /// Maps raw used ratio [0, 1] to a visually expressive display ratio so high usage (e.g. 95%–99%)
    /// retains a clearly visible empty gap on both circular rings and linear Used bars.
    static func displayUsedRatio(for rawUsedRatio: Double) -> Double {
        guard rawUsedRatio.isFinite else { return 0 }
        if rawUsedRatio <= 0 { return 0 }
        if rawUsedRatio >= 1.0 { return 1.0 }
        let knee = 0.70
        let maxNonFull = 0.86
        if rawUsedRatio <= knee {
            return max(0.04, rawUsedRatio)
        }
        let t = (rawUsedRatio - knee) / (1.0 - knee)
        return knee + t * (maxNonFull - knee)
    }
}

struct HeadroomRingView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var revealed = false
    @Environment(\.colorScheme) private var colorScheme
    let usedRatio: Double
    let valueText: String
    let subtitle: String
    var size: CGFloat = 108

    var body: some View {
        let t = ThemeTokens.vercel(for: colorScheme)
        let clamped = DiskVisualScale.displayUsedRatio(for: usedRatio)
        let lineWidth: CGFloat = size >= 100 ? 7 : 6

        ZStack {
            Circle()
                .stroke(t.track, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: revealed || reduceMotion ? clamped : 0)
                .stroke(t.fill, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(reduceMotion ? nil : .smooth(duration: 0.65), value: revealed)
                .animation(reduceMotion ? nil : .smooth(duration: 0.4), value: clamped)
                .onAppear { revealed = true }

            ScanSweep(lineWidth: lineWidth)
            VStack(spacing: 2) {
                Text(valueText)
                    .contentTransition(.numericText())
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: valueText)
                    .font(.system(size: size >= 100 ? 18 : 14, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(t.fg)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Text(subtitle)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(t.dim)
            }
            .padding(.horizontal, 8)
        }
        .frame(width: size, height: size)
    }
}

struct HairlineProgressBar: View {
    @Environment(\.colorScheme) private var colorScheme
    let progress: Double

    var body: some View {
        let t = ThemeTokens.vercel(for: colorScheme)
        let clamped = DiskVisualScale.displayUsedRatio(for: progress)
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(t.track)
                Capsule()
                    .fill(t.fill)
                    .frame(width: clamped > 0 ? max(4, geo.size.width * clamped) : 0)
            }
        }
        .frame(height: 5)
    }
}

struct DeltaTagView: View {
    @Environment(\.colorScheme) private var colorScheme
    let text: String
    let isGrowing: Bool

    var body: some View {
        let t = ThemeTokens.vercel(for: colorScheme)
        Text(text)
            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
            .monospacedDigit()
            .foregroundStyle(isGrowing ? t.warn : t.dim)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(
                isGrowing ? t.warnSoft : t.surfaceStrong,
                in: RoundedRectangle(cornerRadius: 5, style: .continuous)
            )
    }
}

struct StatusDotView: View {
    @Environment(\.colorScheme) private var colorScheme
    let level: DiskAlertLevel

    var body: some View {
        let t = ThemeTokens.vercel(for: colorScheme)
        let color: Color = {
            switch level {
            case .ok: return t.accent
            case .warning: return t.warn
            case .critical: return t.crit
            }
        }()

        Circle()
            .fill(color)
            .frame(width: 7, height: 7)
    }
}

struct AppLogoView: View {
    var size: CGFloat = 20
    var gauge: DiskGaugeState = .empty

    var body: some View {
        let rendered = DynamicIconRenderer.renderIcon(
            gauge: gauge,
            size: NSSize(width: max(40, size * 2), height: max(40, size * 2)),
            style: .appLogo
        )
        Image(nsImage: rendered)
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fit)
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
    }
}

struct VercelToggle: View {
    @Environment(\.colorScheme) private var colorScheme
    @Binding var isOn: Bool

    var body: some View {
        let t = ThemeTokens.vercel(for: colorScheme)
        Button {
            withAnimation(.easeOut(duration: 0.14)) {
                isOn.toggle()
            }
        } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule()
                    .fill(isOn ? t.btnBg : t.track)
                    .frame(width: 32, height: 18)
                Circle()
                    .fill(isOn ? t.btnFg : t.win)
                    .frame(width: 14, height: 14)
                    .padding(2)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct HairlineDivider: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let t = ThemeTokens.vercel(for: colorScheme)
        Rectangle()
            .fill(t.line)
            .frame(height: 1)
    }
}
