import AppKit
import PulseCore

final class SwapAnimation: NSAnimation {
    private(set) var onFrame: ((CGFloat) -> Void)?

    @MainActor static func play(_ frame: @escaping (CGFloat) -> Void) -> SwapAnimation {
        let animation = SwapAnimation(duration: 0.22, animationCurve: .easeInOut)
        animation.animationBlockingMode = .nonblocking
        animation.frameRate = 60
        animation.onFrame = frame
        animation.start()
        return animation
    }

    override var currentProgress: Float {
        didSet {
            onFrame?(CGFloat(currentValue))
            if currentProgress >= 1 { onFrame = nil }
        }
    }
}

@MainActor
struct MenuDrawing {
    struct Part {
        let width: CGFloat
        let paint: (CGFloat, CGFloat) -> Void

        // A status item has one template flag. In a mixed row tint each group's mask separately.
        func tinted(_ alert: Alert?) -> Part {
            Part(width: width) { x, y in
                guard let ctx = NSGraphicsContext.current?.cgContext else { return }
                let dark = NSAppearance.currentDrawing().bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                let color: NSColor
                switch alert {
                case .warning:
                    color =
                        dark
                        ? NSColor(srgbRed: 1, green: 0.78, blue: 0.27, alpha: 1)
                        : NSColor(srgbRed: 0.69, green: 0.33, blue: 0, alpha: 1)
                case .critical:
                    color =
                        dark
                        ? NSColor(srgbRed: 1, green: 0.43, blue: 0.4, alpha: 1)
                        : NSColor(srgbRed: 0.78, green: 0.1, blue: 0.09, alpha: 1)
                case nil: color = dark ? .white : .black
                }
                let bounds = CGRect(x: x - 3, y: y - 11, width: width + 6, height: 22)
                ctx.saveGState()
                ctx.beginTransparencyLayer(in: bounds, auxiliaryInfo: nil)
                paint(x, y)
                ctx.setBlendMode(.sourceIn)
                ctx.setFillColor(color.cgColor)
                ctx.fill(bounds)
                ctx.endTransparencyLayer()
                ctx.restoreGState()
            }
        }

        func reveal(at x: CGFloat, _ y: CGFloat, fraction: CGFloat) {
            guard fraction < 1 else { return paint(x, y) }
            guard fraction > 0, let ctx = NSGraphicsContext.current?.cgContext else { return }
            ctx.saveGState()
            ctx.clip(to: NSRect(x: x, y: 0, width: width * fraction, height: 22))
            ctx.setAlpha(fraction)
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            paint(x, y)
            ctx.endTransparencyLayer()
            ctx.restoreGState()
        }
    }

    let style: Style
    let scale: CGFloat
    private var font: NSFont { .monospacedDigitSystemFont(ofSize: 13, weight: .medium) }
    private func snap(_ x: CGFloat) -> CGFloat { (x * scale).rounded() / scale }

    private func label(_ s: String, small: Bool = false, ring: Bool = false, reserve: String = "") -> Part {
        let face =
            small
            ? NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .semibold)
            : ring ? NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium) : font
        let a: [NSAttributedString.Key: Any] = [.font: face, .foregroundColor: NSColor.black]
        let size = s.size(withAttributes: a)
        let width = snap(max(size.width, reserve.size(withAttributes: a).width))
        return Part(width: width) { x, y in
            s.draw(at: NSPoint(x: snap(x), y: snap(y - size.height / 2)), withAttributes: a)
        }
    }

    private func symbol(_ name: String, _ alpha: Double) -> Part {
        let mark = AgentMark(rawValue: name)
        let img: NSImage?
        let width: CGFloat
        if name == "exclamationmark.triangle" {
            img = WarningMark.image
            width = 13
        } else if let mark {
            img = NSImage(named: name)
            width = mark == .codex ? 18 : 14
        } else {
            let weight: NSFont.Weight = name == "arrow.left.arrow.right" ? .medium : .regular
            let config = NSImage.SymbolConfiguration(pointSize: 13, weight: weight)
            img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(
                config)
            width = name == "cpu" || name == "arrow.left.arrow.right" ? 13.5 : 13
        }
        return Part(width: width) { x, y in
            guard let img else { return }
            NSAppearance(named: .aqua)?.performAsCurrentDrawingAppearance {
                let size = mark?.canvas(for: width) ?? img.size
                let r = NSRect(
                    x: snap(x + (width - size.width) / 2), y: snap(y - size.height / 2),
                    width: size.width, height: size.height)
                img.draw(in: r, from: .zero, operation: .sourceOver, fraction: alpha)
            }
        }
    }

    private func line(_ parts: [Part], gap: CGFloat) -> Part {
        Part(width: parts.reduce(0) { $0 + $1.width } + CGFloat(max(0, parts.count - 1)) * gap) { x, y in
            var offset = x
            for part in parts {
                part.paint(snap(offset), y)
                offset += part.width + gap
            }
        }
    }

    private func quota(_ windows: [QuotaWindow]) -> Part {
        let f = Display()
        let parts = windows.map { w -> Part in
            let value = f.left(w)
            guard w.unit == "%" else { return label(value, small: style == .bars && windows.count > 1) }
            let fraction = w.remaining / 100
            switch style {
            case .bars:
                let bar = Part(width: 33) { x, y in
                    for (n, alpha) in [(1.0, 0.23), (fraction, 1.0)] where n > 0 {
                        NSColor.black.withAlphaComponent(alpha).setFill()
                        NSBezierPath(
                            roundedRect: .init(x: x, y: y - 1.75, width: 33 * n, height: 3.5), xRadius: 1.75,
                            yRadius: 1.75
                        ).fill()
                    }
                }
                return line([bar, label(value, small: true, reserve: "00%")], gap: 3.5)
            case .rings:
                let ring = Part(width: 14) { x, y in
                    for (n, alpha) in [(1.0, 0.23), (fraction, 1.0)] where n > 0 {
                        NSColor.black.withAlphaComponent(alpha).setStroke()
                        let path = NSBezierPath()
                        path.appendArc(
                            withCenter: .init(x: x + 7, y: y), radius: 5.75, startAngle: 90,
                            endAngle: 90 - 360 * n, clockwise: true)
                        path.lineWidth = 2.5
                        path.stroke()
                    }
                }
                return line([ring, label(value, ring: true, reserve: "00%")], gap: 2)
            case .numbers: return label(value, reserve: "00%")
            }
        }
        guard parts.count == 2 else { return parts.first ?? label("—") }
        switch style {
        case .bars:
            return Part(width: max(parts[0].width, parts[1].width)) { x, y in
                parts[0].paint(x, y + 5)
                parts[1].paint(x, y - 5)
            }
        case .rings: return line(parts, gap: 6)
        case .numbers: return line([parts[0], label("/"), parts[1]], gap: 4)
        }
    }

    func group(_ g: MenuGroup) -> Part {
        var list = [symbol(g.icon, g.alpha)]
        if !g.value.isEmpty { list.append(label(g.value, reserve: g.key == .cpu ? "00%" : "")) }
        if !g.quotas.isEmpty { list.append(quota(g.quotas)) }
        return line(list, gap: g.key.provider != nil ? 4 : 3)
    }

    private let spacing: CGFloat = 10
    private typealias Segment = (key: MenuMetric?, part: Part, alert: Alert?)

    private func fitted(_ groups: [MenuGroup], limit: CGFloat) -> [Segment] {
        var parts = groups.map { Segment($0.key, group($0), $0.alert) }
        let more = label("…")
        var width = parts.reduce(-spacing) { $0 + $1.part.width + spacing }
        while !parts.isEmpty {
            let truncated = parts.count < groups.count
            if width + (truncated ? more.width + spacing : 0) <= limit {
                if truncated { parts.append((nil, more, nil)) }
                return parts
            }
            width -= parts.removeLast().part.width + spacing
        }
        return [(nil, symbol("waveform.path.ecg", 1), nil)]
    }

    func layout(_ groups: [MenuGroup], limit: CGFloat) -> (Part, Int, template: Bool) {
        let row = fitted(groups, limit: limit)
        let template = row.allSatisfy { $0.alert == nil }
        let parts = row.map { template ? $0.part : $0.part.tinted($0.alert) }
        return (line(parts, gap: spacing), row.count { $0.key != nil }, template)
    }

    func swapFrames(from old: [MenuGroup], to new: [MenuGroup], limit: CGFloat) -> ((CGFloat) -> NSImage)? {
        let showing = new.contains { $0.key == .swap }
        guard showing != old.contains(where: { $0.key == .swap }) else { return nil }
        let full = showing ? new : old
        let short = showing ? old : new
        guard full.map(\.key).filter({ $0 != .swap }) == short.map(\.key) else { return nil }
        let a = fitted(old, limit: limit)
        let b = fitted(new, limit: limit)
        guard (showing ? b : a).contains(where: { $0.key == .swap }) else { return nil }
        let template = (a + b).allSatisfy { $0.alert == nil }

        // A narrow menu may trade a trailing metric for an ellipsis as swap enters.
        let keys = full.map { Optional($0.key) } + [nil]
        let slots = keys.compactMap { key -> (part: Part, start: CGFloat, end: CGFloat)? in
            let first = a.first { $0.key == key }
            let last = b.first { $0.key == key }
            guard let segment = last ?? first else { return nil }
            let part = template ? segment.part : segment.part.tinted(segment.alert)
            return (part, first.map { $0.part.width + spacing } ?? 0, last.map { $0.part.width + spacing } ?? 0)
        }
        let start = slots.reduce(-spacing) { $0 + $1.start }
        let end = slots.reduce(-spacing) { $0 + $1.end }
        return { t in
            if t >= 1 { return image(new, limit: limit) }
            return image(
                Part(width: start + (end - start) * t) { x, y in
                    var offset = x
                    for slot in slots {
                        let fraction = slot.start == 0 ? t : slot.end == 0 ? 1 - t : 1
                        slot.part.reveal(at: snap(offset), y, fraction: fraction)
                        offset += slot.start + (slot.end - slot.start) * t
                    }
                }, template: template)
        }
    }

    func image(_ groups: [MenuGroup], limit: CGFloat = 420, example: [QuotaWindow]? = nil) -> NSImage {
        if let example { return image(quota(example), template: true) }
        let row = layout(groups, limit: limit)
        return image(row.0, template: row.template)
    }

    private func image(_ part: Part, template: Bool) -> NSImage {
        let img = NSImage(size: NSSize(width: ceil(part.width), height: 22), flipped: false) { rect in
            MainActor.assumeIsolated {
                part.paint(0, rect.midY)
            }
            return true
        }
        img.isTemplate = template
        if !template { img.cacheMode = .never }
        return img
    }
}
