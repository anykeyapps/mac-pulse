import Foundation
import PulseCore
import Testing

struct UpdatePolicyTests {
    let now = Date(timeIntervalSince1970: 100)
    func response(
        tag: String = "v1.10.0", asset: String = "v1.10.0", host: String = "github.com", draft: Bool = false,
        pre: Bool = false
    ) -> Data {
        let base = "https://" + host + "/anykeyapps/mac-pulse/releases/"
        let obj: [String: Any] = [
            "tag_name": tag, "draft": draft, "prerelease": pre, "html_url": base + "tag/" + tag,
            "assets": [
                [
                    "name": "MacPulse.dmg", "state": "uploaded", "size": 1,
                    "browser_download_url": base + "download/" + asset + "/MacPulse.dmg",
                ]
            ],
        ]
        return try! JSONSerialization.data(withJSONObject: obj)
    }
    @Test func validate() throws {
        let r = try #require(Release.parse(response()))
        #expect(r.newer(than: "1.9.9"))
        #expect(!r.newer(than: "1.10.0"))
        #expect(!r.newer(than: "2.0.0"))
        #expect(r.dmg != nil)
        #expect(Release.parse(response(asset: "1.10.0"))?.dmg == nil)
        for data in [
            response(draft: true), response(pre: true), response(tag: "1.2.3-beta"), response(tag: "01.2.3"),
            response(host: "user@github.com"), response(host: "other"),
        ] {
            #expect(Release.parse(data) == nil)
        }
    }
    @Test func clock() throws {
        var p = UpdatePolicy()
        #expect(p.due(now, manual: false))
        #expect(p.apply(304, data: Data(), at: now, etag: nil, retry: nil) == .retry)
        #expect(p.apply(200, data: response(), at: now, etag: "test", retry: nil) == .valid)
        #expect(!p.due(now + 86399, manual: false))
        #expect(p.due(now + 86400, manual: false))
        #expect(p.due(now + 5, manual: true))
        p = try JSONDecoder().decode(UpdatePolicy.self, from: JSONEncoder().encode(p))
        #expect(p.apply(304, data: Data(), at: now + 5, etag: nil, retry: nil) == .valid)
        for code in [0, 404, 500] {
            #expect(p.apply(code, data: Data(), at: now + 6, etag: nil, retry: nil) != .valid)
            #expect(p.success == now + 5)
            #expect(!p.due(now + 3605, manual: false))
            #expect(p.due(now + 3606, manual: false))
            #expect(p.release?.dmg != nil)
        }
        for code in [403, 429] {
            #expect(p.apply(code, data: Data(), at: now + 7, etag: nil, retry: now + 60) == .limited)
            #expect(!p.due(now + 59, manual: true))
            #expect(p.due(now + 60, manual: true))
        }
    }
}
