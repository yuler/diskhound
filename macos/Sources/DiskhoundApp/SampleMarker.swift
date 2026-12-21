import SwiftUI

struct SampleMarker: View {
    let color: Color
    let live: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false

    var body: some View {
        Circle().fill(color).frame(width: 6, height: 6)
            .background {
                if live && !reduceMotion {
                    Circle().fill(color)
                        .opacity(pulse ? 0 : 0.32)
                        .scaleEffect(pulse ? 3 : 1)
                        .onAppear {
                            pulse = false
                            withAnimation(.easeOut(duration: 1.8).repeatForever(autoreverses: false)) {
                                pulse = true
                            }
                        }
                }
            }
    }
}
