import AppKit
import PulseCore
import SwiftUI

struct HotkeyRecorderRow: View {
    enum KeyAction: Equatable {
        case cancel
        case clear
        case record(Hotkey)
        case reject
    }

    static func interpret(keyCode: UInt16, flags: NSEvent.ModifierFlags) -> KeyAction {
        let clean = flags.intersection(.deviceIndependentFlagsMask)
        let hasPrimary = clean.contains(.command) || clean.contains(.option) || clean.contains(.control)
        if keyCode == 53 && !hasPrimary { return .cancel }
        if (keyCode == 51 || keyCode == 117) && !hasPrimary { return .clear }
        if let hotkey = Hotkey(
            keyCode: keyCode,
            command: clean.contains(.command),
            option: clean.contains(.option),
            control: clean.contains(.control),
            shift: clean.contains(.shift)
        ) {
            return .record(hotkey)
        }
        return .reject
    }

    @Bindable var c: Coordinator
    @State private var recording = false
    @State private var monitor: Any?
    var l: Language { c.l }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(l("Panel shortcut"), systemImage: "command")
                Spacer()
                if c.prefs.hotkey != nil && !recording {
                    Button {
                        c.prefs.hotkey = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help(l("Clear shortcut"))
                    .accessibilityLabel(l("Clear shortcut"))
                }
                Button {
                    if recording {
                        stopRecording()
                    } else {
                        startRecording()
                    }
                } label: {
                    Text(buttonTitle)
                        .font(
                            .system(
                                size: 12, weight: c.prefs.hotkey != nil && !recording ? .semibold : .regular)
                        )
                        .foregroundStyle(c.prefs.hotkey == nil && !recording ? .secondary : .primary)
                        .padding(.horizontal, 10)
                        .frame(minWidth: 118, minHeight: 24)
                        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6).stroke(
                                recording ? Color.accentColor : Color.secondary.opacity(0.3),
                                lineWidth: recording ? 2 : 1
                            )
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(l("Panel shortcut"))
                .accessibilityValue(accessibilityValueText)
            }
            if c.hotkeyRegistrationFailed {
                Text(l("Shortcut is already in use by another app."))
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .onDisappear { stopRecording() }
    }

    private var buttonTitle: String {
        if recording { return l("Press keys…") }
        return c.prefs.hotkey?.displayString ?? l("Record shortcut")
    }

    private var accessibilityValueText: String {
        if recording { return l("Press keys…") }
        return c.prefs.hotkey?.spoken(l) ?? l("Record shortcut")
    }

    private func startRecording() {
        guard !recording else { return }
        recording = true
        c.setHotkeyRecording(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            handleKeyEvent(event)
        }
    }

    private func stopRecording() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        if recording {
            recording = false
            c.setHotkeyRecording(false)
        }
    }

    private func handleKeyEvent(_ event: NSEvent) -> NSEvent? {
        switch Self.interpret(keyCode: event.keyCode, flags: event.modifierFlags) {
        case .cancel:
            stopRecording()
        case .clear:
            stopRecording()
            c.prefs.hotkey = nil
        case .record(let next):
            stopRecording()
            c.prefs.hotkey = next
        case .reject:
            NSSound.beep()
        }
        return nil
    }
}
