import AppKit

// The canvas and arrow baseline match the Finder window and icon centers in Finder.py.
let width = 640
// Finder includes the title bar and optional path bar in the saved window bounds.
// Keep the credit inside the top 400 points and extend the waves below it.
let height = 464
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(
        srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 255) / 255,
        blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

func draw(_ c: CGContext, scale: Int) {
    c.scaleBy(x: CGFloat(scale), y: -CGFloat(scale))
    c.translateBy(x: 0, y: -CGFloat(height))
    func gradient(_ colors: [NSColor], _ from: CGPoint, _ to: CGPoint) {
        let gradient = CGGradient(colorsSpace: space, colors: colors.map(\.cgColor) as CFArray, locations: nil)!
        c.drawLinearGradient(
            gradient, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }
    func glow(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ hex: Int, _ alpha: CGFloat) {
        let g = CGGradient(
            colorsSpace: space, colors: [color(hex, alpha).cgColor, color(hex, 0).cgColor] as CFArray,
            locations: nil)!
        let pt = CGPoint(x: x, y: y)
        c.drawRadialGradient(g, startCenter: pt, startRadius: 0, endCenter: pt, endRadius: radius, options: [])
    }
    gradient([color(0xffffff), color(0xf4f8ff), color(0xcedfff)], .zero, CGPoint(x: 0, y: 400))
    glow(45, 196, 275, 0xdddfff, 0.34)
    glow(592, 162, 262, 0xb9f0ff, 0.32)
    glow(318, 84, 265, 0xffffff, 0.9)

    func text(_ title: String, _ y: CGFloat, _ size: CGFloat, _ weight: NSFont.Weight, _ hex: Int) {
        let font = NSFont.systemFont(ofSize: size, weight: weight)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color(hex)]
        let textWidth = title.size(withAttributes: attrs).width
        title.draw(at: CGPoint(x: (CGFloat(width) - textWidth) / 2, y: y), withAttributes: attrs)
    }
    text("Mac Pulse", 34, 34, .bold, 0x101f41)
    text("Drag Mac Pulse to Applications to install.", 84, 16, .regular, 0x435476)

    let arrow = CGMutablePath()
    arrow.move(to: CGPoint(x: 240, y: 195))
    arrow.addLine(to: CGPoint(x: 275, y: 195))
    func bend(_ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat, _ x: CGFloat, _ y: CGFloat) {
        arrow.addCurve(
            to: CGPoint(x: x, y: y), control1: CGPoint(x: x1, y: y1), control2: CGPoint(x: x2, y: y2))
    }
    bend(283, 195, 282, 181, 288, 181)
    bend(294, 181, 294, 210, 300, 210)
    bend(307, 210, 308, 166, 315, 166)
    bend(322, 166, 323, 219, 330, 219)
    bend(336, 219, 336, 185, 342, 185)
    bend(347, 185, 347, 195, 355, 195)
    arrow.addLine(to: CGPoint(x: 400, y: 195))
    arrow.move(to: CGPoint(x: 387, y: 182))
    arrow.addLine(to: CGPoint(x: 400, y: 195))
    arrow.addLine(to: CGPoint(x: 387, y: 208))
    let body = arrow.copy(strokingWithWidth: 4.5, lineCap: .round, lineJoin: .round, miterLimit: 1)
    c.saveGState()
    c.setShadow(
        offset: CGSize(width: 0, height: -2 * scale), blur: CGFloat(4 * scale),
        color: color(0x2281ff, 0.38).cgColor)
    c.addPath(body)
    c.setFillColor(color(0x268eff).cgColor)
    c.fillPath()
    c.restoreGState()
    c.saveGState()
    c.addPath(body)
    c.clip()
    gradient(
        [color(0x00b7ff), color(0x147aff), color(0x1246eb)], CGPoint(x: 249, y: 166), CGPoint(x: 292, y: 232))
    c.restoreGState()

    // Each wave gives the seven y coordinates of two joined cubic Bézier curves.
    typealias Wave = [CGFloat]
    func path(_ v: Wave) -> CGMutablePath {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: -1, y: v[0]))
        p.addCurve(
            to: CGPoint(x: 320, y: v[3]), control1: CGPoint(x: 120, y: v[1]), control2: CGPoint(x: 218, y: v[2])
        )
        p.addCurve(
            to: CGPoint(x: 641, y: v[6]), control1: CGPoint(x: 422, y: v[4]), control2: CGPoint(x: 525, y: v[5])
        )
        return p
    }
    func ribbon(
        _ edge: Wave, _ shades: [Int], _ opacity: CGFloat,
        toward limit: Wave, lines: Int, tint: Int, strength: CGFloat
    ) {
        let p = path(edge)
        p.addLine(to: CGPoint(x: 641, y: height))
        p.addLine(to: CGPoint(x: -1, y: height))
        p.closeSubpath()
        c.saveGState()
        c.addPath(p)
        c.clip()
        gradient(shades.map { color($0, opacity) }, CGPoint(x: 0, y: 300), CGPoint(x: 610, y: 445))
        c.restoreGState()
        for i in 0...lines {
            let t = CGFloat(i) / CGFloat(lines)
            c.addPath(path(zip(edge, limit).map { $0 * (1 - t) + $1 * t }))
            c.setStrokeColor(color(tint, strength * (1 - 0.8 * t)).cgColor)
            c.setLineWidth(0.65)
            c.strokePath()
        }
    }
    ribbon(
        [281, 312, 402, 377, 352, 255, 321], [0x93dfff, 0xacc5ff, 0x95b6ff, 0x72d9ff], 0.65,
        toward: [308, 318, 455, 347, 239, 371, 300], lines: 14, tint: 0xe9f9ff, strength: 0.94)
    ribbon(
        [325, 413, 315, 339, 363, 413, 283], [0x8083ff, 0xc0adff, 0x34baff, 0x0994ff], 0.58,
        toward: [408, 274, 425, 390, 355, 295, 390], lines: 20, tint: 0xedfaff, strength: 0.82)
    ribbon(
        [366, 294, 359, 368, 377, 330, 334], [0x207aff, 0x7584ff, 0x4abaff, 0x00c5ff], 0.74,
        toward: [306, 370, 353, 404, 455, 379, 322], lines: 19, tint: 0xe7fbff, strength: 0.8)
    ribbon(
        [318, 337, 418, 393, 368, 320, 389], [0x00bfff, 0x1580ff, 0x1556ff, 0x2287ff], 0.9,
        toward: [363, 314, 437, 396, 355, 365, 333], lines: 15, tint: 0xa2e9ff, strength: 0.85)
    ribbon(
        [418, 374, 332, 347, 362, 331, 360], [0x2291ff, 0x175fff, 0x493bf6, 0x2545ed], 0.96,
        toward: [410, 330, 345, 353, 361, 413, 420], lines: 12, tint: 0x84b2ff, strength: 0.82)
    text("Made by AnyKey", 366, 14, .semibold, 0xffffff)
}

for scale in 1...2 {
    let c = CGContext(
        data: nil, width: width * scale, height: height * scale, bitsPerComponent: 8, bytesPerRow: 0,
        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
    draw(c, scale: scale)
    NSGraphicsContext.restoreGraphicsState()
    let rep = NSBitmapImageRep(cgImage: c.makeImage()!)
    rep.size = NSSize(width: width, height: height)
    let name = scale == 1 ? "background.png" : "background@2x.png"
    try rep.representation(using: .png, properties: [:])!.write(
        to: URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent(name))
}
