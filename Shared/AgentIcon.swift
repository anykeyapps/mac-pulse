import PulseCore
import SwiftUI

extension Provider {
    public func icon(size: CGFloat) -> some View {
        let canvas = mark.canvas(for: size)
        return Image(decorative: mark.rawValue).renderingMode(.template).resizable()
            .frame(width: canvas.width, height: canvas.height)
            .frame(width: size, height: size)
    }
}
