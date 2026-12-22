import SwiftUI
import AppKit
import DiskhoundCore

/// Vercel Monochrome Hairline design tokens extracted 1:1 from prototypes/01-macos/screens.css.
struct ThemeTokens {
    let win: Color
    let surface: Color
    let surfaceStrong: Color
    let fg: Color
    let dim: Color
    let line: Color
    let btnBg: Color
    let btnFg: Color
    let btnSecBg: Color
    let btnSecFg: Color
    let btnSecLine: Color
    let accent: Color
    let track: Color
    let fill: Color
    let warn: Color
    let crit: Color

    let radiusCard: CGFloat = 10
    let radiusBtn: CGFloat = 7

    static func vercel(for colorScheme: ColorScheme) -> ThemeTokens {
        switch colorScheme {
        case .dark:
            return ThemeTokens(
                win: Color(hex: 0x121212),
                surface: Color(hex: 0x1C1C1C),
                surfaceStrong: Color(hex: 0x3C3C3C),
                fg: Color(hex: 0xEEEEEE),
                dim: Color(hex: 0xA1A1A1),
                line: Color(hex: 0x303030),
                btnBg: Color.white,
                btnFg: Color.black,
                btnSecBg: Color(hex: 0x242424),
                btnSecFg: Color(hex: 0xEEEEEE),
                btnSecLine: Color.white.opacity(0.16),
                accent: Color(hex: 0xEEEEEE),
                track: Color.white.opacity(0.12),
                fill: Color(hex: 0xEEEEEE),
                warn: Color(hex: 0xF7B955),
                crit: Color(hex: 0xFF6868)
            )
        default:
            return ThemeTokens(
                win: Color.white,
                surface: Color(hex: 0xF7F7F8),
                surfaceStrong: Color(hex: 0xE8E8EB),
                fg: Color(hex: 0x19191A),
                dim: Color(hex: 0x626267),
                line: Color(hex: 0xE1E1E3),
                btnBg: Color(hex: 0x19191A),
                btnFg: Color.white,
                btnSecBg: Color.white,
                btnSecFg: Color(hex: 0x19191A),
                btnSecLine: Color.black.opacity(0.15),
                accent: Color(hex: 0x19191A),
                track: Color.black.opacity(0.09),
                fill: Color(hex: 0x19191A),
                warn: Color(hex: 0xAB570A),
                crit: Color(hex: 0xCA0000)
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
    var iconOnly: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        let t = ThemeTokens.vercel(for: colorScheme)
        let height: CGFloat = 27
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
            .font(.system(size: 12, weight: variant == .primary ? .semibold : .medium))
            .foregroundStyle(fg)
            .frame(minWidth: iconOnly ? height : nil, minHeight: height)
            .padding(.horizontal, iconOnly ? 0 : 9)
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
                        .padding(.horizontal, compact ? 9 : 15)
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

struct VercelValueGroup<Value: Hashable, LabelContent: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var indicator
    let items: [Value]
    @Binding var selection: Value
    var compact: Bool = false
    var isDisabled: (Value) -> Bool = { _ in false }
    var help: (Value) -> String = { _ in "" }
    @ViewBuilder let label: (Value) -> LabelContent

    var body: some View {
        let t = ThemeTokens.vercel(for: colorScheme)
        HStack(spacing: 2) {
            ForEach(items, id: \.self) { item in
                let isSelected = selection == item
                let disabled = isDisabled(item)
                let tip = help(item)
                Button {
                    selection = item
                } label: {
                    label(item)
                        .font(.system(size: compact ? 11 : 12, weight: isSelected ? .semibold : .medium))
                        .monospacedDigit()
                        .foregroundStyle(isSelected ? t.fg : t.dim)
                        .frame(minWidth: compact ? 26 : 30, minHeight: compact ? 21 : 22)
                        .padding(.horizontal, compact ? 6 : 7)
                        .background {
                            if isSelected {
                                RoundedRectangle(cornerRadius: t.radiusBtn, style: .continuous)
                                    .fill(t.surfaceStrong)
                                    .matchedGeometryEffect(id: "selected", in: indicator)
                            }
                        }
                        .opacity(disabled ? 0.35 : 1)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(disabled)
                .help(tip)
                .accessibilityLabel(tip)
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

private struct GaugeArcShape: Shape {
    var progress: Double
    let arcSpan: Double
    let startAngle: Double

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let clamped = min(1, max(0, progress))
        guard clamped > 0 else { return Path() }
        let radius = min(rect.width, rect.height) / 2
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let start = Angle.degrees(startAngle)
        let end = Angle.degrees(startAngle + clamped * arcSpan * 360.0)
        var path = Path()
        path.addArc(center: center, radius: radius, startAngle: start, endAngle: end, clockwise: false)
        return path
    }
}

struct HeadroomRingView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var displayedRatio: Double
    let usedRatio: Double
    let valueText: String
    let subtitle: String
    var size: CGFloat = 108
    var hasData: Bool = true
    var animateFromZero: Bool = true

    private let arcSpan: Double = 260.0 / 360.0
    private let startAngle: Double = 140.0

    init(
        usedRatio: Double,
        valueText: String,
        subtitle: String,
        size: CGFloat = 108,
        hasData: Bool = true,
        animateFromZero: Bool = true
    ) {
        self.usedRatio = usedRatio
        self.valueText = valueText
        self.subtitle = subtitle
        self.size = size
        self.hasData = hasData
        self.animateFromZero = animateFromZero
        let clamped = min(1, max(0, usedRatio))
        _displayedRatio = State(initialValue: (!animateFromZero && hasData) ? clamped : 0)
    }

    var body: some View {
        let t = ThemeTokens.vercel(for: colorScheme)
        let clamped = min(1, max(0, usedRatio))
        let lineWidth: CGFloat = size >= 100 ? 4 : 3.5

        ZStack {
            GaugeArcShape(progress: 1, arcSpan: arcSpan, startAngle: startAngle)
                .stroke(
                    t.track,
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, dash: [2, 5])
                )
            GaugeArcShape(progress: displayedRatio, arcSpan: arcSpan, startAngle: startAngle)
                .stroke(t.fill, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))

            ScanSweep(lineWidth: lineWidth, arcSpan: arcSpan, startAngle: startAngle)
            VStack(spacing: 3) {
                Text(valueText)
                    .contentTransition(.numericText())
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: valueText)
                    .font(.system(size: size >= 100 ? 21 : 15, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(t.fg)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Text(subtitle)
                    .font(.system(size: 9.5, weight: .regular))
                    .foregroundStyle(t.dim)
            }
            .padding(.horizontal, 12)
        }
        .frame(width: size, height: size)
        .onAppear {
            guard hasData else { return }
            if reduceMotion || !animateFromZero {
                displayedRatio = clamped
            } else {
                displayedRatio = 0
                DispatchQueue.main.async {
                    withAnimation(.smooth(duration: 0.7)) {
                        displayedRatio = clamped
                    }
                }
            }
        }
        .onChange(of: clamped) { _, next in
            guard hasData else { return }
            if reduceMotion {
                displayedRatio = next
            } else {
                withAnimation(.smooth(duration: 0.45)) {
                    displayedRatio = next
                }
            }
        }
        .onChange(of: hasData) { _, ready in
            guard ready else { return }
            if reduceMotion {
                displayedRatio = clamped
            } else {
                DispatchQueue.main.async {
                    withAnimation(.smooth(duration: 0.7)) {
                        displayedRatio = clamped
                    }
                }
            }
        }
    }
}

struct HairlineProgressBar: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var displayedProgress: Double
    let progress: Double
    var hasData: Bool = true
    var animateFromZero: Bool = true

    init(progress: Double, hasData: Bool = true, animateFromZero: Bool = true) {
        self.progress = progress
        self.hasData = hasData
        self.animateFromZero = animateFromZero
        let clamped = min(1, max(0, progress))
        _displayedProgress = State(initialValue: (!animateFromZero && hasData) ? clamped : 0)
    }

    var body: some View {
        let t = ThemeTokens.vercel(for: colorScheme)
        let clamped = min(1, max(0, progress))
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(t.track)
                Capsule()
                    .fill(t.fill)
                    .frame(width: displayedProgress > 0 ? max(4, geo.size.width * displayedProgress) : 0)
            }
        }
        .frame(height: 5)
        .onAppear {
            guard hasData else { return }
            if reduceMotion || !animateFromZero {
                displayedProgress = clamped
            } else {
                displayedProgress = 0
                DispatchQueue.main.async {
                    withAnimation(.smooth(duration: 0.7)) {
                        displayedProgress = clamped
                    }
                }
            }
        }
        .onChange(of: clamped) { _, next in
            guard hasData else { return }
            if reduceMotion {
                displayedProgress = next
            } else {
                withAnimation(.smooth(duration: 0.45)) {
                    displayedProgress = next
                }
            }
        }
        .onChange(of: hasData) { _, ready in
            guard ready else { return }
            if reduceMotion {
                displayedProgress = clamped
            } else {
                DispatchQueue.main.async {
                    withAnimation(.smooth(duration: 0.7)) {
                        displayedProgress = clamped
                    }
                }
            }
        }
    }
}

struct StatusDotView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var pulsing = false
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
            .opacity(pulsing && !reduceMotion ? 0.55 : 1)
            .animation(reduceMotion ? nil : .easeInOut(duration: 1.6).repeatForever(), value: pulsing)
            .onAppear { pulsing = true }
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Binding var isOn: Bool

    var body: some View {
        let t = ThemeTokens.vercel(for: colorScheme)
        Button {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) {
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
