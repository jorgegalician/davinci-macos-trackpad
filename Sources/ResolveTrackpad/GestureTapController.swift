import AppKit
import CoreGraphics
import Foundation
import os
import ResolveTrackpadCore

struct GestureTelemetry: Sendable {
    var lastEventSummary: String = "Idle"
    var lastAxisLock: ScrollAxisLock = .undecided
    var eventsHandledCount: Int = 0
    var lastTimestamp: Date? = nil
}

/// Manages two separate macOS CGEventTaps for DaVinci Resolve:
///
/// 1. **Passive `.listenOnly` Gesture Tap** (event type 29 / magnify / rotate / endGesture / smartMagnify):
///    On macOS, attaching an active `.defaultTap` to event type 29 breaks WindowServer's private
///    Dock-swipe payload (3-finger Space switching & Mission Control). Using `.listenOnly` keeps
///    all system gestures completely intact while delivering full pinch, twist, and double-tap streams.
///
/// 2. **Active `.defaultTap` Scroll & Shortcut Tap** (`scrollWheel` & `keyDown` only):
///    Shapes 2-finger trackpad scroll for Ableton-style axis locking / speed and intercepts the
///    Zoom Center toggle shortcut without ever touching gesture type 29.
///
/// Both taps are dynamically enabled ONLY while DaVinci Resolve is frontmost and ResolveTrackpad
/// is enabled, and disabled at the WindowServer level the moment you switch away from Resolve.
final class GestureTapController: @unchecked Sendable {
    private let settingsStore: SettingsStore
    private let resolveBridge: ResolveBridge
    private let synthesizer: EventSynthesizer

    private let processorLock = NSLock()
    private var arbitrator = GestureArbitrator()
    private var pinchProcessor = PinchZoomProcessor()
    private var twistProcessor = TwistScrubProcessor()
    private var scrollProcessor = DAWScrollProcessor()

    private let controlLock = OSAllocatedUnfairLock(initialState: ControlState())
    private struct ControlState: Sendable {
        var isInstalled: Bool = false
        var shouldBeEnabled: Bool = false
        var isRecordingShortcut: Bool = false
    }

    private var gestureTap: CFMachPort?
    private var gestureRunLoopSource: CFRunLoopSource?

    private var scrollKeyTap: CFMachPort?
    private var scrollKeyRunLoopSource: CFRunLoopSource?

    private struct TelemetryState: Sendable {
        var telemetry = GestureTelemetry()
        var lastPushUptime: TimeInterval = 0
    }

    private struct WindowHitCache: Sendable {
        var timestamp: TimeInterval = 0
        var location: CGPoint = .zero
        var targetPID: pid_t = 0
        var isOverTarget: Bool = false
    }

    private let telemetryLock = OSAllocatedUnfairLock(initialState: TelemetryState())
    private let hitCacheLock = OSAllocatedUnfairLock(initialState: WindowHitCache())

    var onToggleZoomCenter: (@Sendable () -> Void)?
    var onTelemetryUpdate: (@Sendable (GestureTelemetry) -> Void)?

    init(
        settingsStore: SettingsStore,
        resolveBridge: ResolveBridge,
        synthesizer: EventSynthesizer
    ) {
        self.settingsStore = settingsStore
        self.resolveBridge = resolveBridge
        self.synthesizer = synthesizer
    }

    @discardableResult
    func start(initiallyActive: Bool) -> Bool {
        let alreadyInstalled = controlLock.withLock { $0.isInstalled }
        if alreadyInstalled {
            setActive(initiallyActive)
            return true
        }
        guard AXIsProcessTrusted() else { return false }

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()

        // 1. Passive `.listenOnly` tap for trackpad gestures (never breaks 3-finger Spaces / Mission Control).
        // macOS delivers beginGesture/endGesture/magnify/rotate/smartMagnify through type 29 (`kCGEventGesture`).
        let gestureMask: CGEventMask = (1 << 29) | (1 << 30) | (1 << 18) | (1 << 32)
        guard let gTap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: gestureMask,
            callback: { proxy, type, event, refcon -> Unmanaged<CGEvent>? in
                guard let refcon else {
                    return Unmanaged.passUnretained(event)
                }
                let controller = Unmanaged<GestureTapController>.fromOpaque(refcon).takeUnretainedValue()
                return controller.handlePassiveGestureEvent(proxy: proxy, type: type, event: event)
            },
            userInfo: selfPtr
        ) else {
            return false
        }

        // 2. Active `.defaultTap` strictly for scrollWheel (22) and keyDown (10) — never masks gesture type 29.
        let scrollKeyMask: CGEventMask =
            (1 << CGEventType.scrollWheel.rawValue) |
            (1 << CGEventType.keyDown.rawValue)
        guard let skTap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: scrollKeyMask,
            callback: { proxy, type, event, refcon -> Unmanaged<CGEvent>? in
                guard let refcon else {
                    return Unmanaged.passUnretained(event)
                }
                let controller = Unmanaged<GestureTapController>.fromOpaque(refcon).takeUnretainedValue()
                return controller.handleActiveScrollOrKeyEvent(proxy: proxy, type: type, event: event)
            },
            userInfo: selfPtr
        ) else {
            CFMachPortInvalidate(gTap)
            return false
        }

        let gSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, gTap, 0)
        let skSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, skTap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), gSource, .commonModes)
        CFRunLoopAddSource(CFRunLoopGetMain(), skSource, .commonModes)

        gestureTap = gTap
        gestureRunLoopSource = gSource
        scrollKeyTap = skTap
        scrollKeyRunLoopSource = skSource
        controlLock.withLock { $0.isInstalled = true }

        setActive(initiallyActive)
        return true
    }

    /// Dynamically enables or disables both event taps at the WindowServer level.
    func setActive(_ active: Bool) {
        controlLock.withLock { $0.shouldBeEnabled = active }
        if !active {
            resetProcessors()
        }
        if let gTap = gestureTap {
            CGEvent.tapEnable(tap: gTap, enable: active)
        }
        if let skTap = scrollKeyTap {
            CGEvent.tapEnable(tap: skTap, enable: active)
        }
    }

    func setRecordingShortcut(_ recording: Bool) {
        controlLock.withLock { $0.isRecordingShortcut = recording }
    }

    func stop() {
        controlLock.withLock {
            $0.shouldBeEnabled = false
            $0.isInstalled = false
        }
        synthesizer.releaseAllVirtualModifiers()
        resetProcessors()

        if let gTap = gestureTap {
            CGEvent.tapEnable(tap: gTap, enable: false)
            CFMachPortInvalidate(gTap)
        }
        if let gSource = gestureRunLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), gSource, .commonModes)
        }

        if let skTap = scrollKeyTap {
            CGEvent.tapEnable(tap: skTap, enable: false)
            CFMachPortInvalidate(skTap)
        }
        if let skSource = scrollKeyRunLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), skSource, .commonModes)
        }

        gestureTap = nil
        gestureRunLoopSource = nil
        scrollKeyTap = nil
        scrollKeyRunLoopSource = nil
    }

    func resetProcessors() {
        processorLock.lock()
        arbitrator.reset()
        pinchProcessor.reset()
        twistProcessor.reset()
        scrollProcessor.reset()
        processorLock.unlock()
        synthesizer.releaseAllVirtualModifiers()
    }

    // MARK: - Passive Gesture Tap Callback (.listenOnly)

    private func handlePassiveGestureEvent(
        proxy: CGEventTapProxy,
        type: CGEventType,
        event: CGEvent
    ) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            synthesizer.releaseAllVirtualModifiers()
            let shouldEnable = controlLock.withLock { $0.shouldBeEnabled }
            if shouldEnable, let gTap = gestureTap {
                CGEvent.tapEnable(tap: gTap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }

        guard resolveBridge.fastIsResolveFrontmost else {
            return Unmanaged.passUnretained(event)
        }

        let settings = settingsStore.currentSnapshot()
        guard settings.isEnabled else {
            return Unmanaged.passUnretained(event)
        }

        guard let nsEvent = NSEvent(cgEvent: event) else {
            return Unmanaged.passUnretained(event)
        }

        let eventTimestamp = nsEvent.timestamp
        let resolvePID = resolveBridge.fastResolvePID

        // Always process terminal gesture cleanup regardless of pointer window ownership so
        // drifting off Resolve's window mid-gesture never leaves arbitrator or modifiers stuck.
        if nsEvent.type == .endGesture {
            processorLock.lock()
            arbitrator.reset()
            pinchProcessor.reset()
            twistProcessor.reset()
            processorLock.unlock()
            synthesizer.releaseAllVirtualModifiers()
            return Unmanaged.passUnretained(event)
        }

        if nsEvent.type == .magnify {
            let phase = GesturePhase.fromNSEventPhaseBits(nsEvent.phase.rawValue)
            if phase.isTerminal {
                let activePage = resolveBridge.fastActivePage
                processorLock.lock()
                let arb = arbitrator.evaluatePinch(
                    magnification: Double(nsEvent.magnification),
                    phase: phase,
                    timestamp: eventTimestamp,
                    twistEnabled: settings.twistScrubEnabled
                )
                let decision: PinchZoomDecision = arb.allowed
                    ? pinchProcessor.process(
                        magnification: arb.effectiveDelta,
                        phase: arb.effectivePhase,
                        isShiftHeld: event.flags.contains(.maskShift),
                        activePage: activePage,
                        settings: settings
                    )
                    : .passThrough
                processorLock.unlock()

                if case let .emit(command) = decision {
                    synthesizer.emitZoomScroll(
                        command,
                        at: event.location,
                        syncVirtualOptionKey: settings.syncVirtualOptionKey
                    )
                }
                synthesizer.releaseAllVirtualModifiers()
                return Unmanaged.passUnretained(event)
            }
        } else if nsEvent.type == .rotate {
            let phase = GesturePhase.fromNSEventPhaseBits(nsEvent.phase.rawValue)
            if phase.isTerminal {
                processorLock.lock()
                _ = arbitrator.evaluateTwist(
                    rotationDegrees: Double(nsEvent.rotation),
                    phase: phase,
                    timestamp: eventTimestamp,
                    pinchEnabled: settings.pinchZoomEnabled
                )
                twistProcessor.reset()
                processorLock.unlock()
                return Unmanaged.passUnretained(event)
            }
        }

        // Ignore active gestures performed while the pointer is hovering over another app's visible window.
        let isGestureStart = (nsEvent.type == .beginGesture)
            || ((nsEvent.type == .magnify || nsEvent.type == .rotate) && nsEvent.phase.contains(.began))
        if isGestureStart {
            resolveBridge.refreshFocusedElementAsync()
        }
        guard isPointerOverProcessWindow(
            at: event.location,
            targetPID: resolvePID,
            forceRefresh: isGestureStart
        ) else {
            return Unmanaged.passUnretained(event)
        }

        switch nsEvent.type {
        case .magnify:
            let phase = GesturePhase.fromNSEventPhaseBits(nsEvent.phase.rawValue)
            let magnification = Double(nsEvent.magnification)
            let isShiftHeld = event.flags.contains(.maskShift)
            let activePage = resolveBridge.fastActivePage

            processorLock.lock()
            let arb = arbitrator.evaluatePinch(
                magnification: magnification,
                phase: phase,
                timestamp: eventTimestamp,
                twistEnabled: settings.twistScrubEnabled
            )
            if arb.didClaimOwnership {
                pinchProcessor.reset()
            }
            let decision: PinchZoomDecision = arb.allowed
                ? pinchProcessor.process(
                    magnification: arb.effectiveDelta,
                    phase: arb.effectivePhase,
                    isShiftHeld: isShiftHeld,
                    activePage: activePage,
                    settings: settings
                )
                : .passThrough
            processorLock.unlock()

            switch decision {
            case let .emit(command):
                synthesizer.emitZoomScroll(
                    command,
                    at: event.location,
                    syncVirtualOptionKey: settings.syncVirtualOptionKey
                )
                let label = command.deltaY > 0
                    ? "Pinch In (+\(command.deltaY))"
                    : (command.deltaY < 0 ? "Pinch Out (\(command.deltaY))" : "Pinch End")
                recordTelemetry(summary: "\(label) [\(activePage.rawValue)]")

            case .passThrough:
                synthesizer.releaseAllVirtualModifiers()

            case .accumulateOnly:
                break
            }

        case .rotate:
            let phase = GesturePhase.fromNSEventPhaseBits(nsEvent.phase.rawValue)
            let rotation = Double(nsEvent.rotation)

            processorLock.lock()
            let arb = arbitrator.evaluateTwist(
                rotationDegrees: rotation,
                phase: phase,
                timestamp: eventTimestamp,
                pinchEnabled: settings.pinchZoomEnabled
            )
            if arb.didClaimOwnership {
                twistProcessor.reset()
            }
            let decision: TwistScrubDecision = arb.allowed
                ? twistProcessor.process(
                    rotationDegrees: arb.effectiveDelta,
                    phase: arb.effectivePhase,
                    timestamp: eventTimestamp,
                    priorStartTimestamp: arb.claimStartTimestamp,
                    settings: settings
                )
                : .passThrough
            processorLock.unlock()

            if case let .scrub(command) = decision {
                // Target Resolve PID directly and skip keystrokes when cached AX state indicates a text input.
                if !resolveBridge.fastIsFocusedElementTextInput && resolveBridge.fastIsResolveFrontmost {
                    synthesizer.emitScrub(command, toPID: resolvePID)
                    let dir = command.direction == .forward ? "→" : "←"
                    let mode = command.kind == .fastJump ? "1s jump" : "frame"
                    recordTelemetry(summary: "Twist Scrub \(dir) \(command.count)× \(mode)")
                }
            }

        case .smartMagnify:
            if settings.doubleTapFitEnabled
                && !resolveBridge.fastIsFocusedElementTextInput
                && resolveBridge.fastIsResolveFrontmost
            {
                synthesizer.emitFitToTimeline(haptic: settings.doubleTapHapticEnabled, toPID: resolvePID)
                recordTelemetry(summary: "Double-Tap → Zoom to Fit (⇧Z)")
            }

        default:
            break
        }

        return Unmanaged.passUnretained(event)
    }

    // MARK: - Active Scroll & Shortcut Tap Callback (.defaultTap)

    private func handleActiveScrollOrKeyEvent(
        proxy: CGEventTapProxy,
        type: CGEventType,
        event: CGEvent
    ) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            synthesizer.releaseAllVirtualModifiers()
            let shouldEnable = controlLock.withLock { $0.shouldBeEnabled }
            if shouldEnable, let skTap = scrollKeyTap {
                CGEvent.tapEnable(tap: skTap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }

        // Never re-process our own synthetic CGEvents.
        if event.getIntegerValueField(.eventSourceUserData) == EventSynthesizer.syntheticEventTag {
            return Unmanaged.passUnretained(event)
        }

        guard resolveBridge.fastIsResolveFrontmost else {
            return Unmanaged.passUnretained(event)
        }

        let settings = settingsStore.currentSnapshot()
        guard settings.isEnabled else {
            return Unmanaged.passUnretained(event)
        }

        switch type {
        case .keyDown:
            return handleKeyDown(event: event, settings: settings)
        case .scrollWheel:
            return handleScrollWheel(event: event, settings: settings)
        default:
            return Unmanaged.passUnretained(event)
        }
    }

    private func handleKeyDown(event: CGEvent, settings: AppSettings) -> Unmanaged<CGEvent>? {
        let isRecording = controlLock.withLock { $0.isRecordingShortcut }
        guard !isRecording, let shortcut = settings.zoomCenterShortcut else {
            return Unmanaged.passUnretained(event)
        }

        let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
        let modifiers = Self.shortcutModifiers(from: event.flags)

        if shortcut.matches(keyCode: keyCode, modifiers: modifiers) {
            // Consume key autorepeat events silently without toggling again.
            if event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
                recordTelemetry(summary: "Shortcut \(shortcut.displayString) → Toggle Zoom Center")
                onToggleZoomCenter?()
            }
            return nil
        }

        return Unmanaged.passUnretained(event)
    }

    private func handleScrollWheel(event: CGEvent, settings: AppSettings) -> Unmanaged<CGEvent>? {
        let phase = GesturePhase.fromCGScrollPhase(event.getIntegerValueField(.scrollWheelEventScrollPhase))
        let momentumPhase = GesturePhase.fromCGMomentumPhase(event.getIntegerValueField(.scrollWheelEventMomentumPhase))

        // Leave scrolling over any visible background or floating window (including our own popover) untouched.
        let forceRefresh = (phase == .began || phase == .mayBegin)
        guard isPointerOverProcessWindow(
            at: event.location,
            targetPID: resolveBridge.fastResolvePID,
            forceRefresh: forceRefresh
        ) else {
            return Unmanaged.passUnretained(event)
        }

        let isContinuous = event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0

        let deltaY = Double(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1))
        let deltaX = Double(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis2))
        let modifiers = Self.shortcutModifiers(from: event.flags)

        processorLock.lock()
        let decision = scrollProcessor.process(
            deltaX: deltaX,
            deltaY: deltaY,
            isContinuous: isContinuous,
            phase: phase,
            momentumPhase: momentumPhase,
            modifiers: modifiers,
            settings: settings
        )
        processorLock.unlock()

        switch decision {
        case .passThrough:
            return Unmanaged.passUnretained(event)
        case .suppress:
            return nil
        case let .modify(mod):
            let py = Int64(mod.deltaY.rounded())
            let px = Int64(mod.deltaX.rounded())

            // CRITICAL CoreGraphics field order: writing DeltaAxis recomputes FixedPt and Point deltas.
            // Always write line deltas FIRST, then fixed-point, then exact point deltas LAST.
            event.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: Self.lineDelta(fromPixels: py))
            event.setIntegerValueField(.scrollWheelEventDeltaAxis2, value: Self.lineDelta(fromPixels: px))
            event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: mod.deltaY / 10.0)
            event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: mod.deltaX / 10.0)
            event.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: py)
            event.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: px)

            if let overrideMods = mod.overrideModifiers {
                // Preserve unrelated system flags (e.g. .maskNonCoalesced) while replacing modifier bits.
                let modifierMask: CGEventFlags = [.maskControl, .maskAlternate, .maskShift, .maskCommand]
                event.flags = event.flags.subtracting(modifierMask).union(Self.cgFlags(from: overrideMods))
            }

            if mod.isAbletonZoomRemap {
                recordTelemetry(summary: "⌘+Scroll Zoom (dy=\(py))", axisLock: mod.axisLock)
            } else {
                recordTelemetry(summary: "DAW Scroll [\(mod.axisLock.rawValue)] dx=\(px) dy=\(py)", axisLock: mod.axisLock)
            }
            return Unmanaged.passUnretained(event)
        }
    }

    // MARK: - Window Ownership & Conversions

    /// Verifies that the topmost visible window (normal through floating/popup panels) under
    /// `location` belongs to `targetPID`. Uses a short 45ms/4pt cache to avoid WindowServer IPC on every 120Hz tick.
    private func isPointerOverProcessWindow(
        at location: CGPoint,
        targetPID: pid_t,
        forceRefresh: Bool
    ) -> Bool {
        guard targetPID > 0 else { return false }
        let now = ProcessInfo.processInfo.systemUptime

        if !forceRefresh {
            let cached: Bool? = hitCacheLock.withLock { cache in
                guard cache.targetPID == targetPID,
                      now - cache.timestamp <= 0.045,
                      abs(cache.location.x - location.x) <= 4.0,
                      abs(cache.location.y - location.y) <= 4.0
                else {
                    return nil
                }
                return cache.isOverTarget
            }
            if let cached {
                return cached
            }
        }

        let result = Self.queryPointerOverProcessWindow(at: location, targetPID: targetPID)
        hitCacheLock.withLock { cache in
            cache.timestamp = now
            cache.location = location
            cache.targetPID = targetPID
            cache.isOverTarget = result
        }
        return result
    }

    private static let ignoredSystemOverlayOwners: Set<String> = [
        "Dock",
        "Window Server",
        "Notification Center",
        "Control Center",
        "SystemUIServer"
    ]

    private static func queryPointerOverProcessWindow(at location: CGPoint, targetPID: pid_t) -> Bool {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return true
        }

        // Accept normal/floating/modal windows (0...19), our own status-item popover (layer 25),
        // and pop-up menus (26...101), while skipping macOS system chrome (Dock=20, Notification Center=23,
        // MainMenu/our click-through HUD=24, and system status bar items at 25).
        let maxPopUpLayer = Int(CGWindowLevelForKey(.popUpMenuWindow))
        let ownPID = ProcessInfo.processInfo.processIdentifier

        for entry in list {
            guard
                let layer = entry[kCGWindowLayer as String] as? Int,
                let ownerPID = entry[kCGWindowOwnerPID as String] as? pid_t
            else {
                continue
            }

            let isOwnPopover = (layer == 25 && ownerPID == ownPID)
            let isRelevantLayer = (layer >= 0 && layer <= 19) || (layer >= 26 && layer <= maxPopUpLayer) || isOwnPopover
            guard isRelevantLayer else {
                continue
            }

            guard
                let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                let bounds = CGRect(dictionaryRepresentation: boundsDict),
                bounds.contains(location)
            else {
                continue
            }

            if let alpha = entry[kCGWindowAlpha as String] as? Double, alpha <= 0.01 {
                continue
            }

            if let ownerName = entry[kCGWindowOwnerName as String] as? String,
               ignoredSystemOverlayOwners.contains(ownerName) {
                continue
            }

            return ownerPID == targetPID
        }
        return false
    }

    private static func shortcutModifiers(from flags: CGEventFlags) -> ShortcutModifiers {
        var result: ShortcutModifiers = []
        if flags.contains(.maskControl) { result.insert(.control) }
        if flags.contains(.maskAlternate) { result.insert(.option) }
        if flags.contains(.maskShift) { result.insert(.shift) }
        if flags.contains(.maskCommand) { result.insert(.command) }
        return result
    }

    private static func cgFlags(from modifiers: ShortcutModifiers) -> CGEventFlags {
        var flags: CGEventFlags = []
        if modifiers.contains(.control) { flags.insert(.maskControl) }
        if modifiers.contains(.option) { flags.insert(.maskAlternate) }
        if modifiers.contains(.shift) { flags.insert(.maskShift) }
        if modifiers.contains(.command) { flags.insert(.maskCommand) }
        return flags
    }

    private static func lineDelta(fromPixels px: Int64) -> Int64 {
        if px == 0 { return 0 }
        let scaled = px / 10
        if scaled == 0 { return px > 0 ? 1 : -1 }
        return scaled
    }

    private func recordTelemetry(summary: String, axisLock: ScrollAxisLock? = nil) {
        let now = ProcessInfo.processInfo.systemUptime
        let updatedToPush: GestureTelemetry? = telemetryLock.withLock { state in
            state.telemetry.lastEventSummary = summary
            if let axisLock {
                state.telemetry.lastAxisLock = axisLock
            }
            state.telemetry.eventsHandledCount += 1
            state.telemetry.lastTimestamp = Date()

            guard now - state.lastPushUptime >= 0.065 else {
                return nil
            }
            state.lastPushUptime = now
            return state.telemetry
        }

        if let updatedToPush {
            onTelemetryUpdate?(updatedToPush)
        }
    }
}
