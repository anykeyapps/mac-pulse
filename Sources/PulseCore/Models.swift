import Foundation

public enum PulseConstants {
    public static let historyWindow: TimeInterval = 900
    public static let swapDeltaWindow: TimeInterval = 300
    public static let claudeLifetime: TimeInterval = 86_400
    public static let idleThreshold: TimeInterval = 900
    public static let discoveryInterval: TimeInterval = 900
    public static let widgetSystemLifetime: TimeInterval = 1800
    public static let shortWindowSeconds = 18_000
    public static let weeklyWindowSeconds = 604_800
    public static let swapThresholdMB = 500
    public static let swapThresholdBytes = Double(swapThresholdMB * 1_048_576)
    public static let widgetKind = "MacPulse"
    public static let preferencesKey = "prefs1"
    public static let claudeReadingKey = "claude1"
    public static let activeAlertsKey = "active"
    public static let languageKey = "language"
}

public enum SourceState: String, Codable, Sendable {
    case missing, current, stale, offline, timeout, unsupported, waiting, restricted
}

public struct Observed<Value: Codable & Equatable & Sendable>: Codable, Equatable, Sendable {
    public private(set) var value: Value?
    public private(set) var measured: Date?
    public private(set) var attempt: Date?
    public private(set) var state: SourceState = .missing

    public init(
        value: Value? = nil, measured: Date? = nil, attempt: Date? = nil, state: SourceState = .missing
    ) {
        self.value = value
        self.measured = measured
        self.attempt = attempt
        self.state = state
    }

    public mutating func record(_ new: Value, at time: Date) {
        value = new
        measured = time
        attempt = time
        state = .current
    }

    public mutating func fail(_ reason: SourceState, at time: Date) {
        state = reason
        attempt = time
    }

    public func status(at time: Date, lifetime: TimeInterval) -> SourceState {
        guard state == .current, let measured else { return state }
        return time.timeIntervalSince(measured) >= lifetime ? .stale : .current
    }

    public func map<T: Codable & Equatable & Sendable>(_ transform: (Value) -> T) -> Observed<T> {
        Observed<T>(value: value.map(transform), measured: measured, attempt: attempt, state: state)
    }
}

public struct QuotaWindow: Codable, Equatable, Sendable {
    public let seconds: Int?
    public let label: String?
    public let remaining: Double
    public let unit: String
    public let reset: Date?
    public var weekly: Bool { seconds == PulseConstants.weeklyWindowSeconds }

    public init?(minutes: Int, used: Double, reset: Date? = nil) {
        guard (1...Int.max / 60).contains(minutes), (0...100).contains(used) else { return nil }
        self.init(seconds: minutes * 60, remaining: 100 - used, reset: reset)
    }

    public init?(
        seconds: Int? = nil, label: String? = nil, remaining: Double, unit: String = "%", reset: Date? = nil
    ) {
        guard remaining.isFinite, remaining >= 0, !unit.isEmpty, unit != "%" || remaining <= 100,
            seconds.map({ $0 > 0 }) ?? (label?.isEmpty == false)
        else { return nil }
        self.seconds = seconds
        self.label = label
        self.remaining = remaining
        self.unit = unit
        self.reset = reset
    }

    public var used: Double? { unit == "%" ? 100 - remaining : nil }
    public func expired(_ now: Date) -> Bool { reset.map { now >= $0 } ?? false }
}

public enum Provider: String, CaseIterable, Codable, Hashable, Sendable {
    case codex = "Codex"
    case agy = "Antigravity"
    case claude = "Claude Code"
}

public enum SystemMetric: String, Codable, Sendable, CaseIterable {
    case ram, swap, cpu, temperature, pressure, thermal, swapDelta, swapRate
}

public enum MetricID: Codable, Hashable, Sendable {
    case system(SystemMetric)
    case quota(Provider, group: String, period: String)
}

public enum Pressure: Int, Codable, Sendable {
    case normal = 1
    case warning = 2
    case critical = 4
    public init?(code: Int) { self.init(rawValue: code) }

    public static func gauge(_ pressure: Pressure?) -> String {
        switch pressure {
        case .normal: "gauge.with.dots.needle.0percent"
        case .warning: "gauge.with.dots.needle.50percent"
        case .critical: "gauge.with.dots.needle.100percent"
        case nil: "gauge.with.dots.needle.bottom.50percent"
        }
    }
}

public enum Heat: Int, Codable, Sendable {
    case nominal, fair, serious, critical
}

public struct Power: Equatable, Codable, Sendable {
    public var builtIn: Bool
    public var battery: Bool
    public var charge: Int?

    public init(builtIn: Bool = false, battery: Bool = false, charge: Int? = nil) {
        self.builtIn = builtIn
        self.battery = battery
        self.charge = charge
    }
}

public struct SystemSnapshot: Sendable, Codable, Equatable {
    public var total: UInt64
    public var allocatedSwap: UInt64?
    public var values: [SystemMetric: Observed<Double>] = [:]
    public init(total: UInt64) { self.total = total }

    public subscript(_ id: SystemMetric) -> Observed<Double> {
        get { values[id] ?? Observed() }
        set { values[id] = newValue }
    }

    public var pressure: Pressure? {
        guard self[.pressure].state == .current else { return nil }
        return self[.pressure].value.flatMap(Int.init(exactly:)).flatMap(Pressure.init(rawValue:))
    }

    public var heat: Heat? {
        self[.thermal].value.flatMap(Int.init(exactly:)).flatMap(Heat.init(rawValue:))
    }

    public func fresh(_ key: SystemMetric, _ now: Date, _ lifetime: Double) -> Double? {
        let observation = self[key]
        return observation.status(at: now, lifetime: lifetime) == .current ? observation.value : nil
    }
}

public struct AgentReading: Codable, Sendable, Equatable, Identifiable {
    public let id: Provider
    public var group: String
    public var data: Observed<[QuotaWindow]>

    public init(_ id: Provider, group: String = "", data: Observed<[QuotaWindow]> = Observed()) {
        self.id = id
        self.group = group
        self.data = data
    }

    public func windows(at now: Date) -> [QuotaWindow] { data.value?.filter { !$0.expired(now) } ?? [] }

    public func status(at now: Date, interval: Double) -> SourceState {
        if data.value?.isEmpty == false, windows(at: now).isEmpty { return .waiting }
        return data.status(at: now, lifetime: id == .claude ? PulseConstants.claudeLifetime : 2 * interval)
    }
}

public struct QuotaGroup: Codable, Sendable, Equatable, Identifiable {
    public var id: String { name }
    public let name: String
    public let windows: [QuotaWindow]

    public init(name: String, windows: [QuotaWindow]) {
        self.name = name
        self.windows = windows
    }
}

/// Multi-group quota snapshot for a single provider, projecting deterministically
/// to either all groups (for multi-group panel display) or a single selected group
/// (for the menu bar, widgets, and alerts).
public struct ProviderReading: Codable, Sendable, Equatable, Identifiable {
    public let id: Provider
    public private(set) var groups = Observed<[QuotaGroup]>()

    public init(_ id: Provider) {
        self.id = id
    }

    /// Alphabetical list of available group names for settings pickers.
    public var availableGroups: [String] {
        (groups.value?.map(\.name) ?? []).sorted()
    }

    public var hasGroups: Bool {
        groups.value?.isEmpty == false
    }

    public mutating func record(_ rawGroups: [String: [QuotaWindow]], at date: Date) {
        let ordered = Self.orderedGroupNames(for: id, keys: Array(rawGroups.keys))
        groups.record(ordered.map { QuotaGroup(name: $0, windows: rawGroups[$0] ?? []) }, at: date)
    }

    public mutating func fail(_ reason: SourceState, at date: Date) {
        groups.fail(reason, at: date)
    }

    public func selectedReading(preferredGroup: String?) -> AgentReading {
        guard let list = groups.value, !list.isEmpty else {
            return AgentReading(id, group: "", data: groups.map { _ in [] })
        }
        let chosen =
            preferredGroup.flatMap { preferred in list.first { $0.name == preferred } }
            ?? list[0]
        return AgentReading(id, group: chosen.name, data: groups.map { _ in chosen.windows })
    }

    public var allReadings: [AgentReading] {
        guard let list = groups.value, !list.isEmpty else {
            return [selectedReading(preferredGroup: nil)]
        }
        return list.map { group in
            AgentReading(id, group: group.name, data: groups.map { _ in group.windows })
        }
    }

    public func panelReadings(preferredGroup: String?) -> [AgentReading] {
        id == .agy ? allReadings : [selectedReading(preferredGroup: preferredGroup)]
    }

    private static func orderedGroupNames(for provider: Provider, keys: [String]) -> [String] {
        let sorted = keys.sorted()
        let preferred: String? =
            switch provider {
            case .agy: ["Gemini Models", "Gemini"].first { keys.contains($0) }
            case .codex: keys.contains("codex") ? "codex" : nil
            case .claude: nil
            }
        guard let preferred else { return sorted }
        return [preferred] + sorted.filter { $0 != preferred }
    }
}

/// Sanitized persistence container for the last passive Claude Code reading.
/// Stores only timestamp and quota windows; never stores account identifiers or paths.
public struct ClaudeCache: Codable, Equatable, Sendable {
    public let measured: Date
    public let windows: [QuotaWindow]

    public init?(measured: Date, windows: [QuotaWindow]) {
        let validated = windows.compactMap {
            QuotaWindow(
                seconds: $0.seconds, label: $0.label, remaining: $0.remaining, unit: $0.unit, reset: $0.reset)
        }
        guard validated.count == windows.count, !validated.isEmpty else { return nil }
        self.measured = measured
        self.windows = validated
    }

    public func isValid(at now: Date) -> Bool {
        measured <= now + 60
            && now.timeIntervalSince(measured) < PulseConstants.claudeLifetime
            && windows.contains { !$0.expired(now) }
    }

    public func save(_ defaults: UserDefaults) {
        defaults.set(try? JSONEncoder().encode(self), forKey: PulseConstants.claudeReadingKey)
    }

    public static func clear(_ defaults: UserDefaults) {
        defaults.removeObject(forKey: PulseConstants.claudeReadingKey)
    }

    public static func load(_ defaults: UserDefaults, at now: Date) -> Self? {
        guard let data = defaults.data(forKey: PulseConstants.claudeReadingKey) else { return nil }
        guard
            let decoded = try? JSONDecoder().decode(Self.self, from: data),
            let sanitized = Self(measured: decoded.measured, windows: decoded.windows),
            sanitized.isValid(at: now)
        else {
            clear(defaults)
            return nil
        }
        return sanitized
    }
}
