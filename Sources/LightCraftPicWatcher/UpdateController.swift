import AppKit
import Observation
import Sparkle

/// Updates through Sparkle: the app's only network access. Sparkle reads `appcast.xml` from
/// this project's GitHub repository (`SUFeedURL`), downloads a new version from GitHub's
/// release page and installs it only when its EdDSA signature matches the key built into the
/// app (`SUPublicEDKey`) and its Developer ID signature matches this app's. No system
/// information is sent (`SUEnableSystemProfiling` stays off).
///
/// A menu bar app has no window to show a found update next to, so a scheduled find does not
/// pop up a window over other apps; the menu shows it instead ("gentle reminders").
@MainActor
@Observable
final class UpdateController: NSObject, SPUStandardUserDriverDelegate {
    /// `nil` in a build without update settings (`swift run`, tests).
    @ObservationIgnored private var controller: SPUStandardUpdaterController?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []

    /// A version found by a scheduled check that the user has not looked at yet.
    private(set) var availableVersion: String?
    private(set) var canCheck = false

    var isAvailable: Bool { controller != nil }

    override init() {
        super.init()
        guard Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil,
              Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") != nil else { return }
        let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: self)
        self.controller = controller
        canCheck = controller.updater.canCheckForUpdates
        observations.append(controller.updater.observe(\.canCheckForUpdates, options: [.new]) { [weak self] _, change in
            let value = change.newValue ?? false
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.canCheck = value } }
        })
    }

    var automaticallyChecks: Bool {
        get { access(keyPath: \.automaticallyChecks); return controller?.updater.automaticallyChecksForUpdates ?? false }
        set {
            withMutation(keyPath: \.automaticallyChecks) { controller?.updater.automaticallyChecksForUpdates = newValue }
        }
    }

    var automaticallyInstalls: Bool {
        get { access(keyPath: \.automaticallyInstalls); return controller?.updater.automaticallyDownloadsUpdates ?? false }
        set {
            withMutation(keyPath: \.automaticallyInstalls) { controller?.updater.automaticallyDownloadsUpdates = newValue }
        }
    }

    var lastCheck: Date? { controller?.updater.lastUpdateCheckDate }

    func checkForUpdates() {
        NSApp.activate()
        controller?.checkForUpdates(nil)
    }

    // MARK: SPUStandardUserDriverDelegate

    nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }

    nonisolated func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool {
        // Right after launch Sparkle may show it at once; otherwise the menu points it out.
        immediateFocus
    }

    nonisolated func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        let version = update.displayVersionString
        MainActor.assumeIsolated {
            if !handleShowingUpdate { availableVersion = version }
        }
    }

    nonisolated func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        MainActor.assumeIsolated { availableVersion = nil }
    }

    nonisolated func standardUserDriverWillFinishUpdateSession() {
        MainActor.assumeIsolated { availableVersion = nil }
    }
}
