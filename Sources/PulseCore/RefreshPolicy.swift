import Foundation

public struct RefreshPolicy: Sendable {
    public var panel = false, save = false, hasBattery = false, onBattery = false, displays = true,
        remote = false
    public var memoryAlerts = false, quotaAlerts = false, menu = true, widgetCount = 0
    public var idle = 0.0, activeMinutes = 5.0, idleMinutes = 15.0, background = 5.0, opened = 2.0
    public init() {}
    public var saving: Bool { hasBattery && onBattery && save }
    public var system: Double { panel ? max(opened, saving ? 5 : 2) : max(background, saving ? 15 : 2) }
    public var quota: Double {
        idle >= PulseConstants.idleThreshold
            ? max(idleMinutes * 60, saving ? 1800 : 60)
            : max(activeMinutes * 60, saving ? 300 : 60)
    }
    public var widget: Double { saving ? 600 : 300 }
    public var sensor: Double { saving ? 30 : 10 }
    public var visible: Bool { displays || remote }
    public var needSystem: Bool { memoryAlerts || (visible && (panel || menu)) }
    // A widget without a live viewer still needs the previous CPU and swap counters.
    public var samplingPeriod: Double? {
        if needSystem { return system }
        return visible && widgetCount > 0 ? widget : nil
    }
    public var needQuotas: Bool { visible || quotaAlerts }
    public func publicationDue(now: Double, last: Double) -> Bool {
        visible && widgetCount > 0 && now - last >= widget
    }
}
public struct Job: Sendable {
    private var generation = 0
    private var failures = 0
    private var restrictedUntil = 0.0
    private var last = -Double.infinity
    public private(set) var busy = false
    public init() {}
    public func canRetry(at time: Double) -> Bool { !busy && time >= restrictedUntil }
    public mutating func begin(at time: Double, interval: Double, manual: Bool = false, enabled: Bool = true)
        -> Int?
    {
        guard enabled, canRetry(at: time), manual || time >= due(interval) else { return nil }
        busy = true
        generation &+= 1
        return generation
    }
    public func due(_ interval: Double) -> Double {
        max(restrictedUntil, last + max(interval, Double(failures) * 600))
    }
    public mutating func finish(_ token: Int, success: Bool, at time: Double, retryAfter: Double = 0) -> Bool {
        guard busy, generation == token else { return false }
        failures = success ? 0 : min(3, failures + 1)
        busy = false
        last = time
        restrictedUntil = time + retryAfter
        return true
    }
    public mutating func invalidate() {
        generation &+= 1
        busy = false
        failures = 0
        last = -.infinity
    }
}
extension RefreshPolicy {
    public func nextWake(elapsed: Double, filter: Bool, hasAgents: Bool) -> Double {
        // Do not keep a short heartbeat just to check the clock.
        var delay = hasAgents || !displays ? 60.0 : 300.0
        if visible && filter && hasAgents { delay = 5 }
        if needSystem { delay = min(delay, max(0.25, system - elapsed)) }
        return delay
    }
}
