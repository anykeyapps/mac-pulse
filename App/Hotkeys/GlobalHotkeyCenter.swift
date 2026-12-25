import Carbon.HIToolbox
import Foundation
import PulseCore

@MainActor
final class GlobalHotkeyCenter {
    private static let signature: OSType = 0x4D50_4C53  // 'MPLS'
    var onTrigger: (() -> Void)?

    private var desired: Hotkey?
    private var suspended = false
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private var nextID: UInt32 = 1
    private var activeID: UInt32 = 0

    @discardableResult
    func register(_ hotkey: Hotkey?) -> Bool {
        desired = hotkey
        guard !suspended else {
            unregisterCurrent()
            return true
        }
        return apply(hotkey)
    }

    func setSuspended(_ suspended: Bool) {
        guard self.suspended != suspended else { return }
        self.suspended = suspended
        if suspended {
            unregisterCurrent()
        } else {
            _ = apply(desired)
        }
    }

    func stop() {
        desired = nil
        suspended = false
        unregisterCurrent()
        if let handlerRef {
            RemoveEventHandler(handlerRef)
            self.handlerRef = nil
        }
    }

    private func unregisterCurrent() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        activeID = 0
    }

    private func installHandlerIfNeeded() {
        guard handlerRef == nil else { return }
        var spec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let pointer = Unmanaged.passUnretained(self).toOpaque()
        var installed: EventHandlerRef?
        let status = InstallEventHandler(
            GetEventDispatcherTarget(),
            { _, event, userData in
                guard let event, let userData else { return OSStatus(eventNotHandledErr) }
                var hotKeyID = EventHotKeyID()
                let err = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard err == noErr, hotKeyID.signature == GlobalHotkeyCenter.signature else {
                    return OSStatus(eventNotHandledErr)
                }
                let center = Unmanaged<GlobalHotkeyCenter>.fromOpaque(userData).takeUnretainedValue()
                MainActor.assumeIsolated {
                    if hotKeyID.id == center.activeID {
                        center.onTrigger?()
                    }
                }
                return noErr
            },
            1,
            &spec,
            pointer,
            &installed
        )
        if status == noErr {
            handlerRef = installed
        }
    }

    private func apply(_ hotkey: Hotkey?) -> Bool {
        unregisterCurrent()
        guard let hotkey else { return true }
        installHandlerIfNeeded()
        nextID &+= 1
        let id = nextID
        let hotKeyID = EventHotKeyID(signature: Self.signature, id: id)
        var modifiers: UInt32 = 0
        if hotkey.command { modifiers |= UInt32(cmdKey) }
        if hotkey.option { modifiers |= UInt32(optionKey) }
        if hotkey.control { modifiers |= UInt32(controlKey) }
        if hotkey.shift { modifiers |= UInt32(shiftKey) }
        var registered: EventHotKeyRef?
        let status = RegisterEventHotKey(
            UInt32(hotkey.keyCode),
            modifiers,
            hotKeyID,
            GetEventDispatcherTarget(),
            OptionBits(kEventHotKeyExclusive),
            &registered
        )
        guard status == noErr, let registered else { return false }
        hotKeyRef = registered
        activeID = id
        return true
    }
}
