import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var coordinator: AppCoordinator?
    private var previousActiveApp: NSRunningApplication?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        let coordinator = AppCoordinator()
        self.coordinator = coordinator

        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        popover.contentViewController = NSHostingController(
            rootView: MenuBarPopoverView(coordinator: coordinator)
        )
        self.popover = popover

        let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.statusItem = statusItem

        if let button = statusItem.button {
            button.target = self
            button.action = #selector(handleStatusButtonClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        coordinator.onStatusAppearanceChanged = { [weak self] in
            self?.updateStatusItemAppearance()
        }
        coordinator.updates.onAvailabilityChanged = { [weak self] in
            self?.updateStatusItemAppearance()
        }
        coordinator.updates.onWillShowUpdater = { [weak self] in
            // Otherwise popoverDidClose would reactivate Resolve on top of the update window.
            self?.previousActiveApp = nil
            self?.popover?.performClose(nil)
        }
        updateStatusItemAppearance()
        coordinator.updates.start()

        // If Accessibility permission isn't granted yet, open the popover right away so setup is effortless.
        if !coordinator.accessibility.isTrusted {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                self?.showPopover()
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        coordinator?.shutdown()
    }

    @objc private func handleStatusButtonClick(_ sender: Any?) {
        guard let event = NSApp.currentEvent else {
            togglePopover()
            return
        }

        if event.type == .rightMouseUp {
            showContextMenu()
        } else {
            togglePopover()
        }
    }

    private func togglePopover() {
        guard let popover else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            showPopover()
        }
    }

    private func showPopover() {
        guard let popover, let button = statusItem?.button else { return }
        coordinator?.accessibility.refreshStatus()
        coordinator?.settingsStore.refreshLaunchAtLoginStatus()

        if let front = NSWorkspace.shared.frontmostApplication,
           front.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previousActiveApp = front
        }

        // Keep Resolve frontmost so live page/sync status remain visible; ShortcutRecorderView activates only while recording.
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }

    func popoverDidClose(_ notification: Notification) {
        // If ShortcutRecorderView activated this app while the popover was open, hand focus right back to Resolve.
        if NSApp.isActive, let previous = previousActiveApp, !previous.isTerminated {
            previous.activate()
        }
        previousActiveApp = nil
    }

    private func showContextMenu() {
        guard let coordinator, let statusItem else { return }
        popover?.performClose(nil)

        let menu = NSMenu()

        let isEnabled = coordinator.settingsStore.settings.isEnabled
        let toggleItem = NSMenuItem(
            title: isEnabled ? "Pause ResolveTrackpad" : "Resume ResolveTrackpad",
            action: #selector(toggleEnabledFromMenu),
            keyEquivalent: ""
        )
        toggleItem.target = self
        menu.addItem(toggleItem)

        let nextCenter = coordinator.settingsStore.settings.zoomCenter.toggled
        let centerItem = NSMenuItem(
            title: "Switch Zoom Center to \(nextCenter.displayName)",
            action: #selector(toggleZoomCenterFromMenu),
            keyEquivalent: ""
        )
        centerItem.target = self
        menu.addItem(centerItem)

        menu.addItem(.separator())

        if coordinator.updates.isSupported {
            let updateItem = NSMenuItem(
                title: coordinator.updates.availableVersion.map { "Install Version \($0)…" } ?? "Check for Updates…",
                action: #selector(checkForUpdatesFromMenu),
                keyEquivalent: ""
            )
            updateItem.target = self
            menu.addItem(updateItem)
        }

        let quitItem = NSMenuItem(
            title: "Quit ResolveTrackpad",
            action: #selector(quitFromMenu),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func toggleEnabledFromMenu() {
        guard let coordinator else { return }
        coordinator.setEnabled(!coordinator.settingsStore.settings.isEnabled, showHUD: true)
    }

    @objc private func toggleZoomCenterFromMenu() {
        coordinator?.toggleZoomCenter(showHUD: true)
    }

    @objc private func checkForUpdatesFromMenu() {
        coordinator?.updates.checkForUpdates()
    }

    @objc private func quitFromMenu() {
        coordinator?.shutdown()
        NSApplication.shared.terminate(nil)
    }

    private func updateStatusItemAppearance() {
        guard let button = statusItem?.button, let coordinator else { return }

        let symbolName: String
        var tooltip: String
        var alpha: CGFloat = 1.0

        switch coordinator.runtimeStatus {
        case .accessibilityRequired:
            symbolName = "exclamationmark.triangle"
            tooltip = "ResolveTrackpad — Accessibility permission required"
        case .tapStartFailed:
            symbolName = "exclamationmark.triangle"
            tooltip = "ResolveTrackpad — Event tap failed to start (click to retry)"
        case .paused:
            symbolName = SymbolFallback.pinchOutline
            tooltip = "ResolveTrackpad — Paused"
            alpha = 0.45
        case let .activeInResolve(page):
            symbolName = SymbolFallback.pinchFill
            tooltip = page == .unknown
                ? "ResolveTrackpad — Active in DaVinci Resolve"
                : "ResolveTrackpad — Active in DaVinci Resolve (\(page.rawValue))"
        case .waitingForResolve:
            symbolName = SymbolFallback.pinchOutline
            tooltip = "ResolveTrackpad — Waiting for DaVinci Resolve"
            alpha = 0.78
        }

        let availableVersion = coordinator.updates.availableVersion
        if let availableVersion {
            tooltip += "\nVersion \(availableVersion) is available"
        }

        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        if let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "ResolveTrackpad")?
            .withSymbolConfiguration(config)
        {
            image.isTemplate = true
            button.image = image
            button.imagePosition = .imageLeading
            button.title = availableVersion == nil ? "" : "↑"
        } else {
            // Final text fallback guarantees the LSUIElement menu bar app is never invisible.
            button.image = nil
            button.title = "RT"
        }

        button.alphaValue = alpha
        button.toolTip = tooltip
    }
}
