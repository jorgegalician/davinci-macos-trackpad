import AppKit
import Foundation
import Observation
import ResolveTrackpadCore

enum RuntimeStatus: Equatable {
    case accessibilityRequired
    case paused
    case activeInResolve(ResolvePage)
    case waitingForResolve
    case tapStartFailed

    var title: String {
        switch self {
        case .accessibilityRequired: return "Accessibility Required"
        case .paused: return "Paused"
        case let .activeInResolve(page):
            return page == .unknown ? "Active in DaVinci Resolve" : "Active • \(page.rawValue) Page"
        case .waitingForResolve: return "Waiting for DaVinci Resolve"
        case .tapStartFailed: return "Event Tap Inactive"
        }
    }
}

/// Resolves macOS 15+ symbols with safe macOS 14 Sonoma fallbacks.
enum SymbolFallback {
    static var pinchFill: String {
        if NSImage(systemSymbolName: "hand.pinch.fill", accessibilityDescription: nil) != nil {
            return "hand.pinch.fill"
        }
        return "hand.draw.fill"
    }

    static var pinchOutline: String {
        if NSImage(systemSymbolName: "hand.pinch", accessibilityDescription: nil) != nil {
            return "hand.pinch"
        }
        return "hand.draw"
    }
}

@MainActor
@Observable
final class AppCoordinator {
    let settingsStore: SettingsStore
    let accessibility: AccessibilityManager
    let resolveBridge: ResolveBridge
    let synthesizer: EventSynthesizer
    let tapController: GestureTapController
    let hud: HUDNotificationController
    let updates = UpdateController()

    private(set) var isTapActive: Bool = false
    private(set) var telemetry = GestureTelemetry()

    var onStatusAppearanceChanged: (() -> Void)?

    init() {
        let store = SettingsStore()
        let access = AccessibilityManager()
        let bridge = ResolveBridge()
        let synth = EventSynthesizer()
        let tap = GestureTapController(
            settingsStore: store,
            resolveBridge: bridge,
            synthesizer: synth
        )

        self.settingsStore = store
        self.accessibility = access
        self.resolveBridge = bridge
        self.synthesizer = synth
        self.tapController = tap
        self.hud = HUDNotificationController()

        bridge.setAppEnabled(store.settings.isEnabled)
        wireCallbacks()
        startIfPermitted()
    }

    var runtimeStatus: RuntimeStatus {
        if !accessibility.isTrusted {
            return .accessibilityRequired
        }
        if !settingsStore.settings.isEnabled {
            return .paused
        }
        if !isTapActive {
            return .tapStartFailed
        }
        if resolveBridge.isResolveFrontmost {
            return .activeInResolve(resolveBridge.activePage)
        }
        return .waitingForResolve
    }

    private var shouldTapsBeActive: Bool {
        accessibility.isTrusted && settingsStore.settings.isEnabled && resolveBridge.isResolveFrontmost
    }

    func startIfPermitted() {
        accessibility.refreshStatus()
        guard accessibility.isTrusted else {
            tapController.stop()
            isTapActive = false
            onStatusAppearanceChanged?()
            return
        }
        isTapActive = tapController.start(initiallyActive: shouldTapsBeActive)
        if settingsStore.settings.isEnabled {
            syncResolveZoomCenter()
        }
        onStatusAppearanceChanged?()
    }

    func retryEventTap() {
        tapController.stop()
        startIfPermitted()
    }

    func shutdown() {
        tapController.stop()
        isTapActive = false
    }

    func setEnabled(_ enabled: Bool, showHUD: Bool = false) {
        settingsStore.settings.isEnabled = enabled
        resolveBridge.setAppEnabled(enabled)
        tapController.setActive(shouldTapsBeActive)
        if enabled {
            syncResolveZoomCenter()
        }
        if showHUD && settingsStore.settings.showHudNotifications {
            hud.show(
                iconName: enabled ? SymbolFallback.pinchFill : "pause.circle.fill",
                title: enabled ? "ResolveTrackpad Active" : "ResolveTrackpad Paused",
                subtitle: enabled ? "Trackpad gestures & DAW scrolling enabled" : "Gestures passed through to Resolve"
            )
        }
        onStatusAppearanceChanged?()
    }

    func setZoomCenter(_ center: ZoomCenter, showHUD: Bool = false) {
        settingsStore.settings.zoomCenter = center
        syncResolveZoomCenter()
        if showHUD && settingsStore.settings.showHudNotifications {
            let icon = center == .mousePointer ? "cursorarrow.rays" : "arrow.left.and.right"
            hud.show(
                iconName: icon,
                title: "Zoom Center: \(center.displayName)",
                subtitle: settingsStore.settings.autoSyncResolveZoomCenter
                    ? "Synced with Resolve View menu"
                    : "Resolve auto-sync disabled"
            )
        }
    }

    func toggleZoomCenter(showHUD: Bool = true) {
        let next = settingsStore.toggleZoomCenter()
        syncResolveZoomCenter()
        if showHUD && settingsStore.settings.showHudNotifications {
            let shortcutText = settingsStore.settings.zoomCenterShortcut?.displayString ?? "Manual"
            hud.show(
                iconName: next == .mousePointer ? "cursorarrow.rays" : "arrow.left.and.right",
                title: "Zoom Center: \(next.displayName)",
                subtitle: "Shortcut \(shortcutText)"
            )
        }
    }

    func resetToDefaults() {
        settingsStore.resetToDefaults()
        resolveBridge.setAppEnabled(settingsStore.settings.isEnabled)
        tapController.setActive(shouldTapsBeActive)
        syncResolveZoomCenter()
        onStatusAppearanceChanged?()
    }

    func setRecordingShortcut(_ recording: Bool) {
        tapController.setRecordingShortcut(recording)
    }

    func syncResolveZoomCenter() {
        guard settingsStore.settings.isEnabled else { return }
        resolveBridge.syncZoomCenter(
            settingsStore.settings.zoomCenter,
            autoSync: settingsStore.settings.autoSyncResolveZoomCenter
        )
    }

    func testHaptic() {
        synthesizer.triggerHaptic(.frameTick)
    }

    private func wireCallbacks() {
        accessibility.onPermissionGranted = { [weak self] in
            self?.startIfPermitted()
        }

        accessibility.onPermissionRevoked = { [weak self] in
            guard let self else { return }
            self.tapController.stop()
            self.isTapActive = false
            self.onStatusAppearanceChanged?()
        }

        resolveBridge.onResolveActivated = { [weak self] in
            guard let self else { return }
            self.accessibility.refreshStatus()
            self.tapController.setActive(self.shouldTapsBeActive)
            if self.settingsStore.settings.isEnabled {
                self.syncResolveZoomCenter()
            }
            self.onStatusAppearanceChanged?()
        }

        resolveBridge.onResolveDeactivated = { [weak self] in
            guard let self else { return }
            self.tapController.setActive(false)
            self.onStatusAppearanceChanged?()
        }

        resolveBridge.onActivePageChanged = { [weak self] in
            self?.onStatusAppearanceChanged?()
        }

        tapController.onToggleZoomCenter = { [weak self] in
            Task { @MainActor [weak self] in
                self?.toggleZoomCenter(showHUD: true)
            }
        }

        tapController.onTelemetryUpdate = { [weak self] snapshot in
            Task { @MainActor [weak self] in
                self?.telemetry = snapshot
            }
        }
    }
}
