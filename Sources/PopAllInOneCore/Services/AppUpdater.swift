import Foundation
import Sparkle

/// Updates from GitHub releases through Sparkle. Only a published build has the public key in its Info.plist, so a local
/// build never replaces itself with a differently signed one (that would drop its Accessibility grant).
/// Sparkle asks once, on the second launch, whether it may check by itself.
@MainActor
public final class AppUpdater: ObservableObject {
    public static let shared = AppUpdater()
    private let controller: SPUStandardUpdaterController?

    private init() {
        let hasKey = !(Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? "").isEmpty
        controller = hasKey ? SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil) : nil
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
}
