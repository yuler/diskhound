import SwiftUI

private struct FeedbackKey: EnvironmentKey {
    static let defaultValue = 0
}

extension EnvironmentValues {
    var scanFeedback: Int {
        get { self[FeedbackKey.self] }
        set { self[FeedbackKey.self] = newValue }
    }
}

struct ScanSweep: View {
    @Environment(\.scanFeedback) private var trigger
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let lineWidth: CGFloat
    var arcSpan: Double = 1.0
    var startAngle: Double = -90

    var body: some View {
        if !reduceMotion {
            let segment = min(0.16, arcSpan * 0.25)
            let travel = max(0, (arcSpan - segment) * 360)
            Circle().trim(from: 0, to: segment)
                .stroke(Color.accentColor, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .keyframeAnimator(initialValue: 0.0, trigger: trigger) { view, t in
                    view.rotationEffect(.degrees(startAngle + t * travel)).opacity(sin(t * .pi))
                } keyframes: { _ in
                    LinearKeyframe(1, duration: 0.75)
                    LinearKeyframe(0, duration: 0)
                }.accessibilityHidden(true)
        }
    }
}

struct HoundFeedback: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable var appState: AppState
    var body: some View {
        let reduced = reduceMotion
        AppLogoView(size: 20, gauge: appState.gaugeState)
            .keyframeAnimator(initialValue: 0.0, trigger: "\(appState.scanFeedback)-\(appState.level.rawValue)") { view, angle in
                view.rotationEffect(.degrees(reduced ? 0 : angle))
            } keyframes: { _ in
                CubicKeyframe(-12, duration: 0.18)
                CubicKeyframe(6, duration: 0.17)
                CubicKeyframe(0, duration: 0.17)
            }
    }
}
