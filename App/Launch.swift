import AppKit
import PulseCore

@main
@MainActor
final class Launch: NSObject, NSApplicationDelegate {
    static func main() {
        let app = NSApplication.shared
        let options = LaunchOptions()
        if options.notificationStatusOnly {
            Task {
                let access = NotificationAccess()
                await access.refresh()
                print("Mac Pulse notification authorization —", access.statusText)
                app.terminate(nil)
            }
            app.run()
            return
        }
        let delegate = Launch()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    private var item: NSStatusItem!
    private var model: Coordinator!
    private var updates: Updates!
    private var hotkeys: GlobalHotkeyCenter?
    private var router: WindowRouter!
    private var observers: [NSObjectProtocol] = []
    private var previous: [MenuGroup]?
    private var previousOptions: MenuOptions?
    private var swapAnimation: SwapAnimation?
    private var pendingRoute: AppRoute?
    private lazy var publisher = WidgetPublisher()

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !AppBootstrap.isRunningUnderXCTest else { return }

        let options = LaunchOptions()
        let runtime = AppBootstrap.makeRuntime(options: options)
        model = runtime.model
        updates = runtime.updates
        hotkeys = runtime.hotkeys
        router = WindowRouter(
            model: model, updates: updates, isInteractive: !AppBootstrap.isBenchmarkBuild)
        router.onToggleHotkey = { [weak self] in self?.toggleFromHotkey() }
        hotkeys?.onTrigger = { [weak self] in self?.toggleFromHotkey() }

        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        AppBootstrap.configureStatusButton(item.button, target: self, action: #selector(toggleFromButton))

        AppBootstrap.installMainMenu(
            onAbout: { [weak self] in self?.router?.showAbout() },
            onSettings: { [weak self] in self?.router?.openSettingsFromShortcut() },
            onRefresh: { [weak self] in
                guard let model = self?.model, model.canRefreshQuotas else { return }
                model.retry()
            },
            onClose: { [weak self] in self?.router?.handleCloseCommand() }
        )

        model.render = { [weak self] in self?.render() }
        if !AppBootstrap.isBenchmarkBuild {
            model.publish = { [weak self] stopped in
                guard let self else { return }
                let wrote = self.publisher.publish(
                    mac: self.model.mac,
                    visible: self.model.visible,
                    interval: self.model.policy.quota,
                    language: self.model.prefs.language,
                    widgetCount: self.model.policy.widgetCount,
                    at: self.model.environment.now(),
                    stopped: stopped
                )
                if wrote { self.model.recordPublicationCalled() }
            }
            model.notices.onOpen = { [weak self] target in self?.route(target) }
            model.checkRelease = { [weak self] in self?.updates.check(manual: false) }
        }

        observers.append(
            NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.render() }
            }
        )
        observers.append(
            NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.previous = nil
                    self?.render()
                }
            }
        )

        render()
        model.start(observeAppActivation: !AppBootstrap.isBenchmarkBuild)

        if let target = pendingRoute {
            openAfterLaunch(target)
            pendingRoute = nil
        }

        AppBootstrap.configureAutomatedHooks(
            options: options,
            model: model,
            router: router,
            statusItem: item,
            openAfterLaunch: { [weak self] target in self?.openAfterLaunch(target) }
        )
    }

    // At launch AppKit may not have attached the status item to its window yet.
    // Never poll for a hidden item in the background.
    private func openAfterLaunch(_ target: AppRoute = .summary) {
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1))
            self?.route(target)
        }
    }

    func render() {
        guard let button = item?.button else { return }
        let groups = MenuLayout.groups(
            model.mac, model.visible, model.prefs, model.policy, at: model.displayTime,
            contrast: NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast)
        let options = model.prefs.menu
        guard previous != groups || options != previousOptions else { return }
        let scale = button.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        let drawing = MenuDrawing(style: options.style, scale: scale)
        swapAnimation?.stop()
        swapAnimation = nil
        if let previous, options == previousOptions,
            let frame = drawing.swapFrames(from: previous, to: groups, limit: options.width),
            !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        {
            swapAnimation = SwapAnimation.play { [weak button] t in button?.image = frame(t) }
        } else {
            button.image = drawing.image(groups, limit: options.width)
        }
        previous = groups
        previousOptions = options
        let text = (["Mac Pulse"] + groups.map(\.speech)).joined(separator: "\n")
        button.toolTip = text
        button.setAccessibilityLabel(text)
    }

    static func isStatusItemVisibleOnScreen(_ item: NSStatusItem?) -> Bool {
        guard let item, item.isVisible, let window = item.button?.window else { return false }
        return window.occlusionState.contains(.visible)
    }

    @objc func toggleFromButton() {
        router?.togglePanel(
            button: item?.button,
            isStatusVisible: Self.isStatusItemVisibleOnScreen(item),
            fromStatusButtonClick: true
        )
    }

    func toggleFromHotkey() {
        router?.togglePanel(
            button: item?.button,
            isStatusVisible: Self.isStatusItemVisibleOnScreen(item),
            fromStatusButtonClick: false
        )
    }

    func route(_ target: AppRoute) {
        guard router != nil else {
            pendingRoute = target
            return
        }
        router.route(
            target, button: item?.button, isStatusVisible: Self.isStatusItemVisibleOnScreen(item))
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        router?.showSettings(.general)
        return false
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard !AppBootstrap.isBenchmarkBuild,
            let url = urls.first,
            let target = AppRoute(url: url)
        else { return }
        route(target)
    }

    func applicationWillTerminate(_ notification: Notification) {
        let ws = NSWorkspace.shared.notificationCenter
        for token in observers {
            NotificationCenter.default.removeObserver(token)
            ws.removeObserver(token)
        }
        observers.removeAll()
        hotkeys?.stop()
        model?.stop()
    }
}
