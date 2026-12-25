import AppKit
import Foundation
import PulseCore
import PulseSources

struct LaunchOptions: Sendable {
    let notificationStatusOnly: Bool
    let demo: Bool
    let demoErrors: Bool
    let openPanel: Bool
    let runProbe: Bool
    let benchmarkFiltered: Bool

    init(arguments: [String] = CommandLine.arguments) {
        notificationStatusOnly = arguments.contains("--notification-status")
        demo = arguments.contains("--demo")
        demoErrors = arguments.contains("--errors")
        openPanel = arguments.contains("--panel")
        runProbe = arguments.contains("--probe")
        benchmarkFiltered = arguments.contains("--filter")
    }
}

@MainActor
private final class MainMenuActions: NSObject {
    let onAbout: () -> Void
    let onSettings: () -> Void
    let onRefresh: () -> Void
    let onClose: () -> Void

    init(
        onAbout: @escaping () -> Void,
        onSettings: @escaping () -> Void,
        onRefresh: @escaping () -> Void,
        onClose: @escaping () -> Void
    ) {
        self.onAbout = onAbout
        self.onSettings = onSettings
        self.onRefresh = onRefresh
        self.onClose = onClose
    }

    @objc func openAbout(_ sender: Any?) { onAbout() }
    @objc func openSettings(_ sender: Any?) { onSettings() }
    @objc func refreshQuotas(_ sender: Any?) { onRefresh() }
    @objc func closeCurrent(_ sender: Any?) { onClose() }
}

@MainActor
enum AppBootstrap {
    private static var menuActions: MainMenuActions?

    static var isRunningUnderXCTest: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || NSClassFromString("XCTestCase") != nil
    }

    static var isBenchmarkBuild: Bool {
        #if PULSE_BENCHMARK
            true
        #else
            false
        #endif
    }

    static func configureStatusButton(
        _ button: NSStatusBarButton?, target: AnyObject, action: Selector
    ) {
        button?.target = target
        button?.action = action
        _ = button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
    }

    static func makeMainMenu(
        onAbout: @escaping () -> Void = {},
        onSettings: @escaping () -> Void = {},
        onRefresh: @escaping () -> Void = {},
        onClose: @escaping () -> Void = {}
    ) -> NSMenu {
        let actions = MainMenuActions(
            onAbout: onAbout, onSettings: onSettings, onRefresh: onRefresh, onClose: onClose)
        menuActions = actions

        let menu = NSMenu()

        let appMenu = NSMenu(title: "Mac Pulse")
        let about = NSMenuItem(
            title: "About Mac Pulse", action: #selector(MainMenuActions.openAbout(_:)), keyEquivalent: "")
        about.target = actions
        appMenu.addItem(about)
        appMenu.addItem(.separator())
        let settings = NSMenuItem(
            title: "Settings…", action: #selector(MainMenuActions.openSettings(_:)), keyEquivalent: ",")
        settings.target = actions
        appMenu.addItem(settings)
        let refresh = NSMenuItem(
            title: "Refresh Quotas", action: #selector(MainMenuActions.refreshQuotas(_:)), keyEquivalent: "r")
        refresh.target = actions
        appMenu.addItem(refresh)
        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: "Quit Mac Pulse", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let appRoot = NSMenuItem()
        appRoot.submenu = appMenu
        menu.addItem(appRoot)

        let fileMenu = NSMenu(title: "File")
        let close = NSMenuItem(
            title: "Close", action: #selector(MainMenuActions.closeCurrent(_:)), keyEquivalent: "w")
        close.target = actions
        fileMenu.addItem(close)
        let fileRoot = NSMenuItem()
        fileRoot.submenu = fileMenu
        menu.addItem(fileRoot)

        let edit = NSMenu(title: "Edit")
        for (name, selector, key) in [
            ("Cut", "cut:", "x"),
            ("Copy", "copy:", "c"),
            ("Paste", "paste:", "v"),
            ("Select All", "selectAll:", "a"),
        ] {
            edit.addItem(withTitle: name, action: NSSelectorFromString(selector), keyEquivalent: key)
        }
        let editRoot = NSMenuItem()
        editRoot.submenu = edit
        menu.addItem(editRoot)

        return menu
    }

    static func installMainMenu(
        onAbout: @escaping () -> Void = {},
        onSettings: @escaping () -> Void = {},
        onRefresh: @escaping () -> Void = {},
        onClose: @escaping () -> Void = {}
    ) {
        NSApp.mainMenu = makeMainMenu(
            onAbout: onAbout, onSettings: onSettings, onRefresh: onRefresh, onClose: onClose)
    }

    static func makeRuntime(
        options: LaunchOptions
    ) -> (model: Coordinator, updates: Updates, hotkeys: GlobalHotkeyCenter?) {
        let notices = Notifications()
        #if PULSE_BENCHMARK
            let defaults = UserDefaults(suiteName: "MacPulse.measure." + UUID().uuidString)!
            if options.benchmarkFiltered {
                var prefs = Preferences()
                prefs.runningOnly = true
                defaults.register(
                    defaults: [PulseConstants.preferencesKey: try! JSONEncoder().encode(prefs)])
            }
            let fixtures = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("Fixtures")
            let client = AgentClient(directories: [fixtures], timeout: 10)
            let env = AppEnvironment.live(
                defaults: defaults, client: client, notices: notices, enableExternalIntegrations: false)
            let model = Coordinator(environment: env, notices: notices)
            precondition(model.isBenchmarkIsolated)
            let updates = Updates(store: defaults, fetch: { _ in throw URLError(.notConnectedToInternet) })
            return (model, updates, nil)
        #else
            if options.demo {
                let defaults = UserDefaults(suiteName: "MacPulse.demo." + UUID().uuidString)!
                let model = Coordinator(environment: .demo(defaults: defaults), notices: notices)
                model.example(error: options.demoErrors)
                let updates = Updates(store: defaults, fetch: { _ in throw URLError(.notConnectedToInternet) })
                return (model, updates, nil)
            }
            let defaults = UserDefaults.standard
            let hotkeys = GlobalHotkeyCenter()
            let model = Coordinator(
                environment: .live(defaults: defaults, notices: notices, hotkeys: hotkeys),
                notices: notices
            )
            let updates = Updates(store: defaults)
            return (model, updates, hotkeys)
        #endif
    }

    static func configureAutomatedHooks(
        options: LaunchOptions,
        model: Coordinator,
        router: WindowRouter,
        statusItem: NSStatusItem,
        openAfterLaunch: @escaping @MainActor (AppRoute) -> Void
    ) {
        #if PULSE_BENCHMARK
            if options.openPanel {
                router.popover.behavior = .applicationDefined
                router.onPopoverClosedInBenchmark = { NSApp.terminate(nil) }
                openAfterLaunch(.summary)
            }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(20))
                let valid =
                    model.readings.count == 2
                    && model.mac[.cpu].state == .current
                    && model.mac[.ram].state == .current
                    && (model.mac[.ram].value ?? 0) > 1_048_576
                    && model.prefs.runningOnly == options.benchmarkFiltered
                    && (options.benchmarkFiltered || model.visible.count == 2)
                    && router.isPanelShown == options.openPanel
                if !valid {
                    print("Invalid benchmark state. Panel visible:", router.isPanelShown)
                    NSApp.terminate(nil)
                }
            }
        #else
            if options.demo && options.openPanel {
                openAfterLaunch(.summary)
            }
            if options.demo && options.runProbe {
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(1))
                    let visibleOnScreen = Launch.isStatusItemVisibleOnScreen(statusItem)
                    print(
                        "status item", statusItem.button?.bounds as Any, "image",
                        statusItem.button?.image?.size as Any, "visible", visibleOnScreen)
                    if !options.openPanel {
                        router.showPanel(
                            .summary, button: statusItem.button, isStatusVisible: visibleOnScreen)
                    }
                    try? await Task.sleep(for: .seconds(2))
                    print("popover", router.isPanelShown, router.popover.contentSize)
                    router.closePanel()
                    router.showSettings(.menu)
                    try? await Task.sleep(for: .seconds(2))
                    print(
                        "settings", router.settingsWindow?.isVisible as Any, router.settingsWindow?.frame as Any
                    )
                    NSApp.terminate(nil)
                }
            }
        #endif
    }
}
