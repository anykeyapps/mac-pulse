import Foundation
import PulseCore
import Testing

struct PolicyTests {
    @Test func widgetOnlySamplingKeepsCounterPairs() {
        var p = RefreshPolicy()
        p.menu = false
        #expect(p.samplingPeriod == nil)
        p.widgetCount = 1
        #expect(p.samplingPeriod == 300)
        #expect(!p.publicationDue(now: 299, last: 0))
        p.widgetCount = 2
        #expect(p.samplingPeriod == 300)
        p.hasBattery = true
        p.onBattery = true
        p.save = true
        #expect(p.samplingPeriod == 600)
        p.displays = false
        #expect(p.samplingPeriod == nil)
        p.displays = true
        p.panel = true
        #expect(p.samplingPeriod == 5)
        p.panel = false
        p.memoryAlerts = true
        #expect(p.samplingPeriod == 15)
    }
    @Test func intervals() {
        var p = RefreshPolicy()
        #expect(p.system == 5 && p.sensor == 10 && p.widget == 300)
        p.panel = true
        #expect(p.system == 2)
        p.save = true
        p.onBattery = true
        #expect(!p.saving)
        p.hasBattery = true
        #expect(p.system == 5 && p.sensor == 30 && p.widget == 600)
        p.panel = false
        #expect(p.system == 15)
        p.idle = 899
        #expect(p.quota == 300)
        p.idle = 900
        #expect(p.quota == 1800)
        p.onBattery = false
        #expect(p.quota == 900)
        p.idle = 0
        p.activeMinutes = 10
        p.onBattery = true
        p.background = 30
        #expect(p.quota == 600 && p.system == 30)
        p.displays = false
        #expect(!p.needSystem && !p.needQuotas)
        p.memoryAlerts = true
        #expect(p.needSystem && !p.needQuotas)
        p.remote = true
        #expect(p.needQuotas)
        p.displays = true
        p.remote = false
        p.menu = false
        p.memoryAlerts = false
        p.widgetCount = 2
        #expect(!p.needSystem)
        #expect(p.publicationDue(now: 600, last: 0))
        #expect(!p.publicationDue(now: 600, last: 600))
    }
    @Test func retry() throws {
        var job = Job()
        #expect(job.begin(at: 0, interval: 300, manual: false, enabled: false) == nil)
        let token = try #require(job.begin(at: 0, interval: 300) ?? nil)
        #expect(job.begin(at: 0, interval: 300, manual: true) == nil)
        #expect(job.finish(token, success: false, at: 1) == true)
        #expect(job.due(300) == 601)
        #expect(job.due(1800) == 1801)
        let next = try #require(job.begin(at: 5, interval: 300, manual: true) ?? nil)
        #expect(job.finish(next, success: false, at: 6) == true)
        #expect(job.due(300) == 1206)
        let third = try #require(job.begin(at: 1206, interval: 300) ?? nil)
        #expect(job.finish(third, success: false, at: 1207, retryAfter: 1900) == true)
        #expect(job.begin(at: 1800, interval: 300, manual: true) == nil)
        #expect(!job.canRetry(at: 1800))
        #expect(job.canRetry(at: 3107))
        #expect(job.due(300) == 3107)
        let old = try #require(job.begin(at: 3107, interval: 300) ?? nil)
        #expect(!job.canRetry(at: 3107))
        job.invalidate()
        #expect(job.finish(old, success: true, at: 3200) == false)
        let new = try #require(job.begin(at: 3200, interval: 300) ?? nil)
        #expect(job.finish(new, success: true, at: 3200) == true)
        #expect(job.begin(at: 3550, interval: 1800) == nil)
        #expect(job.begin(at: 3550, interval: 300) != nil)
    }
    @Test func series() {
        var h = History()
        for i in 0...500 { h.add(i == 477 ? 100 : 1, at: Double(i * 2), period: 2) }
        #expect(h.points.count == 451)
        #expect(h.plot(columns: 20).map(\.value).max() == 100)
        h.add(nil, at: 1001, period: 2)
        h.add(0, at: 1002, period: 2)
        #expect(Set(h.plot(columns: 20).map(\.segment)).count == 2)
    }
    @Test func alerts() throws {
        var a = AlertPolicy()
        var config = AlertSettings()
        #expect(!config.enabled && config.threshold == 90)
        #expect(a.check(.system(.ram), used: 100, critical: true, config: config) == nil)
        config.enabled = true
        for key in [MetricID.system(.ram), .quota(.codex, group: "g", period: "week")] {
            let hits = [89.9, 90, 91, 99.6, 100].compactMap {
                a.check(key, used: $0, critical: $0 == 100, config: config)
            }
            #expect(hits == [.warning, .critical])
            a = try JSONDecoder().decode(AlertPolicy.self, from: JSONEncoder().encode(a))
            #expect(a.check(key, used: nil, critical: nil, config: config) == nil)
            #expect(a.check(key, used: 100, critical: true, config: config) == nil)
            #expect(a.check(key, used: 0, critical: false, config: config) == nil)
            #expect(a.check(key, used: 100, critical: true, config: config) == .critical)
        }
        let q = MetricID.quota(.agy, group: "g", period: "5h")
        #expect(a.check(q, used: nil, critical: false, config: config) == nil)
        config.early = false
        #expect(a.check(q, used: 95, critical: false, config: config) == nil)
        #expect(a.check(q, used: 100, critical: true, config: config) == .critical)
        #expect(
            a.check(q, used: 100, critical: true, config: config, reset: Date(timeIntervalSince1970: 100))
                == nil)
        #expect(
            a.check(q, used: 100, critical: true, config: config, reset: Date(timeIntervalSince1970: 200))
                == .critical)
    }
}

extension PolicyTests {
    @Test func fasterPanelPreservesSeries() {
        var series = History()
        for i in 0...60 { series.add(1, at: Double(5 * i), period: 5) }
        series.add(2, at: 304.5, period: 2)
        #expect(series.delta(period: 2) == 1)
        #expect(series.points.last?.segment == 0)
    }
}
extension PolicyTests {
    @Test func noDisplayWakeups() {
        var p = RefreshPolicy()
        p.displays = false
        #expect(p.nextWake(elapsed: 1, filter: true, hasAgents: true) >= 60)
        p.memoryAlerts = true
        #expect(p.nextWake(elapsed: 1, filter: true, hasAgents: true) == 4)
        p.memoryAlerts = false
        p.displays = true
        p.menu = false
        #expect(p.nextWake(elapsed: 0, filter: false, hasAgents: false) == 300)
        #expect(p.nextWake(elapsed: 0, filter: true, hasAgents: true) == 5)
        p.panel = true
        #expect(p.nextWake(elapsed: 0, filter: true, hasAgents: true) == 2)
    }
}
extension PolicyTests {
    @Test func sparseBaselineWhilePanelOpen() {
        var series = History()
        for i in 0...20 { series.add(1, at: Double(15 * i), period: 15) }
        series.add(2, at: 305, period: 5)
        series.add(2, at: 307, period: 2)
        #expect(series.delta(period: 2) == 1)
    }
}
