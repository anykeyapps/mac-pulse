import Foundation

public enum AppRoute: Equatable, Hashable, Sendable {
    case summary
    case memory
    case limits
    case agent(Provider)

    public init?(identifier: String) {
        switch identifier {
        case "summary": self = .summary
        case "memory": self = .memory
        case "limits": self = .limits
        default:
            guard let provider = Provider(rawValue: identifier) else { return nil }
            self = .agent(provider)
        }
    }

    public init?(url: URL) {
        guard url.scheme == "macpulse", let host = url.host else { return nil }
        switch host {
        case "summary": self = .summary
        case "memory": self = .memory
        case "limits": self = .limits
        default: return nil
        }
    }

    public init(widgetMode: WidgetMode) {
        switch widgetMode {
        case .summary: self = .summary
        case .limits: self = .limits
        case .memory: self = .memory
        }
    }

    public var identifier: String {
        switch self {
        case .summary: "summary"
        case .memory: "memory"
        case .limits: "limits"
        case .agent(let provider): provider.rawValue
        }
    }

    public var url: URL {
        let host =
            switch self {
            case .summary, .agent: "summary"
            case .memory: "memory"
            case .limits: "limits"
            }
        return URL(string: "macpulse://" + host)!
    }
}
