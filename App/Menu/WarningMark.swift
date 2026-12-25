import AppKit

@MainActor
enum WarningMark {
    // At menu size a separate stem and dot need a little more room than the filled symbol allows.
    static let image: NSImage = {
        let image = NSImage(size: .init(width: 14, height: 14), flipped: false) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.setLineWidth(1.5)
            context.setStrokeColor(NSColor.black.cgColor)
            context.setFillColor(NSColor.black.cgColor)
            context.setLineCap(.round)
            let top = CGPoint(x: 7, y: 13.9)
            let left = CGPoint(x: 0, y: 1.2)
            let right = CGPoint(x: 14, y: 1.2)
            context.move(to: CGPoint(x: 7, y: 1.2))
            for (corner, end) in [(right, top), (top, left), (left, right)] {
                context.addArc(tangent1End: corner, tangent2End: end, radius: 1.4)
            }
            context.closePath()
            context.strokePath()
            context.move(to: CGPoint(x: 7, y: 8.5))
            context.addLine(to: CGPoint(x: 7, y: 6))
            context.strokePath()
            context.fillEllipse(in: CGRect(x: 6.1, y: 2.9, width: 1.8, height: 1.8))
            return true
        }
        image.isTemplate = true
        return image
    }()
}
