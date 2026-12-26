import AppKit
import PulseCore
import SwiftUI
import XCTest

@testable import MacPulse

final class MenuGeometryTests: XCTestCase {
    @MainActor func testWarningTintsOnlyTheAffectedMetric() throws {
        let c = Coordinator(defaults: UserDefaults(suiteName: UUID().uuidString)!, demo: true)
        c.example()
        c.prefs.menu.shown = [.ram, .cpu]
        let draw = MenuDrawing(style: .bars, scale: 2)
        func groups(_ pressure: Pressure) -> [MenuGroup] {
            c.mac[.pressure].record(Double(pressure.rawValue), at: c.displayTime)
            return MenuLayout.groups(c.mac, [], c.prefs, c.policy, at: c.displayTime, contrast: true)
        }
        let normal = draw.image(groups(.normal))
        XCTAssertTrue(normal.isTemplate)
        let warning = groups(.warning)
        let image = draw.image(warning)
        XCTAssertFalse(image.isTemplate)
        XCTAssertEqual(image.size, normal.size)
        let boundary = Int(draw.group(warning[0]).width * 2)
        for dark in [false, true] {
            let rep = try bitmap(image, scale: 2, dark: dark)
            var icon = 0
            var number = 0
            var neutral = 0
            for x in 0..<rep.pixelsWide {
                for y in 0..<rep.pixelsHigh {
                    let p = try XCTUnwrap(rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
                    guard p.alphaComponent > 0.75 else { continue }
                    if x < boundary {
                        if p.redComponent > p.greenComponent && p.greenComponent > p.blueComponent {
                            if x < 26 { icon += 1 } else { number += 1 }
                        }
                    } else if abs(p.redComponent - p.blueComponent) < 0.03
                        && (dark ? p.redComponent > 0.8 : p.redComponent < 0.2)
                    {
                        neutral += 1
                    }
                }
            }
            XCTAssertGreaterThan(icon, 60)
            XCTAssertGreaterThan(number, 100)
            XCTAssertGreaterThan(neutral, 100)
        }
        XCTAssertTrue(draw.image(groups(.normal)).isTemplate)
    }

    @MainActor func testHiddenAlertsDoNotTintTheRowOrSurviveASwapTransition() throws {
        let c = Coordinator(defaults: UserDefaults(suiteName: UUID().uuidString)!, demo: true)
        c.example()
        let now = c.displayTime
        let draw = MenuDrawing(style: .bars, scale: 2)
        func groups() -> [MenuGroup] {
            MenuLayout.groups(c.mac, c.visible, c.prefs, c.policy, at: now, contrast: false)
        }
        c.prefs.quota.enabled = true
        c.prefs.quota.threshold = 60
        XCTAssertEqual(groups().last?.alert, .warning)
        c.prefs.menu.hideWeek.insert(.codex)
        XCTAssertTrue(draw.image(groups()).isTemplate)
        c.prefs.menu.hideWeek.remove(.codex)
        c.accept(.codex, ["codex": [try XCTUnwrap(QuotaWindow(minutes: 10080, used: 100))]], at: now)
        let full = groups()
        let short = full.filter { $0.key != .swap }
        XCTAssertEqual(full.last?.alert, .critical)
        let limit = draw.image(short).size.width
        XCTAssertFalse(draw.image(short, limit: limit).isTemplate)
        XCTAssertTrue(draw.image(full, limit: limit).isTemplate)
        let show = try XCTUnwrap(draw.swapFrames(from: short, to: full, limit: limit))
        XCTAssertFalse(show(0.5).isTemplate)
        XCTAssertTrue(show(1).isTemplate)
    }

    @MainActor func testMetricDropUsesBothHalvesOfVariableHeightRows() throws {
        let suite = "MacPulse.test." + UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }
        let c = Coordinator(defaults: store, demo: true)
        c.authorized = [.codex]
        c.prefs.menu.order = [.ram, .claude, .codex, .cpu, .swap]
        let menu = MenuSettings(c: c)

        menu.drop(.ram, on: .codex, edge: MetricDropEdge(y: 31, height: 64))
        XCTAssertEqual(c.prefs.menu.order, [.ram, .claude, .codex, .cpu, .swap])
        menu.drop(.ram, on: .codex, edge: MetricDropEdge(y: 32, height: 64))
        XCTAssertEqual(c.prefs.menu.order, [.codex, .claude, .ram, .cpu, .swap])
        menu.drop(.codex, on: .swap, edge: MetricDropEdge(y: 30, height: 36))
        XCTAssertEqual(c.prefs.menu.order, [.ram, .claude, .cpu, .swap, .codex])
        menu.drop(.codex, on: .ram, edge: MetricDropEdge(y: 1, height: 36))
        XCTAssertEqual(c.prefs.menu.order, [.codex, .claude, .ram, .cpu, .swap])
    }

    @MainActor func testMetricDropIgnoresInvalidSourcesAndMissingTargets() throws {
        let suite = "MacPulse.test." + UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }
        let c = Coordinator(defaults: store, demo: true)
        c.authorized = [.codex, .claude]
        let menu = MenuSettings(c: c)
        let original = c.prefs.menu
        XCTAssertTrue(menu.order.contains(.claude))
        c.discovered(.codex, .signedOut, URL(fileURLWithPath: "/test/codex"))
        menu.drop(.codex, on: .ram, edge: .before)
        XCTAssertEqual(c.prefs.menu, original)
        c.discovered(.claude, .missing, nil)
        menu.drop(.ram, on: .claude, edge: .after)
        XCTAssertEqual(c.prefs.menu, original)
        menu.drop(.swap, on: .swap, edge: .after)
        XCTAssertEqual(c.prefs.menu, original)
    }

    @MainActor func testMetricDropSuppressesNoOpAndInvalidTargets() throws {
        let suite = "MacPulse.test." + UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }
        let c = Coordinator(defaults: store, demo: true)
        c.authorized = [.codex]
        c.discovered(.claude, .signedOut, URL(fileURLWithPath: "/test/claude"))
        c.discovered(.agy, .missing, nil)
        c.prefs.menu.order = [.ram, .claude, .codex, .agy, .cpu, .swap]
        let menu = MenuSettings(c: c)

        func check(
            _ source: MenuMetric?, on row: MenuMetric, edge: MetricDropEdge?,
            indicator: MetricDropEdge?, operation: DropOperation,
            line: UInt = #line
        ) {
            let result = MetricDropEdge.resolve(edge) { candidate in
                guard let source else { return false }
                return menu.canDrop(source, on: row, edge: candidate)
            }
            XCTAssertEqual(result.indicator, indicator, line: line)
            XCTAssertEqual(result.operation, operation, line: line)
        }

        // Dragging .codex (between .claude and .cpu): self and adjacent slot halves are no-ops.
        check(.codex, on: .codex, edge: .before, indicator: nil, operation: .cancel)
        check(.codex, on: .codex, edge: .after, indicator: nil, operation: .cancel)
        check(.codex, on: .claude, edge: .after, indicator: nil, operation: .cancel)
        check(.codex, on: .cpu, edge: .before, indicator: nil, operation: .cancel)

        // Far halves of neighbors and non-adjacent rows move .codex to a new slot.
        check(.codex, on: .claude, edge: .before, indicator: .before, operation: .move)
        check(.codex, on: .cpu, edge: .after, indicator: .after, operation: .move)
        check(.codex, on: .ram, edge: .before, indicator: .before, operation: .move)
        check(.codex, on: .swap, edge: .after, indicator: .after, operation: .move)

        // First and last visible boundaries.
        check(.ram, on: .ram, edge: .before, indicator: nil, operation: .cancel)
        check(.ram, on: .claude, edge: .before, indicator: nil, operation: .cancel)
        check(.ram, on: .claude, edge: .after, indicator: .after, operation: .move)
        check(.swap, on: .swap, edge: .after, indicator: nil, operation: .cancel)
        check(.swap, on: .cpu, edge: .after, indicator: nil, operation: .cancel)
        check(.swap, on: .cpu, edge: .before, indicator: .before, operation: .move)

        // External/multi-item sessions are forbidden; missing, signed-out, or nil sources cancel.
        check(.codex, on: .ram, edge: nil, indicator: nil, operation: .forbidden)
        check(nil, on: .ram, edge: .before, indicator: nil, operation: .cancel)
        check(.claude, on: .ram, edge: .before, indicator: nil, operation: .cancel)
        check(.agy, on: .ram, edge: .before, indicator: nil, operation: .cancel)
        check(.ram, on: .agy, edge: .before, indicator: nil, operation: .cancel)
    }

    func testReorderUsesInsertionPointAndKeepsHiddenSlots() {
        var m = MenuOptions()
        m.order = [.ram, .claude, .cpu, .codex, .agy]
        func move(_ keys: [MenuMetric], before target: MenuMetric?) {
            let visible = m.order.filter { $0 != .claude }
            m.move(keys, before: target, visible: visible)
        }
        move([.ram], before: .codex)
        XCTAssertEqual(m.order, [.cpu, .claude, .ram, .codex, .agy])
        move([.agy], before: .cpu)
        XCTAssertEqual(m.order, [.agy, .claude, .cpu, .ram, .codex])
        move([.agy], before: nil)
        XCTAssertEqual(m.order, [.cpu, .claude, .ram, .codex, .agy])
        move([.cpu, .ram], before: nil)
        XCTAssertEqual(m.order, [.codex, .claude, .agy, .cpu, .ram])
        let expected = m.order
        move([.claude], before: .cpu)
        move([.agy], before: .temperature)
        move([.codex], before: .codex)
        XCTAssertEqual(m.order, expected)
    }
    @MainActor func testSwapAnimationEndsAndReleasesFrames() throws {
        let finished = expectation(description: "Final swap frame")
        var frames: [CGFloat] = []
        let animation = SwapAnimation.play { t in
            XCTAssertTrue(Thread.isMainThread)
            frames.append(t)
            if t == 1 { finished.fulfill() }
        }
        // AppKit suspends display-driven frames when the display is asleep.
        if CGDisplayIsAsleep(CGMainDisplayID()) != 0 {
            XCTAssertTrue(animation.isAnimating)
            animation.currentProgress = 0.5
            animation.currentProgress = 1
            animation.stop()
        }
        wait(for: [finished], timeout: 2)
        XCTAssertFalse(animation.isAnimating)
        XCTAssertNil(animation.onFrame)
        XCTAssertTrue(frames.contains { $0 > 0 && $0 < 1 })
        XCTAssertEqual(frames, frames.sorted())
    }

    @MainActor func testSwapTransitionResizesAndFadesOnlyChangingGroups() throws {
        let c = Coordinator(defaults: UserDefaults(suiteName: UUID().uuidString)!, demo: true)
        c.example()
        let full = MenuLayout.groups(c.mac, c.visible, c.prefs, c.policy, at: c.displayTime, contrast: false)
        let small = full.filter { $0.key != .swap }
        for scale in [1, 2] {
            let draw = MenuDrawing(style: .bars, scale: CGFloat(scale))
            XCTAssertNil(draw.swapFrames(from: full, to: full, limit: 420))
            XCTAssertNil(draw.swapFrames(from: small, to: full, limit: 20))
            for limit: CGFloat in [240, 420] {
                let show = try XCTUnwrap(draw.swapFrames(from: small, to: full, limit: limit))
                let hide = try XCTUnwrap(draw.swapFrames(from: full, to: small, limit: limit))
                let a = draw.image(small, limit: limit).size.width
                let b = draw.image(full, limit: limit).size.width
                for t: CGFloat in [0, 0.25, 0.5, 0.75, 1] {
                    let frame = show(t)
                    XCTAssertTrue(frame.isTemplate)
                    XCTAssertEqual(frame.size, hide(1 - t).size)
                    XCTAssertEqual(frame.size.width, a + (b - a) * t, accuracy: 1)
                    XCTAssertLessThanOrEqual(frame.size.width, limit)
                }
                let mid = try bitmap(show(0.5), scale: scale, dark: false)
                let swapX = Int(draw.group(full[0]).width + 10)
                func peak(_ x: Int) -> CGFloat {
                    var peak: CGFloat = 0
                    for i in (x * scale)..<((x + 15) * scale) {
                        for y in 0..<mid.pixelsHigh {
                            peak = max(peak, mid.colorAt(x: i, y: y)?.alphaComponent ?? 0)
                        }
                    }
                    return peak
                }
                XCTAssertEqual(peak(0), 0.65, accuracy: 0.03)
                XCTAssertEqual(peak(swapX), 0.325, accuracy: 0.06)
            }
        }
    }

    @MainActor func testSwapUsesExactBytesAndStaysInPanel() throws {
        let c = Coordinator(defaults: UserDefaults(suiteName: UUID().uuidString)!, demo: true)
        c.example()
        let now = c.displayTime
        let panel = Panel(c: c, updates: Updates(store: c.defaults), settings: { _ in })
        let limit = 524_288_000.0
        func keys() -> [MenuMetric] {
            MenuLayout.groups(c.mac, c.visible, c.prefs, c.policy, at: now, contrast: false).map(\.key)
        }
        for bytes in [0, limit - 1, limit, limit + 1, limit - 1, 0] {
            c.mac[.swap].record(bytes, at: now)
            XCTAssertEqual(keys(), bytes < limit ? [.ram, .cpu, .codex] : [.ram, .swap, .cpu, .codex])
            XCTAssertEqual(panel.value(.swap), bytes)
        }
        c.prefs.menu.order = [.cpu, .swap, .ram]
        c.mac[.swap].record(limit, at: now)
        XCTAssertEqual(keys(), [.cpu, .swap, .ram])
        c.prefs.menu.shown.remove(.swap)
        XCTAssertEqual(keys(), [.cpu, .ram])
        XCTAssertEqual(panel.value(.swap), limit)
    }

    @MainActor func testSwapDoesNotFlashOnStartupOrReappearOnFailure() {
        var mac = SystemSnapshot(total: 24 << 30)
        let now = Date(timeIntervalSince1970: 12345)
        func swap() -> MenuGroup? {
            MenuLayout.groups(mac, [], Preferences(), RefreshPolicy(), at: now, contrast: false)
                .first { $0.key == .swap }
        }
        XCTAssertNil(swap())
        mac[.swap].record(0, at: now - 20)
        XCTAssertNil(swap())
        mac[.swap].fail(.missing, at: now)
        XCTAssertNil(swap())
        mac[.swap].record(600 * 1_048_576, at: now - 20)
        XCTAssertEqual(swap()?.value, "— gb")
        mac[.swap].fail(.missing, at: now)
        XCTAssertEqual(swap()?.value, "— gb")
    }

    @MainActor func testAgentMarksAreVisibleAndRespectContrast() throws {
        for key in [MenuMetric.codex, .agy, .claude] {
            for scale in [1, 2] {
                let drawing = MenuDrawing(style: .bars, scale: Double(scale))
                // The native 1× template is antialiased throughout. Compare its entire mask.
                let mask =
                    key == .codex
                    ? try bitmap(XCTUnwrap(NSImage(named: "CodexMark")), scale: scale, dark: false) : nil
                for alpha in [0.65, 1.0] {
                    let group = MenuGroup(key: key, value: "", speech: "", alpha: alpha, icon: key.symbol)
                    for dark in [false, true] {
                        let rep = try bitmap(drawing.image([group]), scale: scale, dark: dark)
                        XCTAssertEqual(rep.pixelsWide, (key == .codex ? 18 : 14) * scale)
                        var peak: CGFloat = 0
                        var maxError: CGFloat = 0
                        var filled = 0
                        for x in 0..<rep.pixelsWide {
                            for y in 0..<rep.pixelsHigh {
                                let a = try XCTUnwrap(rep.colorAt(x: x, y: y)).alphaComponent
                                if let mask {
                                    let sourceY = y - 2 * scale
                                    let source =
                                        (0..<mask.pixelsHigh).contains(sourceY)
                                        ? try XCTUnwrap(mask.colorAt(x: x, y: sourceY)).alphaComponent : 0
                                    maxError = max(maxError, abs(a - source * alpha))
                                }
                                peak = max(peak, a)
                                if a > alpha / 2 { filled += 1 }
                            }
                        }
                        if mask != nil {
                            XCTAssertLessThanOrEqual(maxError, 1.0 / 255)
                        } else {
                            XCTAssertEqual(peak, alpha, accuracy: 0.02)
                        }
                        XCTAssertGreaterThan(filled, 33 * scale * scale)
                    }
                }
            }
        }
    }

    @MainActor func testContrastChangesOnlySymbols() throws {
        let c = Coordinator(defaults: UserDefaults(suiteName: UUID().uuidString)!, demo: true)
        c.example()
        let date = Date()
        func groups(_ high: Bool) -> [MenuGroup] {
            MenuLayout.groups(
                c.mac, c.visible, c.prefs, c.policy, at: date, contrast: high,
                format: Display(locale: Locale(identifier: "ru_RU")))
        }
        let normal = groups(false)
        let high = groups(true)
        for scale in [1, 2] {
            for mode in Style.allCases {
                let draw = MenuDrawing(style: mode, scale: Double(scale))
                let width = draw.layout(normal, limit: 600).0.width
                let full = draw.layout(high, limit: 600).0.width
                XCTAssertEqual(width, full)
                let expected: Double = mode == .bars ? 296 : mode == .rings ? 330.5 : 307
                XCTAssertEqual(width, expected, accuracy: 3)
                for dark in [false, true] {
                    let a = try bitmap(draw.image(normal), scale: scale, dark: dark)
                    let b = try bitmap(draw.image(high), scale: scale, dark: dark)
                    var altered = Set<Int>()
                    for x in 0..<a.pixelsWide {
                        for y in 0..<a.pixelsHigh where a.colorAt(x: x, y: y) != b.colorAt(x: x, y: y) {
                            altered.insert(x)
                            break
                        }
                    }
                    var start = 0.0
                    for group in normal {
                        let range = Int((start - 2) * Double(scale))..<Int((start + 20) * Double(scale))
                        XCTAssertTrue(altered.contains(where: range.contains))
                        altered = altered.filter { !range.contains($0) }
                        start += draw.group(group).width + 10
                    }
                    XCTAssertTrue(altered.isEmpty)
                }
            }
        }
    }
    @MainActor private func bitmap(_ image: NSImage, scale: Int, dark: Bool) throws -> NSBitmapImageRep {
        let bitmap = try XCTUnwrap(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(image.size.width) * scale,
                pixelsHigh: Int(image.size.height) * scale,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        bitmap.size = image.size
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let bounds = NSRect(origin: .zero, size: image.size)
        NSAppearance(named: dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
            image.draw(in: bounds)
        }
        if dark && image.isTemplate {
            NSColor.white.setFill()
            bounds.fill(using: .sourceAtop)
        }
        return bitmap
    }
    @MainActor func testHiddenQuotaNeverReturnsAsClock() {
        let c = Coordinator(defaults: UserDefaults(suiteName: UUID().uuidString)!, demo: true)
        c.example(error: true)
        c.prefs.menu.shown = [.agy]
        c.prefs.menu.hideShort.insert(.agy)
        c.prefs.menu.hideWeek.insert(.agy)
        XCTAssertTrue(
            MenuLayout.groups(c.mac, c.visible, c.prefs, c.policy, at: Date(), contrast: false).isEmpty)
        XCTAssertEqual(c.visible.count, 2)
    }
}
