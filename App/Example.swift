import Foundation
import PulseCore

extension Coordinator {
    func example(error: Bool = false) {
        guard demo else { return }
        let now = Date()
        exampleTime = now
        history = [:]
        prefs.language = "ru"
        var snapshot = SystemSnapshot(total: 24 * 1_073_741_824)
        for (k, v) in [
            (SystemMetric.ram, 16.8 * 1_073_741_824), (.swap, 2.1 * 1_073_741_824), (.cpu, 18), (.swapRate, 0),
            (.swapDelta, 0.3 * 1_073_741_824), (.pressure, 1), (.thermal, 0),
        ] { snapshot[k].record(v, at: now) }
        if error {
            snapshot[.temperature].fail(.missing, at: now)
        } else {
            snapshot[.temperature].record(52, at: now)
        }
        mac = snapshot

        var series = [SystemMetric: History]()
        for key in [SystemMetric.ram, .swap, .cpu] {
            for i in 0...180 {
                let x = Double(i)
                let value =
                    key == .cpu ? 14 + 6 * sin(x / 3) + 5 * cos(x / 5) : floor(x / 36) + 0.3 * sin(x / 4)
                series[key, default: History()].add(
                    value, at: now.timeIntervalSince1970 - PulseConstants.historyWindow + x * 5, period: 5)
            }
        }
        history = series

        authorized = [.codex, .agy]
        accept(
            .codex,
            [
                "codex": [
                    QuotaWindow(minutes: 300, used: error ? 100 : 36, reset: now + 3600)!,
                    QuotaWindow(minutes: 10080, used: 68, reset: now + 172800)!,
                ]
            ], at: now - 120)
        accept(
            .agy,
            [
                "Gemini Models": [
                    QuotaWindow(minutes: 300, used: 19, reset: now + 7200)!,
                    QuotaWindow(minutes: 10080, used: 44, reset: now + 345600)!,
                ],
                "Claude and GPT models": [
                    QuotaWindow(minutes: 300, used: 0)!, QuotaWindow(minutes: 10080, used: 0)!,
                ],
            ], at: now - (error ? 720 : 120))
        if error { fail(.agy, .offline, at: now) }
    }
}
