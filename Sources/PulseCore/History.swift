import Foundation

public struct Point: Sendable, Equatable {
    public let time: Double
    public let value: Double
    public let pressure: Pressure?
    public let segment: Int
    let period: Double
}
public struct History: Sendable {
    public private(set) var points: [Point] = []
    private var segment = 0
    private var previousPeriod = 0.0
    public init() {}
    public mutating func interrupt() { segment &+= 1 }
    public mutating func add(_ value: Double?, at time: Double, period: Double, pressure: Pressure? = nil) {
        defer { previousPeriod = period }
        let window = PulseConstants.historyWindow
        if let first = points.first, first.time < time - window {
            points.removeFirst(points.prefix(while: { $0.time < time - window }).count)
        }
        guard let value else {
            interrupt()
            return
        }
        if let last = points.last, time - last.time > 2 * max(period, previousPeriod) || time < last.time {
            interrupt()
        }
        points.append(Point(time: time, value: value, pressure: pressure, segment: segment, period: period))
        if points.count > 451 { points.removeFirst(points.count - 451) }
    }
    public func delta(period: Double) -> Double? {
        guard let last = points.last, last.segment == segment else { return nil }
        let target = last.time - PulseConstants.swapDeltaWindow
        guard let first = points.first(where: { $0.segment == segment }), first.time <= target,
            let nearest = points.lazy.filter({ $0.segment == segment }).min(by: {
                abs($0.time - target) < abs($1.time - target)
            }),
            abs(nearest.time - target) <= max(period, nearest.period)
        else { return nil }
        return last.value - nearest.value
    }
}
extension History {
    public func plot(columns: Int) -> [Point] {
        guard let last = points.last, columns > 0 else { return [] }
        var result = [Point]()
        var bucket = [Point]()
        var column = -1
        func flush() {
            if let low = bucket.min(by: { $0.value < $1.value }),
                let high = bucket.max(by: { $0.value < $1.value })
            {
                result.append(low.time <= high.time ? low : high)
                if low != high { result.append(low.time <= high.time ? high : low) }
            }
            bucket.removeAll(keepingCapacity: true)
        }
        for point in points {
            let window = PulseConstants.historyWindow
            let c = Int((point.time - last.time + window) * Double(columns) / window)
            if column != c || bucket.last?.segment != point.segment {
                flush()
                column = c
            }
            bucket.append(point)
        }
        flush()
        return result
    }
}
