import SwiftUI

struct QuotaBar: View {
    let fraction: Double
    var stale = false
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(.secondary.opacity(0.2))
                if fraction > 0 {
                    Capsule().fill(stale ? Color.secondary : Color.blue).frame(
                        width: geo.size.width * min(fraction, 1))
                }
            }
        }.frame(height: 7)
    }
}
