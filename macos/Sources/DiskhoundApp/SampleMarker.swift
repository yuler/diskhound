import SwiftUI

struct SampleMarker: View {
    let color: Color
    let live: Bool

    var body: some View {
        Circle().fill(color).frame(width: 6, height: 6)
            .background { if live { Circle().fill(color.opacity(0.18)).scaleEffect(2.1) } }
    }
}
