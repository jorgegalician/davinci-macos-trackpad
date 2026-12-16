import AppKit
import SwiftUI

private struct HUDPillView: View {
    let iconName: String
    let title: String
    let subtitle: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: iconName)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 24)

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.22), radius: 12, y: 6)
        .padding(14)
    }
}

/// Non-activating floating macOS HUD pill for instant feedback on shortcut toggles.
@MainActor
final class HUDNotificationController {
    private var panel: NSPanel?
    private var dismissWorkItem: DispatchWorkItem?
    private var presentationID: UInt64 = 0

    func show(iconName: String, title: String, subtitle: String, duration: TimeInterval = 1.45) {
        dismissWorkItem?.cancel()
        presentationID &+= 1
        let currentID = presentationID

        let hosting = NSHostingView(
            rootView: HUDPillView(iconName: iconName, title: title, subtitle: subtitle)
        )
        let fittingSize = hosting.fittingSize

        let targetPanel: NSPanel
        if let existing = panel {
            targetPanel = existing
            targetPanel.contentView = hosting
        } else {
            let created = NSPanel(
                contentRect: NSRect(origin: .zero, size: fittingSize),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            created.isFloatingPanel = true
            // Level 24 (mainMenu) sits below status-item popovers (25) and is skipped by GestureTapController's hit-test.
            created.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)))
            created.backgroundColor = .clear
            created.isOpaque = false
            created.hasShadow = false
            created.ignoresMouseEvents = true
            created.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            created.contentView = hosting
            panel = created
            targetPanel = created
        }

        // Position near the top-center of whichever display currently contains the cursor.
        let mouseLocation = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) }) ?? NSScreen.main
        if let visible = screen?.visibleFrame {
            let x = visible.midX - fittingSize.width / 2.0
            let y = visible.maxY - fittingSize.height - 28.0
            targetPanel.setFrame(NSRect(x: x, y: y, width: fittingSize.width, height: fittingSize.height), display: true)
        }

        targetPanel.alphaValue = 0
        targetPanel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.14
            targetPanel.animator().alphaValue = 1
        }

        let work = DispatchWorkItem { [weak self] in
            guard let self, self.presentationID == currentID, let currentPanel = self.panel else { return }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.22
                currentPanel.animator().alphaValue = 0
            }, completionHandler: { [weak self, weak currentPanel] in
                Task { @MainActor in
                    // Only hide if no newer HUD presentation replaced this one mid-fade.
                    guard let self, self.presentationID == currentID else { return }
                    currentPanel?.orderOut(nil)
                }
            })
        }
        dismissWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }
}
