import Foundation

public struct MenuGroup: Equatable, Sendable {
    public var key: MenuMetric
    public var value: String
    public var speech: String
    public var alpha: Double
    public var icon: String
    public var quotas: [QuotaWindow]
    public var alert: Alert?

    public init(
        key: MenuMetric, value: String, speech: String, alpha: Double, icon: String,
        quotas: [QuotaWindow] = [], alert: Alert? = nil
    ) {
        self.key = key
        self.value = value
        self.speech = speech
        self.alpha = alpha
        self.icon = icon
        self.quotas = quotas
        self.alert = alert
    }
}

public enum MenuLayout {
    public static let swapThresholdMB = PulseConstants.swapThresholdMB

    public static func period(_ windows: [QuotaWindow], _ l: Language) -> String {
        windows.count == 1 ? l.period(windows[0]) : ""
    }

    public static func alpha(_ alert: Bool, _ contrast: Bool) -> Double {
        alert || contrast ? 1 : 0.65
    }

    public static func groups(
        _ mac: SystemSnapshot, _ values: [AgentReading], _ prefs: Preferences, _ policy: RefreshPolicy,
        at now: Date, contrast: Bool, format f: Display = Display()
    ) -> [MenuGroup] {
        let menu = prefs.menu
        let l = Language(prefs.language)
        func fresh(_ key: SystemMetric) -> Double? {
            mac.fresh(key, now, 2 * (key == .temperature ? policy.sensor : policy.system))
        }
        return menu.order.compactMap { key in
            guard menu.shown.contains(key) else { return nil }
            var icon = key.symbol
            var alert: Alert?
            var value = ""
            var extra = ""
            var quotas: [QuotaWindow] = []
            switch key {
            case .ram, .pressure:
                let pct = fresh(.ram).map { $0 * 100 / Double(max(1, mac.total)) }
                if key == .ram { value = menu.ramPercent ? f.percent(pct) : f.ram(fresh(.ram), mac.total) }
                if mac.pressure == .critical {
                    alert = .critical
                } else if mac.pressure == .warning
                    || (key == .ram && prefs.memory.enabled && prefs.memory.early
                        && (pct ?? 0) >= Double(prefs.memory.threshold))
                {
                    alert = .warning
                }
                if key == .pressure {
                    icon = Pressure.gauge(mac.pressure)
                    value =
                        switch mac.pressure {
                        case .normal: l("Normal")
                        case .warning: l("Elevated")
                        case .critical: l("Critical")
                        case nil: "—"
                        }
                } else if let alert {
                    icon = alert == .critical ? "exclamationmark.octagon.fill" : "exclamationmark.triangle"
                }
                if key == .ram { extra = l.pressure(mac.pressure) }
            case .swap:
                // Keep the last visibility on a failed sample, but never display its stale value.
                guard let bytes = mac[.swap].value, bytes >= PulseConstants.swapThresholdBytes else {
                    return nil
                }
                value = f.gb(fresh(.swap))
            case .cpu:
                value = f.percent(fresh(.cpu))
            case .temperature:
                value = (fresh(.temperature).map { f.number($0.rounded()) } ?? "—") + " °C"
            default:
                guard let p = key.provider, let agent = values.first(where: { $0.id == p }) else { return nil }
                let state = agent.status(at: now, interval: policy.quota)
                let windows = agent.windows(at: now).filter {
                    $0.weekly ? !menu.hideWeek.contains(p) : !menu.hideShort.contains(p)
                }
                if state != .current {
                    guard
                        agent.data.value?.contains(where: {
                            $0.weekly ? !menu.hideWeek.contains(p) : !menu.hideShort.contains(p)
                        }) == true
                    else { return nil }
                    icon = "clock"
                    value = "—"
                    extra = l.reason(state)
                } else {
                    guard !windows.isEmpty else { return nil }
                    quotas = windows
                    if p != .codex { value = period(windows, l) }
                    if windows.contains(where: { $0.remaining == 0 }) {
                        alert = .critical
                    } else if prefs.quota.enabled && prefs.quota.early
                        && windows.contains(where: { ($0.used ?? 0) >= Double(prefs.quota.threshold) })
                    {
                        alert = .warning
                    }
                    extra = windows.map { l.period($0) + " " + l("remaining ") + f.left($0) }.joined(
                        separator: ", ")
                }
            }
            return MenuGroup(
                key: key, value: value,
                speech: [key.name(l), f.spoken(value, l), extra].filter { !$0.isEmpty }.joined(separator: ", "),
                alpha: alpha(alert != nil, contrast), icon: icon, quotas: quotas, alert: alert)
        }
    }
}
