import AppKit
@preconcurrency import ApplicationServices
import Foundation
import Observation
import os
import ResolveTrackpadCore

enum ZoomCenterSyncStatus: Equatable, Sendable {
    case synced
    case paused
    case resolveNotActive
    case accessibilityUnavailable
    case menuUnavailable
    case manual

    var label: String {
        switch self {
        case .synced: return "Synced with Resolve"
        case .paused: return "Paused"
        case .resolveNotActive: return "Will sync when Resolve is active"
        case .accessibilityUnavailable: return "Needs Accessibility"
        case .menuUnavailable: return "Zoom menu not available"
        case .manual: return "Manual"
        }
    }
}

/// Tracks DaVinci Resolve's frontmost state, active workspace page, focused text-input state,
/// and safely syncs Resolve's native `View -> Zoom Around Mouse Pointer` menu item via Accessibility.
@MainActor
@Observable
final class ResolveBridge {
    private nonisolated static let allowedBundleIDs: Set<String> = [
        "com.blackmagic-design.davinciresolve",
        "com.blackmagic-design.davinciresolvestudio",
        "com.blackmagic-design.davinciresolvelite",
        "com.blackmagic-design.davinciresolveappstore"
    ]

    private nonisolated static let textInputRoles: Set<String> = [
        "AXTextField",
        "AXTextArea",
        "AXComboBox",
        "AXSearchField"
    ]

    // Localized menu title candidates (English + common Resolve UI locales).
    private nonisolated static let viewMenuTitles: Set<String> = [
        "view", "ver", "ansicht", "affichage", "visualizza", "表示", "视图", "檢視", "visualizar"
    ]
    private nonisolated static let workspaceMenuTitles: Set<String> = [
        "workspace", "espacio de trabajo", "arbeitsbereich", "espace de travail", "area di lavoro", "ワークスペース", "工作区", "工作區"
    ]
    private nonisolated static let zoomAroundMouseNeedles: [String] = [
        "zoom around mouse pointer",
        "zoom alrededor del puntero",
        "am mauszeiger zoomen",
        "zoomer autour du pointeur",
        "マウスポインターを中心にズーム",
        "围绕鼠标指针缩放"
    ]
    private nonisolated static let switchToPageNeedles: [String] = [
        "switch to page",
        "cambiar a página",
        "zur seite wechseln",
        "passer à la page",
        "ページに切り替え",
        "切换至页面"
    ]

    private struct SharedState: Sendable {
        var isResolveFrontmost: Bool = false
        var resolvePID: pid_t = 0
        var activePage: ResolvePage = .unknown
        var isFocusedTextInput: Bool = false
        var activationGeneration: UInt64 = 0
        var syncGeneration: UInt64 = 0
        var isPagePollInFlight: Bool = false
        var isFocusCheckInFlight: Bool = false
    }

    private let stateLock = OSAllocatedUnfairLock(initialState: SharedState())
    private let axQueue = DispatchQueue(label: "com.resolvetrackpad.resolve-ax", qos: .userInitiated)
    private var workspaceObservers: [NSObjectProtocol] = []
    private var pagePollTimer: Timer?
    private var isAppEnabled: Bool = true

    private(set) var isResolveFrontmost: Bool = false
    private(set) var activePage: ResolvePage = .unknown
    private(set) var zoomCenterSyncStatus: ZoomCenterSyncStatus = .resolveNotActive

    var onResolveDeactivated: (() -> Void)?
    var onResolveActivated: (() -> Void)?
    var onActivePageChanged: (() -> Void)?

    init() {
        updateFrontmostApplication(NSWorkspace.shared.frontmostApplication)
        registerWorkspaceObservers()
    }

    nonisolated var fastIsResolveFrontmost: Bool {
        stateLock.withLock { $0.isResolveFrontmost }
    }

    nonisolated var fastResolvePID: pid_t {
        stateLock.withLock { $0.resolvePID }
    }

    nonisolated var fastActivePage: ResolvePage {
        stateLock.withLock { $0.activePage }
    }

    /// Non-blocking, lock-protected read of whether Resolve's focused control is a text input.
    /// Updated off-thread on `axQueue` so event-tap callbacks never stall the main run loop or drop scrub steps.
    nonisolated var fastIsFocusedElementTextInput: Bool {
        stateLock.withLock { $0.isFocusedTextInput }
    }

    /// Triggers a coalesced, non-blocking off-thread refresh of Resolve's focused UI element role.
    /// On transient AX timeout, preserves the last good result instead of blocking scrub steps.
    nonisolated func refreshFocusedElementAsync() {
        guard AXIsProcessTrusted() else { return }
        let launchInfo: (pid: pid_t, generation: UInt64)? = stateLock.withLock { state in
            guard state.isResolveFrontmost, state.resolvePID > 0, !state.isFocusCheckInFlight else {
                return nil
            }
            state.isFocusCheckInFlight = true
            return (state.resolvePID, state.activationGeneration)
        }
        guard let launchInfo else { return }

        axQueue.async { [weak self] in
            guard let self else { return }
            let result = Self.queryFocusedElementIsTextInput(pid: launchInfo.pid)
            self.stateLock.withLock { state in
                state.isFocusCheckInFlight = false
                guard state.isResolveFrontmost,
                      state.resolvePID == launchInfo.pid,
                      state.activationGeneration == launchInfo.generation
                else {
                    return
                }
                if let isText = result {
                    state.isFocusedTextInput = isText
                }
            }
        }
    }

    func setAppEnabled(_ enabled: Bool) {
        isAppEnabled = enabled
        if !enabled {
            stateLock.withLock {
                $0.activationGeneration &+= 1
                $0.syncGeneration &+= 1
            }
            stopPagePolling()
            zoomCenterSyncStatus = .paused
        } else if isResolveFrontmost {
            startPagePolling()
            refreshActivePage()
        } else {
            zoomCenterSyncStatus = .resolveNotActive
        }
    }

    func syncZoomCenter(_ desiredCenter: ZoomCenter, autoSync: Bool, allowRetry: Bool = true) {
        let syncGen = stateLock.withLock { state -> UInt64 in
            state.syncGeneration &+= 1
            return state.syncGeneration
        }

        guard isAppEnabled else {
            zoomCenterSyncStatus = .paused
            return
        }
        guard autoSync else {
            zoomCenterSyncStatus = .manual
            return
        }
        guard AXIsProcessTrusted() else {
            zoomCenterSyncStatus = .accessibilityUnavailable
            return
        }
        let snapshot = stateLock.withLock { $0 }
        guard snapshot.isResolveFrontmost, snapshot.resolvePID > 0 else {
            zoomCenterSyncStatus = .resolveNotActive
            return
        }

        let wantMousePointer = (desiredCenter == .mousePointer)
        let pid = snapshot.resolvePID
        let generation = snapshot.activationGeneration

        axQueue.async { [weak self] in
            guard let self else { return }
            let isStillCurrent: @Sendable () -> Bool = { [weak self] in
                guard let self else { return false }
                return self.stateLock.withLock {
                    $0.isResolveFrontmost
                        && $0.resolvePID == pid
                        && $0.activationGeneration == generation
                        && $0.syncGeneration == syncGen
                }
            }
            guard isStillCurrent() else { return }

            let status = Self.performZoomAroundMouseSync(
                pid: pid,
                wantEnabled: wantMousePointer,
                shouldProceed: isStillCurrent
            )

            Task { @MainActor [weak self] in
                guard let self else { return }
                guard self.isAppEnabled && isStillCurrent() else { return }
                self.zoomCenterSyncStatus = status

                // If Resolve was still waking up its menus on activation, retry once after 0.45s.
                if status == .menuUnavailable && allowRetry {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
                        guard let self, self.isAppEnabled && isStillCurrent() else { return }
                        self.syncZoomCenter(desiredCenter, autoSync: autoSync, allowRetry: false)
                    }
                }
            }
        }
    }

    func refreshActivePage() {
        guard isAppEnabled, AXIsProcessTrusted() else { return }
        let launchInfo: (pid: pid_t, generation: UInt64)? = stateLock.withLock { state in
            guard state.isResolveFrontmost, state.resolvePID > 0, !state.isPagePollInFlight else {
                return nil
            }
            state.isPagePollInFlight = true
            return (state.resolvePID, state.activationGeneration)
        }
        guard let launchInfo else { return }

        axQueue.async { [weak self] in
            guard let self else { return }
            let result = Self.detectActivePage(pid: launchInfo.pid)

            let changed: ResolvePage? = self.stateLock.withLock { state in
                state.isPagePollInFlight = false
                guard state.isResolveFrontmost,
                      state.resolvePID == launchInfo.pid,
                      state.activationGeneration == launchInfo.generation
                else {
                    return nil
                }
                // Preserve previous page on transient AX errors, but update cleanly on valid reads
                // (including transitioning from .fusion back to .unknown when leaving Fusion).
                guard case let .detected(detected) = result else { return nil }
                if state.activePage != detected {
                    state.activePage = detected
                    return detected
                }
                return nil
            }

            if let updatedPage = changed {
                let expectedGen = launchInfo.generation
                Task { @MainActor [weak self] in
                    guard let self, self.isAppEnabled else { return }
                    let stillValid = self.stateLock.withLock {
                        $0.isResolveFrontmost && $0.activationGeneration == expectedGen
                    }
                    guard stillValid else { return }
                    self.activePage = updatedPage
                    self.onActivePageChanged?()
                }
            }
        }
    }

    private func registerWorkspaceObservers() {
        let center = NSWorkspace.shared.notificationCenter
        let activateObs = center.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            Task { @MainActor [weak self] in
                self?.updateFrontmostApplication(app)
            }
        }
        workspaceObservers.append(activateObs)
    }

    private func updateFrontmostApplication(_ app: NSRunningApplication?) {
        let isResolve = Self.isDaVinciResolve(app)
        let pid = isResolve ? (app?.processIdentifier ?? 0) : 0
        let wasFrontmost = isResolveFrontmost

        stateLock.withLock {
            $0.activationGeneration &+= 1
            $0.isResolveFrontmost = isResolve
            $0.resolvePID = pid
            $0.isFocusedTextInput = false
            if !isResolve {
                $0.activePage = .unknown
            }
        }

        isResolveFrontmost = isResolve
        if !isResolve {
            activePage = .unknown
            stopPagePolling()
            if isAppEnabled {
                zoomCenterSyncStatus = .resolveNotActive
            }
            if wasFrontmost {
                onResolveDeactivated?()
            }
        } else {
            if isAppEnabled {
                startPagePolling()
                refreshActivePage()
                refreshFocusedElementAsync()
            }
            onResolveActivated?()
        }
    }

    private func startPagePolling() {
        guard pagePollTimer == nil else { return }
        pagePollTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshActivePage()
                self?.refreshFocusedElementAsync()
            }
        }
    }

    private func stopPagePolling() {
        pagePollTimer?.invalidate()
        pagePollTimer = nil
    }

    private static func isDaVinciResolve(_ app: NSRunningApplication?) -> Bool {
        guard let bundleID = app?.bundleIdentifier?.lowercased() else {
            return false
        }
        return allowedBundleIDs.contains(bundleID)
    }

    // MARK: - Off-thread Accessibility Helpers

    private enum CheckState {
        case checked
        case unchecked
        case unreadable
    }

    private enum PageDetectionResult {
        case detected(ResolvePage)
        case transientError
    }

    private nonisolated static func applyTimeout(_ element: AXUIElement, seconds: Float = 0.15) {
        AXUIElementSetMessagingTimeout(element, seconds)
    }

    private nonisolated static func performZoomAroundMouseSync(
        pid: pid_t,
        wantEnabled: Bool,
        shouldProceed: () -> Bool
    ) -> ZoomCenterSyncStatus {
        let appElement = AXUIElementCreateApplication(pid)
        applyTimeout(appElement)

        guard let menuBar = copyAXElement(appElement, attribute: kAXMenuBarAttribute) else {
            return .menuUnavailable
        }
        guard let viewMenu = findSubmenu(in: menuBar, titles: viewMenuTitles) else {
            return .menuUnavailable
        }
        guard let zoomItem = findMenuItem(in: viewMenu, needles: zoomAroundMouseNeedles) else {
            return .menuUnavailable
        }

        let currentState = menuItemCheckState(zoomItem)
        guard currentState != .unreadable else {
            // Never press on an AX timeout/error, or we could invert an already-correct setting.
            return .menuUnavailable
        }

        let currentlyChecked = (currentState == .checked)
        if currentlyChecked == wantEnabled {
            return .synced
        }

        // Revalidate generation/focus right before mutating Resolve's menu bar.
        guard shouldProceed() else {
            return .resolveNotActive
        }

        let pressErr = AXUIElementPerformAction(zoomItem, kAXPressAction as CFString)
        guard pressErr == .success else {
            return .menuUnavailable
        }

        // Re-read the mark to verify Resolve actually applied the toggle.
        let verifiedState = menuItemCheckState(zoomItem)
        switch verifiedState {
        case .checked: return wantEnabled ? .synced : .menuUnavailable
        case .unchecked: return wantEnabled ? .menuUnavailable : .synced
        case .unreadable: return .menuUnavailable
        }
    }

    /// Distinguishes a valid menu read (`.detected`) from an AX timeout/failure (`.transientError`),
    /// so leaving Fusion clears `.fusion` cleanly while transient AX errors preserve the last page.
    private nonisolated static func detectActivePage(pid: pid_t) -> PageDetectionResult {
        let appElement = AXUIElementCreateApplication(pid)
        applyTimeout(appElement)

        guard let menuBar = copyAXElement(appElement, attribute: kAXMenuBarAttribute) else {
            return .transientError
        }

        // Strategy 1: Workspace -> Switch to Page checkmarks (when exposed by Resolve).
        if let workspaceMenu = findSubmenu(in: menuBar, titles: workspaceMenuTitles),
           let switchToPageItem = findMenuItem(in: workspaceMenu, needles: switchToPageNeedles),
           let switchSubmenu = copyChildren(switchToPageItem).first {
            for item in copyChildren(switchSubmenu) {
                if menuItemCheckState(item) == .checked,
                   let title = copyString(item, attribute: kAXTitleAttribute) {
                    let page = ResolvePage.fromMenuTitle(title)
                    if page != .unknown {
                        return .detected(page)
                    }
                }
            }
        }

        // Strategy 2 (Resolve 21+): Fusion is the only page requiring a distinct pinch modifier;
        // check the top-level Fusion menu cleanly without guessing Fairlight/Color from enabled counts.
        guard let fusionMenu = findSubmenu(in: menuBar, titles: ["fusion"]) else {
            return .transientError
        }
        guard let fusionEnabled = countEnabledSubmenuItems(fusionMenu) else {
            return .transientError
        }
        if fusionEnabled >= 2 {
            return .detected(.fusion)
        }

        return .detected(.unknown)
    }

    /// Returns `true`/`false` on a clean AX read, or `nil` on a transient timeout/error (preserving last known state).
    private nonisolated static func queryFocusedElementIsTextInput(pid: pid_t) -> Bool? {
        let appElement = AXUIElementCreateApplication(pid)
        applyTimeout(appElement, seconds: 0.45)

        var focusedRef: CFTypeRef?
        let focusStatus = AXUIElementCopyAttributeValue(appElement, kAXFocusedUIElementAttribute as CFString, &focusedRef)
        switch focusStatus {
        case .noValue, .attributeUnsupported:
            return false
        case .success:
            guard let ref = focusedRef, CFGetTypeID(ref) == AXUIElementGetTypeID() else {
                return false
            }
            let focused = ref as! AXUIElement
            applyTimeout(focused, seconds: 0.45)
            var roleRef: CFTypeRef?
            let roleStatus = AXUIElementCopyAttributeValue(focused, kAXRoleAttribute as CFString, &roleRef)
            switch roleStatus {
            case .success:
                if let role = roleRef as? String {
                    return textInputRoles.contains(role)
                }
                return false
            case .noValue, .attributeUnsupported:
                return false
            default:
                return nil
            }
        default:
            return nil
        }
    }

    private nonisolated static func countEnabledSubmenuItems(_ menu: AXUIElement) -> Int? {
        let items = copyChildren(menu)
        guard !items.isEmpty else { return nil }
        var enabledCount = 0
        var readableCount = 0
        for item in items {
            if let isEnabled = copyBool(item, attribute: kAXEnabledAttribute) {
                readableCount += 1
                if isEnabled {
                    enabledCount += 1
                    if enabledCount >= 2 {
                        return enabledCount
                    }
                }
            }
        }
        return readableCount > 0 ? enabledCount : nil
    }

    private nonisolated static func findSubmenu(in menuBar: AXUIElement, titles: Set<String>) -> AXUIElement? {
        for barItem in copyChildren(menuBar) {
            guard let title = copyString(barItem, attribute: kAXTitleAttribute)?.lowercased() else { continue }
            if titles.contains(title) {
                return copyChildren(barItem).first
            }
        }
        return nil
    }

    private nonisolated static func findMenuItem(in menu: AXUIElement, needles: [String]) -> AXUIElement? {
        for item in copyChildren(menu) {
            guard let title = copyString(item, attribute: kAXTitleAttribute)?.lowercased() else { continue }
            if needles.contains(where: { title.contains($0) }) {
                return item
            }
        }
        return nil
    }

    private nonisolated static func menuItemCheckState(_ item: AXUIElement) -> CheckState {
        applyTimeout(item)
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(item, kAXMenuItemMarkCharAttribute as CFString, &value)
        switch status {
        case .success:
            if let mark = value as? String, !mark.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return .checked
            }
            return .unchecked
        case .noValue:
            return .unchecked
        default:
            // Treat .attributeUnsupported and timeouts as unreadable so we never toggle blindly.
            return .unreadable
        }
    }

    private nonisolated static func copyAXElement(
        _ element: AXUIElement,
        attribute: String,
        timeout: Float = 0.15
    ) -> AXUIElement? {
        applyTimeout(element, seconds: timeout)
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        guard status == .success, let ref = value, CFGetTypeID(ref) == AXUIElementGetTypeID() else {
            return nil
        }
        let child = ref as! AXUIElement
        applyTimeout(child, seconds: timeout)
        return child
    }

    private nonisolated static func copyChildren(_ element: AXUIElement, timeout: Float = 0.15) -> [AXUIElement] {
        applyTimeout(element, seconds: timeout)
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value)
        guard status == .success, let array = value as? [AXUIElement] else {
            return []
        }
        for child in array {
            applyTimeout(child, seconds: timeout)
        }
        return array
    }

    private nonisolated static func copyString(
        _ element: AXUIElement,
        attribute: String,
        timeout: Float = 0.15
    ) -> String? {
        applyTimeout(element, seconds: timeout)
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        guard status == .success else { return nil }
        return value as? String
    }

    private nonisolated static func copyBool(
        _ element: AXUIElement,
        attribute: String,
        timeout: Float = 0.15
    ) -> Bool? {
        applyTimeout(element, seconds: timeout)
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        guard status == .success else { return nil }
        return value as? Bool
    }
}
