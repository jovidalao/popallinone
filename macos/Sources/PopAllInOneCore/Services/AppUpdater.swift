import Foundation
import Sparkle

/// Updates from GitHub releases through Sparkle. Only a published build has the public key in its Info.plist, so a local
/// build never replaces itself with a differently signed one (that would drop its Accessibility grant).
/// Sparkle asks once, on the second launch, whether it may check by itself.
@MainActor
public final class AppUpdater: NSObject, ObservableObject, @MainActor SPUStandardUserDriverDelegate {
    public static let shared = AppUpdater()
    private var controller: SPUStandardUpdaterController?
    /// The new version whose window is open. Sparkle may open it behind other windows, because a menu bar app is never in
    /// front, so the menu bar panel and the About page show this too. `checkNow` brings the window to the front.
    @Published var availableVersion: String?

    private override init() {
        super.init()
        let hasKey = !(Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? "").isEmpty
        controller = hasKey ? SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: self) : nil
    }

    public func start() { controller?.startUpdater() }

    var isAvailable: Bool { controller != nil }

    var checksAutomatically: Bool {
        get { controller?.updater.automaticallyChecksForUpdates ?? false }
        set {
            objectWillChange.send()
            controller?.updater.automaticallyChecksForUpdates = newValue
        }
    }

    func checkNow() { controller?.checkForUpdates(nil) }

    public var supportsGentleScheduledUpdateReminders: Bool { true }

    public func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        availableVersion = update.displayVersionString
    }

    /// The user installed, skipped or postponed it.
    public func standardUserDriverWillFinishUpdateSession() { availableVersion = nil }
}
