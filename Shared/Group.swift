import Foundation

enum SharedGroup {
    static var id: String? {
        guard let team = Bundle.main.object(forInfoDictionaryKey: "PulseTeam") as? String, !team.isEmpty,
            let name = Bundle.main.object(forInfoDictionaryKey: "PulseGroup") as? String, !name.isEmpty
        else { return nil }
        return name
    }
    static var url: URL? {
        guard let id else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: id)?
            .appendingPathComponent("pulse-v1.json")
    }
    static var defaults: UserDefaults? { id.flatMap { UserDefaults(suiteName: $0) } }
}
