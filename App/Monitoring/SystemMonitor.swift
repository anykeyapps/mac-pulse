import Foundation
import Observation
import PulseCore

@Observable
@MainActor
final class SystemMonitor {
    struct SampleOutcome {
        let firstAttemptCompleted: Bool
        let importantChange: Bool
    }

    var snapshot = SystemSnapshot(total: ProcessInfo.processInfo.physicalMemory)
    var history = [SystemMetric: History]()
    private(set) var isReading = false
    private(set) var lastSampleUptime = -Double.infinity
    private(set) var lastSensorUptime = -Double.infinity
    private(set) var lastWidgetSampleUptime = -Double.infinity
    private var interrupted = false
    private var generation = 0

    func interruptForSleep() {
        interrupted = true
        generation &+= 1
    }

    func markSamplingPaused() {
        interrupted = true
    }

    func resetAfterWake(keepSensors: Bool = true) {
        lastSampleUptime = -.infinity
        if !keepSensors {
            lastSensorUptime = -.infinity
        }
    }

    func resetWidgetSampleSchedule() {
        lastWidgetSampleUptime = -.infinity
    }

    func recordThermal(_ state: ProcessInfo.ThermalState, at now: Date) {
        snapshot[.thermal].record(Double(state.rawValue), at: now)
    }

    func recordPressure(_ pressure: Pressure, at now: Date) {
        snapshot[.pressure].record(Double(pressure.rawValue), at: now)
    }

    func sample(
        policy: RefreshPolicy,
        menuShowsTemperature: Bool,
        isStopped: () -> Bool,
        environment: AppEnvironment
    ) async -> SampleOutcome? {
        guard !isReading, !isStopped(), let period = policy.samplingPeriod else { return nil }
        isReading = true
        let sampleUptime = environment.uptime()
        lastSampleUptime = sampleUptime

        let readSensor =
            (policy.panel || menuShowsTemperature
                || policy.publicationDue(now: sampleUptime, last: lastWidgetSampleUptime))
            && sampleUptime - lastSensorUptime >= policy.sensor
        if readSensor { lastSensorUptime = sampleUptime }

        let gap = interrupted
        let version = generation
        let start = environment.now()
        interrupted = false

        let result = await environment.sampleSystem(period, readSensor, gap)
        isReading = false
        guard generation == version, !isStopped() else { return nil }

        let previous = snapshot
        var next = result.snapshot
        for key in [SystemMetric.pressure, .thermal] where (previous[key].measured ?? .distantPast) > start {
            next[key] = previous[key]
        }
        snapshot = next
        history = result.history

        // A quota update must never postpone the next system reading for WidgetKit.
        let due = policy.publicationDue(now: environment.uptime(), last: lastWidgetSampleUptime)
        if due { lastWidgetSampleUptime = lastSampleUptime }

        return SampleOutcome(
            firstAttemptCompleted: previous[.ram].attempt == nil,
            importantChange: previous.pressure != snapshot.pressure || previous.heat != snapshot.heat || due
        )
    }
}
