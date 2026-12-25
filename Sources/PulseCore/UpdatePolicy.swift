import Foundation

public struct Release: Codable, Equatable, Sendable {
    public let tag: String
    public let available: Bool
    public var version: String { tag.hasPrefix("v") ? String(tag.dropFirst()) : tag }
    private static let repository = "anykeyapps/mac-pulse"
    public static let latestURL = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
    private static let base = "https://github.com/\(repository)/releases/"
    public static let latestNotes = URL(string: base + "latest")!
    public var notes: URL? { Self.components(version) == nil ? nil : URL(string: Self.base + "tag/" + tag) }
    public var dmg: URL? {
        available && notes != nil ? URL(string: Self.base + "download/" + tag + "/MacPulse.dmg") : nil
    }
    private static func components(_ value: String) -> [Int]? {
        let p = value.split(separator: ".", omittingEmptySubsequences: false)
        let nums = p.compactMap { Int($0) }
        guard nums.count == 3, p.count == 3, nums.allSatisfy({ $0 >= 0 }),
            nums.map(String.init).joined(separator: ".") == value
        else { return nil }
        return nums
    }
    private struct Response: Decodable {
        struct Asset: Decodable {
            let name, state, browserDownloadURL: String
            let size: Int

            enum CodingKeys: String, CodingKey {
                case name, state, size
                case browserDownloadURL = "browser_download_url"
            }
        }
        let draft, prerelease: Bool
        let tagName, htmlURL: String
        let assets: [Asset]?

        enum CodingKeys: String, CodingKey {
            case draft, prerelease, assets
            case tagName = "tag_name"
            case htmlURL = "html_url"
        }
    }
    public static func parse(_ data: Data) -> Self? {
        guard let r = try? JSONDecoder().decode(Response.self, from: data), !r.draft, !r.prerelease else {
            return nil
        }
        let release = Self(tag: r.tagName, available: true)
        guard release.notes?.absoluteString == r.htmlURL else { return nil }
        let file =
            r.assets?.contains {
                $0.name == "MacPulse.dmg" && $0.state == "uploaded" && $0.size > 0
                    && $0.browserDownloadURL == release.dmg?.absoluteString
            } ?? false
        return Self(tag: r.tagName, available: file)
    }
    public func newer(than version: String) -> Bool {
        guard let current = Self.components(version), let latest = Self.components(self.version) else {
            return false
        }
        return current.lexicographicallyPrecedes(latest)
    }
}
public enum Check: Sendable { case retry, valid, limited, unavailable, error }
public struct UpdatePolicy: Codable, Sendable {
    public private(set) var release: Release?
    public private(set) var success: Date?, attempt: Date?, next: Date?, limited: Date?
    public private(set) var etag: String?
    public init() {}
    public func due(_ date: Date, manual: Bool) -> Bool {
        date >= (limited ?? .distantPast) && (manual || date >= (next ?? .distantPast))
    }
    public mutating func apply(_ code: Int, data: Data, at date: Date, etag: String?, retry: Date?) -> Check {
        attempt = date
        limited = nil
        if code == 304 && release == nil {
            self.etag = nil
            return .retry
        }
        if code == 200, let valid = Release.parse(data) {
            release = valid
            self.etag = etag
        } else if code == 403 || code == 429 {
            limited = max(retry ?? date + 3600, date + 1)
            next = limited
            return .limited
        } else if code != 304 {
            next = date + 3600
            return code == 404 ? .unavailable : .error
        }
        next = date + 86400
        success = date
        return .valid
    }
}
