import AppKit
import CoreGraphics
import IOKit.ps
import PulseCore

enum HardwareEvent: Sendable {
    case willSleep
    case didWake
    case screensDidSleep
    case screensDidWake
    case powerChanged
    case thermalChanged(ProcessInfo.ThermalState)
    case memoryPressureChanged(Pressure)
    case appBecameActive
}

@MainActor
final class HardwareObserver {
    private final class PowerCallbackBox {
        let notify: @Sendable () -> Void
        init(notify: @escaping @Sendable () -> Void) { self.notify = notify }
    }

    private var tokens: [NSObjectProtocol] = []
    private var pressureSource: DispatchSourceMemoryPressure?
    private var powerSource: CFRunLoopSource?
    private var powerBox: PowerCallbackBox?

    static func currentIdleSeconds() -> TimeInterval {
        [
            CGEventType.keyDown, .mouseMoved, .scrollWheel, .leftMouseDown, .rightMouseDown,
            .leftMouseDragged,
        ].map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }.min() ?? 0
    }

    func start(includeAppActivation: Bool, handler: @escaping @MainActor (HardwareEvent) -> Void) {
        stop()

        if includeAppActivation {
            tokens.append(
                NotificationCenter.default.addObserver(
                    forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
                ) { _ in
                    MainActor.assumeIsolated { handler(.appBecameActive) }
                }
            )
        }

        let box = PowerCallbackBox {
            Task { @MainActor in handler(.powerChanged) }
        }
        powerBox = box
        powerSource = IOPSNotificationCreateRunLoopSource(
            { raw in
                guard let raw else { return }
                let owner = Unmanaged<PowerCallbackBox>.fromOpaque(raw).takeUnretainedValue()
                owner.notify()
            },
            Unmanaged.passUnretained(box).toOpaque()
        )?.takeRetainedValue()
        if let powerSource {
            CFRunLoopAddSource(CFRunLoopGetMain(), powerSource, .commonModes)
        }

        let ws = NSWorkspace.shared.notificationCenter
        let workspaceEvents: [(Notification.Name, HardwareEvent)] = [
            (NSWorkspace.willSleepNotification, .willSleep),
            (NSWorkspace.didWakeNotification, .didWake),
            (NSWorkspace.screensDidSleepNotification, .screensDidSleep),
            (NSWorkspace.screensDidWakeNotification, .screensDidWake),
        ]
        for (name, event) in workspaceEvents {
            tokens.append(
                ws.addObserver(forName: name, object: nil, queue: .main) { _ in
                    MainActor.assumeIsolated { handler(event) }
                }
            )
        }

        tokens.append(
            NotificationCenter.default.addObserver(
                forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main
            ) { _ in
                let thermal = ProcessInfo.processInfo.thermalState
                MainActor.assumeIsolated { handler(.thermalChanged(thermal)) }
            }
        )

        let signal = DispatchSource.makeMemoryPressureSource(
            eventMask: [.normal, .warning, .critical], queue: .main)
        signal.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let flags = self?.pressureSource?.data else { return }
                let level: Pressure =
                    flags.contains(.critical) ? .critical : flags.contains(.warning) ? .warning : .normal
                handler(.memoryPressureChanged(level))
            }
        }
        pressureSource = signal
        signal.resume()
    }

    func stop() {
        let ws = NSWorkspace.shared.notificationCenter
        for token in tokens {
            NotificationCenter.default.removeObserver(token)
            ws.removeObserver(token)
        }
        tokens.removeAll()
        pressureSource?.cancel()
        pressureSource = nil
        if let powerSource {
            CFRunLoopSourceInvalidate(powerSource)
            self.powerSource = nil
        }
        powerBox = nil
    }
}
