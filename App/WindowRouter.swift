import AppKit
import Observation
import PulseCore
import SwiftUI

@Observable
@MainActor
final class PanelNavigation {
    private(set) var token = 0
    private(set) var details: SystemMetric?
    private(set) var expanded: Provider?

    func apply(_ route: AppRoute) {
        switch route {
        case .memory:
            details = .ram
            expanded = nil
        case .agent(let provider):
            details = nil
            expanded = provider
        case .summary, .limits:
            details = nil
            expanded = nil
        }
        token &+= 1
    }
}

@Observable
@MainActor
final class SettingsNavigation {
    var page: Page = .general
    private(set) var focusUpdateToken = 0

    func apply(_ page: Page, focusUpdate: Bool) {
        self.page = page
        if focusUpdate {
            focusUpdateToken &+= 1
        }
    }
}

private final class FloatingPanelWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { close() }
}

@MainActor
final class WindowRouter: NSObject, NSPopoverDelegate, NSWindowDelegate {
    enum LocalShortcutAction: Equatable {
        case togglePanel
        case consumeRepeat
        case openSettings
        case refreshQuotas
        case closeCurrent
        case quitApp
    }

    static func localShortcutAction(
        keyCode: UInt16,
        flags: NSEvent.ModifierFlags,
        charactersIgnoringModifiers: String?,
        isRepeat: Bool = false,
        hotkey: Hotkey?,
        isRecordingHotkey: Bool
    ) -> LocalShortcutAction? {
        guard !isRecordingHotkey else { return nil }
        let clean = flags.intersection([.command, .option, .control, .shift])
        if let hotkey,
            let pressed = Hotkey(
                keyCode: keyCode,
                command: clean.contains(.command),
                option: clean.contains(.option),
                control: clean.contains(.control),
                shift: clean.contains(.shift)
            ),
            pressed == hotkey
        {
            return isRepeat ? .consumeRepeat : .togglePanel
        }
        guard clean == [.command],
            let chars = charactersIgnoringModifiers,
            chars.unicodeScalars.contains(where: { !$0.isASCII })
        else { return nil }
        switch keyCode {
        case 43: return .openSettings
        case 15: return .refreshQuotas
        case 13: return .closeCurrent
        case 12: return .quitApp
        default: return nil
        }
    }

    static func isNonLatinSettingsShortcut(
        keyCode: UInt16, flags: NSEvent.ModifierFlags, charactersIgnoringModifiers: String?
    ) -> Bool {
        localShortcutAction(
            keyCode: keyCode,
            flags: flags,
            charactersIgnoringModifiers: charactersIgnoringModifiers,
            hotkey: nil,
            isRecordingHotkey: false
        ) == .openSettings
    }

    let model: Coordinator
    let updates: Updates
    let isInteractive: Bool
    var onPopoverClosedInBenchmark: (() -> Void)?
    var onToggleHotkey: (() -> Void)?
    var onQuit: () -> Void = { NSApp.terminate(nil) }

    let popover = NSPopover()
    private(set) var floatingPanel: NSPanel?
    private(set) var settingsWindow: NSWindow?
    private(set) var aboutWindow: NSWindow?
    let panelNavigation = PanelNavigation()
    let settingsNavigation = SettingsNavigation()
    private var lastPanelCloseUptime = -Double.infinity
    private var shortcutMonitor: Any?

    init(model: Coordinator, updates: Updates, isInteractive: Bool = true) {
        self.model = model
        self.updates = updates
        self.isInteractive = isInteractive
        super.init()
        popover.behavior = .transient
        popover.delegate = self
    }

    var isPanelShown: Bool { popover.isShown || floatingPanel?.isVisible == true }

    private func activateApp() {
        guard isInteractive else { return }
        NSApp.activate(ignoringOtherApps: true)
    }

    func handleLocalKeyDown(_ event: NSEvent) -> NSEvent? {
        guard
            let action = Self.localShortcutAction(
                keyCode: event.keyCode,
                flags: event.modifierFlags,
                charactersIgnoringModifiers: event.charactersIgnoringModifiers,
                isRepeat: event.isARepeat,
                hotkey: model.prefs.hotkey,
                isRecordingHotkey: model.isRecordingHotkey
            )
        else { return event }
        switch action {
        case .togglePanel:
            if let onToggleHotkey {
                onToggleHotkey()
            } else {
                togglePanel(button: nil, isStatusVisible: false, fromStatusButtonClick: false)
            }
        case .consumeRepeat:
            break
        case .openSettings:
            openSettingsFromShortcut()
        case .refreshQuotas:
            if model.canRefreshQuotas { model.retry() }
        case .closeCurrent:
            handleCloseCommand()
        case .quitApp:
            onQuit()
        }
        return nil
    }

    private func updateShortcutMonitor() {
        let needsMonitor =
            isInteractive
            && (isPanelShown || settingsWindow?.isVisible == true || aboutWindow?.isVisible == true)
        if needsMonitor, shortcutMonitor == nil {
            shortcutMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                self?.handleLocalKeyDown(event) ?? event
            }
        } else if !needsMonitor, let shortcutMonitor {
            NSEvent.removeMonitor(shortcutMonitor)
            self.shortcutMonitor = nil
        }
    }

    func togglePanel(
        button: NSStatusBarButton?, isStatusVisible: Bool, fromStatusButtonClick: Bool = false
    ) {
        guard isInteractive else { return }
        if isPanelShown {
            closePanel()
        } else if fromStatusButtonClick && model.uptime - lastPanelCloseUptime < 0.25 {
            // An active transient popover closes on mouseDown before NSStatusBarButton's mouseUp action fires.
            return
        } else {
            showPanel(.summary, button: button, isStatusVisible: isStatusVisible)
        }
    }

    func route(_ target: AppRoute, button: NSStatusBarButton?, isStatusVisible: Bool) {
        switch target {
        case .agent(let provider) where !model.visible.contains(where: { $0.id == provider }):
            showSettings(.agents)
        case .limits where model.visible.isEmpty:
            showSettings(.agents)
        default:
            showPanel(target, button: button, isStatusVisible: isStatusVisible)
        }
    }

    private func makePanelHostingController() -> NSHostingController<Panel> {
        let view = Panel(
            c: model,
            updates: updates,
            settings: { [weak self] focus in self?.showSettings(.general, focusUpdate: focus) },
            navigation: panelNavigation,
            details: panelNavigation.details,
            expanded: panelNavigation.expanded
        )
        let host = NSHostingController(rootView: view)
        host.sizingOptions = [.preferredContentSize]
        return host
    }

    func showPanel(_ target: AppRoute = .summary, button: NSStatusBarButton?, isStatusVisible: Bool) {
        panelNavigation.apply(target)
        if let button, button.window != nil, isStatusVisible {
            if let floating = floatingPanel, floating.isVisible {
                floating.close()
            }
            if popover.isShown {
                activateApp()
                popover.contentViewController?.view.window?.makeKeyAndOrderFront(nil)
                return
            }
            popover.contentViewController = makePanelHostingController()
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            activateApp()
            popover.contentViewController?.view.window?.makeKeyAndOrderFront(nil)
            model.panel(true)
            updateShortcutMonitor()
            return
        }

        if popover.isShown {
            popover.performClose(nil)
        }
        if let existing = floatingPanel, existing.isVisible {
            activateApp()
            existing.makeKeyAndOrderFront(nil)
            return
        }
        let host = makePanelHostingController()
        let panel = FloatingPanelWindow(contentViewController: host)
        panel.styleMask = [.titled, .closable, .fullSizeContentView]
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        panel.isFloatingPanel = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isMovableByWindowBackground = true
        panel.delegate = self
        host.view.layoutSubtreeIfNeeded()
        let fitting = host.view.fittingSize
        panel.setContentSize(NSSize(width: max(352, fitting.width), height: max(200, fitting.height)))
        if let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) })
            ?? NSScreen.main
        {
            let visible = screen.visibleFrame
            panel.setFrameTopLeftPoint(
                NSPoint(x: visible.maxX - panel.frame.width - 12, y: visible.maxY - 8))
        }
        floatingPanel = panel
        activateApp()
        panel.makeKeyAndOrderFront(nil)
        model.panel(true)
        updateShortcutMonitor()
    }

    func closePanel() {
        if popover.isShown {
            popover.performClose(nil)
        }
        if let panel = floatingPanel {
            panel.close()
        }
    }

    func handleCloseCommand() {
        if isPanelShown {
            closePanel()
        } else {
            NSApp.keyWindow?.performClose(nil)
        }
    }

    func openSettingsFromShortcut() {
        if settingsWindow?.isVisible == true {
            activateApp()
            settingsWindow?.makeKeyAndOrderFront(nil)
        } else {
            showSettings(.general)
        }
    }

    func showSettings(_ page: Page, focusUpdate: Bool = false) {
        guard isInteractive else { return }
        closePanel()
        settingsNavigation.apply(page, focusUpdate: focusUpdate)
        if settingsWindow == nil {
            let initialSize = NSSize(width: 780, height: 670)
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: initialSize),
                styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            window.title = "Mac Pulse"
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.isReleasedWhenClosed = false
            window.delegate = self
            let view = SettingsView(
                c: model,
                updates: updates,
                page: page,
                focusUpdate: focusUpdate,
                navigation: settingsNavigation
            ) { [weak self] in
                self?.showAbout()
            }
            let host = NSHostingController(rootView: view)
            host.sizingOptions = [.minSize]
            window.contentViewController = host
            window.setContentSize(initialSize)
            window.center()
            settingsWindow = window
        }
        activateApp()
        settingsWindow?.makeKeyAndOrderFront(nil)
        updateShortcutMonitor()
    }

    func showAbout() {
        closePanel()
        if aboutWindow == nil {
            let host = NSHostingController(rootView: AboutView(c: model, updates: updates))
            host.sizingOptions = [.preferredContentSize]
            let window = NSWindow(contentViewController: host)
            window.styleMask = [.titled, .closable, .fullSizeContentView]
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.isReleasedWhenClosed = false
            window.delegate = self
            host.view.layoutSubtreeIfNeeded()
            let fitting = host.view.fittingSize
            if fitting.width > 0 && fitting.height > 0 {
                window.setContentSize(fitting)
            }
            window.center()
            aboutWindow = window
        }
        aboutWindow?.title = model.l("About Mac Pulse")
        activateApp()
        aboutWindow?.makeKeyAndOrderFront(nil)
        updateShortcutMonitor()
    }

    func popoverDidClose(_ notification: Notification) {
        lastPanelCloseUptime = model.uptime
        model.panel(false)
        popover.contentViewController = nil
        updateShortcutMonitor()
        onPopoverClosedInBenchmark?()
    }

    func windowDidResignKey(_ notification: Notification) {
        guard isInteractive, let window = notification.object as? NSWindow, window === floatingPanel else {
            return
        }
        window.close()
    }

    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow else { return }
        if closing === settingsWindow {
            closing.contentViewController = nil
            settingsWindow = nil
            updateShortcutMonitor()
        } else if closing === aboutWindow {
            aboutWindow = nil
            updateShortcutMonitor()
        } else if closing === floatingPanel {
            lastPanelCloseUptime = model.uptime
            closing.contentViewController = nil
            floatingPanel = nil
            model.panel(false)
            updateShortcutMonitor()
            onPopoverClosedInBenchmark?()
        }
    }
}
