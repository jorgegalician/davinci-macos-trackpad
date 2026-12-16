import Foundation
import Observation
import os
import ResolveTrackpadCore
import ServiceManagement

@MainActor
@Observable
final class SettingsStore {
    private static let defaultsKey = "com.resolvetrackpad.settings.v1"

    private let sharedSnapshot: OSAllocatedUnfairLock<AppSettings>
    private var isReconcilingLoginState: Bool = false

    var settings: AppSettings {
        didSet {
            var clamped = settings
            clamped.clampRanges()
            if clamped != settings {
                settings = clamped
                return
            }
            let immutable = clamped
            sharedSnapshot.withLock { $0 = immutable }
            persist(immutable)
            if !isReconcilingLoginState && oldValue.launchAtLogin != immutable.launchAtLogin {
                applyLaunchAtLogin(immutable.launchAtLogin)
            }
        }
    }

    var launchAtLoginMessage: String?

    init() {
        var loaded = Self.loadFromDefaults()
        let serviceStatus = SMAppService.mainApp.status
        loaded.launchAtLogin = (serviceStatus == .enabled)
        self.settings = loaded
        self.sharedSnapshot = OSAllocatedUnfairLock(initialState: loaded)
        if serviceStatus == .requiresApproval {
            self.launchAtLoginMessage = "Approve ResolveTrackpad in System Settings → General → Login Items."
        }
    }

    /// Thread-safe, lock-protected settings read usable directly from CGEventTap callbacks.
    nonisolated func currentSnapshot() -> AppSettings {
        sharedSnapshot.withLock { $0 }
    }

    func refreshLaunchAtLoginStatus() {
        let status = SMAppService.mainApp.status
        let isEnabled = (status == .enabled)
        if settings.launchAtLogin != isEnabled {
            isReconcilingLoginState = true
            settings.launchAtLogin = isEnabled
            isReconcilingLoginState = false
        }
        if status == .requiresApproval {
            launchAtLoginMessage = "Approve ResolveTrackpad in System Settings → General → Login Items."
        } else {
            launchAtLoginMessage = nil
        }
    }

    func toggleZoomCenter() -> ZoomCenter {
        let next = settings.zoomCenter.toggled
        settings.zoomCenter = next
        return next
    }

    func resetToDefaults() {
        let keepLogin = settings.launchAtLogin
        var fresh = AppSettings.default
        fresh.launchAtLogin = keepLogin
        isReconcilingLoginState = true
        settings = fresh
        isReconcilingLoginState = false
    }

    private func persist(_ value: AppSettings) {
        if let encoded = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(encoded, forKey: Self.defaultsKey)
        }
    }

    private static func loadFromDefaults() -> AppSettings {
        guard
            let data = UserDefaults.standard.data(forKey: defaultsKey),
            var decoded = try? JSONDecoder().decode(AppSettings.self, from: data)
        else {
            return .default
        }
        decoded.clampRanges()
        return decoded
    }

    private func applyLaunchAtLogin(_ enabled: Bool) {
        launchAtLoginMessage = nil
        let currentStatus = SMAppService.mainApp.status
        if enabled && currentStatus == .enabled {
            return
        }
        if !enabled && currentStatus == .notRegistered {
            return
        }

        do {
            if enabled {
                try SMAppService.mainApp.register()
                if SMAppService.mainApp.status == .requiresApproval {
                    launchAtLoginMessage = "Approve ResolveTrackpad in System Settings → General → Login Items."
                }
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            let actualEnabled = (SMAppService.mainApp.status == .enabled)
            isReconcilingLoginState = true
            settings.launchAtLogin = actualEnabled
            isReconcilingLoginState = false

            if enabled {
                launchAtLoginMessage = "Could not enable Launch at Login (\(error.localizedDescription)). Ensure ResolveTrackpad.app is in /Applications."
            } else {
                launchAtLoginMessage = "Could not disable Launch at Login (\(error.localizedDescription))."
            }
        }
    }
}
