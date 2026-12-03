import Foundation
import Sparkle
import Observation

@MainActor
@Observable
final class UpdateManager: NSObject, SPUUpdaterDelegate {
    nonisolated static let feedURL = URL(string: "https://raw.githubusercontent.com/XKLZ/NyaEH-Public/main/updates/appcast.xml")!

    struct CheckActions {
        var startUpdater: @MainActor () -> Void
        var checkForUpdates: @MainActor () -> Void
    }

    private let checkActions: CheckActions?
    @ObservationIgnored private lazy var controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil)
    @ObservationIgnored private var settingsObservations: [NSKeyValueObservation] = []
    private(set) var automaticallyChecksForUpdates = false
    private(set) var automaticallyDownloadsUpdates = false
    private(set) var allowsAutomaticUpdates = false

    init(checkActions: CheckActions? = nil) {
        self.checkActions = checkActions
        super.init()
        // Command tests must not construct Sparkle against the test runner's bundle or defaults.
        guard checkActions == nil else { return }
        // Sparkle delegates are weak. The scene retains this manager for the app lifetime.
        refreshUpdateSettings()
        let updater = controller.updater
        settingsObservations = [
            updater.observe(\.automaticallyChecksForUpdates) { [weak self] _, _ in
                Task { @MainActor [weak self] in self?.refreshUpdateSettings() }
            },
            updater.observe(\.automaticallyDownloadsUpdates) { [weak self] _, _ in
                Task { @MainActor [weak self] in self?.refreshUpdateSettings() }
            }
        ]
    }

    func setAutomaticallyChecksForUpdates(_ enabled: Bool) {
        controller.updater.automaticallyChecksForUpdates = enabled
        refreshUpdateSettings()
    }

    func setAutomaticallyDownloadsUpdates(_ enabled: Bool) {
        guard controller.updater.allowsAutomaticUpdates else { return }
        controller.updater.automaticallyDownloadsUpdates = enabled
        refreshUpdateSettings()
    }

    private func refreshUpdateSettings() {
        let updater = controller.updater
        automaticallyChecksForUpdates = updater.automaticallyChecksForUpdates
        automaticallyDownloadsUpdates = updater.automaticallyDownloadsUpdates
        allowsAutomaticUpdates = updater.allowsAutomaticUpdates
    }

    func start() {
        if let checkActions {
            checkActions.startUpdater()
        } else {
            controller.startUpdater()
        }
    }

    func checkForUpdates() {
        start()
        if let checkActions {
            checkActions.checkForUpdates()
        } else {
            controller.checkForUpdates(nil)
        }
    }

    func feedURLString(for updater: SPUUpdater) -> String? { Self.feedURL.absoluteString }

    func updater(_ updater: SPUUpdater, willDownloadUpdate item: SUAppcastItem, with request: NSMutableURLRequest) {
        Self.prepareDownloadRequest(request)
    }

    static func prepareDownloadRequest(_ request: NSMutableURLRequest) {
        request.setValue(nil, forHTTPHeaderField: "Authorization")
        request.setValue(nil, forHTTPHeaderField: "Cookie")
        request.httpShouldHandleCookies = false
        request.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
    }
}
