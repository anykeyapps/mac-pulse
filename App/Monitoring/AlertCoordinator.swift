import Foundation
import PulseCore

@MainActor
final class AlertCoordinator {
    private(set) var policy = AlertPolicy()

    init(defaults: UserDefaults) {
        if let data = defaults.data(forKey: PulseConstants.activeAlertsKey),
            let decoded = try? JSONDecoder().decode(AlertPolicy.self, from: data)
        {
            policy = decoded
        }
    }

    private func persistIfLive(_ environment: AppEnvironment) {
        guard environment.isLive else { return }
        environment.defaults.set(try? JSONEncoder().encode(policy), forKey: PulseConstants.activeAlertsKey)
    }

    func clear(_ provider: Provider, hadData: Bool, environment: AppEnvironment) {
        let before = policy
        policy.clear(provider)
        let changed = policy != before
        if changed { persistIfLive(environment) }
        if hadData || changed {
            environment.clearNotifications([provider.rawValue])
        }
    }

    func evaluateMemory(
        snapshot: SystemSnapshot,
        eventOnly: Bool,
        config: AlertSettings,
        language l: Language,
        environment: AppEnvironment
    ) {
        let before = policy
        let used =
            (!eventOnly && snapshot[.ram].state == .current && snapshot.total > 0)
            ? snapshot[.ram].value.map { 100 * $0 / Double(snapshot.total) } : nil
        let hit = policy.check(
            .system(.ram), used: used, critical: snapshot.pressure.map { $0 == .critical }, config: config)
        if policy != before { persistIfLive(environment) }
        if let hit, environment.isLive && environment.notificationAccess.allowed {
            let display = Display(locale: l.locale)
            let body =
                hit == .critical
                ? l("Critical memory pressure")
                : l("Memory used ") + display.number(used ?? 0) + "%"
            environment.sendNotification(body, .memory)
        }
    }

    @discardableResult
    func evaluateQuota(
        reading item: AgentReading,
        at date: Date,
        config: AlertSettings,
        language l: Language,
        environment: AppEnvironment
    ) -> Bool {
        let selected = item.group
        let display = Display(locale: l.locale)
        var messages = [String]()
        let before = policy
        for window in item.windows(at: date) {
            let id = MetricID.quota(
                item.id, group: selected, period: window.seconds.map(String.init) ?? window.label ?? "")
            if let alert = policy.check(
                id, used: window.used, critical: window.remaining == 0, config: config, reset: window.reset)
            {
                let text = alert == .critical ? l("Exhausted") : l("Used")
                let percentage = window.used.map { display.number($0) + "%" } ?? ""
                let resetInfo = window.reset.map { " · " + l("Reset ") + l.date($0) } ?? ""
                messages.append(l.period(window) + " · " + text + " " + percentage + resetInfo)
            }
        }
        if policy != before { persistIfLive(environment) }
        if !messages.isEmpty, environment.isLive && environment.notificationAccess.allowed {
            let body = ([item.id.rawValue, selected] + messages).filter { !$0.isEmpty }.joined(separator: " · ")
            environment.sendNotification(body, .agent(item.id))
        }
        return !messages.isEmpty
    }
}
