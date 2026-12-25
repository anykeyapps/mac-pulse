import Foundation
import Observation
import PulseCore
import PulseSources

@Observable
@MainActor
final class Coordinator {
    let environment: AppEnvironment
    let notices: Notifications
    let system = SystemMonitor()
    let agents = AgentMonitor()
    private let alertCoordinator: AlertCoordinator
    private let hardware = HardwareObserver()

    var prefs: Preferences { didSet { if prefs != oldValue { changed(oldValue) } } }
    var policy = RefreshPolicy()
    var power = Power() { didSet { if power != oldValue { configurePolicy() } } }

    var render: (() -> Void)?
    var publish: ((Bool) -> Void)?
    var checkRelease: (() -> Void)?

    var exampleTime: Date?
    var displayTime: Date { exampleTime ?? environment.now() }
    var defaults: UserDefaults { environment.defaults }
    var demo: Bool { !environment.isLive }
    var access: NotificationAccess { environment.notificationAccess }
    var alerts: AlertPolicy { alertCoordinator.policy }
    var l: Language { Language(prefs.language) }
    var uptime: Double { environment.uptime() }

    // Forwarded observable domain surfaces for views and tests
    var mac: SystemSnapshot {
        get { system.snapshot }
        set { system.snapshot = newValue }
    }
    var history: [SystemMetric: History] {
        get { system.history }
        set { system.history = newValue }
    }
    var authorized: Set<Provider> {
        get { agents.authorized }
        set { agents.authorized = newValue }
    }
    var logins: [Provider: Login] { agents.logins }
    var installed: [Provider] { agents.installed }
    var sessions: Set<Provider> {
        get { agents.sessions }
        set { agents.sessions = newValue }
    }
    var jobs: [Provider: Job] {
        get { agents.jobs }
        set { agents.jobs = newValue }
    }
    var finding: Bool { agents.finding }
    var bridge: Bool { agents.bridge }
    var readings: [Provider: AgentReading] { agents.readings(preferredGroups: prefs.groups) }
    var groups: [Provider: [String]] { agents.groups }
    var visible: [AgentReading] {
        agents.visible(disabled: prefs.disabled, runningOnly: prefs.runningOnly, preferredGroups: prefs.groups)
    }

    private var timer: Timer?
    private var sleeping = false
    private var stopped = false
    private var lastWidgetsUptime = -Double.infinity
    private var lastPublicationUptime = -Double.infinity
    private(set) var hotkeyRegistrationFailed = false
    private(set) var isRecordingHotkey = false

    var isBenchmarkIsolated: Bool {
        environment.executableForAgent(.codex)?.deletingLastPathComponent().lastPathComponent == "Fixtures"
            && environment.executableForAgent(.agy)?.deletingLastPathComponent().lastPathComponent == "Fixtures"
            && environment.executableForAgent(.claude) == nil
    }

    convenience init(defaults: UserDefaults = .standard, demo: Bool = false) {
        let notices = Notifications()
        let env = demo ? AppEnvironment.demo(defaults: defaults) : .live(defaults: defaults, notices: notices)
        self.init(environment: env, notices: notices)
    }

    init(environment: AppEnvironment, notices: Notifications = Notifications()) {
        self.environment = environment
        self.notices = notices
        self.alertCoordinator = AlertCoordinator(defaults: environment.defaults)
        self.prefs = Preferences.load(environment.defaults)
        configurePolicy()
    }

    func signInHint(_ provider: Provider) -> String? {
        agents.signInHint(provider, language: l)
    }

    func panelGroups(for item: AgentReading) -> [AgentReading] {
        agents.panelGroups(for: item, preferredGroups: prefs.groups)
    }

    // MARK: - Lifecycle and hardware events

    func start(observeAppActivation: Bool = true) {
        guard environment.isLive else {
            render?()
            return
        }
        if observeAppActivation {
            notices.center.delegate = notices
            permissions()
        }
        hotkeyRegistrationFailed = !environment.setGlobalHotkey(prefs.hotkey)
        powerChanged()
        hardware.start(includeAppActivation: observeAppActivation) { [weak self] event in
            self?.handleHardwareEvent(event)
        }
        listen()
        tick()
    }

    func stop() {
        stopped = true
        isRecordingHotkey = false
        timer?.invalidate()
        timer = nil
        _ = environment.setGlobalHotkey(nil)
        hardware.stop()
        agents.stop()
        environment.shutdownAgents()
        if environment.isLive {
            recordPublication(stopped: true)
        }
    }

    func permissions(request: Bool = false) {
        guard environment.isLive else { return }
        Task { await access.refresh(request: request) }
    }

    func launchAtLoginStatus() -> LaunchAtLoginStatus {
        environment.launchAtLoginStatus()
    }

    func setLaunchAtLogin(_ enabled: Bool) async throws -> LaunchAtLoginStatus {
        try await environment.setLaunchAtLogin(enabled)
    }

    func setClaudeBridge(enabled: Bool) throws {
        guard environment.isLive else { return }
        defer { listen() }
        if enabled {
            guard let tool = Bundle.main.url(forAuxiliaryExecutable: "ClaudeBridge") else {
                throw BridgeError.incompatible
            }
            try environment.enableClaudeBridge(true, tool)
        } else if environment.isClaudeBridgeEnabled() {
            try environment.disableClaudeBridge()
        }
    }

    func syncClaudeBridgeStatus() {
        guard environment.isLive, bridge != environment.isClaudeBridgeEnabled() else { return }
        listen()
    }

    func listen() {
        if environment.isLive, environment.isClaudeBridgeEnabled(),
            let tool = Bundle.main.url(forAuxiliaryExecutable: "ClaudeBridge")
        {
            try? environment.refreshClaudeBridgeHelper?(tool)
        }
        let wasConnected = bridge
        agents.listenClaude(
            environment: environment,
            isActive: { [weak self] in self?.stopped == false },
            isTrackingClaude: { [weak self] in self?.tracking(.claude) == true },
            onDisconnected: { [weak self] in
                self?.reset(.claude)
                self?.refresh(true)
            },
            onEvent: { [weak self] event in
                self?.accept(.claude, ["": event.windows], at: event.date)
            }
        )
        if !wasConnected && bridge {
            if environment.isLive, !prefs.disabled.contains(.claude),
                let cached = ClaudeCache.load(environment.defaults, at: environment.now())
            {
                agents.restoreClaude(cached)
            }
            refresh(true)
        } else if !bridge && environment.isLive {
            ClaudeCache.clear(environment.defaults)
        }
    }

    private func handleHardwareEvent(_ event: HardwareEvent) {
        switch event {
        case .appBecameActive:
            permissions()
            syncClaudeBridgeStatus()
        case .powerChanged:
            powerChanged()
        case .thermalChanged(let state):
            system.recordThermal(state, at: environment.now())
            refresh(true)
        case .memoryPressureChanged(let level):
            system.recordPressure(level, at: environment.now())
            alertCoordinator.evaluateMemory(
                snapshot: mac, eventOnly: true, config: prefs.memory, language: l, environment: environment)
            refresh(true)
        case .willSleep:
            sleeping = true
            timer?.invalidate()
            timer = nil
            system.interruptForSleep()
            environment.cancelAgentRequests()
        case .didWake:
            sleeping = false
            powerChanged()
            lastWidgetsUptime = -.infinity
            system.resetAfterWake(keepSensors: false)
            agents.invalidateAfterWake()
            tick()
        case .screensDidSleep:
            policy.displays = false
            system.resetAfterWake()
            agents.resetSessionSchedule()
            tick()
        case .screensDidWake:
            policy.displays = true
            system.resetAfterWake()
            agents.resetSessionSchedule()
            tick()
        }
    }

    private func powerChanged() {
        let before = policy.saving
        power = environment.readPower()
        configurePolicy()
        if before != policy.saving {
            schedule()
            refresh(true)
        }
    }

    // MARK: - Preferences and panel state

    private func configurePolicy() {
        var next = policy
        next.save = prefs.saving
        next.hasBattery = power.builtIn
        next.onBattery = power.battery
        next.background = prefs.background
        next.opened = prefs.opened
        next.activeMinutes = prefs.active
        next.idleMinutes = prefs.idle
        next.memoryAlerts = prefs.memory.enabled
        next.quotaAlerts = prefs.quota.enabled
        next.menu = !prefs.menu.shown.isDisjoint(with: [.ram, .swap, .cpu, .temperature, .pressure])
        policy = next
    }

    private func changed(_ previous: Preferences) {
        if environment.isLive { prefs.save(environment.defaults) }
        if (!previous.memory.enabled && prefs.memory.enabled)
            || (!previous.quota.enabled && prefs.quota.enabled)
        {
            permissions(request: true)
        }
        if previous.hotkey != prefs.hotkey, environment.isLive {
            hotkeyRegistrationFailed = !environment.setGlobalHotkey(prefs.hotkey)
        }
        configurePolicy()
        if previous.runningOnly != prefs.runningOnly {
            agents.resetSessionSchedule(clearSessions: true)
            if prefs.runningOnly && environment.isLive {
                updateSessions()
            }
        }
        for provider in Provider.allCases
        where previous.disabled.contains(provider) != prefs.disabled.contains(provider)
            || previous.groups[provider] != prefs.groups[provider]
        {
            let disabledUnchanged = previous.disabled.contains(provider) == prefs.disabled.contains(provider)
            if disabledUnchanged, tracking(provider), agents.providers[provider]?.hasGroups == true {
                // Multi-group providers switch locally without wiping cached observations.
                continue
            }
            reset(provider)
            if tracking(provider) { enqueue(provider, manual: true) }
        }
        refresh(true)
        if environment.isLive { schedule() }
    }

    func setHotkeyRecording(_ recording: Bool) {
        guard isRecordingHotkey != recording else { return }
        isRecordingHotkey = recording
        guard environment.isLive else { return }
        environment.suspendGlobalHotkey(recording)
    }

    func panel(_ open: Bool) {
        policy.panel = open
        guard environment.isLive else { return }
        if open { sample() }
        schedule()
    }

    // MARK: - Shared scheduler

    private func schedule() {
        timer?.invalidate()
        timer = nil
        guard environment.isLive, !sleeping, !stopped else { return }
        let delay = policy.nextWake(
            elapsed: uptime - system.lastSampleUptime, filter: prefs.runningOnly,
            hasAgents: !authorized.isEmpty)
        let nextTimer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        nextTimer.tolerance = min(1, delay * 0.1)
        RunLoop.main.add(nextTimer, forMode: .common)
        timer = nextTimer
    }

    func tick() {
        guard !sleeping, !stopped, environment.isLive else { return }
        let now = uptime
        let idle = environment.idleSeconds()
        if (idle >= PulseConstants.idleThreshold) != (policy.idle >= PulseConstants.idleThreshold) {
            policy.idle = idle
            refresh(true)
        }
        let remote = !policy.displays && idle < 30
        if remote != policy.remote { policy.remote = remote }

        if let queryWidgets = environment.queryWidgetCount,
            now - lastWidgetsUptime >= 300, policy.visible
        {
            lastWidgetsUptime = now
            Task {
                guard let count = await queryWidgets(), !stopped else { return }
                let added = count > policy.widgetCount
                policy.widgetCount = count
                if added {
                    system.resetWidgetSampleSchedule()
                    sample()
                }
            }
        }

        let due = policy.publicationDue(now: now, last: system.lastWidgetSampleUptime)
        if (policy.needSystem && now - system.lastSampleUptime >= policy.system - 0.05) || due {
            sample()
        } else if policy.samplingPeriod == nil {
            system.markSamplingPaused()
        }

        if policy.needQuotas {
            if prefs.runningOnly && !authorized.isEmpty && policy.visible
                && now - agents.lastSessionsUptime >= 5
            {
                updateSessions()
            }
            if now - agents.lastDiscoveryUptime >= max(PulseConstants.discoveryInterval, policy.quota) {
                find()
            } else if !finding {
                for provider in Provider.allCases { enqueue(provider, manual: false) }
            }
        }

        if mac[.ram].attempt != nil || !policy.needSystem { checkRelease?() }
        if !policy.needSystem && policy.visible { render?() }
        schedule()
    }

    private func updateSessions() {
        agents.updateSessions(
            environment: environment,
            isRunningFilterActive: { [weak self] in
                guard let self else { return false }
                return !self.stopped && self.prefs.runningOnly
            },
            onChanged: { [weak self] in self?.refresh(true) }
        )
    }

    private func sample() {
        guard !sleeping, !stopped else { return }
        Task {
            guard
                let outcome = await system.sample(
                    policy: policy,
                    menuShowsTemperature: prefs.menu.shown.contains(.temperature),
                    isStopped: { [weak self] in
                        guard let self else { return true }
                        return self.stopped || self.sleeping
                    },
                    environment: environment
                )
            else { return }

            alertCoordinator.evaluateMemory(
                snapshot: mac, eventOnly: false, config: prefs.memory, language: l, environment: environment)
            refresh(outcome.importantChange)
            if outcome.firstAttemptCompleted { checkRelease?() }
        }
    }

    func recordPublicationCalled() {
        lastPublicationUptime = uptime
    }

    private func recordPublication(stopped: Bool) {
        publish?(stopped)
    }

    func refresh(_ important: Bool) {
        if policy.visible { render?() }
        if important && environment.isLive {
            recordPublication(stopped: false)
        }
    }

    // MARK: - Agent discovery and requests

    func tracking(_ provider: Provider) -> Bool {
        agents.tracking(provider, disabled: prefs.disabled)
    }

    func canRetry(_ provider: Provider) -> Bool {
        agents.canRetry(provider, disabled: prefs.disabled, at: uptime)
    }

    var canRefreshQuotas: Bool {
        agents.canRefreshQuotas(disabled: prefs.disabled, at: uptime)
    }

    func find() {
        guard environment.isLive, agents.beginFind(at: uptime) else { return }
        drain()
    }

    func retry(_ provider: Provider? = nil) {
        for candidate in Provider.allCases where provider == nil || provider == candidate {
            enqueue(candidate, manual: true)
        }
    }

    private func enqueue(_ provider: Provider, manual: Bool) {
        guard environment.isLive else { return }
        if agents.enqueue(
            provider, manual: manual, quotaInterval: policy.quota, disabled: prefs.disabled, at: uptime)
        {
            drain()
        }
    }

    private func reset(_ provider: Provider) {
        let hadData = agents.reset(provider)
        if provider == .claude && environment.isLive {
            ClaudeCache.clear(environment.defaults)
        }
        alertCoordinator.clear(provider, hadData: hadData, environment: environment)
    }

    func discovered(_ provider: Provider, _ status: Login, _ url: URL?, account: Int? = nil) {
        let outcome = agents.applyDiscovery(provider, status: status, executable: url, account: account)
        if outcome.resetOccurred {
            if provider == .claude && environment.isLive {
                ClaudeCache.clear(environment.defaults)
            }
            alertCoordinator.clear(provider, hadData: outcome.hadDataBeforeReset, environment: environment)
            refresh(true)
        }
        if outcome.shouldEnqueue {
            enqueue(provider, manual: false)
        }
    }

    private func drain() {
        agents.drainIfNeeded(
            environment: environment,
            canContinue: { [weak self] in
                guard let self else { return false }
                return !self.stopped && !self.sleeping
            },
            quotaInterval: { [weak self] in self?.policy.quota ?? 300 },
            isTracking: { [weak self] provider in self?.tracking(provider) == true },
            onDiscovered: { [weak self] provider, inspection in
                self?.discovered(
                    provider, inspection.status, inspection.executable, account: inspection.account)
            },
            onDiscoveryFinished: { [weak self] in
                self?.refresh(true)
                self?.schedule()
            },
            onFetched: { [weak self] provider, values, date in
                self?.accept(provider, values, at: date)
            },
            onFailed: { [weak self] provider, reason, date in
                self?.fail(provider, reason, at: date)
            }
        )
    }

    func fail(_ provider: Provider, _ reason: SourceState, at date: Date) {
        agents.recordFailure(provider, reason: reason, at: date)
        refresh(true)
    }

    func accept(_ provider: Provider, _ values: Groups, at date: Date) {
        let outcome = agents.recordSuccess(provider, values: values, preferredGroups: prefs.groups, at: date)
        if provider == .claude, environment.isLive, bridge, tracking(.claude),
            let windows = values[""], let cache = ClaudeCache(measured: date, windows: windows)
        {
            cache.save(environment.defaults)
        }
        let alerted = alertCoordinator.evaluateQuota(
            reading: outcome.current, at: date, config: prefs.quota, language: l, environment: environment)
        refresh(
            outcome.changed
                && (provider != .claude || outcome.previous == nil || alerted
                    || uptime - lastPublicationUptime >= 60)
        )
    }
}
