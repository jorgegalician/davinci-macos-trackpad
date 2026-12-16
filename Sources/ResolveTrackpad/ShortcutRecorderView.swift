import AppKit
import Carbon.HIToolbox
import ResolveTrackpadCore
import SwiftUI

/// Interactive macOS shortcut capture button (click to record, Delete to unassign, Esc to cancel).
struct ShortcutRecorderView: View {
    @Binding var shortcut: KeyShortcut?
    var onRecordingChange: ((Bool) -> Void)?

    @State private var isRecording = false
    @State private var eventMonitor: Any?

    var body: some View {
        HStack(spacing: 6) {
            Button {
                if isRecording {
                    stopRecording()
                } else {
                    startRecording()
                }
            } label: {
                Text(buttonTitle)
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(isRecording ? Color.accentColor : (shortcut == nil ? Color.secondary : Color.primary))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(isRecording ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.07))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(
                                isRecording ? Color.accentColor : Color.primary.opacity(0.12),
                                lineWidth: 1
                            )
                    )
            }
            .buttonStyle(.plain)
            .help("Click, then press ⌘/⌃/⌥ + key (Delete to clear, Esc to cancel)")

            if shortcut != .defaultZoomCenterToggle {
                Button {
                    shortcut = .defaultZoomCenterToggle
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Reset to default (⌃⌥⌘M)")
            }
        }
        .onDisappear {
            stopRecording()
        }
    }

    private var buttonTitle: String {
        if isRecording { return "Press keys…" }
        return shortcut?.displayString ?? "None"
    }

    private func startRecording() {
        stopRecording()
        NSApp.activate(ignoringOtherApps: true)
        NSApp.windows.first(where: { $0.isVisible && $0.canBecomeKey && !$0.ignoresMouseEvents })?.makeKey()
        isRecording = true
        onRecordingChange?(true)

        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // Escape cancels recording.
            if event.keyCode == UInt16(kVK_Escape) {
                stopRecording()
                return nil
            }

            let mods = extractModifiers(from: event.modifierFlags)

            // Backspace / Forward Delete with no modifiers unassigns the shortcut.
            if mods.isEmpty && (event.keyCode == UInt16(kVK_Delete) || event.keyCode == UInt16(kVK_ForwardDelete)) {
                shortcut = nil
                stopRecording()
                return nil
            }

            // Require Command, Control, or Option so bare Shift+letter typing is never stolen.
            guard mods.hasPrimaryModifier else {
                NSSound.beep()
                return nil
            }

            shortcut = KeyShortcut(keyCode: event.keyCode, modifiers: mods)
            stopRecording()
            return nil
        }
    }

    private func stopRecording() {
        if isRecording {
            isRecording = false
            onRecordingChange?(false)
        }
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
        }
    }

    private func extractModifiers(from flags: NSEvent.ModifierFlags) -> ShortcutModifiers {
        var result: ShortcutModifiers = []
        if flags.contains(.control) { result.insert(.control) }
        if flags.contains(.option) { result.insert(.option) }
        if flags.contains(.shift) { result.insert(.shift) }
        if flags.contains(.command) { result.insert(.command) }
        return result
    }
}
