import PulseCore
import SwiftUI
import XCTest

@testable import MacPulse

final class BannerTests: XCTestCase {
    @MainActor func testReleaseHitAreas() throws {
        let client = Updates(store: UserDefaults(suiteName: UUID().uuidString)!, version: "1.0.0")
        let data = Data(
            #"{"tag_name":"v1.1.0","draft":false,"prerelease":false,"html_url":"https://github.com/anykeyapps/mac-pulse/releases/tag/v1.1.0","assets":[{"name":"MacPulse.dmg","size":1,"state":"uploaded","browser_download_url":"https://github.com/anykeyapps/mac-pulse/releases/download/v1.1.0/MacPulse.dmg"}]}"#
                .utf8)
        _ = client.policy.apply(200, data: data, at: Date(), etag: nil, retry: nil)
        var actions = [URL]()
        client.open = { actions.append($0) }
        let release = try XCTUnwrap(client.newer)
        let window = makeWindow(
            UpdateBanner(
                release: release, l: Language("ru"),
                focusUpdate: true, activate: client.activate
            ).frame(width: 530))
        defer { window.close() }
        XCTAssertTrue(actions.isEmpty)
        let bounds = try XCTUnwrap(window.contentView).bounds
        let mid = bounds.midY
        for (x, y) in [
            (1.0, mid), (22, mid), (95, mid), (340, mid), (390, 1),
            (390, bounds.height - 1),
        ] {
            actions.removeAll()
            try click(x, y, in: window)
            XCTAssertEqual(actions, [try XCTUnwrap(release.dmg)], "Download at \(x), \(y)")
        }
        for (x, y) in [
            (430.0, mid), (465, mid), (510, mid), (529, mid), (470, 1),
            (470, bounds.height - 1),
        ] {
            actions.removeAll()
            try click(x, y, in: window)
            XCTAssertEqual(actions, [try XCTUnwrap(release.notes)], "Notes at \(x), \(y)")
        }
    }

    @MainActor func testAboutLinksBeforeAndAfterFindingTheInstalledRelease() throws {
        let suite = "MacPulse.test." + UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }
        let updates = Updates(store: store, version: "1.0.0")
        var opened = [URL]()
        let view = AboutView(updates: updates)
            .environment(
                \.openURL,
                OpenURLAction { url in
                    opened.append(url)
                    return .handled
                })
        let window = makeWindow(view)
        defer { window.close() }
        let bounds = try XCTUnwrap(window.contentView).bounds
        let mid = bounds.midX
        // The author and notes stay anchored to the top when support is added below them.
        let notesY = bounds.maxY - 241
        XCTAssertTrue(opened.isEmpty)
        try click(mid + 22, notesY + 24, in: window)
        try click(mid, notesY, in: window)
        try click(mid, notesY - 40, in: window)
        XCTAssertEqual(
            opened.map(\.absoluteString),
            [
                "https://anykey.sh", "https://github.com/anykeyapps/mac-pulse/releases/latest",
                "https://github.com/sponsors/anykeyapps",
            ])

        let notes = "https://github.com/anykeyapps/mac-pulse/releases/tag/v1.0.0"
        let release = Data(
            #"{"tag_name":"v1.0.0","draft":false,"prerelease":false,"html_url":"\#(notes)"}"#.utf8)
        _ = updates.policy.apply(200, data: release, at: Date(), etag: nil, retry: nil)
        XCTAssertEqual(updates.current?.absoluteString, notes)
        try XCTUnwrap(window.contentView).layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        try click(mid, notesY, in: window)
        XCTAssertEqual(opened.last?.absoluteString, notes)
    }

    @MainActor func testGeneralFooterLinksStayAtTheBottomAfterResizing() throws {
        let suite = "MacPulse.test." + UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }
        let c = Coordinator(defaults: store, demo: true)
        c.example()
        c.power = Power(builtIn: true, battery: true, charge: 68)
        let updates = Updates(store: store, version: "1.0.0")
        let notes = "https://github.com/anykeyapps/mac-pulse/releases/tag/v1.1.0"
        let release = Data(
            #"{"tag_name":"v1.1.0","draft":false,"prerelease":false,"html_url":"\#(notes)"}"#.utf8)
        _ = updates.policy.apply(200, data: release, at: Date(), etag: nil, retry: nil)
        var opened = [URL]()
        updates.open = { opened.append($0) }
        var aboutShown = false
        let view = SettingsView(c: c, updates: updates, page: .general, focusUpdate: false) {
            aboutShown = true
        }.environment(
            \.openURL,
            OpenURLAction { url in
                opened.append(url)
                return .handled
            })
        let window = makeWindow(view)
        defer { window.close() }
        for size in [NSSize(width: 730, height: 625), NSSize(width: 960, height: 850)] {
            window.setContentSize(size)
            let content = try XCTUnwrap(window.contentView)
            content.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            XCTAssertEqual(content.bounds.size, size)
            opened.removeAll()
            let footerY: CGFloat = 24
            aboutShown = false
            try click(65, 70, in: window)  // Support Mac Pulse
            XCTAssertEqual(opened.map(\.absoluteString), ["https://github.com/sponsors/anykeyapps"])
            XCTAssertFalse(aboutShown)
            opened.removeAll()
            try click(65, footerY, in: window)  // About
            XCTAssertTrue(aboutShown)
            try click(size.width - 79, footerY, in: window)  // by
            XCTAssertTrue(opened.isEmpty)
            try click(size.width - 43, footerY, in: window)  // AnyKey
            XCTAssertEqual(opened.map(\.absoluteString), ["https://macpulse.anykey.sh"], "\(size)")
            try click(size.width - 70, 90, in: window)  // What's new
            XCTAssertEqual(opened.last?.absoluteString, notes, "\(size)")
        }
    }

    @MainActor func testSettingsSidebarStaysVisibleAtMinimumWidth() throws {
        let suite = "MacPulse.test." + UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }
        let c = Coordinator(defaults: store, demo: true)
        c.example()
        c.prefs.language = "ru"
        let updates = Updates(store: store, version: "1.0.0")
        var aboutShown = false
        var opened = [URL]()
        let window = makeWindow(
            SettingsView(c: c, updates: updates, page: .menu, focusUpdate: false) { aboutShown = true }
                .environment(
                    \.openURL,
                    OpenURLAction { url in
                        opened.append(url)
                        return .handled
                    }))
        defer { window.close() }

        func findSplitView(in view: NSView) -> NSSplitView? {
            if let split = view as? NSSplitView { return split }
            for child in view.subviews {
                if let split = findSplitView(in: child) { return split }
            }
            return nil
        }
        let content = try XCTUnwrap(window.contentView)
        let split = try XCTUnwrap(findSplitView(in: content))
        let controller = try XCTUnwrap(split.delegate as? NSSplitViewController)
        let sidebar = try XCTUnwrap(controller.splitViewItems.first { $0.behavior == .sidebar })
        XCTAssertFalse(sidebar.canCollapse)

        // Simulate SwiftUI restoring the default when switching sections.
        sidebar.canCollapse = true
        XCTAssertFalse(sidebar.canCollapse)
        XCTAssertFalse(sidebar.canCollapseFromWindowResize)
        split.setPosition(0, ofDividerAt: 0)
        window.displayIfNeeded()
        XCTAssertFalse(sidebar.isCollapsed)
        XCTAssertGreaterThanOrEqual(sidebar.viewController.view.frame.width, 170)
        try click(65, 62, in: window)  // GitHub Sponsors subtitle
        XCTAssertEqual(opened.map(\.absoluteString), ["https://github.com/sponsors/anykeyapps"])
        XCTAssertFalse(aboutShown)
        try click(110, 24, in: window)  // About
        XCTAssertTrue(aboutShown)
    }

    @MainActor func testShowSettingsPreservesResizedWindowAndSwitchesPageInPlace() throws {
        let suite = "MacPulse.router." + UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }
        let c = Coordinator(defaults: store, demo: true)
        c.example()
        let updates = Updates(store: store, version: "1.0.0")
        let router = WindowRouter(model: c, updates: updates, isInteractive: true)
        router.showSettings(.general)
        let window = try XCTUnwrap(router.settingsWindow)
        defer { window.close() }
        let initialController = try XCTUnwrap(window.contentViewController)
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        let screen = try XCTUnwrap(window.screen ?? NSScreen.main)
        XCTAssertEqual(try XCTUnwrap(window.contentView).bounds.size, NSSize(width: 780, height: 670))
        XCTAssertEqual(window.frame.midX, screen.visibleFrame.midX, accuracy: 4)
        XCTAssertGreaterThan(window.frame.minY, screen.visibleFrame.minY + 20)

        let maxHeight = (window.screen?.visibleFrame.height ?? 850) - 20
        let customSize = NSSize(width: 920, height: min(810, max(700, maxHeight)))
        window.setContentSize(customSize)
        XCTAssertEqual(try XCTUnwrap(window.contentView).bounds.size, customSize)

        router.showSettings(.agents)
        XCTAssertTrue(window.contentViewController === initialController)
        XCTAssertEqual(try XCTUnwrap(window.contentView).bounds.size, customSize)

        router.showSettings(.general, focusUpdate: true)
        XCTAssertTrue(window.contentViewController === initialController)
        XCTAssertEqual(try XCTUnwrap(window.contentView).bounds.size, customSize)

        c.prefs.language = "en"
        router.showAbout()
        let about = try XCTUnwrap(router.aboutWindow)
        defer { about.close() }
        about.displayIfNeeded()
        XCTAssertEqual(about.title, "About Mac Pulse")
        c.prefs.language = "ru"
        RunLoop.main.run(until: Date() + 0.05)
        about.displayIfNeeded()
        XCTAssertEqual(about.title, "О программе")
    }

    @MainActor private func makeWindow(_ rootView: some View) -> NSWindow {
        let host = NSHostingView(rootView: rootView)
        let frame = NSRect(origin: NSPoint(x: -10000, y: -10000), size: host.fittingSize)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFront(nil)
        window.displayIfNeeded()
        host.layoutSubtreeIfNeeded()
        return window
    }

    // Headless windows can share window number 0. Deliver clicks directly to the intended window.
    @MainActor private func click(_ x: CGFloat, _ y: CGFloat, in window: NSWindow) throws {
        func event(_ type: NSEvent.EventType) throws -> NSEvent {
            try XCTUnwrap(
                NSEvent.mouseEvent(
                    with: type, location: NSPoint(x: x, y: y),
                    modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1,
                    pressure: 1))
        }
        let down = try event(.leftMouseDown)
        let up = try event(.leftMouseUp)
        NSApp.postEvent(up, atStart: true)
        window.sendEvent(down)
        if let pending = NSApp.nextEvent(
            matching: .leftMouseUp, until: .distantPast, inMode: .default, dequeue: true)
        {
            window.sendEvent(pending)
        }
        RunLoop.main.run(until: Date() + 0.02)
    }
}
