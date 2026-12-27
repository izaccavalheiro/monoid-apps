import Foundation
#if canImport(UIKit)
import UIKit

/// Tells the client when the app comes to the screen and leaves it.
final class Lifecycle: @unchecked Sendable {
    private var observers: [NSObjectProtocol] = []

    init(client: Client) {
        let center = NotificationCenter.default
        for name in [UIApplication.willEnterForegroundNotification, UIApplication.didBecomeActiveNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: nil) { _ in client.foreground() })
        }
        observers.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil) { _ in
            Lifecycle.sendInBackground(client)
        })
        // `start` may run before the application object exists, and an app launched by a push is not on
        // screen. So ask on the next turn of the main loop; otherwise a notification above will tell.
        DispatchQueue.main.async {
            if UIApplication.shared.applicationState != .background { client.foreground() }
        }
    }

    /// Asks the system for a few seconds. The block holds a thread of the system's until the events are sent.
    private static func sendInBackground(_ client: Client) {
        let sent = DispatchSemaphore(value: 0)
        client.background { sent.signal() }
        ProcessInfo.processInfo.performExpiringActivity(withReason: "website.monoid.send") { isExpired in
            if isExpired { sent.signal() } else { _ = sent.wait(timeout: .now() + 25) }
        }
    }

    deinit { observers.forEach(NotificationCenter.default.removeObserver) }
}
#else
/// Outside UIKit the app counts as always on screen. This exists for tests on macOS.
final class Lifecycle: Sendable {
    init(client: Client) { client.foreground() }
}
#endif

enum Device {
    @MainActor
    static func describe() -> AppInfo {
        let info = Bundle.main.infoDictionary
        return AppInfo(
            device: kind,
            os: String(ProcessInfo.processInfo.operatingSystemVersion.majorVersion),
            version: info?["CFBundleShortVersionString"] as? String,
            build: info?["CFBundleVersion"] as? String,
            // The language the app is shown in, without the region.
            lang: Bundle.main.preferredLocalizations.first.map { String($0.prefix { $0 != "-" && $0 != "_" }) }
        )
    }

    @MainActor
    private static var kind: String {
        #if canImport(UIKit)
        if ProcessInfo.processInfo.isiOSAppOnMac { return "desktop" }
        return UIDevice.current.userInterfaceIdiom == .pad ? "tablet" : "phone"
        #else
        return "desktop"
        #endif
    }
}
