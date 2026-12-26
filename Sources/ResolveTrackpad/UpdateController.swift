import Foundation
import Observation
import Sparkle

/// Runs Sparkle for a menu bar app. A scheduled check that finds an update only sets
/// `availableVersion`, so Sparkle's window never takes focus from Resolve mid-edit.
@MainActor
@Observable
final class UpdateController: NSObject {
    private(set) var availableVersion: String? {
        didSet { onAvailabilityChanged?() }
    }

    @ObservationIgnored var onAvailabilityChanged: (() -> Void)?
    @ObservationIgnored var onWillShowUpdater: (() -> Void)?
    @ObservationIgnored private var controller: SPUStandardUpdaterController?

    /// `swift run` has no bundle or feed, and Sparkle reports an error if started there.
    var isSupported: Bool {
        Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil
    }

    var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }

    func start() {
        guard isSupported, controller == nil else { return }
        controller = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: nil,
            userDriverDelegate: self
        )
    }

    /// Checks now, or brings forward the update that a scheduled check already found.
    func checkForUpdates() {
        onWillShowUpdater?()
        controller?.checkForUpdates(nil)
    }
}

extension UpdateController: @preconcurrency SPUStandardUserDriverDelegate {
    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(
        _ update: SUAppcastItem,
        andInImmediateFocus immediateFocus: Bool
    ) -> Bool {
        false
    }

    func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool,
        forUpdate update: SUAppcastItem,
        state: SPUUserUpdateState
    ) {
        availableVersion = handleShowingUpdate ? nil : update.displayVersionString
    }

    func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        availableVersion = nil
    }

    func standardUserDriverWillFinishUpdateSession() {
        availableVersion = nil
    }
}
