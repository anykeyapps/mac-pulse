import AppKit
import PulseCore
import PulseSources
import UserNotifications
import XCTest

@testable import MacPulse

final class PresentationTests: XCTestCase {
    let ru = Language("ru")
    @MainActor func testGeminiWeeklyQuotaCanDropToZero() throws {
        let c = Coordinator(defaults: UserDefaults(suiteName: UUID().uuidString)!, demo: true)
        c.authorized = [.agy]
        c.prefs.menu.shown = [.agy]
        let now = Date(timeIntervalSince1970: 12345)
        let display = Display(locale: Locale(identifier: "en_US"))
        for (fraction, expected) in [(0.56, "56%"), (0.0, "0%")] {
            let reply = """
                {"command":{"data":{"groups":[{"name":"Gemini Models","buckets":[
                    {"window":"5h","remaining_fraction":0.81},
                    {"window":"weekly","remaining_fraction":\(fraction)}
                ]}]}}}
                """
            c.accept(.agy, try AgentParser.quotas(.agy, Data(reply.utf8)), at: now)
            let panel = try XCTUnwrap(c.visible.flatMap { c.panelGroups(for: $0) }.first)
            let menu = try XCTUnwrap(
                MenuLayout.groups(c.mac, c.visible, c.prefs, c.policy, at: now, contrast: false).first)
            for windows in [panel.windows(at: now), menu.quotas] {
                XCTAssertEqual(windows.map(\.weekly), [false, true])
                XCTAssertEqual(windows.map(display.left), ["81%", expected])
            }
        }
    }

    @MainActor func testPanelShowsBothGroupsWhileMenuSwitchesLocally() throws {
        let c = Coordinator(defaults: UserDefaults(suiteName: UUID().uuidString)!, demo: true)
        let now = Date(timeIntervalSince1970: 12345)
        let gemini = "Gemini Models"
        let other = "Claude and GPT models"
        let path = URL(fileURLWithPath: "/test/agy")
        c.discovered(.agy, .authorized, path, account: 1)
        c.prefs.menu.shown = [.agy]
        let first = QuotaWindow(minutes: 300, used: 25, reset: now + 60)!
        let second = QuotaWindow(minutes: 10080, used: 11)!
        c.accept(.agy, [gemini: [first], other: [second]], at: now)
        func panel() -> [AgentReading] { c.visible.flatMap { c.panelGroups(for: $0) } }
        func menu() -> [QuotaWindow] {
            MenuLayout.groups(c.mac, c.visible, c.prefs, c.policy, at: now, contrast: false).flatMap(\.quotas)
        }
        XCTAssertEqual(panel().map(\.group), [gemini, other])
        XCTAssertEqual(panel().map { $0.windows(at: now) }, [[first], [second]])
        XCTAssertEqual(menu(), [first])
        c.prefs.groups[.agy] = other
        XCTAssertEqual(menu(), [second])
        XCTAssertEqual(panel().map(\.group), [gemini, other])
        XCTAssertEqual(panel().map { $0.data.measured }, [now, now])
        XCTAssertEqual(panel().map { $0.windows(at: now + 61) }, [[], [second]])
        c.fail(.agy, .offline, at: now + 2)
        c.prefs.groups[.agy] = gemini
        XCTAssertEqual(panel().map { $0.data.state }, [.offline, .offline])
        XCTAssertEqual(c.visible.first?.data.state, .offline)
        XCTAssertEqual(c.visible.first?.data.measured, now)
        c.discovered(.agy, .authorized, path, account: 2)
        XCTAssertTrue(panel().isEmpty)
        c.accept(.agy, [gemini: [first]], at: now)
        XCTAssertEqual(panel().map(\.group), [gemini])
        c.prefs.disabled.insert(.agy)
        XCTAssertTrue(panel().isEmpty)
    }

    @MainActor func testAntigravityPrefersGeminiUntilManualSelection() throws {
        let suite = "MacPulse.test." + UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }
        let c = Coordinator(defaults: store, demo: true)
        c.authorized = [.agy]
        let gemini = "Gemini Models"
        let other = "Claude and GPT models"
        let quotas = [
            gemini: [QuotaWindow(minutes: 300, used: 15)!, QuotaWindow(minutes: 10080, used: 58)!],
            other: [QuotaWindow(minutes: 300, used: 0)!, QuotaWindow(minutes: 10080, used: 0)!],
        ]
        let now = Date()
        c.accept(.agy, quotas, at: now)
        XCTAssertEqual(c.visible.first?.group, gemini)
        XCTAssertEqual(c.visible.first?.windows(at: now).map(\.remaining), [85, 42])
        XCTAssertEqual(c.groups[.agy], [other, gemini])
        XCTAssertNil(c.prefs.groups[.agy])
        c.prefs.groups[.agy] = other
        c.accept(.agy, quotas, at: now)
        XCTAssertEqual(c.visible.first?.group, other)
        XCTAssertEqual(c.visible.first?.windows(at: now).map(\.remaining), [100, 100])
        c.accept(.agy, [gemini: quotas[gemini]!], at: now)
        XCTAssertEqual(c.visible.first?.group, gemini)
        XCTAssertEqual(c.prefs.groups[.agy], other)
        c.accept(.agy, quotas, at: now)
        XCTAssertEqual(c.visible.first?.group, other)
    }

    func testDefaultAndPersistence() throws {
        let suite = "MacPulse.test." + UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }
        var p = Preferences.load(store)
        XCTAssertEqual(p.menu.order.prefix(4), [.ram, .swap, .cpu, .codex])
        XCTAssertFalse(p.runningOnly || p.saving || p.memory.enabled || p.quota.enabled)
        XCTAssertEqual(p.background, 5)
        XCTAssertEqual(p.opened, 2)
        p.runningOnly = true
        p.language = "en"
        p.menu.style = .rings
        p.menu.hideWeek.insert(.codex)
        p.quota.threshold = 83
        p.opened = 10
        p.menu.shown.remove(.codex)
        p.save(store)
        XCTAssertEqual(Preferences.load(store), p)
    }
    func testLanguage() {
        for s in ["ru-RU", "ru-KZ"] { XCTAssertEqual(Language("system", preferred: [s]).code, "ru") }
        for list in [["fr-FR", "ru"], ["en-GB"], []] {
            XCTAssertEqual(Language("system", preferred: list).code, "en")
        }
        XCTAssertEqual(ru("Fallback"), "Fallback")
        XCTAssertEqual(ru("from "), "от ")
    }
    func testFormatting() throws {
        let f = Display(locale: Locale(identifier: "ru_RU"))
        XCTAssertEqual(f.ram(16.8 * 1_073_741_824, 24 * 1_073_741_824), "16,8/24 gb")
        XCTAssertEqual(f.gb(2.1 * 1_073_741_824), "2,1 gb")
        XCTAssertEqual(f.gb(nil), "— gb")
        XCTAssertEqual(f.gb(0), "0 gb")
        XCTAssertEqual(f.gb(16_384), "<0,1 gb")
        XCTAssertEqual(f.gb(1_048_576), "<0,1 gb")
        XCTAssertEqual(f.rate(0), "0 mb/s")
        XCTAssertEqual(f.rate(16_384 / 5.0), "<0,1 mb/s")
        XCTAssertEqual(f.rate(nil), "— mb/s")
        let en = Display(locale: Locale(identifier: "en_US"))
        XCTAssertEqual(en.gb(16_384), "<0.1 gb")
        XCTAssertEqual(en.gb(0), "0 gb")
        XCTAssertEqual(en.gb(nil), "— gb")
        XCTAssertEqual(en.rate(128), "<0.1 mb/s")
        XCTAssertEqual(f.size(512 * 1_048_576), "512 mb")
        XCTAssertEqual(f.rate(48 * 1_048_576), "48 mb/s")
        XCTAssertEqual(f.left(try XCTUnwrap(QuotaWindow(minutes: 300, used: 99.6))), "<1%")
        XCTAssertEqual(f.left(try XCTUnwrap(QuotaWindow(minutes: 300, used: 100))), "0%")
    }
    func testOneWindow() throws {
        let q = try XCTUnwrap(QuotaWindow(minutes: 10080, used: 68))
        for mode in Style.allCases {
            XCTAssertEqual(MenuLayout.period([q], ru), "7 д")
            XCTAssertEqual(MenuLayout.period([q, q], ru), "")
            XCTAssertEqual(MenuLayout.alpha(false, false), 0.65)
            XCTAssertEqual(MenuLayout.alpha(true, false), 1)
            XCTAssertEqual(MenuLayout.alpha(false, true), 1)
            XCTAssertFalse(mode.rawValue.isEmpty)
        }
    }
}

extension PresentationTests {
    @MainActor func testLayouts() throws {
        let c = Coordinator(defaults: UserDefaults(suiteName: UUID().uuidString)!, demo: true)
        c.example()
        let date = Date()
        func groups(_ contrast: Bool = false) -> [MenuGroup] {
            MenuLayout.groups(
                c.mac, c.visible, c.prefs, c.policy, at: date, contrast: contrast,
                format: Display(locale: Locale(identifier: "ru_RU")))
        }
        XCTAssertEqual(groups().map(\.key), [.ram, .swap, .cpu, .codex])
        XCTAssertEqual(groups().first?.value, "16,8/24 gb")
        XCTAssertTrue(groups().allSatisfy { $0.alpha == 0.65 })
        XCTAssertTrue(groups(true).allSatisfy { $0.alpha == 1 })
        let draw = MenuDrawing(style: .bars, scale: 2)
        XCTAssertEqual(draw.layout(groups(), limit: 240).1, 3)
        XCTAssertEqual(draw.layout(groups(), limit: 20).1, 0)
        let width = draw.layout(groups(), limit: 420).0.width
        c.mac[.pressure].record(4, at: date)
        XCTAssertEqual(groups().map(\.alpha), [1, 0.65, 0.65, 0.65])
        XCTAssertEqual(draw.layout(groups(), limit: 420).0.width, width)
        c.mac[.pressure].record(1, at: date)
        c.prefs.menu.hideShort.insert(.codex)
        XCTAssertEqual(groups().last?.value, "")
        XCTAssertEqual(groups().last?.quotas.count, 1)
        XCTAssertTrue(groups().last?.speech.contains("7 д") == true)
        c.prefs.menu.shown = []
        XCTAssertEqual(c.visible.count, 2)
        XCTAssertTrue(groups().isEmpty)
        c.prefs.runningOnly = true
        XCTAssertTrue(c.visible.isEmpty)
        c.sessions = [.agy]
        XCTAssertEqual(c.visible.map(\.id), [.agy])
        c.prefs.disabled.insert(.agy)
        XCTAssertTrue(c.visible.isEmpty)
        XCTAssertEqual(c.authorized.count, 2)
    }
}
extension PresentationTests {
    @MainActor func testReleaseRequest() async throws {
        let suite = "MacPulse.test." + UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }
        var requests = [URLRequest]()
        let client = Updates(store: store, version: "1.9.9") { req in
            requests.append(req)
            let data = Data(
                #"{"tag_name":"v1.10.0","draft":false,"prerelease":false,"html_url":"https://github.com/anykeyapps/mac-pulse/releases/tag/v1.10.0","assets":[{"name":"MacPulse.dmg","size":1,"state":"uploaded","browser_download_url":"https://github.com/anykeyapps/mac-pulse/releases/download/v1.10.0/MacPulse.dmg"}]}"#
                    .utf8)
            return (
                data,
                HTTPURLResponse(
                    url: req.url!, statusCode: requests.count == 1 ? 200 : 304, httpVersion: nil,
                    headerFields: ["ETag": "test"])!
            )
        }
        var urls = [URL]()
        client.open = { urls.append($0) }
        client.check(manual: false)
        client.check(manual: true)
        while client.busy { await Task.yield() }
        XCTAssertEqual(requests.count, 1)
        XCTAssertEqual(
            requests.first?.url?.absoluteString,
            "https://api.github.com/repos/anykeyapps/mac-pulse/releases/latest")
        XCTAssertTrue(urls.isEmpty)
        XCTAssertNotNil(client.newer)
        client.activate(.notes)
        client.activate(.download)
        client.activate(.current)
        XCTAssertEqual(urls.map(\.lastPathComponent), ["v1.10.0", "MacPulse.dmg"])
        client.check(manual: true)
        while client.busy { await Task.yield() }
        XCTAssertEqual(requests.count, 2)
        XCTAssertEqual(requests.last?.value(forHTTPHeaderField: "If-None-Match"), "test")
        XCTAssertNil(Updates(store: store, version: "1.10.0").newer)
        XCTAssertEqual(Updates(store: store, version: "1.9.9").newer, client.newer)
    }
}
extension PresentationTests {
    @MainActor func testRediscoveryKeepsAlertOnRestart() throws {
        let suite = "MacPulse.test." + UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }
        var a = AlertPolicy()
        var config = AlertSettings()
        config.enabled = true
        let key = MetricID.quota(.codex, group: "codex", period: "18000")
        _ = a.check(key, used: 95, critical: false, config: config)
        store.set(try JSONEncoder().encode(a), forKey: "active")
        let c = Coordinator(defaults: store, demo: true)
        c.discovered(.codex, .authorized, URL(fileURLWithPath: "/example/codex"))
        XCTAssertEqual(c.alerts, a)
        c.discovered(.codex, .signedOut, URL(fileURLWithPath: "/example/codex"))
        XCTAssertEqual(c.alerts, AlertPolicy())
    }
}
extension PresentationTests {
    @MainActor func testPressureIsGauge() {
        let c = Coordinator(defaults: UserDefaults(suiteName: UUID().uuidString)!, demo: true)
        c.example()
        c.prefs.menu.shown = [.ram, .pressure]
        func icon(_ p: Pressure) -> String {
            c.mac[.pressure].record(Double(p.rawValue), at: Date())
            let groups = MenuLayout.groups(c.mac, [], c.prefs, c.policy, at: Date(), contrast: false)
            let labels: [Pressure: String] = [.normal: "Норма", .warning: "Повышено", .critical: "Критично"]
            XCTAssertEqual(groups.last?.value, labels[p])
            XCTAssertEqual(groups.last?.alpha, p == .normal ? 0.65 : 1)
            return groups.last?.icon ?? ""
        }
        let gauges = [icon(.normal), icon(.warning), icon(.critical)]
        XCTAssertEqual(Set(gauges).count, 3)
        for name in gauges + [Pressure.gauge(nil)] {
            XCTAssertTrue(name.hasPrefix("gauge"))
            XCTAssertNotNil(NSImage(systemSymbolName: name, accessibilityDescription: nil))
        }
        XCTAssertEqual(MenuMetric.ram.symbol, "square.stack.3d.up.fill")
    }

    @MainActor func testReleaseMessages() {
        let client = Updates(store: UserDefaults(suiteName: UUID().uuidString)!, version: "1.0.0")
        for code in [404, 200, 304, 500, 0] {
            let data = Data(
                #"{"tag_name":"v1.0.0","draft":false,"prerelease":false,"html_url":"https://github.com/anykeyapps/mac-pulse/releases/tag/v1.0.0"}"#
                    .utf8)
            client.status = client.policy.apply(code, data: data, at: Date(), etag: nil, retry: nil)
            XCTAssertEqual(
                client.message(ru),
                [0, 500].contains(code) ? ru("Could not check GitHub") : "У вас установлена последняя версия")
            if code == 404 { XCTAssertNil(client.policy.success) }
        }
        // Once a valid release has been seen, a subsequent 404 must report missing public release rather than "Up to date".
        client.status = client.policy.apply(404, data: Data(), at: Date(), etag: nil, retry: nil)
        XCTAssertEqual(client.message(ru), "На GitHub не найден общедоступный выпуск.")
    }

    @MainActor func testRussianSpokenAndAboutStringsExistInCatalog() {
        let f = Display(locale: Locale(identifier: "ru_RU"))
        XCTAssertEqual(f.spoken("512 kb", ru), "512 килобайт")
        XCTAssertEqual(f.spoken("2 tb", ru), "2 терабайт")
        XCTAssertEqual(f.spoken("18% · — °C", ru), "18% · Нет данных")
        XCTAssertEqual(ru("Version "), "Версия ")
        XCTAssertEqual(ru("Made by"), "Сделано в")
        XCTAssertEqual(ru("Release notes"), "Описание версии")
        XCTAssertEqual(ru("Support Mac Pulse"), "Поддержать Mac Pulse")
        XCTAssertEqual(
            ru("Support Mac Pulse via GitHub Sponsors"), "Поддержать Mac Pulse через GitHub Sponsors")
    }

    @MainActor func testSingleCodexLimitKeepsPeriodInAccessibilityOnly() throws {
        let c = Coordinator(defaults: UserDefaults(suiteName: UUID().uuidString)!, demo: true)
        c.example()
        let week = try XCTUnwrap(QuotaWindow(minutes: 10080, used: 12))
        c.accept(.codex, ["codex": [week]], at: c.displayTime)
        c.prefs.menu.shown = [.codex]
        func first() throws -> MenuGroup {
            try XCTUnwrap(
                MenuLayout.groups(c.mac, c.visible, c.prefs, c.policy, at: c.displayTime, contrast: false).first
            )
        }
        for style in Style.allCases {
            c.prefs.menu.style = style
            let group = try first()
            XCTAssertEqual(group.value, "")
            XCTAssertEqual(group.quotas, [week])
            XCTAssertTrue(group.speech.contains("7 д"))
            XCTAssertTrue(group.speech.contains("88%"))
        }
        c.prefs.menu.style = .bars
        c.prefs.menu.shown = [.agy]
        c.prefs.menu.hideShort = [.agy]
        XCTAssertEqual(try first().value, "7 д")
    }

    @MainActor func testInstalledAgentInMenuSettingsBeforeSignIn() {
        let c = Coordinator(defaults: UserDefaults(suiteName: UUID().uuidString)!, demo: true)
        let path = URL(fileURLWithPath: "/test/claude")
        c.prefs.menu.shown = [.claude]
        c.prefs.menu.hideWeek = [.claude]
        let saved = c.prefs.menu
        let menu = MenuSettings(c: c)
        XCTAssertFalse(menu.order.contains(.claude))
        c.discovered(.claude, .signedOut, path)
        XCTAssertTrue(menu.order.contains(.claude))
        XCTAssertNotNil(c.signInHint(.claude))
        XCTAssertFalse(c.tracking(.claude))
        XCTAssertTrue(
            MenuLayout.groups(c.mac, c.visible, c.prefs, c.policy, at: Date(), contrast: false).isEmpty)
        c.discovered(.claude, .authorized, path)
        XCTAssertTrue(menu.order.contains(.claude))
        XCTAssertNil(c.signInHint(.claude))
        XCTAssertTrue(c.tracking(.claude))
        c.discovered(.claude, .signedOut, path)
        XCTAssertTrue(menu.order.contains(.claude))
        XCTAssertEqual(c.prefs.menu, saved)
        c.discovered(.claude, .missing, nil)
        XCTAssertFalse(menu.order.contains(.claude))
        c.discovered(.codex, .unknown, URL(fileURLWithPath: "/test/codex"))
        XCTAssertTrue(menu.order.contains(.codex))
        XCTAssertFalse(c.tracking(.codex))
    }

    @MainActor func testCodexUsesChatGPTTemplateAtMenuSize() throws {
        XCTAssertEqual(MenuMetric.codex.symbol, "CodexMark")
        let icon = try XCTUnwrap(NSImage(named: MenuMetric.codex.symbol))
        XCTAssertTrue(icon.isTemplate)
        XCTAssertEqual(icon.size, NSSize(width: 18, height: 18))
    }

    @MainActor func testClaudeMarkIsBundled() {
        XCTAssertEqual(MenuMetric.claude.symbol, "ClaudeMark")
        XCTAssertNotNil(NSImage(named: MenuMetric.claude.symbol))
    }

    @MainActor func testAntigravityMarkIsBundled() {
        XCTAssertEqual(MenuMetric.agy.symbol, "AntigravityMark")
        XCTAssertNotNil(NSImage(named: MenuMetric.agy.symbol))
    }

    @MainActor func testInstalledAgentsCanBeSignedOut() {
        let c = Coordinator(defaults: UserDefaults(suiteName: UUID().uuidString)!, demo: true)
        let path = URL(fileURLWithPath: "/test/claude")
        c.discovered(.claude, .signedOut, path)
        XCTAssertEqual(c.installed, [.claude])
        XCTAssertFalse(c.tracking(.claude))
        XCTAssertTrue(c.visible.isEmpty)
        c.discovered(.claude, .authorized, path)
        XCTAssertTrue(c.tracking(.claude))
        c.discovered(.claude, .unknown, path)
        XCTAssertTrue(c.tracking(.claude))
        c.discovered(.claude, .missing, nil)
        XCTAssertTrue(c.installed.isEmpty)
        XCTAssertFalse(c.tracking(.claude))
    }

    @MainActor func testPermissionReadRequestAndReturnFromSettings() async {
        var permission = UNAuthorizationStatus.notDetermined
        var requests = 0
        let access = NotificationAccess(
            read: { permission },
            ask: {
                requests += 1
                permission = .denied
                return false
            })
        await access.refresh()
        XCTAssertEqual(access.status, .notDetermined)
        XCTAssertEqual(ru(access.statusText), "Ещё не запрошено")
        XCTAssertFalse(access.allowed)
        XCTAssertEqual(requests, 0)
        await access.refresh(request: true)
        XCTAssertEqual(access.status, .denied)
        XCTAssertEqual(ru(access.statusText), "Запрещено")
        XCTAssertFalse(access.allowed)
        await access.refresh(request: true)
        XCTAssertEqual(requests, 1)
        permission = .authorized
        await access.refresh()
        XCTAssertEqual(access.status, .authorized)
        XCTAssertEqual(ru(access.statusText), "Разрешено")
        XCTAssertTrue(access.allowed)
        await access.refresh(request: true)
        XCTAssertEqual(requests, 1)
        XCTAssertEqual(access.status, .authorized)
        XCTAssertFalse(access.checking)
    }

    @MainActor func testPermissionFailureCanBeRetried() async {
        var attempts = 0
        var status = UNAuthorizationStatus.notDetermined
        let access = NotificationAccess(
            read: { status },
            ask: {
                attempts += 1
                if attempts == 1 { throw URLError(.unknown) }
                status = .authorized
                return true
            })
        await access.refresh(request: true)
        XCTAssertTrue(access.failed)
        XCTAssertEqual(access.status, .notDetermined)
        await access.refresh(request: true)
        XCTAssertFalse(access.failed)
        XCTAssertEqual(access.status, .authorized)
    }
}
extension PresentationTests {
    @MainActor func testSwitchClearsOldResults() {
        let c = Coordinator(defaults: UserDefaults(suiteName: UUID().uuidString)!, demo: true)
        let path = URL(fileURLWithPath: "/example/agy")
        c.example()
        c.discovered(.agy, .authorized, path, account: 1)
        XCTAssertNotNil(c.readings[.agy])
        c.discovered(.agy, .unknown, path)
        XCTAssertNotNil(c.readings[.agy])
        c.discovered(.agy, .authorized, path, account: 2)
        XCTAssertNil(c.readings[.agy])
        XCTAssertTrue(c.authorized.contains(.agy))
    }
}
extension PresentationTests {
    @MainActor func testReleaseWithNoAssetAndCacheRecovery() async throws {
        let suite = "MacPulse.test." + UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }
        var attempts = 0
        let client = Updates(store: store, version: "1.0.0") { request in
            attempts += 1
            let code = attempts == 1 ? 304 : attempts == 2 ? 200 : 503
            let data = Data(
                #"{"tag_name":"1.0.1","draft":false,"prerelease":false,"html_url":"https://github.com/anykeyapps/mac-pulse/releases/tag/1.0.1","assets":[]}"#
                    .utf8)
            return (
                data, HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: [:])!
            )
        }
        var urls = [URL]()
        client.open = { urls.append($0) }
        client.check(manual: false)
        while client.busy { await Task.yield() }
        XCTAssertEqual(attempts, 2)
        XCTAssertNil(client.newer?.dmg)
        client.activate(.download)
        XCTAssertTrue(urls.isEmpty)
        client.activate(.notes)
        XCTAssertEqual(urls.count, 1)
        let date = client.policy.success
        client.check(manual: true)
        while client.busy { await Task.yield() }
        XCTAssertEqual(client.policy.success, date)
        XCTAssertEqual(client.newer?.version, "1.0.1")
        XCTAssertEqual(client.status, .error)
    }

    @MainActor func testStatusButtonRightAndLeftClickShortcutsAndFloatingFallbackPanel() throws {
        let suite = "MacPulse.hotkeys." + UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }

        var registeredHotkeys: [Hotkey?] = []
        var env = AppEnvironment.demo(defaults: store)
        env.isLive = true
        env.setGlobalHotkey = { hotkey in
            registeredHotkeys.append(hotkey)
            return true
        }
        let coordinator = Coordinator(environment: env)
        defer { coordinator.stop() }
        coordinator.start(observeAppActivation: false)
        XCTAssertEqual(registeredHotkeys.last ?? nil, .defaultToggle)

        let custom = try XCTUnwrap(Hotkey(keyCode: 49, command: true, option: true))
        coordinator.prefs.hotkey = custom
        XCTAssertEqual(registeredHotkeys.last ?? nil, custom)

        coordinator.prefs.hotkey = nil
        XCTAssertEqual(registeredHotkeys.count, 3)
        XCTAssertNil(registeredHotkeys.last ?? .defaultToggle)

        // Status button responds to both leftMouseUp and rightMouseUp identically without touching live menu bar.
        let button = NSStatusBarButton()
        AppBootstrap.configureStatusButton(button, target: self, action: #selector(dummyStatusAction))
        let configuredMask = button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        let expectedMask = Int(NSEvent.EventTypeMask([.leftMouseUp, .rightMouseUp]).rawValue)
        XCTAssertEqual(configuredMask, expectedMask)

        // Hotkey recorder interprets Escape, Delete, valid shortcuts, and invalid unmodified keys cleanly.
        XCTAssertEqual(HotkeyRecorderRow.interpret(keyCode: 53, flags: []), .cancel)
        XCTAssertEqual(HotkeyRecorderRow.interpret(keyCode: 51, flags: []), .clear)
        XCTAssertEqual(HotkeyRecorderRow.interpret(keyCode: 117, flags: []), .clear)
        XCTAssertEqual(HotkeyRecorderRow.interpret(keyCode: 35, flags: []), .reject)
        XCTAssertEqual(HotkeyRecorderRow.interpret(keyCode: 35, flags: [.shift]), .reject)
        XCTAssertEqual(
            HotkeyRecorderRow.interpret(keyCode: 35, flags: [.control, .option]),
            .record(.defaultToggle)
        )

        // Main menu installs Settings (⌘,), Refresh (⌘R), Close (⌘W), and Quit (⌘Q) key equivalents.
        var openedSettings = false
        var refreshedQuotas = false
        let menu = AppBootstrap.makeMainMenu(
            onAbout: {},
            onSettings: { openedSettings = true },
            onRefresh: { refreshedQuotas = true },
            onClose: {}
        )
        let appSubmenu = try XCTUnwrap(menu.items.first?.submenu)
        let settingsItem = try XCTUnwrap(appSubmenu.items.first { $0.keyEquivalent == "," })
        let refreshItem = try XCTUnwrap(appSubmenu.items.first { $0.keyEquivalent == "r" })
        XCTAssertNotNil(appSubmenu.items.first { $0.keyEquivalent == "q" })
        _ = settingsItem.target?.perform(settingsItem.action, with: settingsItem)
        _ = refreshItem.target?.perform(refreshItem.action, with: refreshItem)
        XCTAssertTrue(openedSettings)
        XCTAssertTrue(refreshedQuotas)

        // When status item is hidden behind the notch, togglePanel opens and closes the floating panel.
        let updates = Updates(store: store, version: "1.0.0")
        let router = WindowRouter(model: coordinator, updates: updates, isInteractive: true)
        router.togglePanel(button: nil, isStatusVisible: false)
        XCTAssertTrue(router.isPanelShown)
        XCTAssertTrue(coordinator.policy.panel)
        router.togglePanel(button: nil, isStatusVisible: false)
        XCTAssertFalse(router.isPanelShown)
        XCTAssertFalse(coordinator.policy.panel)

        // Immediately after a transient close, a duplicate status-button mouseUp does not re-open the panel,
        // while the global hotkey toggles immediately without cooldown.
        router.togglePanel(button: nil, isStatusVisible: false, fromStatusButtonClick: true)
        XCTAssertFalse(router.isPanelShown)
        router.togglePanel(button: nil, isStatusVisible: false, fromStatusButtonClick: false)
        XCTAssertTrue(router.isPanelShown)
        router.closePanel()

        // Non-Latin keyboard layouts (e.g. Russian 'б' on keyCode 43) recognize physical ⌘, without double-firing on ',' or breaking ASCII layouts like Dvorak.
        XCTAssertTrue(
            WindowRouter.isNonLatinSettingsShortcut(
                keyCode: 43, flags: [.command], charactersIgnoringModifiers: "б"))
        XCTAssertFalse(
            WindowRouter.isNonLatinSettingsShortcut(
                keyCode: 43, flags: [.command], charactersIgnoringModifiers: ","))
        XCTAssertFalse(
            WindowRouter.isNonLatinSettingsShortcut(
                keyCode: 43, flags: [.command], charactersIgnoringModifiers: "w"))
        XCTAssertFalse(
            WindowRouter.isNonLatinSettingsShortcut(
                keyCode: 43, flags: [.command, .shift], charactersIgnoringModifiers: "б"))
    }

    @MainActor func testLocalShortcutFallbackTogglesPanelAndRoutesNonLatinCommands() throws {
        let suite = "MacPulse.localShortcuts." + UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }

        let coordinator = Coordinator(defaults: store, demo: true)
        let updates = Updates(store: store, version: "1.0.0")
        let router = WindowRouter(model: coordinator, updates: updates, isInteractive: true)
        var quitCount = 0
        router.onQuit = { quitCount += 1 }

        // When WindowServer suppresses RegisterEventHotKey (e.g. over macOS Screen Sharing),
        // pressing ⌃⌥P while a Mac Pulse window or panel is active toggles the panel without beeping,
        // and key-repeats are consumed without strobing.
        XCTAssertEqual(
            WindowRouter.localShortcutAction(
                keyCode: 35,
                flags: [.control, .option],
                charactersIgnoringModifiers: "p",
                isRepeat: false,
                hotkey: coordinator.prefs.hotkey,
                isRecordingHotkey: false
            ),
            .togglePanel
        )
        XCTAssertEqual(
            WindowRouter.localShortcutAction(
                keyCode: 35,
                flags: [.control, .option],
                charactersIgnoringModifiers: "p",
                isRepeat: true,
                hotkey: coordinator.prefs.hotkey,
                isRecordingHotkey: false
            ),
            .consumeRepeat
        )

        // Recording a new shortcut in Settings disables local shortcut interception completely.
        coordinator.setHotkeyRecording(true)
        XCTAssertTrue(coordinator.isRecordingHotkey)
        XCTAssertNil(
            WindowRouter.localShortcutAction(
                keyCode: 35,
                flags: [.control, .option],
                charactersIgnoringModifiers: "p",
                isRepeat: false,
                hotkey: coordinator.prefs.hotkey,
                isRecordingHotkey: coordinator.isRecordingHotkey
            )
        )
        XCTAssertNil(
            WindowRouter.localShortcutAction(
                keyCode: 43,
                flags: [.command],
                charactersIgnoringModifiers: "б",
                isRepeat: false,
                hotkey: coordinator.prefs.hotkey,
                isRecordingHotkey: coordinator.isRecordingHotkey
            )
        )
        coordinator.setHotkeyRecording(false)
        XCTAssertFalse(coordinator.isRecordingHotkey)

        // Non-Latin ⌘, (43), ⌘R (15), ⌘W (13), ⌘Q (12) map to app actions, while ASCII Dvorak keys do not.
        XCTAssertEqual(
            WindowRouter.localShortcutAction(
                keyCode: 43, flags: [.command], charactersIgnoringModifiers: "б",
                hotkey: coordinator.prefs.hotkey, isRecordingHotkey: false),
            .openSettings
        )
        XCTAssertEqual(
            WindowRouter.localShortcutAction(
                keyCode: 15, flags: [.command], charactersIgnoringModifiers: "к",
                hotkey: coordinator.prefs.hotkey, isRecordingHotkey: false),
            .refreshQuotas
        )
        XCTAssertEqual(
            WindowRouter.localShortcutAction(
                keyCode: 13, flags: [.command], charactersIgnoringModifiers: "ц",
                hotkey: coordinator.prefs.hotkey, isRecordingHotkey: false),
            .closeCurrent
        )
        XCTAssertEqual(
            WindowRouter.localShortcutAction(
                keyCode: 12, flags: [.command], charactersIgnoringModifiers: "й",
                hotkey: coordinator.prefs.hotkey, isRecordingHotkey: false),
            .quitApp
        )
        XCTAssertNil(
            WindowRouter.localShortcutAction(
                keyCode: 13, flags: [.command], charactersIgnoringModifiers: ",",
                hotkey: coordinator.prefs.hotkey, isRecordingHotkey: false)
        )

        // Executing local shortcut actions toggles panel from Settings and closes active surfaces.
        router.showSettings(.agents)
        XCTAssertEqual(router.settingsNavigation.page, .agents)
        let hotkeyDown = try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown,
                location: .zero,
                modifierFlags: [.control, .option],
                timestamp: 1,
                windowNumber: 0,
                context: nil,
                characters: "π",
                charactersIgnoringModifiers: "p",
                isARepeat: false,
                keyCode: 35
            )
        )
        XCTAssertNil(router.handleLocalKeyDown(hotkeyDown))
        XCTAssertTrue(router.isPanelShown)
        XCTAssertNil(router.handleLocalKeyDown(hotkeyDown))
        XCTAssertFalse(router.isPanelShown)

        // Pressing ⌘, when Settings is already visible keeps the user's current Settings page (.agents).
        let russianSettingsDown = try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown,
                location: .zero,
                modifierFlags: [.command],
                timestamp: 2,
                windowNumber: 0,
                context: nil,
                characters: "б",
                charactersIgnoringModifiers: "б",
                isARepeat: false,
                keyCode: 43
            )
        )
        XCTAssertNil(router.handleLocalKeyDown(russianSettingsDown))
        XCTAssertEqual(router.settingsNavigation.page, .agents)

        let russianQuitDown = try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown,
                location: .zero,
                modifierFlags: [.command],
                timestamp: 3,
                windowNumber: 0,
                context: nil,
                characters: "й",
                charactersIgnoringModifiers: "й",
                isARepeat: false,
                keyCode: 12
            )
        )
        XCTAssertNil(router.handleLocalKeyDown(russianQuitDown))
        XCTAssertEqual(quitCount, 1)

        router.settingsWindow?.close()
    }

    @objc private func dummyStatusAction() {}
}
