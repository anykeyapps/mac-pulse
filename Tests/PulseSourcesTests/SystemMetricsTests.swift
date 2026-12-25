import Darwin
import Foundation
import PulseCore
import Testing

@testable import PulseSources

struct SystemMetricsTests {
    @Test func verifiedCPUChannelsOnly() throws {
        let channels = try #require(ThermalSensors.verifiedChannels["Mac18,5"])
        #expect(ThermalSensors.verifiedChannels["unknown"] == nil)
        let values = [
            "Tp07": 53.0, "Tp0m": 61.5, "Te09": 49, "Tg0b": 89, "TVD0": 92,
            "Te0h": 85, "TN00": 74, "Tp0g": Double.nan, "Tp09": 131,
        ]
        #expect(ThermalSensors.maximum(values, verified: channels) == 61.5)
        #expect(ThermalSensors.maximum(["Tp07": 0, "Te09": -.infinity, "Tg0b": 60], verified: channels) == nil)
    }

    @Test func appleSiliconChipFamiliesResolveVerifiedCPUProbes() throws {
        for (chip, expectedKey, excludedKey) in [
            ("Apple M1", "Tp01", "Tg05"),
            ("Apple M1 Max", "Tp0b", "Tm02"),
            ("Apple M2 Pro", "Tp1h", "Tg0f"),
            ("Apple M3 Max", "Te05", "Tf04"),
            ("Apple M4", "Tp0V", "Tg05"),
            ("Apple M5 Pro", "Tp0u", "Tg01"),
            ("Apple M6", "Tp0m", "Te0h"),
            ("Apple A18 Pro", "Te0S", "Tg05"),
        ] {
            let set = try #require(ThermalSensors.channels(model: "Mac99,1", chip: chip), "\(chip)")
            #expect(set.contains(expectedKey), "\(chip)")
            #expect(!set.contains(excludedKey), "\(chip)")
        }
        #expect(
            ThermalSensors.channels(model: "Mac18,5", chip: "Unknown")
                == ThermalSensors.verifiedChannels["Mac18,5"])
        #expect(ThermalSensors.channels(model: "Mac99,1", chip: "Apple M10") == nil)
        #expect(ThermalSensors.channels(model: "MacPro7,1", chip: "Intel(R) Xeon(R) W") == nil)
    }

    @Test func memorySnapshotPreservesByteCounts() throws {
        let gib: UInt64 = 1 << 30
        let date = Date(timeIntervalSince1970: 12345)
        let ram = try #require(Counters.ram(800_000, 10_000, 160_000, 98_576, 16_384, 24 * gib))
        var swap = xsw_usage()
        swap.xsu_total = 4 * gib
        swap.xsu_used = 2 * gib + gib / 2
        var reader = SystemReader()
        reader.recordMemory(ram: ram, swap: swap, at: date)
        #expect(reader.snapshot[.ram].value == 17_179_869_184)
        #expect(reader.snapshot[.swap].value == 2_684_354_560)
        #expect(reader.snapshot.allocatedSwap == 4 * gib)
        reader.recordMemory(ram: ram, swap: xsw_usage(), at: date + 5)
        #expect(reader.snapshot[.swap].state == .current)
        #expect(reader.snapshot[.swap].value == 0)
        reader.recordMemory(ram: nil, swap: nil, at: date + 10)
        #expect(reader.snapshot[.ram].state == .missing)
        #expect(reader.snapshot[.ram].measured == date + 5)
        #expect(reader.snapshot[.swap].state == .missing)
        #expect(reader.snapshot.allocatedSwap == nil)
    }
    @Test func cpu() {
        let start = Ticks(1, 2, 3, 4)
        #expect(start.busy(since: nil) == nil)
        #expect(start.busy(since: start) == nil)
        #expect(Ticks(0, 5, 4, 4).busy(since: start) == nil)
        #expect(Ticks(2, 3, 9, 6).busy(since: start) == 40)
        #expect(Ticks(1, 2, 4, 4).busy(since: start) == 0)
        #expect(Ticks(.max, .max, 3, .max).busy(since: start) == 100)
    }
    @Test(arguments: [4096, 16384]) func pages(size: UInt64) {
        #expect(Counters.ram(40, 5, 10, 5, size, 100 * size) == 50 * size)
        #expect(Counters.ram(1, 5, 10, 5, size, 100 * size) == nil)
        #expect(Counters.ram(.max, 0, 1, 1, size, 100 * size) == nil)
        #expect(Counters.ram(200, 0, 1, 1, size, 100 * size) == nil)
        #expect(Counters.rate(10, 14, size, 2) == Double(size * 2))
        #expect(Counters.rate(nil, 14, size, 2) == nil)
        #expect(Counters.rate(15, 14, size, 2) == nil)
        #expect(Counters.rate(10, 10, size, 2) == 0)
        #expect(Counters.rate(0, .max, size, 1) == nil)
        #expect(Counters.rate(0, 3, size, 0) == nil)
    }
    @Test func sleepAndSwap() {
        var series = History()
        series.add(100, at: 0, period: 5)
        #expect(series.delta(period: 5) == nil)
        for t in stride(from: 5, through: 290, by: 5) {
            series.add(100, at: Double(t), period: 5)
            #expect(series.delta(period: 5) == nil)
        }
        series.add(100, at: 295, period: 5)
        #expect(series.delta(period: 5) == nil)
        series.add(100, at: 300, period: 5)
        #expect(series.delta(period: 5) == 0)
        #expect(Counters.rate(0, 4096, 16384, 1) == 67_108_864)
        series.add(70, at: 305, period: 5)
        #expect(series.delta(period: 5) == -30)
        series.add(20, at: 600, period: 5)
        #expect(series.delta(period: 5) == nil)
        #expect(Pressure(code: 0) == nil)
        #expect(Pressure(code: 4) == .critical)
        #expect(ThermalSensors.maximum(["NAND": 32], verified: []) == nil)
        #expect(ThermalSensors.maximum(["A": 32, "B": 42, "other": 92], verified: ["A", "B"]) == 42)
        #expect(ThermalSensors.fourCharKey("flt ") == 0x666C_7420)
        #expect(ThermalSensors.fourCharKey("Tp0") == nil)
    }

    @Test func powerSourceParsing() {
        #expect(Power.parse([]) == Power())
        #expect(Power.parse([["Type": "UPS"]]) == Power())
        let battery = Power.parse([
            [
                "Type": "InternalBattery",
                "Power Source State": "Battery Power",
                "Current Capacity": 73,
            ]
        ])
        #expect(battery == Power(builtIn: true, battery: true, charge: 73))
        let adapter = Power.parse([
            [
                "Type": "InternalBattery",
                "Power Source State": "AC Power",
                "Current Capacity": 100,
            ]
        ])
        #expect(adapter == Power(builtIn: true, battery: false, charge: 100))
    }
}
