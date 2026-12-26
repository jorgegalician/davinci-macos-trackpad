import AppKit
import ResolveTrackpadCore
import SwiftUI

private enum PopoverTab: String, CaseIterable, Identifiable {
    case gestures = "Gestures"
    case dawScroll = "DAW Scroll"
    case settings = "Settings"

    var id: String { rawValue }
}

struct MenuBarPopoverView: View {
    @Bindable var coordinator: AppCoordinator
    @State private var selectedTab: PopoverTab = .gestures

    private var settings: Binding<AppSettings> {
        Binding(
            get: { coordinator.settingsStore.settings },
            set: { coordinator.settingsStore.settings = $0 }
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()

            if !coordinator.accessibility.isTrusted {
                accessibilityBanner
                Divider()
            } else if coordinator.runtimeStatus == .tapStartFailed {
                tapRecoveryBanner
                Divider()
            }

            if let version = coordinator.updates.availableVersion {
                updateBanner(version: version)
                Divider()
            }

            Picker("", selection: $selectedTab) {
                ForEach(PopoverTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 14)
            .padding(.top, 10)
            .padding(.bottom, 8)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 10) {
                    switch selectedTab {
                    case .gestures:
                        gesturesTab
                    case .dawScroll:
                        dawScrollTab
                    case .settings:
                        settingsTab
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 12)
            }
            .frame(maxHeight: 455)

            Divider()
            footerBar
        }
        .frame(width: 348)
        .onAppear {
            coordinator.accessibility.refreshStatus()
            coordinator.settingsStore.refreshLaunchAtLoginStatus()
        }
    }

    // MARK: - Header & Banners

    private var headerBar: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(statusColor.opacity(0.16))
                    .frame(width: 32, height: 32)
                Image(systemName: statusSymbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(statusColor)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("ResolveTrackpad")
                    .font(.system(size: 13.5, weight: .semibold))
                HStack(spacing: 5) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 6.5, height: 6.5)
                    Text(coordinator.runtimeStatus.title)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer()

            Toggle("", isOn: Binding(
                get: { coordinator.settingsStore.settings.isEnabled },
                set: { coordinator.setEnabled($0, showHUD: false) }
            ))
            .toggleStyle(.switch)
            .controlSize(.small)
            .labelsHidden()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    private var accessibilityBanner: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "lock.shield.fill")
                    .foregroundStyle(.orange)
                Text("Accessibility Access Required")
                    .font(.system(size: 12, weight: .semibold))
            }

            Text("macOS requires Accessibility permission to read trackpad pinch, twist, and scroll gestures inside DaVinci Resolve.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Button("Request Access") {
                    coordinator.accessibility.requestPermissionPrompt()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Button("Open Settings") {
                    coordinator.accessibility.openAccessibilitySettings()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.09))
    }

    private var tapRecoveryBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text("Event tap could not start.")
                .font(.system(size: 11.5, weight: .medium))
            Spacer()
            Button("Retry") {
                coordinator.retryEventTap()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(11)
        .background(Color.orange.opacity(0.09))
    }

    private func updateBanner(version: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.down.circle.fill")
                .foregroundStyle(Color.accentColor)
            Text("Version \(version) is available.")
                .font(.system(size: 11.5, weight: .medium))
            Spacer()
            Button("Install…") {
                coordinator.updates.checkForUpdates()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(11)
        .background(Color.accentColor.opacity(0.09))
    }

    // MARK: - Gestures Tab

    private var gesturesTab: some View {
        VStack(spacing: 10) {
            SectionCard(
                title: "Pinch to Zoom",
                icon: "arrow.up.left.and.arrow.down.right",
                isOn: settings.pinchZoomEnabled
            ) {
                VStack(alignment: .leading, spacing: 9) {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text("Zoom Center")
                                .font(.system(size: 12))
                            Spacer()
                            Text(coordinator.resolveBridge.zoomCenterSyncStatus.label)
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }

                        Picker("", selection: Binding(
                            get: { coordinator.settingsStore.settings.zoomCenter },
                            set: { coordinator.setZoomCenter($0, showHUD: false) }
                        )) {
                            ForEach(ZoomCenter.allCases, id: \.self) { mode in
                                Text(mode.displayName).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    }

                    HStack {
                        Text("Toggle Shortcut")
                            .font(.system(size: 12))
                        Spacer()
                        ShortcutRecorderView(
                            shortcut: settings.zoomCenterShortcut,
                            onRecordingChange: { coordinator.setRecordingShortcut($0) }
                        )
                    }

                    SliderRow(
                        label: "Sensitivity",
                        value: settings.zoomSensitivity,
                        range: 0.2...3.0,
                        format: { String(format: "%.1f×", $0) }
                    )

                    ToggleRow("Reverse Pinch Direction", isOn: settings.invertPinchDirection)
                    ToggleRow("Shift + Pinch for Track Height", isOn: settings.shiftPinchTrackHeight)

                    HStack {
                        Text("Fusion Page")
                            .font(.system(size: 12))
                        Spacer()
                        Picker("", selection: settings.fusionPinchBehavior) {
                            ForEach(FusionPinchBehavior.allCases, id: \.self) { behavior in
                                Text(behavior.displayName).tag(behavior)
                            }
                        }
                        .labelsHidden()
                        .controlSize(.small)
                        .frame(maxWidth: 176)
                    }
                }
            }

            SectionCard(
                title: "Twist to Scrub",
                icon: "arrow.triangle.2.circlepath",
                isOn: settings.twistScrubEnabled
            ) {
                VStack(alignment: .leading, spacing: 9) {
                    SliderRow(
                        label: "Sensitivity",
                        value: settings.twistSensitivity,
                        range: 0.3...3.0,
                        format: { String(format: "%.1f×", $0) }
                    )
                    ToggleRow("Haptic Frame Clicks", isOn: settings.hapticFeedbackEnabled)
                    ToggleRow("Fast-Flick Acceleration (1s Jump)", isOn: settings.twistAccelerationEnabled)
                    ToggleRow("Reverse Twist Direction", isOn: settings.invertTwistDirection)
                }
            }

            SectionCard(
                title: "Double-Tap to Fit",
                icon: "arrow.up.left.and.down.right.magnifyingglass",
                isOn: settings.doubleTapFitEnabled
            ) {
                VStack(alignment: .leading, spacing: 7) {
                    ToggleRow("Haptic Click on Fit", isOn: settings.doubleTapHapticEnabled)

                    Text("Two-finger double-tap toggles Zoom to Fit (⇧Z) to inspect your full timeline and jump right back.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    Text("Requires “Smart zoom” enabled in System Settings → Trackpad.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // MARK: - DAW Scroll Tab

    private var dawScrollTab: some View {
        VStack(spacing: 10) {
            SectionCard(
                title: "Ableton-Style Timeline Navigation",
                icon: "waveform.path",
                isOn: settings.dawScrollEnabled
            ) {
                VStack(alignment: .leading, spacing: 9) {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text("Axis Lock")
                                .font(.system(size: 12))
                            Spacer()
                        }

                        Picker("", selection: settings.axisLockMode) {
                            ForEach(AxisLockMode.allCases, id: \.self) { mode in
                                Text(mode.displayName).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()

                        Text(coordinator.settingsStore.settings.axisLockMode.descriptionText)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    SliderRow(
                        label: "Horizontal Speed",
                        value: settings.horizontalScrollSpeed,
                        range: 0.5...3.0,
                        format: { String(format: "%.2f×", $0) }
                    )

                    SliderRow(
                        label: "Vertical Speed",
                        value: settings.verticalScrollSpeed,
                        range: 0.5...3.0,
                        format: { String(format: "%.2f×", $0) }
                    )

                    ToggleRow("Reverse Horizontal Scroll", isOn: settings.invertHorizontalScroll)
                    ToggleRow("Reverse Vertical Scroll", isOn: settings.invertVerticalScroll)
                    ToggleRow("Ableton ⌘ + Scroll to Zoom", isOn: settings.abletonCommandScrollZoom)
                }
            }

            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text("Best Resolve Companion Settings")
                        .font(.system(size: 11.5, weight: .semibold))
                }

                VStack(alignment: .leading, spacing: 5) {
                    checklistRow(
                        done: coordinator.resolveBridge.zoomCenterSyncStatus == .synced,
                        text: "View → Zoom Around Mouse Pointer (auto-synced)"
                    )
                    checklistRow(
                        done: nil,
                        text: "Preferences → User → UI Settings → 2D Timeline Scrolling (turn ON for Ableton-style 2-finger pan)"
                    )
                }
            }
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    // MARK: - Settings Tab

    private var settingsTab: some View {
        VStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 9) {
                Text("General")
                    .font(.system(size: 12, weight: .semibold))

                ToggleRow("Launch at Login", isOn: settings.launchAtLogin)

                if let loginMessage = coordinator.settingsStore.launchAtLoginMessage {
                    Text(loginMessage)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }

                ToggleRow("Auto-Sync Resolve Zoom Menu", isOn: Binding(
                    get: { coordinator.settingsStore.settings.autoSyncResolveZoomCenter },
                    set: { newValue in
                        coordinator.settingsStore.settings.autoSyncResolveZoomCenter = newValue
                        coordinator.syncResolveZoomCenter()
                    }
                ))

                ToggleRow("Show HUD on Shortcut Toggle", isOn: settings.showHudNotifications)
            }
            .padding(11)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))

            VStack(alignment: .leading, spacing: 9) {
                Text("Zoom Engine")
                    .font(.system(size: 12, weight: .semibold))

                Picker("", selection: settings.zoomEngine) {
                    ForEach(ZoomEngine.allCases, id: \.self) { engine in
                        Text(engine.displayName).tag(engine)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                ToggleRow("Sync Virtual Option Key (Mouse Zoom)", isOn: settings.syncVirtualOptionKey)

                Text("Smooth Trackpad emits continuous pixel phases identical to native macOS Option+Scroll. Switch to Stepped Wheel if you prefer discrete zoom clicks.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(11)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))

            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text("Live Diagnostics")
                        .font(.system(size: 12, weight: .semibold))
                    Spacer()
                    Button("Test Haptic") {
                        coordinator.testHaptic()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }

                diagnosticsLine(label: "Resolve Page", value: coordinator.resolveBridge.activePage.rawValue)
                diagnosticsLine(label: "Last Gesture", value: coordinator.telemetry.lastEventSummary)
                diagnosticsLine(label: "Axis Lock", value: coordinator.telemetry.lastAxisLock.rawValue.capitalized)
                diagnosticsLine(label: "Events Processed", value: "\(coordinator.telemetry.eventsHandledCount)")
            }
            .padding(11)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    // MARK: - Footer

    private var footerBar: some View {
        HStack {
            Button("Reset Defaults") {
                coordinator.resetToDefaults()
            }
            .buttonStyle(.plain)
            .font(.system(size: 11.5))
            .foregroundStyle(.secondary)

            Spacer()

            if coordinator.updates.isSupported {
                Button("Check for Updates…") {
                    coordinator.updates.checkForUpdates()
                }
                .buttonStyle(.plain)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .help("ResolveTrackpad \(coordinator.updates.currentVersion)")

                Spacer()
            }

            Button("Quit") {
                coordinator.shutdown()
                NSApplication.shared.terminate(nil)
            }
            .buttonStyle(.plain)
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }

    // MARK: - Helpers

    private var statusColor: Color {
        switch coordinator.runtimeStatus {
        case .accessibilityRequired, .tapStartFailed: return .orange
        case .paused: return .secondary
        case .activeInResolve: return .green
        case .waitingForResolve: return .blue
        }
    }

    private var statusSymbol: String {
        switch coordinator.runtimeStatus {
        case .accessibilityRequired, .tapStartFailed: return "exclamationmark.triangle.fill"
        case .paused: return "pause.fill"
        case .activeInResolve: return SymbolFallback.pinchFill
        case .waitingForResolve: return "waveform.path"
        }
    }

    private func checklistRow(done: Bool?, text: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: done == true ? "checkmark.circle.fill" : "circle.dotted")
                .font(.system(size: 11))
                .foregroundStyle(done == true ? Color.green : Color.secondary)
                .padding(.top, 1)
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func diagnosticsLine(label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }
}

private struct SectionCard<Content: View>: View {
    let title: String
    let icon: String
    @Binding var isOn: Bool
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(isOn ? Color.accentColor : Color.secondary)
                    .frame(width: 16)
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer()
                Toggle("", isOn: $isOn)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .labelsHidden()
            }

            if isOn {
                Divider()
                    .opacity(0.6)
                content()
            }
        }
        .padding(11)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct SliderRow: View {
    let label: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let format: (Double) -> String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(label)
                    .font(.system(size: 12))
                Spacer()
                Text(format(value))
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            Slider(value: $value, in: range)
                .controlSize(.small)
        }
    }
}

private struct ToggleRow: View {
    let label: String
    @Binding var isOn: Bool

    init(_ label: String, isOn: Binding<Bool>) {
        self.label = label
        self._isOn = isOn
    }

    var body: some View {
        HStack {
            Text(label)
                .font(.system(size: 12))
            Spacer()
            Toggle("", isOn: $isOn)
                .toggleStyle(.switch)
                .controlSize(.mini)
                .labelsHidden()
        }
    }
}
