import PulseCore
import SwiftUI
import XCTest

@testable import MacPulse

final class RenderTests: XCTestCase {
    @MainActor func testLocalDragRowsFitWithExpandedAgentsOnBothAppearances() throws {
        let suite = "MacPulse.test." + UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }
        let c = Coordinator(defaults: store, demo: true)
        c.example()
        c.discovered(.claude, .signedOut, URL(fileURLWithPath: "/test/claude"))
        let available = CGSize(width: 430, height: 800)
        for (language, appearance) in [("ru", NSAppearance.Name.aqua), ("en", .darkAqua)] {
            c.prefs.language = language
            func size(expanded: Set<Provider>) -> CGSize {
                let rows = MenuSettings(c: c, expanded: expanded).localDragRows
                let host = NSHostingController(rootView: rows)
                host.view.appearance = NSAppearance(named: appearance)
                return host.sizeThatFits(in: available)
            }
            let collapsed = size(expanded: [])
            let expanded = size(expanded: [.codex, .agy])
            XCTAssertEqual(expanded.width, available.width, accuracy: 0.01)
            XCTAssertGreaterThan(expanded.height, collapsed.height)
            XCTAssertEqual(size(expanded: [.claude]), collapsed)
        }
    }

    @MainActor func testWideMenuPreviewFitsBesideTheScrollbar() throws {
        let suite = "MacPulse.test." + UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }
        let c = Coordinator(defaults: store, demo: true)
        c.example()
        c.prefs.menu.width = 800
        c.prefs.menu.shown.formUnion([.pressure, .temperature, .agy])
        let host = NSHostingController(rootView: MenuSettings(c: c))
        // Minimum window with the widest sidebar, two margins and a permanent scrollbar.
        let available = CGSize(width: 730 - 210 - 44 - 17, height: 800)
        XCTAssertEqual(host.sizeThatFits(in: available).width, available.width, accuracy: 0.01)
    }

    @MainActor func testMemoryWidgetOmitsTrailingDividersWhenSwapOrCPUHidden() throws {
        let c = Coordinator(defaults: UserDefaults(suiteName: UUID().uuidString)!, demo: true)
        c.example()
        let snap = WidgetSnapshot(mac: c.mac, agents: [], at: c.displayTime, interval: 300, stopped: false)
        let fullSmall = NSHostingView(
            rootView: WidgetFace(
                data: snap, now: c.displayTime, mode: .memory, medium: false,
                fields: [.ram, .swap, .pressure], l: c.l
            ).frame(width: 132))
        let ramOnlySmall = NSHostingView(
            rootView: WidgetFace(
                data: snap, now: c.displayTime, mode: .memory, medium: false,
                fields: [.ram, .pressure], l: c.l
            ).frame(width: 132))
        XCTAssertLessThan(ramOnlySmall.fittingSize.height, fullSmall.fittingSize.height - 12)

        let fullMedium = NSHostingView(
            rootView: WidgetFace(
                data: snap, now: c.displayTime, mode: .memory, medium: true,
                fields: [.ram, .swap, .cpu, .temperature, .pressure], l: c.l
            ).frame(width: 306))
        let ramOnlyMedium = NSHostingView(
            rootView: WidgetFace(
                data: snap, now: c.displayTime, mode: .memory, medium: true,
                fields: [.ram, .pressure], l: c.l
            ).frame(width: 306))
        XCTAssertLessThan(ramOnlyMedium.fittingSize.height, fullMedium.fittingSize.height - 12)
    }

    @MainActor func testAgentIconsUseMonochromeInBothThemes() throws {
        for scheme in [ColorScheme.light, .dark] {
            for provider in Provider.allCases {
                let view = provider.icon(size: 18).environment(\.colorScheme, scheme)
                let renderer = ImageRenderer(content: view)
                renderer.scale = 2
                let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
                var ink = [CGFloat]()
                for y in 0..<bitmap.pixelsHigh {
                    for x in 0..<bitmap.pixelsWide {
                        let pixel = try XCTUnwrap(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
                        if pixel.alphaComponent > 0.8 {
                            ink += [pixel.redComponent, pixel.greenComponent, pixel.blueComponent]
                        }
                    }
                }
                let lo = try XCTUnwrap(ink.min())
                let hi = try XCTUnwrap(ink.max())
                XCTAssertLessThan(hi - lo, 0.04, provider.rawValue)
                XCTAssertTrue(scheme == .dark ? lo > 0.8 : hi < 0.2, provider.rawValue)
            }
        }
    }

    @MainActor func testSyntheticViews() throws {
        let c = Coordinator(defaults: UserDefaults(suiteName: UUID().uuidString)!, demo: true)
        let updates = Updates(store: c.defaults, version: "1.0.0")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(
            "MacPulse-renders-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        c.example()
        func save(_ rep: NSBitmapImageRep, _ name: String) throws {
            let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            try data.write(to: dir.appendingPathComponent(name + ".png"))
        }
        func menuShots(_ name: String) throws {
            let layouts = Style.allCases.map { style in
                var prefs = c.prefs
                prefs.menu.style = style
                return MenuLayout.groups(
                    c.mac, c.visible, prefs, c.policy, at: c.displayTime, contrast: false,
                    format: Display(locale: Locale(identifier: "ru_RU")))
            }
            for s in [1, 2] {
                let rep = NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: 380 * s, pixelsHigh: 216 * s, bitsPerSample: 8,
                    samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                    bytesPerRow: 0,
                    bitsPerPixel: 0)!
                rep.size = NSSize(width: 380, height: 216)
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
                for i in 0..<6 {
                    let mode = Style.allCases[i % 3]
                    let img = MenuDrawing(style: mode, scale: Double(s)).image(layouts[i % 3])
                    let y = CGFloat(5 - i) * 36
                    NSColor(white: i < 3 ? 0.94 : 0.14, alpha: 1).setFill()
                    NSRect(x: 0, y: y, width: 380, height: 36).fill()
                    if i >= 3 { NSGraphicsContext.current?.cgContext.setBlendMode(.difference) }
                    let rect = NSRect(x: 12, y: y + 7, width: img.size.width, height: 22)
                    if i < 3 {
                        img.draw(in: rect)
                    } else {
                        let light = img.copy() as! NSImage
                        light.lockFocus()
                        NSColor.white.setFill()
                        NSRect(origin: .zero, size: img.size).fill(using: .sourceAtop)
                        light.unlockFocus()
                        light.draw(in: rect)
                    }
                    NSGraphicsContext.current?.cgContext.setBlendMode(.normal)
                }
                NSGraphicsContext.restoreGraphicsState()
                try save(rep, name + "-" + String(s))
            }
        }
        try menuShots("menu")
        func shot<V: View>(_ v: V, _ name: String, _ dark: Bool = false) throws {
            let host = NSHostingView(
                rootView: v.toggleStyle(.switch).padding().background(Color(nsColor: .windowBackgroundColor)))
            host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            host.setFrameSize(host.fittingSize)
            host.layoutSubtreeIfNeeded()
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            try save(rep, name)
        }
        c.example()
        let panel = NSHostingView(rootView: Panel(c: c, updates: updates, settings: { _ in }))
        XCTAssertEqual(panel.fittingSize.width, 352, accuracy: 1)
        let bothGroups = panel.fittingSize.height
        XCTAssertLessThanOrEqual(bothGroups, 480)
        try shot(Panel(c: c, updates: updates, settings: { _ in }), "panel")
        let selected = try XCTUnwrap(c.readings[.agy])
        c.accept(.agy, [selected.group: selected.windows(at: c.displayTime)], at: c.displayTime)
        let single = NSHostingView(rootView: Panel(c: c, updates: updates, settings: { _ in }))
        XCTAssertGreaterThan(bothGroups, single.fittingSize.height + 45)
        c.example()
        c.accept(
            .codex, ["codex": [QuotaWindow(minutes: 10080, used: 28, reset: c.displayTime + 86400)!]],
            at: c.displayTime)
        try shot(Panel(c: c, updates: updates, settings: { _ in }), "single-window")
        let claude = URL(fileURLWithPath: "/test/claude")
        let original = c.prefs.menu
        c.prefs.menu.shown = [.codex, .agy, .claude]
        c.discovered(.claude, .signedOut, claude)
        try shot(MenuSettings(c: c, expanded: [.claude]).frame(width: 530), "menu-signed-out")
        c.discovered(.claude, .authorized, claude)
        c.accept(
            .claude, ["": [QuotaWindow(minutes: 300, used: 28)!, QuotaWindow(minutes: 10080, used: 59)!]],
            at: c.displayTime)
        let allAgents = MenuLayout.groups(
            c.mac, c.visible, c.prefs, c.policy, at: c.displayTime, contrast: false)
        XCTAssertEqual(allAgents.map(\.key), [.codex, .agy, .claude])
        try menuShots("agents")
        try shot(Panel(c: c, updates: updates, settings: { _ in }), "all-agents", true)
        c.discovered(.claude, .missing, nil)
        c.prefs.menu = original
        c.example()
        try shot(MenuSettings(c: c).frame(width: 530), "preferences")
        c.prefs.menu.shown.insert(.pressure)
        try shot(MenuSettings(c: c, expanded: [.codex, .agy]).frame(width: 530), "menu-expanded")
        c.prefs.menu.shown.remove(.pressure)
        func general(focusUpdate: Bool) -> some View {
            VStack(spacing: 14) {
                General(c: c)
                GeneralFooter(updates: updates, l: c.l, focusUpdate: focusUpdate)
            }.frame(width: 530)
        }
        try shot(general(focusUpdate: false), "general")
        try shot(AboutView(updates: updates), "about")
        try shot(AboutView(updates: updates), "about-dark", true)
        c.discovered(.claude, .signedOut, URL(fileURLWithPath: "/test/claude"))
        try shot(AgentSettings(c: c).frame(width: 530), "agents")
        c.discovered(.claude, .missing, nil)
        try shot(AlertSettingsView(c: c).frame(width: 530), "notifications")
        try shot(
            VStack(spacing: 18) {
                NotificationPermissionRow(access: NotificationAccess(preview: .denied), l: c.l, demo: false)
                NotificationPermissionRow(
                    access: NotificationAccess(preview: .notDetermined), l: c.l, demo: false)
                NotificationPermissionRow(access: NotificationAccess(preview: .authorized), l: c.l, demo: false)
            }.frame(width: 480), "notification-states")
        let shotData = WidgetSnapshot(mac: c.mac, agents: c.visible, at: Date(), interval: 300, stopped: false)
        for dark in [false, true] {
            for mode in WidgetMode.allCases {
                for wide in [false, true] {
                    try shot(
                        WidgetFace(data: shotData, now: Date(), mode: mode, medium: wide, l: c.l).frame(
                            width: wide ? 306 : 132, height: 132),
                        mode.rawValue + (wide ? "-medium" : "-small") + (dark ? "-dark" : ""), dark)
                }
            }
        }
        c.example(error: true)
        try shot(Panel(c: c, updates: updates, settings: { _ in }, expanded: .agy), "error", true)
        c.example()
        c.power = Power(builtIn: true, battery: true, charge: 68)
        c.prefs.saving = true
        let release = Data(
            #"{"tag_name":"v1.1.0","draft":false,"prerelease":false,"html_url":"https://github.com/anykeyapps/mac-pulse/releases/tag/v1.1.0","assets":[{"name":"MacPulse.dmg","size":1,"state":"uploaded","browser_download_url":"https://github.com/anykeyapps/mac-pulse/releases/download/v1.1.0/MacPulse.dmg"}]}"#
                .utf8)
        _ = updates.policy.apply(200, data: release, at: Date(), etag: nil, retry: nil)
        XCTAssertTrue(c.policy.saving)
        XCTAssertNotNil(updates.newer?.dmg)
        updates.open = { _ in XCTFail("Displaying a release must not open the browser") }
        try shot(Panel(c: c, updates: updates, settings: { _ in }), "battery-panel")
        try shot(general(focusUpdate: true), "battery-general")
        c.prefs.language = "en"
        try shot(general(focusUpdate: true), "battery-en", true)
        c.mac[.pressure].record(4, at: c.displayTime)
        try shot(Panel(c: c, updates: updates, settings: { _ in }), "critical-en", true)
    }
}
