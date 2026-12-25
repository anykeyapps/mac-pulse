import PulseCore
import SwiftUI

struct WidgetFace: View {
    let data: WidgetSnapshot
    let now: Date
    let mode: WidgetMode
    let medium: Bool
    var agents: [Provider] = []
    var fields: [SystemMetric] = []
    var l: Language
    let f = Display()
    var mac: SystemSnapshot { data.mac }
    var visible: [AgentReading] { data.selected(agents, max: medium ? 2 : 1) }
    var order: [SystemMetric] { fields.isEmpty ? [.ram, .swap, .cpu, .temperature, .pressure] : fields }
    var stamp: Date? { order.compactMap { mac[$0].measured }.min() }
    var old: Bool { stamp.map { now.timeIntervalSince($0) >= PulseConstants.widgetSystemLifetime } ?? true }
    func val(_ key: SystemMetric) -> Double? { mac[key].state == .current ? mac[key].value : nil }
    var degrees: String { (val(.temperature).map { f.number($0.rounded()) } ?? "—") + " °C" }
    var body: some View {
        VStack(spacing: 4) {
            switch mode {
            case .summary:
                HStack(spacing: 10) {
                    summary
                    if medium && !visible.isEmpty {
                        Divider()
                        bars.frame(maxWidth: .infinity)
                    }
                }
            case .limits:
                if visible.isEmpty {
                    Text(l("No quotas available")).multilineTextAlignment(.center)
                } else {
                    if medium {
                        Text(l("Remaining quotas")).font(.headline).frame(
                            maxWidth: .infinity, alignment: .leading)
                    }
                    HStack(spacing: 10) {
                        ForEach(visible) { a in
                            if a.id != visible.first?.id { Divider() }
                            rings(a)
                        }
                    }
                }
            case .memory: memory
            }
            if data.stopped {
                Label(l("Collection stopped"), systemImage: "pause.circle").font(.caption2)
            } else if old && mode != .limits {
                Label(l("Stale"), systemImage: "clock").font(.caption2)
            }
        }.font(.system(size: 12, weight: .medium)).lineLimit(1).minimumScaleFactor(0.7).monospacedDigit()
    }
    func time(_ date: Date?) -> some View {
        Text(date?.formatted(date: .omitted, time: .shortened) ?? "—").font(.caption2).foregroundStyle(
            .secondary)
    }
    func row(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: symbol).frame(width: 17)
            Text(text).bold()
            Spacer(minLength: 0)
        }
        .accessibilityLabel(f.spoken(text, l))
    }
    var pressure: some View {
        Label(l.pressure(mac.pressure), systemImage: Pressure.gauge(mac.pressure))
            .foregroundStyle(mac.pressure == .normal ? Color.green : .primary).font(.caption)
    }
    var summary: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Mac Pulse").bold()
                Spacer(minLength: 0)
                time(stamp)
            }
            ForEach(order, id: \.self) { key in
                if key != .temperature || !order.contains(.cpu) { Spacer(minLength: 0) }
                switch key {
                case .ram: row("square.stack.3d.up", f.ram(val(.ram), mac.total))
                case .swap: row("arrow.left.arrow.right", f.gb(val(.swap)))
                case .cpu:
                    row("cpu", f.percent(val(.cpu)) + (order.contains(.temperature) ? " · " + degrees : ""))
                case .temperature: if !order.contains(.cpu) { row("thermometer.medium", degrees) }
                case .pressure:
                    Divider()
                    pressure
                default: EmptyView()
                }
            }
        }.frame(maxWidth: .infinity)
    }
    func header(_ a: AgentReading) -> some View {
        HStack(spacing: 3) {
            a.id.icon(size: 12)
            Text(a.id.rawValue).bold()
            Spacer(minLength: 0)
            if a.status(at: now, interval: data.interval) != .current {
                Image(systemName: "clock").accessibilityLabel(l("Stale"))
            }
            time(a.data.measured)
        }.font(.caption)
    }
    var bars: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(l("Remaining")).bold()
            ForEach(visible) { a in
                Spacer(minLength: 0)
                header(a)
                let windows = a.windows(at: now)
                let state = a.status(at: now, interval: data.interval)
                if windows.isEmpty { Text(l.reason(state == .current ? .missing : state)).font(.caption2) }
                ForEach(windows.indices, id: \.self) { i in
                    let w = windows[i]
                    HStack(spacing: 5) {
                        Text(l.period(w)).frame(width: 26, alignment: .leading)
                        if w.unit == "%" { QuotaBar(fraction: w.remaining / 100, stale: state != .current) }
                        Text(f.left(w)).bold().frame(minWidth: 30, alignment: .trailing)
                    }.font(.caption2)
                }
            }
        }
    }
    func rings(_ a: AgentReading) -> some View {
        let state = a.status(at: now, interval: data.interval)
        let windows = a.windows(at: now)
        return VStack(spacing: 5) {
            header(a)
            if windows.isEmpty { Text(l.reason(state == .current ? .missing : state)) }
            HStack(spacing: 7) {
                ForEach(windows.indices, id: \.self) { i in
                    let w = windows[i]
                    VStack(spacing: 3) {
                        ZStack {
                            if w.unit == "%" {
                                Circle().stroke(.secondary.opacity(0.2), lineWidth: 5)
                                Circle().trim(from: 0, to: w.remaining / 100).stroke(
                                    state != .current ? Color.gray : a.id == .agy ? .purple : .blue,
                                    style: StrokeStyle(lineWidth: 5, lineCap: .round)
                                ).rotationEffect(.degrees(-90))
                            }
                            Text(f.left(w)).font(.headline).bold()
                        }.aspectRatio(1, contentMode: .fit).padding(3)
                        Text(l.period(w)).bold()
                        if let reset = w.reset { Text(l.reset(reset)).foregroundStyle(.secondary) }
                    }.font(.caption)
                }
            }
            if state != .current && !windows.isEmpty { Text(l("Stale")).font(.caption2) }
        }.frame(maxWidth: .infinity)
    }
    var memory: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Label(l("Memory"), systemImage: "square.stack.3d.up").bold()
                Spacer()
                time(stamp)
            }
            Spacer(minLength: 0)
            HStack {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(val(.ram).map { f.number($0 / 1_073_741_824) } ?? "—").font(
                            .system(size: 26, weight: .bold))
                        Text("/" + f.gb(Double(mac.total))).foregroundStyle(.secondary)
                    }
                    if val(.ram) != nil {
                        HStack(spacing: 2) {
                            ForEach(0..<20, id: \.self) { n in
                                RoundedRectangle(cornerRadius: 2).fill(
                                    (val(.ram) ?? 0) * 20 / Double(max(1, mac.total)) > Double(n)
                                        ? Color.blue : .secondary.opacity(0.25))
                            }
                        }.frame(height: 10)
                    }
                    if order.contains(.pressure) { pressure }
                }
                if medium && order.contains(.swap) {
                    Divider()
                    VStack {
                        swap
                        let delta = val(.swapDelta)
                        HStack {
                            Text(l("In 5 min"))
                            Spacer()
                            Text(((delta ?? 0) > 0 ? "+" : "") + (delta.map(f.size) ?? "—")).bold()
                        }
                        HStack {
                            Text(l("Swap out"))
                            Spacer()
                            Text(f.rate(val(.swapRate))).bold()
                        }
                    }.frame(maxWidth: .infinity)
                }
            }
            let hasBottomRow =
                medium ? (order.contains(.cpu) || order.contains(.temperature)) : order.contains(.swap)
            if hasBottomRow {
                Spacer(minLength: 0)
                Divider()
                if medium {
                    HStack {
                        if order.contains(.cpu) { row("cpu", "CPU  " + f.percent(val(.cpu))) }
                        if order.contains(.temperature) { Label(degrees, systemImage: "thermometer.medium") }
                    }
                } else {
                    swap
                }
            }
        }
    }
    var swap: some View {
        HStack {
            Label(l("Swap"), systemImage: "arrow.left.arrow.right")
            Spacer()
            Text(f.gb(val(.swap))).bold()
        }
    }
}
