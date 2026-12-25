import PulseCore
import SwiftUI

struct AgentSettings: View {
    @Bindable var c: Coordinator
    @State private var prompt = false
    @State private var failure = false
    var l: Language { c.l }

    init(c: Coordinator) {
        self.c = c
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(l("Track quotas")).font(.title3.bold())
            Card {
                let agents = c.installed
                if agents.isEmpty { Text(l("No agents found")).foregroundStyle(.secondary) }
                ForEach(agents, id: \.self) { p in
                    if p != agents.first { Divider() }
                    let hint = c.signInHint(p)
                    let signedIn = hint == nil
                    HStack {
                        p.icon(size: 18).font(.title2).frame(width: 34)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(p.rawValue).bold()
                            if let hint {
                                Label(hint, systemImage: "person.crop.circle.badge.exclamationmark")
                                    .font(.caption).foregroundStyle(.secondary)
                            } else {
                                Label(l("Signed in"), systemImage: "checkmark.circle").font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Toggle(
                            p.rawValue,
                            isOn: signedIn ? membership($c.prefs.disabled, p, invert: true) : .constant(false)
                        )
                        .labelsHidden().disabled(!signedIn)
                    }
                    if signedIn, let groups = c.groups[p], groups.count > 1 || (p == .agy && !groups.isEmpty) {
                        HStack {
                            Text(l("Model group"))
                            Spacer()
                            Picker(
                                l("Model group"),
                                selection: Binding(
                                    get: {
                                        c.prefs.groups[p].flatMap { groups.contains($0) ? $0 : nil }
                                            ?? c.readings[p]?.group ?? groups[0]
                                    },
                                    set: { c.prefs.groups[p] = $0 })
                            ) {
                                ForEach(groups, id: \.self) { Text($0).tag($0) }
                            }.labelsHidden().fixedSize()
                        }.padding(.leading, 42)
                    }
                }
                if c.authorized.contains(.claude) || c.bridge {
                    Button(c.bridge ? l("Disconnect status line") : l("Connect Claude status line…")) {
                        if c.bridge { connect(false) } else { prompt = true }
                    }.disabled(c.demo)
                    if failure {
                        Text(l("Could not safely update settings. Check for external changes."))
                            .foregroundStyle(.orange)
                    }
                }
            }
            Card {
                HStack {
                    let label = l("Only show quotas for running agents")
                    VStack(alignment: .leading, spacing: 4) {
                        Text(label)
                        Text(l("In the menu bar, panel and widgets.")).font(.caption).foregroundStyle(
                            .secondary)
                    }
                    Spacer()
                    Toggle(label, isOn: $c.prefs.runningOnly).labelsHidden()
                }
            }
            Text(l("Quota refresh")).font(.title3.bold())
            Card {
                IntervalRow(
                    title: l("While active"), value: $c.prefs.active, current: c.policy.saving ? 5 : 0, l: l,
                    minutes: true)
                Divider()
                IntervalRow(
                    title: l("After 15 minutes idle"), value: $c.prefs.idle, current: c.policy.saving ? 30 : 0,
                    l: l, minutes: true)
            }
            HStack {
                if let last = c.readings.values.compactMap({ $0.data.attempt }).max() {
                    Text(l("Checked at ") + last.formatted(date: .omitted, time: .shortened)).foregroundStyle(
                        .secondary)
                }
                Spacer()
                Button {
                    c.retry()
                } label: {
                    Label(l("Refresh now"), systemImage: "arrow.triangle.2.circlepath")
                }.disabled(!c.canRefreshQuotas)
            }
        }.onAppear {
            c.syncClaudeBridgeStatus()
        }.confirmationDialog(l("Connect Claude Code?"), isPresented: $prompt, titleVisibility: .visible) {
            Button(l("Connect")) { connect(true) }
            Button(l("Cancel"), role: .cancel) {}
        } message: {
            Text(
                l(
                    "Mac Pulse will wrap statusLine in ~/.claude/settings.json and keep the original handler, input and output. Only two quota windows and their time are forwarded locally. To undo after removal run ~/.claude/mac-pulse/bridge --disconnect"
                ))
        }
    }

    func connect(_ on: Bool) {
        do {
            try c.setClaudeBridge(enabled: on)
            failure = false
        } catch {
            failure = true
        }
    }
}

struct AlertSettingsView: View {
    @Bindable var c: Coordinator
    var l: Language { c.l }

    init(c: Coordinator) {
        self.c = c
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(l("When to notify")).font(.title3.bold())
            Card {
                Threshold(config: $c.prefs.memory, memory: true, total: c.mac.total, l: l)
                Divider()
                Threshold(config: $c.prefs.quota, memory: false, total: c.mac.total, l: l)
            }
            Text(l("One notification per threshold.")).foregroundStyle(.secondary)
            Divider()
            NotificationPermissionRow(access: c.access, l: l, demo: c.demo)
        }.onAppear { c.permissions() }
    }
}

struct NotificationPermissionRow: View {
    let access: NotificationAccess
    let l: Language
    var demo = false
    @State private var openFailed = false

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Label(l("macOS permission"), systemImage: "bell").bold()
                Group {
                    if access.allowed {
                        Label(l(access.statusText), systemImage: "checkmark.circle")
                    } else {
                        Text(l(access.statusText))
                    }
                }.foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                openFailed = false
                Task { await access.refresh() }
            } label: {
                Image(systemName: "arrow.triangle.2.circlepath")
            }.accessibilityLabel(l("Check permission")).help(l("Check permission"))
            if access.status == .notDetermined {
                Button(l("Request permission")) { Task { await access.refresh(request: true) } }
            } else if access.status != nil {
                Button(l("Open System Settings")) { openFailed = !access.openSettings() }
            }
        }.disabled(demo || access.checking)
        if access.failed || openFailed {
            Text(openFailed ? l("Could not open System Settings.") : l("Could not request permission."))
                .foregroundStyle(.orange).font(.caption)
        }
    }
}

struct Threshold: View {
    @Binding var config: AlertSettings
    var memory: Bool
    let total: UInt64
    var l: Language
    @State private var pending: Double?
    @State private var dragging = false
    var value: Double { pending ?? Double(config.threshold) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: memory ? "square.stack.3d.up" : "terminal").font(.title)
                VStack(alignment: .leading) {
                    Text(memory ? l("Memory") : l("Agent quotas")).bold()
                    Text(memory ? l("When memory pressure is critical") : l("When a quota is exhausted"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Toggle(memory ? l("Memory") : l("Agent quotas"), isOn: $config.enabled).labelsHidden()
            }
            let title = memory ? l("Warn when occupied") : l("Warn when used")
            HStack {
                Toggle(title, isOn: $config.early).toggleStyle(.checkbox).disabled(!config.enabled)
                Spacer()
                Text(String(Int(value)) + l("% or more")).bold()
            }
            Slider(
                value: Binding(
                    get: { value }, set: { if dragging { pending = $0 } else { config.threshold = Int($0) } }),
                in: 1...99, step: 1
            ) { editing in
                dragging = editing
                if !editing {
                    config.threshold = Int(value)
                    pending = nil
                }
            }.accessibilityLabel(title).disabled(!config.enabled || !config.early)
            if memory {
                Text(Display().ram(Double(total) * value / 100, total)).font(.caption).foregroundStyle(
                    .secondary)
            }
        }.padding(.vertical, 8)
    }
}
