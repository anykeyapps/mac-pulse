import Darwin
import Foundation
import PulseCore
import PulseSources
import ServiceManagement
import WidgetKit

enum LaunchAtLoginStatus: Equatable, Sendable {
    case enabled
    case disabled
    case requiresApproval

    static func from(_ status: SMAppService.Status) -> Self {
        switch status {
        case .enabled: .enabled
        case .requiresApproval: .requiresApproval
        default: .disabled
        }
    }
}

struct ClaudeStreamSubscription {
    let cancel: () -> Void
}

struct SystemSampleResult: Sendable {
    let snapshot: SystemSnapshot
    let history: [SystemMetric: History]
}

private actor LiveSystemSampler {
    private var reader = SystemReader()
    func sample(period: Double, temperature: Bool, interrupted: Bool) -> SystemSampleResult {
        if interrupted { reader.interrupt() }
        reader.read(period: period, temperature: temperature)
        return SystemSampleResult(snapshot: reader.snapshot, history: reader.history)
    }
}

@MainActor
struct AppEnvironment {
    var isLive: Bool
    var defaults: UserDefaults
    var now: () -> Date
    var uptime: () -> TimeInterval
    var idleSeconds: () -> TimeInterval
    var sampleSystem: (_ period: Double, _ temperature: Bool, _ interrupted: Bool) async -> SystemSampleResult
    var inspectAgent: (Provider) async -> AgentInspection
    var fetchAgent: (Provider) async throws -> Groups
    var executableForAgent: (Provider) -> URL?
    var cancelAgentRequests: () -> Void
    var shutdownAgents: () -> Void
    var activeSessions: () async -> Set<Provider>
    var readPower: () -> Power
    var queryWidgetCount: (() async -> Int?)?
    var isClaudeBridgeEnabled: () -> Bool
    var enableClaudeBridge: (_ consent: Bool, _ tool: URL) throws -> Void
    var disableClaudeBridge: () throws -> Void
    var listenClaude: ((@escaping @Sendable (ClaudeEvent) -> Void) -> ClaudeStreamSubscription?)?
    var refreshClaudeBridgeHelper: ((URL) throws -> Void)? = nil
    var notificationAccess: NotificationAccess
    var sendNotification: (_ body: String, _ route: AppRoute) -> Void
    var clearNotifications: ([String]) -> Void
    var launchAtLoginStatus: () -> LaunchAtLoginStatus
    var setLaunchAtLogin: (Bool) async throws -> LaunchAtLoginStatus
    var setGlobalHotkey: (Hotkey?) -> Bool = { _ in true }
    var suspendGlobalHotkey: (Bool) -> Void = { _ in }

    static func live(
        defaults: UserDefaults = .standard,
        client: AgentClient = AgentClient(),
        notices: Notifications,
        hotkeys: GlobalHotkeyCenter? = nil,
        enableExternalIntegrations: Bool = true
    ) -> Self {
        let sampler = LiveSystemSampler()
        let profile = ClaudeProfile()
        let supportsWidgets = enableExternalIntegrations && SharedGroup.url != nil
        return Self(
            isLive: true,
            defaults: defaults,
            now: { Date() },
            uptime: { Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1_000_000_000 },
            idleSeconds: { HardwareObserver.currentIdleSeconds() },
            sampleSystem: { period, sensor, interrupted in
                await sampler.sample(period: period, temperature: sensor, interrupted: interrupted)
            },
            inspectAgent: { provider in await client.inspectAsync(provider) },
            fetchAgent: { provider in try await client.fetchAsync(provider) },
            executableForAgent: { provider in client.executable(provider) },
            cancelAgentRequests: { client.cancel() },
            shutdownAgents: { client.shutdown() },
            activeSessions: {
                await Task.detached {
                    Sessions.active(executables: client.executables()) ?? []
                }.value
            },
            readPower: { Power.current() },
            queryWidgetCount: supportsWidgets
                ? {
                    await withCheckedContinuation { continuation in
                        WidgetCenter.shared.getCurrentConfigurations { result in
                            continuation.resume(returning: try? result.get().count)
                        }
                    }
                } : nil,
            isClaudeBridgeEnabled: { enableExternalIntegrations && profile.enabled },
            enableClaudeBridge: { consent, tool in
                guard enableExternalIntegrations else { return }
                try profile.enable(consent: consent, tool: tool)
            },
            disableClaudeBridge: {
                guard enableExternalIntegrations else { return }
                try profile.disable()
            },
            listenClaude: enableExternalIntegrations
                ? { receive in
                    guard let source = profile.listen(receive) else { return nil }
                    return ClaudeStreamSubscription { source.cancel() }
                } : nil,
            refreshClaudeBridgeHelper: enableExternalIntegrations
                ? { tool in try profile.refreshHelperIfNeeded(tool: tool) } : nil,
            notificationAccess: enableExternalIntegrations
                ? NotificationAccess() : NotificationAccess(preview: .notDetermined),
            sendNotification: { body, route in
                guard enableExternalIntegrations else { return }
                notices.send(body, route: route)
            },
            clearNotifications: { ids in
                guard enableExternalIntegrations else { return }
                notices.clear(ids)
            },
            launchAtLoginStatus: {
                enableExternalIntegrations ? .from(SMAppService.mainApp.status) : .disabled
            },
            setLaunchAtLogin: { on in
                guard enableExternalIntegrations else { return .disabled }
                if on {
                    try SMAppService.mainApp.register()
                } else {
                    try await SMAppService.mainApp.unregister()
                }
                return .from(SMAppService.mainApp.status)
            },
            setGlobalHotkey: { hotkey in
                guard enableExternalIntegrations, let hotkeys else { return true }
                return hotkeys.register(hotkey)
            },
            suspendGlobalHotkey: { suspended in
                guard enableExternalIntegrations else { return }
                hotkeys?.setSuspended(suspended)
            }
        )
    }

    static func demo(defaults: UserDefaults) -> Self {
        Self(
            isLive: false,
            defaults: defaults,
            now: { Date() },
            uptime: { ProcessInfo.processInfo.systemUptime },
            idleSeconds: { 0 },
            sampleSystem: { _, _, _ in
                SystemSampleResult(
                    snapshot: SystemSnapshot(total: ProcessInfo.processInfo.physicalMemory), history: [:])
            },
            inspectAgent: { _ in AgentInspection(status: .missing) },
            fetchAgent: { _ in throw AgentFailure.unavailable },
            executableForAgent: { _ in nil },
            cancelAgentRequests: {},
            shutdownAgents: {},
            activeSessions: { [] },
            readPower: { Power() },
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
    }
}
