import AppKit
import Carbon.HIToolbox
import CoreGraphics
import Foundation
import os
import ResolveTrackpadCore

/// Emits tagged synthetic CGEvents and Force Touch haptics cleanly without feeding back into event taps.
final class EventSynthesizer: @unchecked Sendable {
    /// Magic userData tag stamped onto every synthetic CGEvent we post so GestureTapController ignores it.
    static let syntheticEventTag: Int64 = 0x5254_5041_4400

    private let lock = NSLock()
    private let watchdogQueue = DispatchQueue(label: "com.resolvetrackpad.option-watchdog")
    private var isHoldingVirtualOption: Bool = false
    private var holdGeneration: UInt64 = 0
    private var optionWatchdog: DispatchWorkItem?

    func emitZoomScroll(
        _ command: SyntheticZoomScroll,
        at location: CGPoint,
        syncVirtualOptionKey: Bool
    ) {
        let source = CGEventSource(stateID: .hidSystemState)

        if syncVirtualOptionKey && command.modifier == .option {
            if command.phase.isTerminal {
                releaseVirtualOptionIfNeeded(expectedGeneration: nil, source: source)
            } else {
                holdVirtualOptionIfNeeded(source: source)
            }
        } else if command.phase.isTerminal {
            releaseVirtualOptionIfNeeded(expectedGeneration: nil, source: source)
        }

        let units: CGScrollEventUnit = command.isContinuous ? .pixel : .line
        guard let scrollEvent = CGEvent(
            scrollWheelEvent2Source: source,
            units: units,
            wheelCount: 1,
            wheel1: command.deltaY,
            wheel2: 0,
            wheel3: 0
        ) else {
            return
        }

        scrollEvent.location = location
        scrollEvent.setIntegerValueField(.eventSourceUserData, value: Self.syntheticEventTag)

        if command.isContinuous {
            scrollEvent.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            scrollEvent.setIntegerValueField(.scrollWheelEventScrollPhase, value: command.phase.cgScrollPhaseRawValue)
            scrollEvent.setIntegerValueField(.scrollWheelEventMomentumPhase, value: 0)
        } else {
            scrollEvent.setIntegerValueField(.scrollWheelEventIsContinuous, value: 0)
            scrollEvent.setIntegerValueField(.scrollWheelEventScrollPhase, value: 0)
        }

        scrollEvent.flags = cgFlags(for: command.modifier)
        scrollEvent.post(tap: .cghidEventTap)
    }

    func emitScrub(_ command: ScrubCommand, toPID targetPID: pid_t) {
        guard targetPID > 0 else { return }
        let keyCode: CGKeyCode = (command.direction == .forward)
            ? CGKeyCode(kVK_RightArrow)
            : CGKeyCode(kVK_LeftArrow)
        let flags: CGEventFlags = (command.kind == .fastJump) ? [.maskShift] : []

        for stepIndex in 0..<command.count {
            postKeyTap(keyCode: keyCode, flags: flags, toPID: targetPID)
            if let haptic = command.haptic {
                if stepIndex == 0 {
                    triggerHaptic(haptic)
                } else {
                    let delay = Double(stepIndex) * 0.018
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                        self?.triggerHaptic(haptic)
                    }
                }
            }
        }
    }

    func emitFitToTimeline(haptic: Bool, toPID targetPID: pid_t) {
        guard targetPID > 0 else { return }
        // Shift + Z toggles Zoom to Fit / previous zoom level in DaVinci Resolve.
        let zKeyCode = Self.virtualKeyCode(forCharacter: "z") ?? CGKeyCode(kVK_ANSI_Z)
        postKeyTap(keyCode: zKeyCode, flags: [.maskShift], toPID: targetPID)
        if haptic {
            triggerHaptic(.jumpTick)
        }
    }

    func triggerHaptic(_ kind: HapticKind) {
        let pattern: NSHapticFeedbackManager.FeedbackPattern = {
            switch kind {
            case .frameTick: return .alignment
            case .jumpTick: return .generic
            }
        }()
        DispatchQueue.main.async {
            NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
        }
    }

    /// Always call when a pinch ends (including discrete mode), DaVinci Resolve loses focus, or taps disable.
    func releaseAllVirtualModifiers() {
        let source = CGEventSource(stateID: .hidSystemState)
        releaseVirtualOptionIfNeeded(expectedGeneration: nil, source: source)
    }

    // MARK: - Private

    private func postKeyTap(keyCode: CGKeyCode, flags: CGEventFlags, toPID targetPID: pid_t) {
        let source = CGEventSource(stateID: .hidSystemState)
        guard
            let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
            let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false)
        else {
            return
        }

        down.flags = flags
        up.flags = flags
        down.setIntegerValueField(.eventSourceUserData, value: Self.syntheticEventTag)
        up.setIntegerValueField(.eventSourceUserData, value: Self.syntheticEventTag)

        // Post directly to DaVinci Resolve's PID so focus transitions can never leak keys to another app.
        down.postToPid(targetPID)
        up.postToPid(targetPID)
    }

    private func cgFlags(for modifier: ZoomModifier) -> CGEventFlags {
        switch modifier {
        case .option: return [.maskAlternate]
        case .command: return [.maskCommand]
        case .shift: return [.maskShift]
        }
    }

    private func holdVirtualOptionIfNeeded(source: CGEventSource?) {
        lock.lock()
        defer { lock.unlock() }

        let currentHIDFlags = CGEventSource.flagsState(.hidSystemState)
        let alreadyHeldPhysically = !isHoldingVirtualOption && currentHIDFlags.contains(.maskAlternate)

        if !isHoldingVirtualOption && !alreadyHeldPhysically {
            if let keyDown = CGEvent(
                keyboardEventSource: source,
                virtualKey: CGKeyCode(kVK_Option),
                keyDown: true
            ) {
                // Preserve any other currently held modifiers (e.g., Shift/Command).
                keyDown.flags = currentHIDFlags.union(.maskAlternate)
                keyDown.setIntegerValueField(.eventSourceUserData, value: Self.syntheticEventTag)
                keyDown.post(tap: .cghidEventTap)
                isHoldingVirtualOption = true
            }
        }

        if isHoldingVirtualOption {
            holdGeneration &+= 1
            let generation = holdGeneration
            optionWatchdog?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                let watchdogSource = CGEventSource(stateID: .hidSystemState)
                self.releaseVirtualOptionIfNeeded(expectedGeneration: generation, source: watchdogSource)
            }
            optionWatchdog = work
            watchdogQueue.asyncAfter(deadline: .now() + 0.28, execute: work)
        }
    }

    private func releaseVirtualOptionIfNeeded(expectedGeneration: UInt64?, source: CGEventSource?) {
        lock.lock()
        defer { lock.unlock() }

        if let expected = expectedGeneration, expected != holdGeneration {
            // An obsolete watchdog woke up after a newer hold started; ignore it.
            return
        }

        optionWatchdog?.cancel()
        optionWatchdog = nil

        guard isHoldingVirtualOption else { return }
        isHoldingVirtualOption = false
        holdGeneration &+= 1

        if let keyUp = CGEvent(
            keyboardEventSource: source,
            virtualKey: CGKeyCode(kVK_Option),
            keyDown: false
        ) {
            // Strip ONLY Option so any unrelated physical modifiers (Cmd, Shift, Ctrl) stay intact.
            let remainingFlags = CGEventSource.flagsState(.hidSystemState).subtracting(.maskAlternate)
            keyUp.flags = remainingFlags
            keyUp.setIntegerValueField(.eventSourceUserData, value: Self.syntheticEventTag)
            keyUp.post(tap: .cghidEventTap)
        }
    }

    /// Resolves the virtual key code for an ASCII letter on the active macOS keyboard layout
    /// (so QWERTZ/AZERTY layouts send true `Shift+Z` instead of `Shift+Y`/`Shift+W`).
    private static func virtualKeyCode(forCharacter target: String) -> CGKeyCode? {
        guard
            let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
            let rawLayout = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
        else {
            return nil
        }

        let data = Unmanaged<CFData>.fromOpaque(rawLayout).takeUnretainedValue() as Data
        return data.withUnsafeBytes { bytes -> CGKeyCode? in
            guard let layoutPtr = bytes.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else {
                return nil
            }
            let keyboardType = UInt32(LMGetKbdType())
            for code in UInt16(0)..<UInt16(128) {
                var deadKeyState: UInt32 = 0
                var chars = [UniChar](repeating: 0, count: 4)
                var length = 0
                let status = UCKeyTranslate(
                    layoutPtr,
                    code,
                    UInt16(kUCKeyActionDisplay),
                    0,
                    keyboardType,
                    OptionBits(kUCKeyTranslateNoDeadKeysBit),
                    &deadKeyState,
                    chars.count,
                    &length,
                    &chars
                )
                if status == noErr && length > 0 {
                    let s = String(utf16CodeUnits: chars, count: length).lowercased()
                    if s == target {
                        return CGKeyCode(code)
                    }
                }
            }
            return nil
        }
    }
}
