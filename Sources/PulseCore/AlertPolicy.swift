import Foundation

public struct AlertSettings: Sendable, Codable, Equatable {
    public var enabled = false, early = true, threshold = 90
    public init() {}
}
public enum Alert: String, Codable, Sendable { case warning, critical }
public struct AlertPolicy: Sendable, Codable, Equatable {
    public init() {}
    private struct Active: Codable, Equatable, Sendable {
        var warned = false, critical = false
        var reset: Date?
    }
    private var active = [MetricID: Active]()
    public mutating func clear(_ provider: Provider) {
        active = active.filter { key, _ in
            if case .quota(let p, _, _) = key { return p != provider }
            return true
        }
    }
    public mutating func check(
        _ key: MetricID, used: Double?, critical: Bool?, config: AlertSettings, reset: Date? = nil
    ) -> Alert? {
        guard config.enabled else {
            active[key] = nil
            return nil
        }
        var state = active[key] ?? Active()
        if let reset {
            if let previous = state.reset, previous != reset { state = Active() }
            state.reset = reset
        }
        var result: Alert?
        if let used {
            let above = used >= Double(config.threshold) && config.early
            if above && !state.warned && !state.critical { result = .warning }
            state.warned = above
        }
        if let critical {
            if critical && !state.critical { result = .critical }
            state.critical = critical
        }
        active[key] = state.warned || state.critical ? state : nil
        return result
    }
}
