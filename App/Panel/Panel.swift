import PulseCore
import SwiftUI

struct Spark: View {
    let history: History
    let time: Date
    var body: some View {
        Canvas { context, size in
            let window = PulseConstants.historyWindow
            let now = time.timeIntervalSince1970
            let points = history.plot(columns: Int(size.width)).filter { $0.time >= now - window }
            guard let low = points.map(\.value).min(), let high = points.map(\.value).max() else { return }
            func xy(_ p: Point) -> CGPoint {
                CGPoint(
                    x: size.width * (1 + (p.time - now) / window),
                    y: size.height - 3 - (size.height - 6) * (p.value - low) / max(1, high - low))
            }
            for set in Dictionary(grouping: points, by: \.segment).values {
                guard let first = set.first, let last = set.last else { continue }
                var path = Path()
                path.move(to: xy(first))
                for p in set.dropFirst() { path.addLine(to: xy(p)) }
                context.stroke(path, with: .color(.blue), lineWidth: 1.3)
                path.addLine(to: CGPoint(x: xy(last).x, y: size.height))
                path.addLine(to: CGPoint(x: xy(first).x, y: size.height))
                context.fill(
                    path,
                    with: .linearGradient(
                        Gradient(colors: [.blue.opacity(0.24), .clear]), startPoint: .zero,
                        endPoint: .init(x: 0, y: size.height)))
                if last == points.last {
                    context.fill(
                        Path(ellipseIn: CGRect(x: xy(last).x - 2.5, y: xy(last).y - 2.5, width: 5, height: 5)),
                        with: .color(.blue))
                }
            }
        }.frame(width: 96, height: 21).accessibilityHidden(true)
    }
}

struct Panel: View {
    @Environment(\.colorScheme) private var colorScheme
    let c: Coordinator
    let updates: Updates
    let settings: (Bool) -> Void
    private let navigation: PanelNavigation?
    @State var details: SystemMetric?
    @State var expanded: Provider?
    @FocusState private var focus: Provider?

    init(
        c: Coordinator,
        updates: Updates,
        settings: @escaping (Bool) -> Void,
        navigation: PanelNavigation? = nil,
        details: SystemMetric? = nil,
        expanded: Provider? = nil
    ) {
        self.c = c
        self.updates = updates
        self.settings = settings
        self.navigation = navigation
        self._details = State(initialValue: details)
        self._expanded = State(initialValue: expanded)
    }

    var l: Language { c.l }
    let f = Display()
    var pressure: Pressure? { c.mac.pressure }

    private var normalColor: Color {
        colorScheme == .light
            ? Color(red: 22 / 255, green: 163 / 255, blue: 74 / 255)
            : Color(red: 48 / 255, green: 209 / 255, blue: 88 / 255)
    }

    var severe: Bool { pressure == .critical || c.mac.heat == .critical }
    var caution: Bool { pressure == .warning || c.mac.heat == .serious || c.mac.heat == .fair }

    var status: String {
        if severe { return l("Critical") }
        if caution { return l("Elevated") }
        return pressure == nil ? "—" : l("Normal")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Text("Mac Pulse").font(.system(size: 16, weight: .bold))
                if c.policy.saving {
                    let tip = l("Battery saver active")
                    Image(systemName: "leaf.fill").foregroundStyle(.green).help(tip).accessibilityLabel(tip)
                }
                Circle().fill(severe ? Color.red : caution ? .orange : pressure == nil ? .gray : normalColor)
                    .frame(width: 8, height: 8)
                Text(status).foregroundStyle(.secondary)
                Spacer()
                Button {
                    settings(false)
                } label: {
                    Image(systemName: "gearshape")
                }.help(l("Settings")).keyboardShortcut(",", modifiers: .command)
                Button {
                    NSApp.terminate(nil)
                } label: {
                    Image(systemName: "power")
                }.help(l("Quit")).keyboardShortcut("q", modifiers: .command)
            }.font(.system(size: 13)).buttonStyle(.plain)
            Divider()
            HStack {
                Text(l("System metrics")).font(.headline)
                Spacer()
                Text(l("15 min")).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 5) {
                system(.ram, .ram)
                system(.swap, .swap)
                system(.cpu, .cpu)
                if c.mac[.temperature].attempt != nil && value(.temperature) == nil {
                    Label(l("Sensor unavailable"), systemImage: "info.circle").font(.caption).foregroundStyle(
                        .secondary)
                }
            }
            HStack {
                Image(systemName: Pressure.gauge(pressure)).frame(width: 20).font(.system(size: 14))
                Text(l("Memory pressure")).foregroundStyle(.secondary)
                Spacer()
                Label {
                    Text(l.pressure(pressure)).foregroundStyle(.primary)
                } icon: {
                    switch pressure {
                    case .normal:
                        Image(systemName: "checkmark.circle.fill")
                            .symbolRenderingMode(.palette).foregroundStyle(.white, normalColor)
                    case .warning:
                        Image(nsImage: WarningMark.image).foregroundStyle(.orange)
                    case .critical:
                        Image(systemName: "exclamationmark.octagon.fill").foregroundStyle(.red)
                    case nil:
                        Image(systemName: "questionmark.circle").foregroundStyle(.secondary)
                    }
                }
            }
            let agents = c.visible
            if !agents.isEmpty {
                Divider()
                HStack {
                    Text(l("Remaining quotas")).font(.headline)
                    Spacer()
                    if let oldest = agents.compactMap({ $0.data.measured }).min() {
                        Text(l.age(from: oldest, to: c.displayTime))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if agents.contains(where: { $0.id != .claude }) {
                        Button {
                            c.retry()
                        } label: {
                            Image(systemName: "arrow.triangle.2.circlepath")
                        }.buttonStyle(.plain).help(l("Refresh")).disabled(!c.canRefreshQuotas)
                            .keyboardShortcut("r", modifiers: .command)
                    }
                }
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(agents) { row in
                        if row.id != agents.first?.id { Divider() }
                        agent(row)
                    }
                }.padding(.top, 3)
            }
            if let release = updates.newer {
                Divider()
                Button {
                    settings(true)
                } label: {
                    HStack {
                        Label(l("Version available ") + release.version, systemImage: "arrow.down.circle")
                        Spacer()
                        Image(systemName: "chevron.right")
                    }.contentShape(Rectangle())
                }.foregroundStyle(.blue).buttonStyle(.plain)
            }
        }
        .padding(15)
        .frame(width: 352)
        .fixedSize(horizontal: false, vertical: true)
        .onChange(of: navigation?.token) { _, _ in
            guard let navigation else { return }
            details = navigation.details
            expanded = navigation.expanded
        }
    }

    func value(_ key: SystemMetric) -> Double? {
        c.mac.fresh(key, c.displayTime, 2 * (key == .temperature ? c.policy.sensor : c.policy.system))
    }

    @ViewBuilder func system(_ key: SystemMetric, _ metric: MenuMetric) -> some View {
        let temp = (value(.temperature).map { f.number($0.rounded()) } ?? "—") + " °C"
        let text =
            key == .ram
            ? f.ram(value(key), c.mac.total)
            : key == .swap ? f.gb(value(key)) : f.percent(value(key)) + " · " + temp
        let title = key == .cpu ? "CPU" : metric.name(l)
        Button {
            details = details == key ? nil : key
        } label: {
            HStack(spacing: 6) {
                Image(systemName: metric.symbol).frame(width: 20).font(.system(size: 14))
                Text(title).frame(width: 70, alignment: .leading)
                Text(text).fontWeight(.semibold).monospacedDigit().lineLimit(1).minimumScaleFactor(0.85)
                Spacer(minLength: 0)
                Spark(history: c.history[key] ?? History(), time: c.displayTime)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(title + " " + f.spoken(text, l))
        if details == key {
            VStack(alignment: .leading) {
                if let time = c.mac[key].measured { Text(l.date(time)) }
                if key == .swap {
                    let delta = value(.swapDelta)
                    Text(l("Change in 5 min ") + ((delta ?? 0) > 0 ? "+" : "") + (delta.map(f.size) ?? "—"))
                    Text(l("Swap out ") + f.rate(value(.swapRate)))
                    if let bytes = c.mac.allocatedSwap { Text(l("Allocated ") + f.gb(Double(bytes))) }
                }
                if key == .cpu {
                    if value(.temperature) != nil { Text(l("CPU max.") + " " + temp) }
                    Text(l("Thermal state ") + l.thermal(c.mac.heat))
                }
            }.font(.caption).foregroundStyle(.secondary)
        }
    }

    private struct PanelGroup: Identifiable {
        let id: String
        let windows: [QuotaWindow]
        let state: SourceState
    }

    @ViewBuilder private func quotaRows(_ row: PanelGroup, named: Bool) -> some View {
        let windows = row.windows
        let bad = row.state != .current
        VStack(alignment: .leading, spacing: 7) {
            if named {
                Text(row.id).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
            }
            if windows.isEmpty && (named || row.state != .waiting) {
                Text(row.state == .waiting ? l.reason(row.state) : l("No data")).font(.caption).foregroundStyle(
                    .secondary)
            }
            ForEach(windows.indices, id: \.self) { i in
                let w = windows[i]
                HStack(spacing: 8) {
                    Text(w.weekly ? l("Week") : l.period(w)).frame(width: 56, alignment: .leading)
                    if w.unit == "%" { QuotaBar(fraction: w.remaining / 100, stale: bad) } else { Spacer() }
                    Text(f.left(w)).monospacedDigit().fontWeight(.semibold).foregroundStyle(
                        w.remaining == 0 && !bad ? Color.red : .primary
                    ).frame(minWidth: 42, alignment: .trailing)
                    Text(w.reset.map { l.reset($0) } ?? "").foregroundStyle(.secondary)
                        .frame(width: 67, alignment: .trailing)
                }.opacity(bad ? 0.7 : 1)
            }
        }.padding(.leading, 5)
    }

    @ViewBuilder func agent(_ item: AgentReading) -> some View {
        let p = item.id
        let open = expanded == p
        let now = c.displayTime
        let rows = c.panelGroups(for: item).map {
            PanelGroup(
                id: $0.group, windows: $0.windows(at: now), state: $0.status(at: now, interval: c.policy.quota))
        }
        let state = rows.first { $0.state != .waiting }?.state ?? .waiting
        let hasWindows = rows.contains { !$0.windows.isEmpty }
        let bad = state != .current
        VStack(alignment: .leading, spacing: 7) {
            Button {
                expanded = open ? nil : p
                focus = p
            } label: {
                HStack(spacing: 6) {
                    if bad { Image(systemName: open ? "chevron.down" : "chevron.right").font(.caption) }
                    p.icon(size: 14).font(.system(size: 14)).frame(width: 20)
                    Text(p.rawValue).bold()
                    if rows.count == 1 && !item.group.isEmpty && item.group.lowercased() != "codex" {
                        Text(item.group).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if bad {
                        Label(hasWindows ? l("Stale") : l.reason(state), systemImage: "clock")
                            .foregroundStyle(.orange)
                    } else if rows.contains(where: { $0.windows.contains { $0.reset != nil } }) {
                        Text(l("Reset")).font(.caption).foregroundStyle(.secondary)
                    }
                }.contentShape(Rectangle())
            }.focused($focus, equals: p).buttonStyle(.plain).accessibilityValue(
                open ? l("Expanded") : l("Collapsed"))
            if bad && hasWindows && state != .stale {
                Text(l.reason(state)).font(.caption).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 12) {
                ForEach(rows) { row in quotaRows(row, named: rows.count > 1) }
            }
            if open {
                VStack(alignment: .leading, spacing: 6) {
                    if let date = item.data.measured { Text(l("Last success ") + l.date(date)).bold() }
                    ForEach(rows) { row in
                        let timed = row.windows.filter { $0.reset != nil }
                        if rows.count > 1 && !timed.isEmpty { Text(row.id).bold() }
                        ForEach(timed.indices, id: \.self) { i in
                            if let reset = timed[i].reset {
                                Text(
                                    l.period(timed[i]) + " · " + l.date(reset) + " · "
                                        + reset.formatted(.relative(presentation: .numeric).locale(l.locale)))
                            }
                        }
                    }
                    if p == .claude {
                        Text(l("Waiting for the next status line event."))
                    } else if bad {
                        HStack {
                            if let job = c.jobs[p], job.due(c.policy.quota).isFinite {
                                Text(
                                    l("Next attempt ")
                                        + (c.displayTime + max(0, job.due(c.policy.quota) - c.uptime))
                                        .formatted(date: .omitted, time: .shortened))
                            }
                            Spacer()
                            Button {
                                c.retry(p)
                            } label: {
                                Label(l("Retry"), systemImage: "arrow.clockwise")
                            }.disabled(!c.canRetry(p))
                        }
                    }
                }.font(.caption).padding(10).frame(maxWidth: .infinity, alignment: .leading).background(
                    .quaternary, in: RoundedRectangle(cornerRadius: 10))
            }
        }.onChange(of: state) { previous, next in
            if open && previous != .current && next == .current {
                expanded = nil
                focus = p
            }
        }
    }
}
