import Foundation
import Observation
import PulseCore
import PulseSources

@Observable
@MainActor
final class AgentMonitor {
    private(set) var providers = [Provider: ProviderReading]()
    var authorized = Set<Provider>()
    private(set) var logins = [Provider: Login]()
    var sessions = Set<Provider>()
    var jobs = [Provider: Job]()
    private(set) var finding = false
    private(set) var bridge = false
    private(set) var lastDiscoveryUptime = -Double.infinity
    private(set) var lastSessionsUptime = -Double.infinity

    private var queue: [Provider] = []
    private var draining = false
    private var streamID = 0
    private var stream: ClaudeStreamSubscription?
    private var currentRequest: Task<Void, Never>?
    private var identities = [Provider: URL]()
    private var accounts = [Provider: Int]()

    var installed: [Provider] {
        Provider.allCases.filter { authorized.contains($0) || logins[$0] != nil }
    }

    func signInHint(_ provider: Provider, language l: Language) -> String? {
        guard !authorized.contains(provider) else { return nil }
        return logins[provider] == .unknown ? l("Sign-in status unknown") : l("Sign in required")
    }

    func readings(preferredGroups: [Provider: String]) -> [Provider: AgentReading] {
        var result = [Provider: AgentReading]()
        for (provider, entry) in providers {
            result[provider] = entry.selectedReading(preferredGroup: preferredGroups[provider])
        }
        return result
    }

    var groups: [Provider: [String]] {
        var result = [Provider: [String]]()
        for (provider, entry) in providers where entry.groups.value != nil {
            result[provider] = entry.availableGroups
        }
        return result
    }

    func panelGroups(for item: AgentReading, preferredGroups: [Provider: String]) -> [AgentReading] {
        guard let entry = providers[item.id] else { return [item] }
        return entry.panelReadings(preferredGroup: preferredGroups[item.id])
    }

    func visible(
        disabled: Set<Provider>, runningOnly: Bool, preferredGroups: [Provider: String]
    ) -> [AgentReading] {
        Provider.allCases.compactMap { provider in
            guard authorized.contains(provider), !disabled.contains(provider),
                !runningOnly || sessions.contains(provider)
            else { return nil }
            if let entry = providers[provider] {
                return entry.selectedReading(preferredGroup: preferredGroups[provider])
            }
            if provider == .claude && bridge {
                return AgentReading(.claude, data: Observed(state: .waiting))
            }
            return nil
        }
    }

    func tracking(_ provider: Provider, disabled: Set<Provider>) -> Bool {
        authorized.contains(provider) && !disabled.contains(provider)
    }

    func canRetry(_ provider: Provider, disabled: Set<Provider>, at uptime: TimeInterval) -> Bool {
        provider != .claude && tracking(provider, disabled: disabled) && !queue.contains(provider)
            && jobs[provider]?.canRetry(at: uptime) != false
    }

    func canRefreshQuotas(disabled: Set<Provider>, at uptime: TimeInterval) -> Bool {
        Provider.allCases.contains { canRetry($0, disabled: disabled, at: uptime) }
    }

    func invalidateAfterWake() {
        lastDiscoveryUptime = -.infinity
        lastSessionsUptime = -.infinity
        for provider in Provider.allCases {
            jobs[provider]?.invalidate()
        }
    }

    func resetSessionSchedule(clearSessions: Bool = false) {
        if clearSessions { sessions = [] }
        lastSessionsUptime = -.infinity
    }

    func stop() {
        stream?.cancel()
        stream = nil
        currentRequest?.cancel()
        currentRequest = nil
    }

    @discardableResult
    func reset(_ provider: Provider) -> Bool {
        let hadData = providers[provider] != nil || authorized.contains(provider)
        providers[provider] = nil
        jobs[provider, default: Job()].invalidate()
        queue.removeAll { $0 == provider }
        return hadData
    }

    struct DiscoveryOutcome {
        let resetOccurred: Bool
        let hadDataBeforeReset: Bool
        let shouldEnqueue: Bool
    }

    func applyDiscovery(
        _ provider: Provider, status: Login, executable url: URL?, account: Int?
    ) -> DiscoveryOutcome {
        logins[provider] = status == .missing ? nil : status
        let switched = account != nil && accounts[provider] != nil && account != accounts[provider]
        var resetOccurred = false
        var hadData = false
        if switched || (identities[provider] != nil && identities[provider] != url) || status == .missing
            || status == .signedOut
        {
            hadData = reset(provider)
            authorized.remove(provider)
            accounts[provider] = nil
            resetOccurred = true
        }
        if let account { accounts[provider] = account }
        identities[provider] = url
        var shouldEnqueue = false
        if status == .authorized {
            authorized.insert(provider)
            shouldEnqueue = true
        }
        return DiscoveryOutcome(
            resetOccurred: resetOccurred,
            hadDataBeforeReset: hadData,
            shouldEnqueue: shouldEnqueue
        )
    }

    func recordFailure(_ provider: Provider, reason: SourceState, at date: Date) {
        var entry = providers[provider] ?? ProviderReading(provider)
        entry.fail(reason, at: date)
        providers[provider] = entry
    }

    struct AcceptanceOutcome {
        let previous: AgentReading?
        let current: AgentReading
        let changed: Bool
    }

    func recordSuccess(
        _ provider: Provider, values: Groups, preferredGroups: [Provider: String], at date: Date
    ) -> AcceptanceOutcome {
        let previous = providers[provider]?.selectedReading(preferredGroup: preferredGroups[provider])
        var entry = ProviderReading(provider)
        entry.record(values, at: date)
        providers[provider] = entry
        let current = entry.selectedReading(preferredGroup: preferredGroups[provider])
        let changed = previous?.data.value != current.data.value || previous?.data.state != .current
        return AcceptanceOutcome(previous: previous, current: current, changed: changed)
    }

    func restoreClaude(_ cache: ClaudeCache) {
        guard providers[.claude] == nil else { return }
        var entry = ProviderReading(.claude)
        entry.record(["": cache.windows], at: cache.measured)
        providers[.claude] = entry
    }

    func listenClaude(
        environment: AppEnvironment,
        isActive: @escaping @MainActor () -> Bool,
        isTrackingClaude: @escaping @MainActor () -> Bool,
        onDisconnected: () -> Void,
        onEvent: @escaping @MainActor (ClaudeEvent) -> Void
    ) {
        guard environment.isLive else { return }
        stream?.cancel()
        stream = nil
        let wasConnected = bridge
        bridge = environment.isClaudeBridgeEnabled()
        streamID &+= 1
        let expected = streamID
        if wasConnected && !bridge {
            onDisconnected()
        }
        guard bridge, let subscribe = environment.listenClaude else { return }
        stream = subscribe { [weak self] event in
            Task { @MainActor in
                guard let self, isActive(), isTrackingClaude(), self.bridge, self.streamID == expected else {
                    return
                }
                let lastMeasured = self.providers[.claude]?.groups.measured ?? .distantPast
                guard event.date > lastMeasured else { return }
                onEvent(event)
            }
        }
    }

    func updateSessions(
        environment: AppEnvironment,
        isRunningFilterActive: @escaping @MainActor () -> Bool,
        onChanged: @escaping @MainActor () -> Void
    ) {
        guard environment.isLive else { return }
        lastSessionsUptime = environment.uptime()
        Task {
            let active = await environment.activeSessions()
            guard isRunningFilterActive(), active != sessions else { return }
            sessions = active
            onChanged()
        }
    }

    func beginFind(at uptime: TimeInterval) -> Bool {
        guard !finding else { return false }
        finding = true
        lastDiscoveryUptime = uptime
        return true
    }

    func enqueue(
        _ provider: Provider, manual: Bool, quotaInterval: Double, disabled: Set<Provider>,
        at uptime: TimeInterval
    ) -> Bool {
        guard canRetry(provider, disabled: disabled, at: uptime) else { return false }
        if !manual, let job = jobs[provider], job.due(quotaInterval) > uptime { return false }
        queue.append(provider)
        return true
    }

    func drainIfNeeded(
        environment: AppEnvironment,
        canContinue: @escaping @MainActor () -> Bool,
        quotaInterval: @escaping @MainActor () -> Double,
        isTracking: @escaping @MainActor (Provider) -> Bool,
        onDiscovered: @escaping @MainActor (Provider, AgentInspection) -> Void,
        onDiscoveryFinished: @escaping @MainActor () -> Void,
        onFetched: @escaping @MainActor (Provider, Groups, Date) -> Void,
        onFailed: @escaping @MainActor (Provider, SourceState, Date) -> Void
    ) {
        guard environment.isLive, !draining else { return }
        draining = true
        currentRequest = Task {
            defer { draining = false }
            while canContinue() {
                if finding {
                    for provider in Provider.allCases {
                        guard canContinue() else { break }
                        let inspection = await environment.inspectAgent(provider)
                        guard canContinue() else { break }
                        onDiscovered(provider, inspection)
                    }
                    finding = false
                    if canContinue() {
                        onDiscoveryFinished()
                    }
                }
                guard !queue.isEmpty else { break }
                let provider = queue.removeFirst()
                let interval = quotaInterval()
                guard
                    let token = jobs[provider, default: Job()].begin(
                        at: environment.uptime(), interval: interval, manual: true,
                        enabled: isTracking(provider))
                else { continue }

                let result: Result<Groups, any Error>
                do {
                    result = .success(try await environment.fetchAgent(provider))
                } catch {
                    result = .failure(error)
                }

                guard canContinue(), isTracking(provider) else { continue }
                var delay = 0.0
                if case .failure(let error) = result, case .limited(let seconds) = error as? AgentFailure {
                    delay = seconds
                }
                guard
                    jobs[provider]?.finish(
                        token, success: (try? result.get()) != nil, at: environment.uptime(),
                        retryAfter: delay) == true
                else { continue }

                switch result {
                case .success(let groups):
                    onFetched(provider, groups, environment.now())
                case .failure(let error):
                    if error as? AgentFailure == .unavailable {
                        onDiscovered(provider, AgentInspection(status: .missing))
                        continue
                    }
                    let reason = error as? AgentFailure
                    let state: SourceState =
                        delay > 0
                        ? .restricted
                        : reason == .timeout ? .timeout : reason == .malformed ? .unsupported : .offline
                    onFailed(provider, state, environment.now())
                }
            }
        }
    }
}
