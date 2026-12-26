import Foundation

public enum WidgetMode: String, CaseIterable, Codable, Sendable {
    case summary, limits, memory
    public static let defaultMode = WidgetMode.summary
}
public enum SnapshotError: Error { case upgrade, invalid }
public struct WidgetSnapshot: Codable, Equatable, Sendable {
    public let schema: Int
    public let published: Date
    public let mac: SystemSnapshot
    public let agents: [AgentReading]
    public let stopped: Bool
    public let interval: Double
    public init(mac: SystemSnapshot, agents: [AgentReading], at date: Date, interval: Double, stopped: Bool) {
        self.schema = 1
        self.published = date
        self.agents = agents
        self.mac = mac
        self.interval = interval
        self.stopped = stopped
    }
    public func dates(after date: Date) -> [Date] {
        var times = mac.values.values.compactMap {
            $0.measured.map { $0 + PulseConstants.widgetSystemLifetime }
        }
        for item in agents {
            if let t = item.data.measured {
                times.append(t + (item.id == .claude ? PulseConstants.claudeLifetime : 2 * interval))
            }
            times += item.data.value?.compactMap(\.reset) ?? []
        }
        return Set(times.filter { $0 > date }).sorted()
    }
    public func selected(_ ids: [Provider], max: Int) -> [AgentReading] {
        let list = ids.isEmpty ? agents.map(\.id) : ids
        var seen = Set<Provider>()
        return Array(
            list.filter { seen.insert($0).inserted }.compactMap { id in agents.first { $0.id == id } }.prefix(
                max))
    }
    public func write(_ url: URL) throws { try JSONEncoder().encode(self).write(to: url, options: .atomic) }
    public static func load(_ url: URL) throws -> Self {
        struct Header: Decodable { let schema: Int }
        let data = try Data(contentsOf: url)
        guard data.count <= 262144 else { throw SnapshotError.invalid }
        let decoder = JSONDecoder()
        guard try decoder.decode(Header.self, from: data).schema == 1 else { throw SnapshotError.upgrade }
        let snapshot = try decoder.decode(Self.self, from: data)
        guard snapshot.interval > 0, snapshot.agents.count <= Provider.allCases.count,
            Set(snapshot.agents.map(\.id)).count == snapshot.agents.count
        else { throw SnapshotError.invalid }
        for item in snapshot.agents {
            guard item.group.count <= 64, item.data.value == nil || item.data.measured != nil else {
                throw SnapshotError.invalid
            }
            for w in item.data.value ?? [] {
                guard
                    QuotaWindow(
                        seconds: w.seconds, label: w.label, remaining: w.remaining, unit: w.unit, reset: w.reset
                    ) != nil
                else { throw SnapshotError.invalid }
            }
        }
        return snapshot
    }
    public static func preview(at now: Date = Date()) -> Self {
        var mac = SystemSnapshot(total: 24 * 1_073_741_824)
        for (metric, value) in [
            (SystemMetric.ram, 16.8 * 1_073_741_824), (.swap, 2.1 * 1_073_741_824), (.cpu, 18),
            (.swapRate, 0), (.swapDelta, 0.3 * 1_073_741_824), (.pressure, 1), (.thermal, 0),
            (.temperature, 52),
        ] {
            mac[metric].record(value, at: now)
        }
        var codex = AgentReading(.codex)
        codex.data.record(
            [
                QuotaWindow(minutes: 300, used: 36, reset: now + 3600)!,
                QuotaWindow(minutes: 10080, used: 68, reset: now + 172800)!,
            ], at: now - 120)
        var agy = AgentReading(.agy, group: "Gemini Models")
        agy.data.record(
            [
                QuotaWindow(minutes: 300, used: 19, reset: now + 7200)!,
                QuotaWindow(minutes: 10080, used: 44, reset: now + 345600)!,
            ], at: now - 120)
        return Self(mac: mac, agents: [codex, agy], at: now, interval: 300, stopped: false)
    }
}
