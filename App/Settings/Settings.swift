import PulseCore
import PulseSources
import ServiceManagement
import SwiftUI

private let settingsFooterHeight: CGFloat = 48

enum Page: String, CaseIterable, Identifiable {
    case general, menu, agents, notifications
    var id: Self { self }
    func title(_ l: Language) -> String {
        switch self {
        case .general: l("General")
        case .menu: l("Menu Bar")
        case .agents: l("Agents")
        case .notifications: l("Notifications")
        }
    }
    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .menu: "menubar.rectangle"
        case .agents: "terminal"
        case .notifications: "bell"
        }
    }
}

struct SettingsView: View {
    let c: Coordinator
    let updates: Updates
    @State var page: Page
    let focusUpdate: Bool
    private let navigation: SettingsNavigation?
    let showAbout: () -> Void
    var l: Language { c.l }
    private let inset: CGFloat = 22

    init(
        c: Coordinator,
        updates: Updates,
        page: Page,
        focusUpdate: Bool,
        navigation: SettingsNavigation? = nil,
        showAbout: @escaping () -> Void
    ) {
        self.c = c
        self.updates = updates
        self._page = State(initialValue: navigation?.page ?? page)
        self.focusUpdate = focusUpdate
        self.navigation = navigation
        self.showAbout = showAbout
    }

    private var activePage: Page {
        navigation?.page ?? page
    }

    private var pageSelection: Binding<Page> {
        Binding(
            get: { navigation?.page ?? page },
            set: { next in
                page = next
                navigation?.page = next
            }
        )
    }

    private var effectiveFocusToken: Int {
        navigation?.focusUpdateToken ?? (focusUpdate ? 1 : 0)
    }

    var body: some View {
        NavigationSplitView {
            sidebar
                .background(PersistentSidebar())
                .toolbar(removing: .sidebarToggle)
                .toolbar { ToolbarSpacer(.flexible, placement: .automatic) }
                .navigationSplitViewColumnWidth(min: 170, ideal: 180, max: 210)
        } detail: {
            detail.ignoresSafeArea(.container, edges: .top)
        }
        .frame(minWidth: 730, minHeight: 573).toggleStyle(.switch)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 36, height: 36)
                Text("Mac Pulse").font(.title3.bold())
            }.padding(.horizontal)
            List(Page.allCases, selection: pageSelection) { p in
                Label(p.title(l), systemImage: p.symbol).tag(p).padding(.vertical, 4)
            }.listStyle(.sidebar)
            VStack(alignment: .leading, spacing: 0) {
                SupportLink(l: l, placement: .sidebar).padding(.horizontal, 6)
                Button(action: showAbout) {
                    Label(l("About Mac Pulse"), systemImage: "info.circle")
                }.buttonStyle(.plain).foregroundStyle(.secondary)
                    .padding(.horizontal).frame(minHeight: settingsFooterHeight)
            }
        }
    }

    private var detail: some View {
        let currentPage = activePage
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(currentPage.title(l)).font(.title.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                if currentPage == .agents {
                    Button {
                        c.find()
                    } label: {
                        Label(l("Find agents"), systemImage: "magnifyingglass")
                    }.disabled(c.finding)
                }
            }.padding(.horizontal, inset)
            Divider().padding(.horizontal, inset)
            ScrollView {
                switch currentPage {
                case .general: General(c: c)
                case .menu: MenuSettings(c: c)
                case .agents: AgentSettings(c: c)
                case .notifications: AlertSettingsView(c: c)
                }
            }
            .contentMargins(.horizontal, inset, for: .scrollContent)
            if currentPage == .general {
                GeneralFooter(
                    updates: updates,
                    l: l,
                    focusUpdate: effectiveFocusToken > 0,
                    focusToken: effectiveFocusToken
                )
                .padding(.horizontal, inset)
            }
        }
        .padding(.top, 32)
        .padding(.bottom, currentPage == .general ? 0 : inset)
    }
}

// Removing the toolbar button still lets AppKit collapse the sidebar by dragging the divider.
private struct PersistentSidebar: NSViewRepresentable {
    func makeNSView(context: Context) -> Anchor { Anchor() }
    func updateNSView(_ nsView: Anchor, context: Context) {}

    final class Anchor: NSView {
        private var observation: NSKeyValueObservation?
        private weak var trackedSidebar: NSSplitViewItem?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observation = nil
            trackedSidebar = nil
            guard window != nil else { return }
            var parent = superview
            while let view = parent {
                if let split = view as? NSSplitView, let controller = split.delegate as? NSSplitViewController,
                    let sidebar = controller.splitViewItems.first(where: { $0.behavior == .sidebar })
                {
                    trackedSidebar = sidebar
                    // SwiftUI restores canCollapse when the selected section changes.
                    observation = sidebar.observe(\.canCollapse, options: [.initial, .new]) {
                        [weak self] _, _ in
                        MainActor.assumeIsolated {
                            if self?.trackedSidebar?.canCollapse == true {
                                self?.trackedSidebar?.canCollapse = false
                            }
                        }
                    }
                    return
                }
                parent = view.superview
            }
        }
    }
}

struct Card<Content: View>: View {
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 12, content: content).padding(14).frame(
            maxWidth: .infinity, alignment: .leading
        )
        .background(.background.opacity(0.65), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(.quaternary))
    }
}

struct IntervalRow: View {
    let title: String
    @Binding var value: Double
    var current: Double
    var l: Language
    var minutes = false
    var body: some View {
        let unit = minutes ? l(" min") : l(" s")
        HStack {
            Text(title)
            Spacer()
            if current > value { Text(l("Now ") + String(Int(current)) + unit).foregroundStyle(.secondary) }
            Picker(title, selection: $value) {
                ForEach(minutes ? [1, 2, 5, 10, 15, 30, 60] : [2, 5, 10, 15, 30, 60], id: \.self) { n in
                    Text(l("Every ") + String(n) + unit).tag(Double(n))
                }
            }.labelsHidden().frame(width: 144)
        }
    }
}

struct General: View {
    @Bindable var c: Coordinator
    @State private var login = false
    @State private var error = false
    @State private var image: NSImage?
    @State private var hardware: DeviceInfo?
    var l: Language { c.l }

    init(c: Coordinator) {
        self.c = c
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 18) {
                if let image {
                    Image(nsImage: image).resizable().scaledToFit().frame(width: 120, height: 100)
                } else {
                    Image(systemName: "desktopcomputer").font(.largeTitle)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(hardware?.name ?? "Mac").font(.title.bold())
                    let os = ProcessInfo.processInfo.operatingSystemVersion
                    Text(
                        (hardware?.chip ?? "Apple Silicon") + " · " + Display().gb(Double(c.mac.total))
                            + " · macOS " + String(os.majorVersion) + "." + String(os.minorVersion)
                    ).foregroundStyle(.secondary)
                    if c.power.builtIn {
                        Label(
                            (c.power.battery ? l("On battery") : l("Power adapter")) + " · "
                                + Display().percent(c.power.charge.map(Double.init)),
                            systemImage: "battery.75percent")
                    }
                }
            }
            Card {
                HStack {
                    Label(l("App language"), systemImage: "globe")
                    Spacer()
                    Picker("", selection: $c.prefs.language) {
                        Text(l("System")).tag("system")
                        Text("Русский").tag("ru")
                        Text("English").tag("en")
                    }.labelsHidden().accessibilityLabel(l("App language")).frame(width: 144)
                }
                Divider()
                Toggle(isOn: Binding(get: { login }, set: setLogin)) {
                    Label(l("Open at login"), systemImage: "power")
                }
                if error {
                    Button(l("Check Login Items in System Settings")) {
                        SMAppService.openSystemSettingsLoginItems()
                    }
                }
                Divider()
                HotkeyRecorderRow(c: c)
                if c.power.builtIn {
                    Divider()
                    Toggle(isOn: $c.prefs.saving) {
                        Label {
                            VStack(alignment: .leading) {
                                Text(l("Save battery power"))
                                let interval = String(Int(max(15, c.prefs.background)))
                                Text(
                                    c.policy.saving
                                        ? l("Active. Refresh every ") + interval + l(" s.")
                                        : c.prefs.saving
                                            ? l("Activates on battery.") : l("Refresh less often on battery.")
                                ).font(.caption).foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: "leaf")
                        }
                    }
                }
            }
            Text(l("Metric refresh intervals")).font(.title3.bold())
            Card {
                IntervalRow(
                    title: l("In the background"), value: $c.prefs.background,
                    current: c.policy.saving ? 15 : 0, l: l)
                Divider()
                IntervalRow(
                    title: l("With the panel open"), value: $c.prefs.opened, current: c.policy.saving ? 5 : 0,
                    l: l)
            }
            Text(l("For memory, swap and CPU usage.")).font(.caption).foregroundStyle(.secondary)
        }.onAppear {
            image = NSImage(named: NSImage.computerName)
            Task { hardware = await Task.detached { DeviceInfo.current }.value }
            let status = c.launchAtLoginStatus()
            login = status == .enabled
            error = status == .requiresApproval
        }
    }

    func setLogin(_ on: Bool) {
        Task {
            do {
                let status = try await c.setLaunchAtLogin(on)
                login = status == .enabled
                error = status == .requiresApproval
            } catch {
                self.error = true
                login = c.launchAtLoginStatus() == .enabled
            }
        }
    }
}

struct GeneralFooter: View {
    let updates: Updates
    let l: Language
    let focusUpdate: Bool
    var focusToken = 0

    var body: some View {
        VStack(spacing: 14) {
            if let release = updates.newer {
                UpdateBanner(
                    release: release,
                    l: l,
                    focusUpdate: focusUpdate,
                    focusToken: focusToken,
                    activate: updates.activate
                )
            }
            versionRow.frame(minHeight: settingsFooterHeight)
        }
    }

    private var versionRow: some View {
        HStack(spacing: 3) {
            if updates.current != nil {
                Button("Mac Pulse " + updates.version) { updates.activate(.current) }.foregroundStyle(.blue)
            } else {
                Text("Mac Pulse " + updates.version)
            }
            let hint =
                l("Check for updates") + " · " + (updates.policy.success.map(l.date) ?? l("Never checked"))
                + " " + updates.message(l)
            Button {
                updates.check(manual: true)
            } label: {
                Group {
                    if updates.busy {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "arrow.triangle.2.circlepath").font(.system(size: 11))
                    }
                }.frame(width: 26, height: 26).contentShape(Rectangle())
            }.help(hint).accessibilityLabel(hint).disabled(
                updates.busy || !updates.policy.due(Date(), manual: true))
            if updates.manualResult {
                Text(updates.message(l)).font(.caption).help(
                    updates.status == .unavailable
                        ? l("No public release was found on GitHub.") : updates.message(l))
            }
            Spacer(minLength: 12)
            HStack(spacing: 3) {
                Text(verbatim: "by")
                Link("AnyKey", destination: URL(string: "https://macpulse.anykey.sh")!)
                    .fontWeight(.semibold).foregroundStyle(.tint)
            }.fixedSize()
        }.buttonStyle(.plain).foregroundStyle(.secondary)
    }
}
