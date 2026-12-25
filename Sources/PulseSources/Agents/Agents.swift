import Foundation
import PulseCore

public enum Login: Sendable { case missing, signedOut, authorized, unknown }

public struct AgentInspection: Equatable, Sendable {
    public let status: Login
    public let executable: URL?
    public let account: Int?

    public init(status: Login, executable: URL? = nil, account: Int? = nil) {
        self.status = status
        self.executable = executable
        self.account = account
    }
}

public enum AgentFailure: Error, Equatable, Sendable {
    case timeout, offline, malformed, unavailable, cancelled
    case limited(Double)
}
public typealias Groups = [String: [QuotaWindow]]

typealias Object = [String: Any]

public enum AgentParser {
    static func login(_ p: Provider, _ data: Data, _ code: Int32) -> Login {
        let s = String(decoding: data, as: UTF8.self).lowercased()
        if p == .claude {
            guard let obj = try? JSONSerialization.jsonObject(with: data) as? Object,
                let login = obj["loggedIn"] as? NSNumber, CFGetTypeID(login) == CFBooleanGetTypeID()
            else { return .unknown }
            if !login.boolValue || (obj["authMethod"] as? String)?.lowercased().contains("api") == true {
                return .signedOut
            }
            return code == 0 ? .authorized : .unknown
        }
        let lines = s.split(whereSeparator: \.isNewline)
        let negativePhrases = ["not logged in", "not signed in", "logged out", "not authenticated"]
        if lines.contains(where: { line in negativePhrases.contains(where: line.contains) }) {
            return .signedOut
        }
        let positivePhrases = ["logged in", "signed in", "authenticated as"]
        let hasValidAccountLine = lines.contains { line in
            positivePhrases.contains(where: line.contains) && !line.contains("api key")
        }
        if !hasValidAccountLine && s.contains("api key") {
            return .signedOut
        }
        guard code == 0 else { return .unknown }
        return hasValidAccountLine ? .authorized : .unknown
    }

    private static func number(_ value: Any?) -> Double? {
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
        return n.doubleValue
    }
    private static func date(_ v: Any?) -> Date? {
        guard let seconds = number(v), (0...253_402_300_799).contains(seconds) else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }
    public static func quotas(_ p: Provider, _ data: Data) throws -> Groups {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? Object else {
            throw AgentFailure.malformed
        }
        var groups = Groups()
        func append(_ name: String, _ w: QuotaWindow?) {
            guard let w, name.count <= 64, !name.contains(where: { $0.isNewline }),
                !(groups[name] ?? []).contains(where: { $0.seconds == w.seconds && $0.label == w.label })
            else { return }
            groups[name, default: []].append(w)
        }
        switch p {
        case .codex:
            var buckets = obj["rateLimitsByLimitId"] as? [String: Object] ?? [:]
            if buckets.isEmpty, let one = obj["rateLimits"] as? Object {
                buckets[one["limitId"] as? String ?? "codex"] = one
            }
            guard !buckets.isEmpty else { throw AgentFailure.malformed }
            for (name, b) in buckets {
                for key in ["primary", "secondary"] {
                    guard let row = b[key] as? Object, let used = number(row["usedPercent"]),
                        let minutes = number(row["windowDurationMins"]).flatMap(Int.init(exactly:))
                    else { continue }
                    append(name, QuotaWindow(minutes: minutes, used: used, reset: date(row["resetsAt"])))
                }
            }
        case .agy:
            let root = (obj["command"] as? Object)?["data"] as? Object ?? obj
            guard let list = root["groups"] as? [Object] else { throw AgentFailure.malformed }
            for group in list {
                guard let name = group["name"] as? String, let rows = group["buckets"] as? [Object] else {
                    continue
                }
                for row in rows {
                    guard let window = row["window"] as? String else { continue }
                    let seconds =
                        [
                            "weekly": PulseConstants.weeklyWindowSeconds,
                            "5h": PulseConstants.shortWindowSeconds,
                        ][window]
                    let reset = (row["reset_time"] as? String).flatMap { try? Date($0, strategy: .iso8601) }
                    let fraction = number(row["remaining_fraction"])
                    guard let left = fraction.map({ $0 * 100 }) ?? number(row["remaining_count"]) else {
                        continue
                    }
                    append(
                        name,
                        QuotaWindow(
                            seconds: seconds, label: seconds == nil ? String(window.prefix(24)) : nil,
                            remaining: left, unit: fraction == nil ? "count" : "%", reset: reset))
                }
            }
        case .claude:
            guard let rows = obj["rate_limits"] as? Object else { return [:] }
            for (k, m) in [("five_hour", 300), ("seven_day", 10080)] {
                guard let row = rows[k] as? Object, let used = number(row["used_percentage"]) else { continue }
                append("", QuotaWindow(minutes: m, used: used, reset: date(row["resets_at"])))
            }
        }
        return groups.mapValues { $0.sorted { ($0.seconds ?? .max) < ($1.seconds ?? .max) } }
    }
}
extension AgentParser {
    // A process-local comparison only. Never persist login output or account identifiers.
    static func identity(_ p: Provider, _ data: Data) -> Int? {
        if p == .claude {
            guard let obj = try? JSONSerialization.jsonObject(with: data) as? Object,
                let id = obj["email"] as? String, !id.isEmpty
            else { return nil }
            return id.hashValue
        }
        let lines = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline)
        for line in lines {
            for prefix in ["logged in as ", "signed in as ", "authenticated as "] {
                guard let match = line.range(of: prefix, options: [.caseInsensitive]),
                    let id = line[match.upperBound...].split(whereSeparator: \.isWhitespace).first,
                    !id.isEmpty
                else { continue }
                return id.hashValue
            }
        }
        return nil
    }
    static func retryDelay(_ data: Data) -> Double? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? Object else { return nil }
        let detail = obj["data"] as? Object ?? obj
        guard let seconds = number(detail["retryAfterSeconds"] ?? detail["retry_after"]), seconds > 0,
            seconds.isFinite
        else { return nil }
        return seconds
    }
}
