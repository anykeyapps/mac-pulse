import Foundation
import PulseCore
import Testing

struct WidgetSnapshotTests {
    let now = Date(timeIntervalSince1970: 10000)
    func sample() -> WidgetSnapshot {
        var mac = SystemSnapshot(total: 1024)
        mac[.ram].record(512, at: now)
        var a = AgentReading(.codex)
        a.data.record([QuotaWindow(minutes: 300, used: 90, reset: now + 50)!], at: now - 120)
        var b = AgentReading(.agy, group: "Gemini")
        b.data.record([QuotaWindow(minutes: 10080, used: 100)!], at: now - 720)
        return WidgetSnapshot(mac: mac, agents: [a, b], at: now, interval: 300, stopped: false)
    }
    @Test func timeline() throws {
        let s = sample()
        #expect(s.agents[0].data.measured == now - 120)
        #expect(s.agents[1].status(at: now, interval: s.interval) == .stale)
        #expect(s.agents[0].windows(at: now + 50).isEmpty)
        #expect(s.dates(after: now) == [now + 50, now + 480, now + 1800])
        #expect(s.selected([.agy], max: 1).map(\.id) == [.agy])
        #expect(s.selected([.claude], max: 1).isEmpty)
        #expect(s.selected([], max: 1).map(\.id) == [.codex])
        #expect(WidgetMode.defaultMode == .summary)
        #expect(WidgetMode.allCases.count == 3)

        var claude = AgentReading(.claude)
        claude.data.record([QuotaWindow(minutes: 300, used: 20, reset: now + 7_200)!], at: now)
        let withClaude = WidgetSnapshot(mac: s.mac, agents: [claude], at: now, interval: 300, stopped: false)
        #expect(withClaude.dates(after: now) == [now + 1_800, now + 7_200, now + 86_400])
    }
    @Test func files() throws {
        let s = sample()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("current")
        #expect(throws: (any Error).self) { try WidgetSnapshot.load(url) }
        try Data("{}".utf8).write(to: url)
        #expect(throws: (any Error).self) { try WidgetSnapshot.load(url) }
        try Data(#"{"schema":999}"#.utf8).write(to: url)
        #expect(throws: SnapshotError.upgrade) { try WidgetSnapshot.load(url) }
        try s.write(url)
        #expect(try WidgetSnapshot.load(url) == s)
        let content = try String(contentsOf: url, encoding: .utf8)
        for key in ["path", "account", "history", "token", "process", "release", "session"] {
            #expect(!content.contains(key))
        }
        let cleared = WidgetSnapshot(mac: s.mac, agents: [], at: now + 10, interval: 300, stopped: true)
        try cleared.write(url)
        let result = try WidgetSnapshot.load(url)
        #expect(result.stopped && result.agents.isEmpty)
        #expect(result.mac[.ram].measured == now)
        #expect(throws: (any Error).self) { try s.write(url.appendingPathComponent("invalid")) }
        try s.write(url)
        DispatchQueue.concurrentPerform(iterations: 20) { i in
            do {
                try (i % 2 == 0 ? s : cleared).write(url)
                let value = try WidgetSnapshot.load(url)
                #expect(value == s || value == cleared)
            } catch { Issue.record(error) }
        }
        let preview = WidgetSnapshot.preview(at: now)
        try preview.write(url)
        let loadedPreview = try WidgetSnapshot.load(url)
        #expect(loadedPreview == preview)
        #expect(loadedPreview.agents.map(\.id) == [.codex, .agy])
        #expect(loadedPreview.mac.fresh(.temperature, now, 60) == 52)
    }
}
