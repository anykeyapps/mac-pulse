import Darwin
import Foundation
import PulseCore

struct Ticks {
    let ticks: [UInt32]
    init(_ u: UInt32, _ s: UInt32, _ i: UInt32, _ n: UInt32) { ticks = [u, s, i, n] }
    func busy(since old: Ticks?) -> Double? {
        guard let old else { return nil }
        let differences = zip(ticks, old.ticks).map { Int64($0) - Int64($1) }
        let sum = differences.reduce(0, +)
        guard differences.min()! >= 0, sum > 0 else { return nil }
        return 100 * Double(sum - differences[2]) / Double(sum)
    }
}
enum Counters {
    static func ram(_ a: UInt64, _ p: UInt64, _ w: UInt64, _ c: UInt64, _ size: UInt64, _ total: UInt64)
        -> UInt64?
    {
        guard a >= p, size > 0 else { return nil }
        let pages = UInt128(a - p) + UInt128(w) + UInt128(c)
        guard pages <= total / size else { return nil }
        return UInt64(pages) * size
    }
    static func rate(_ prev: UInt64?, _ now: UInt64, _ size: UInt64, _ seconds: Double) -> Double? {
        guard let prev, seconds > 0, now >= prev, size > 0, now - prev <= UInt64.max / size else { return nil }
        return Double((now - prev) * size) / seconds
    }
}

private func hostInfo<T>(_ flavor: Int32, _ initial: T) -> T? {
    var value = initial
    var length = UInt32(MemoryLayout<T>.size / 4)
    let count = Int(length)
    let host = mach_host_self()
    defer { mach_port_deallocate(mach_task_self_, host) }
    let code = withUnsafeMutablePointer(to: &value) {
        $0.withMemoryRebound(to: integer_t.self, capacity: count) {
            host_statistics64(host, flavor, $0, &length)
        }
    }
    return code == KERN_SUCCESS && length >= count ? value : nil
}
private func sys<T>(_ key: String, _ initial: T) -> T? {
    var data = initial
    var len = MemoryLayout<T>.size
    let result = withUnsafeMutableBytes(of: &data) { sysctlbyname(key, $0.baseAddress, &len, nil, 0) }
    return result == 0 && len == MemoryLayout<T>.size ? data : nil
}
public func systemString(_ name: String) -> String? {
    var length = 0
    guard sysctlbyname(name, nil, &length, nil, 0) == 0, length > 1, length < 4096 else { return nil }
    var data = [UInt8](repeating: 0, count: length)
    return sysctlbyname(name, &data, &length, nil, 0) == 0
        ? String(decoding: data.prefix { $0 != 0 }, as: UTF8.self) : nil
}

public struct SystemReader: Sendable {
    private var previous: Ticks?
    private var previousPeriod = 0.0
    private var swapouts: UInt64?
    private var lastTime: TimeInterval?
    public private(set) var snapshot: SystemSnapshot
    public private(set) var history: [SystemMetric: History] = [:]
    public init() { snapshot = SystemSnapshot(total: ProcessInfo.processInfo.physicalMemory) }
    mutating func recordMemory(ram: UInt64?, swap: xsw_usage?, at now: Date) {
        snapshot.allocatedSwap = swap?.xsu_total
        // Optional<UInt64>.map(Double.init) resolves to init(bitPattern:) on Swift.
        if let ram {
            snapshot[.ram].record(Double(ram), at: now)
        } else {
            snapshot[.ram].fail(.missing, at: now)
        }
        if let swap {
            snapshot[.swap].record(Double(swap.xsu_used), at: now)
        } else {
            snapshot[.swap].fail(.missing, at: now)
        }
    }
    public mutating func interrupt() {
        previous = nil
        swapouts = nil
        lastTime = nil
        for key in history.keys { history[key]?.interrupt() }
    }
    public mutating func read(
        period: Double, temperature: Bool, at now: Date = Date(),
        uptime time: TimeInterval = ProcessInfo.processInfo.systemUptime
    ) {
        let elapsed = time - (lastTime ?? time)
        if elapsed > 2 * max(period, previousPeriod) { interrupt() }
        previousPeriod = period
        let page = UInt64(getpagesize())
        let cpu = hostInfo(HOST_CPU_LOAD_INFO, host_cpu_load_info()).map { info in
            let t = info.cpu_ticks
            return Ticks(t.0, t.1, t.2, t.3)
        }
        let vm = hostInfo(HOST_VM_INFO64, vm_statistics64())
        let swap = sys("vm.swapusage", xsw_usage())
        let ram = vm.flatMap {
            Counters.ram(
                UInt64($0.internal_page_count), UInt64($0.purgeable_count), UInt64($0.wire_count),
                UInt64($0.compressor_page_count), page, snapshot.total)
        }
        let pressure = sys("kern.memorystatus_vm_pressure_level", Int32(0)).flatMap { Pressure(code: Int($0)) }
        func store(_ key: SystemMetric, _ value: Double?) {
            if let value { snapshot[key].record(value, at: now) } else { snapshot[key].fail(.missing, at: now) }
        }
        store(.pressure, pressure.map { Double($0.rawValue) })
        store(.thermal, Double(ProcessInfo.processInfo.thermalState.rawValue))
        recordMemory(ram: ram, swap: swap, at: now)
        store(.cpu, cpu?.busy(since: previous))
        store(.swapRate, vm.flatMap { Counters.rate(swapouts, $0.swapouts, page, elapsed) })
        for key in [SystemMetric.ram, .swap, .cpu] {
            let item = snapshot[key]
            history[key, default: History()].add(
                item.state == .current ? item.value : nil, at: now.timeIntervalSince1970, period: period,
                pressure: pressure)
        }
        store(.swapDelta, history[.swap]?.delta(period: period))
        if temperature { store(.temperature, ThermalSensors.read()) }
        previous = cpu
        swapouts = vm?.swapouts
        lastTime = time
    }
}
