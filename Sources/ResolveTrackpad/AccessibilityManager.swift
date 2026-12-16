import AppKit
@preconcurrency import ApplicationServices
import Foundation
import Observation

@MainActor
@Observable
final class AccessibilityManager {
    private(set) var isTrusted: Bool
    private var pollTimer: Timer?

    var onPermissionGranted: (() -> Void)?
    var onPermissionRevoked: (() -> Void)?

    init() {
        self.isTrusted = AXIsProcessTrusted()
        if !isTrusted {
            startPolling()
        }
    }

    func refreshStatus() {
        let nowTrusted = AXIsProcessTrusted()
        let wasTrusted = isTrusted
        isTrusted = nowTrusted

        if nowTrusted && !wasTrusted {
            stopPolling()
            onPermissionGranted?()
        } else if !nowTrusted && wasTrusted {
            startPolling()
            onPermissionRevoked?()
        } else if !nowTrusted {
            startPolling()
        }
    }

    func requestPermissionPrompt() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        let trusted = AXIsProcessTrustedWithOptions(options)
        let wasTrusted = isTrusted
        isTrusted = trusted
        if trusted {
            stopPolling()
            if !wasTrusted {
                onPermissionGranted?()
            }
        } else {
            startPolling()
            if wasTrusted {
                onPermissionRevoked?()
            }
        }
    }

    func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
        startPolling()
    }

    private func startPolling() {
        guard pollTimer == nil else { return }
        pollTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshStatus()
            }
        }
    }

    private func stopPolling() {
        pollTimer?.invalidate()
        pollTimer = nil
    }
}
