import Foundation
import PulseCore
import PulseSources
import XCTest

@testable import MacPulse

final class CoordinatorSchedulerTests: XCTestCase {
    @MainActor
    func testLiveTickDiscoversSamplesFetchesAndDispatchesAlertsWithVirtualClock() async throws {
        let suite = "MacPulse.scheduler." + UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }

        var now = Date(timeIntervalSince1970: 50_000)
        var uptime = 100.0
        var idle = 0.0
        var activeSessions: Set<Provider> = [.codex]
        var sentNotifications: [(body: String, route: AppRoute)] = []
        var codexAttempt = 0

        let totalRAM: UInt64 = 16 * 1_073_741_824
        let env = AppEnvironment(
            isLive: true,
            defaults: store,
            now: { now },
            uptime: { uptime },
            idleSeconds: { idle },
            sampleSystem: { _, _, _ in
                var snap = SystemSnapshot(total: totalRAM)
                snap[.ram].record(Double(totalRAM) * 0.94, at: now)
                snap[.swap].record(0, at: now)
                snap[.cpu].record(25, at: now)
                snap[.pressure].record(Double(Pressure.normal.rawValue), at: now)
                snap[.thermal].record(0, at: now)
                return SystemSampleResult(snapshot: snap, history: [:])
            },
            inspectAgent: { provider in
                switch provider {
                case .codex:
                    AgentInspection(
                        status: .authorized,
                        executable: URL(fileURLWithPath: "/mock/codex"),
                        account: 101
                    )
                case .agy:
                    AgentInspection(status: .signedOut, executable: URL(fileURLWithPath: "/mock/agy"))
                case .claude:
                    AgentInspection(status: .missing)
                }
            },
            fetchAgent: { provider in
                XCTAssertEqual(provider, .codex)
                codexAttempt += 1
                if codexAttempt == 1 {
                    throw AgentFailure.limited(90)
                }
                return [
                    "codex": [
                        try XCTUnwrap(QuotaWindow(minutes: 300, used: 95, reset: now + 3600))
                    ]
                ]
            },
            executableForAgent: { _ in nil },
            cancelAgentRequests: {},
            shutdownAgents: {},
            activeSessions: { activeSessions },
            readPower: { Power(builtIn: true, battery: true, charge: 55) },
            queryWidgetCount: nil,
            isClaudeBridgeEnabled: { false },
            enableClaudeBridge: { _, _ in },
            disableClaudeBridge: {},
            listenClaude: nil,
            notificationAccess: NotificationAccess(preview: .authorized),
            sendNotification: { body, route in
                sentNotifications.append((body, route))
            },
            clearNotifications: { _ in },
            launchAtLoginStatus: { .disabled },
            setLaunchAtLogin: { _ in .disabled }
        )

        let coordinator = Coordinator(environment: env)
        defer { coordinator.stop() }
        coordinator.prefs.language = "en"
        coordinator.prefs.memory.enabled = true
        coordinator.prefs.memory.early = true
        coordinator.prefs.memory.threshold = 90
        coordinator.prefs.quota.enabled = true
        coordinator.prefs.quota.early = true
        coordinator.prefs.quota.threshold = 90
        coordinator.prefs.saving = true

        coordinator.tick()
        while coordinator.finding || coordinator.system.isReading || coordinator.jobs[.codex]?.busy == true {
            await Task.yield()
        }
        // Let the post-discovery fetch task finish.
        for _ in 0..<10 { await Task.yield() }

        XCTAssertEqual(coordinator.authorized, [.codex])
        XCTAssertEqual(coordinator.installed, [.codex, .agy])
        XCTAssertEqual(coordinator.readings[.codex]?.data.state, .restricted)
        XCTAssertFalse(coordinator.canRetry(.codex))
        XCTAssertEqual(sentNotifications.map(\.route), [.memory])

        // Advance virtual clock past the 90-second rate-limit restriction and retry.
        uptime += 95
        now += 95
        XCTAssertTrue(coordinator.canRetry(.codex))
        coordinator.retry(.codex)
        for _ in 0..<10 { await Task.yield() }

        XCTAssertEqual(coordinator.readings[.codex]?.data.state, .current)
        XCTAssertEqual(coordinator.readings[.codex]?.windows(at: now).first?.remaining, 5)
        XCTAssertEqual(sentNotifications.map(\.route), [.memory, .agent(.codex)])

        // Verify running-agent session filter updates asynchronously from environment.
        activeSessions = []
        coordinator.prefs.runningOnly = true
        for _ in 0..<10 { await Task.yield() }
        XCTAssertTrue(coordinator.visible.isEmpty)

        activeSessions = [.codex]
        uptime += 10
        coordinator.tick()
        for _ in 0..<10 { await Task.yield() }
        XCTAssertEqual(coordinator.visible.map(\.id), [.codex])

        // Verify idle transition switches quota interval policy cleanly.
        idle = 950
        uptime += 20
        coordinator.tick()
        XCTAssertEqual(coordinator.policy.idle, 950)
    }

    @MainActor
    func testPeriodicDiscoveryRespectsLongerBatteryAndUserQuotaIntervals() async throws {
        let suite = "MacPulse.discovery." + UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }

        var now = Date(timeIntervalSince1970: 80_000)
        var uptime = 1_000.0
        var inspectCalls = 0

        let env = AppEnvironment(
            isLive: true,
            defaults: store,
            now: { now },
            uptime: { uptime },
            idleSeconds: { 1_200 },
            sampleSystem: { _, _, _ in
                SystemSampleResult(snapshot: SystemSnapshot(total: 16 * 1_073_741_824), history: [:])
            },
            inspectAgent: { provider in
                inspectCalls += 1
                return provider == .codex
                    ? AgentInspection(status: .authorized, executable: URL(fileURLWithPath: "/mock/codex"))
                    : AgentInspection(status: .missing)
            },
            fetchAgent: { _ in
                ["codex": [try XCTUnwrap(QuotaWindow(minutes: 300, used: 20, reset: now + 3600))]]
            },
            executableForAgent: { _ in nil },
            cancelAgentRequests: {},
            shutdownAgents: {},
            activeSessions: { [] },
            readPower: { Power(builtIn: true, battery: true, charge: 50) },
            queryWidgetCount: nil,
            isClaudeBridgeEnabled: { false },
            enableClaudeBridge: { _, _ in },
            disableClaudeBridge: {},
            listenClaude: nil,
            notificationAccess: NotificationAccess(preview: .notDetermined),
            sendNotification: { _, _ in },
            clearNotifications: { _ in },
            launchAtLoginStatus: { .disabled },
            setLaunchAtLogin: { _ in .disabled }
        )

        let coordinator = Coordinator(environment: env)
        defer { coordinator.stop() }
        coordinator.power = env.readPower()
        coordinator.prefs.saving = true

        // Initial tick runs discovery once (3 providers) at t = 1000.
        coordinator.tick()
        while coordinator.finding || coordinator.jobs[.codex]?.busy == true {
            await Task.yield()
        }
        for _ in 0..<10 { await Task.yield() }
        XCTAssertEqual(inspectCalls, 3)
        XCTAssertEqual(coordinator.policy.quota, 1_800)

        // At +15 min (t = 1900), battery-saver idle quota interval is 30 min (1800s),
        // so background discovery must NOT spawn 3 CLI login subprocesses yet.
        uptime += 900
        now += 900
        coordinator.tick()
        for _ in 0..<10 { await Task.yield() }
        XCTAssertEqual(inspectCalls, 3)

        // At +30 min (t = 2800), discovery is due and runs cleanly.
        uptime += 900
        now += 900
        coordinator.tick()
        while coordinator.finding || coordinator.jobs[.codex]?.busy == true {
            await Task.yield()
        }
        for _ in 0..<10 { await Task.yield() }
        XCTAssertEqual(inspectCalls, 6)
    }

    @MainActor
    func testClaudeBridgeShowsWaitingBeforeFirstEventAndSyncsExternalDisconnect() async throws {
        let suite = "MacPulse.claude." + UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }

        let now = Date(timeIntervalSince1970: 90_000)
        var bridgeEnabled = true

        let env = AppEnvironment(
            isLive: true,
            defaults: store,
            now: { now },
            uptime: { 500 },
            idleSeconds: { 0 },
            sampleSystem: { _, _, _ in
                SystemSampleResult(snapshot: SystemSnapshot(total: 16 * 1_073_741_824), history: [:])
            },
            inspectAgent: { provider in
                provider == .claude
                    ? AgentInspection(status: .authorized, executable: URL(fileURLWithPath: "/mock/claude"))
                    : AgentInspection(status: .missing)
            },
            fetchAgent: { _ in throw AgentFailure.unavailable },
            executableForAgent: { _ in nil },
            cancelAgentRequests: {},
            shutdownAgents: {},
            activeSessions: { [] },
            readPower: { Power() },
            queryWidgetCount: nil,
            isClaudeBridgeEnabled: { bridgeEnabled },
            enableClaudeBridge: { _, _ in bridgeEnabled = true },
            disableClaudeBridge: { throw BridgeError.incompatible },
            listenClaude: { _ in ClaudeStreamSubscription {} },
            notificationAccess: NotificationAccess(preview: .notDetermined),
            sendNotification: { _, _ in },
            clearNotifications: { _ in },
            launchAtLoginStatus: { .disabled },
            setLaunchAtLogin: { _ in .disabled }
        )

        let coordinator = Coordinator(environment: env)
        defer { coordinator.stop() }
        coordinator.listen()
        coordinator.discovered(.claude, .authorized, URL(fileURLWithPath: "/mock/claude"))

        // Connected & authorized Claude should appear in visible with .waiting status before any event arrives,
        // while keeping the menu bar free of broken placeholder slots.
        XCTAssertTrue(coordinator.bridge)
        XCTAssertEqual(coordinator.visible.map(\.id), [.claude])
        XCTAssertEqual(coordinator.visible.first?.status(at: now, interval: 300), .waiting)
        XCTAssertTrue(
            MenuLayout.groups(
                coordinator.mac, coordinator.visible, coordinator.prefs, coordinator.policy,
                at: now, contrast: false
            ).filter { $0.key == .claude }.isEmpty)

        // Simulate user running `~/.claude/mac-pulse/bridge --disconnect` in Terminal.
        bridgeEnabled = false
        XCTAssertNoThrow(try coordinator.setClaudeBridge(enabled: false))
        XCTAssertFalse(coordinator.bridge)
        XCTAssertTrue(coordinator.visible.isEmpty)
    }

    @MainActor
    func testClaudeReadingPersistsAcrossCoordinatorRestartAndClearsOnSignOutOrDisconnect() async throws {
        let suite = "MacPulse.claude.persist." + UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }

        var now = Date(timeIntervalSince1970: 120_000)
        var bridgeEnabled = true
        var loginStatus: Login = .authorized

        func makeEnvironment() -> AppEnvironment {
            AppEnvironment(
                isLive: true,
                defaults: store,
                now: { now },
                uptime: { 1_000 },
                idleSeconds: { 0 },
                sampleSystem: { _, _, _ in
                    SystemSampleResult(snapshot: SystemSnapshot(total: 16 * 1_073_741_824), history: [:])
                },
                inspectAgent: { provider in
                    provider == .claude
                        ? AgentInspection(
                            status: loginStatus,
                            executable: loginStatus == .missing ? nil : URL(fileURLWithPath: "/mock/claude"),
                            account: loginStatus == .authorized ? 42 : nil
                        )
                        : AgentInspection(status: .missing)
                },
                fetchAgent: { _ in throw AgentFailure.unavailable },
                executableForAgent: { _ in nil },
                cancelAgentRequests: {},
                shutdownAgents: {},
                activeSessions: { [] },
                readPower: { Power() },
                queryWidgetCount: nil,
                isClaudeBridgeEnabled: { bridgeEnabled },
                enableClaudeBridge: { _, _ in bridgeEnabled = true },
                disableClaudeBridge: { bridgeEnabled = false },
                listenClaude: { _ in ClaudeStreamSubscription {} },
                notificationAccess: NotificationAccess(preview: .notDetermined),
                sendNotification: { _, _ in },
                clearNotifications: { _ in },
                launchAtLoginStatus: { .disabled },
                setLaunchAtLogin: { _ in .disabled }
            )
        }

        let first = Coordinator(environment: makeEnvironment())
        first.listen()
        first.discovered(.claude, .authorized, URL(fileURLWithPath: "/mock/claude"), account: 42)
        let fiveHour = try XCTUnwrap(QuotaWindow(minutes: 300, used: 35, reset: now + 14_400))
        let weekly = try XCTUnwrap(QuotaWindow(minutes: 10_080, used: 50, reset: now + 400_000))
        first.accept(.claude, ["": [fiveHour, weekly]], at: now)
        first.stop()

        // Relaunch 90 minutes later: cached Claude reading restores immediately once authorized.
        now += 5_400
        let second = Coordinator(environment: makeEnvironment())
        defer { second.stop() }
        second.listen()
        second.discovered(.claude, .authorized, URL(fileURLWithPath: "/mock/claude"), account: 42)
        XCTAssertEqual(second.visible.map(\.id), [.claude])
        XCTAssertEqual(second.visible.first?.status(at: now, interval: 300), .current)
        XCTAssertEqual(second.visible.first?.windows(at: now), [fiveHour, weekly])

        // Signing out wipes both in-memory reading and UserDefaults cache.
        loginStatus = .signedOut
        second.discovered(.claude, .signedOut, URL(fileURLWithPath: "/mock/claude"), account: nil)
        XCTAssertTrue(second.visible.isEmpty)
        XCTAssertNil(store.data(forKey: PulseConstants.claudeReadingKey))
    }

    @MainActor
    func testPanelNavigationUpdatesInPlaceAcrossRoutes() {
        let nav = PanelNavigation()
        XCTAssertEqual(nav.token, 0)
        nav.apply(.memory)
        XCTAssertEqual(nav.details, .ram)
        XCTAssertNil(nav.expanded)
        XCTAssertEqual(nav.token, 1)

        nav.apply(.agent(.agy))
        XCTAssertNil(nav.details)
        XCTAssertEqual(nav.expanded, .agy)
        XCTAssertEqual(nav.token, 2)

        nav.apply(.summary)
        XCTAssertNil(nav.details)
        XCTAssertNil(nav.expanded)
        XCTAssertEqual(nav.token, 3)
    }
}
