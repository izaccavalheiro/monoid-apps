import Foundation

/// Privacy-first analytics for apps: https://monoid.website
///
/// No advertising ID, vendor ID or fingerprint is read, and by default nothing is written to the device.
/// Every call returns at once and none of them throws. Before `start`, nothing is recorded.
public enum Monoid {
    public enum Consent: Sendable {
        /// Sessions are recorded from `start`.
        case notRequired
        /// Nothing is recorded or sent until `setConsent(true)`. The answer is not stored: ask your own
        /// settings at every start, and pass it on.
        case required
    }

    public struct Options: Sendable {
        /// Where events go. HTTPS only, except for `localhost`.
        public var endpoint = URL(string: "https://api.monoid.website")!
        public var consent = Consent.notRequired
        /// Keeps unsent events in a file, for at most 24 hours. Off: they are lost when the app is closed.
        public var persistQueue = false
        /// Counts active users and retention. Stores the last day of use, the week of first use and the
        /// app's version in a file. Off: the dashboard shows sessions only.
        public var activityCounts = false
        /// Records `app_open` and `app_background` as events.
        public var lifecycleEvents = false
        /// Explains in the system log what is sent, and why something is not.
        public var debug = false

        public init() {}
    }

    /// Starts recording. Call it once, when the app launches. Later calls change nothing.
    ///
    /// - Parameter key: the app's key from the dashboard, `mnd_app_…`. It is public and can only send data.
    @MainActor
    public static func start(key: String, options: Options = Options()) {
        Client.shared.start(key: key, options: options)
    }

    /// Records that a screen was shown. The name is yours: letters without accents, digits, spaces and
    /// `_ . / * -`, up to 128 characters. Never put anything about a person in it.
    public static func screen(_ name: String) {
        Client.shared.screen(name)
    }

    /// Records an event, with a number if you like. The name takes lowercase letters, digits, `_` and `-`,
    /// up to 64 characters; the value goes from 0 to 9,999,999.99.
    public static func event(_ name: String, value: Double? = nil) {
        Client.shared.event(name, value: value)
    }

    /// Passes on the person's answer. `true` records the open screen, from then on. `false` also forgets everything
    /// not sent yet and deletes the files.
    public static func setConsent(_ given: Bool) {
        Client.shared.change { $0.setConsent(given, now: $1) }
    }

    /// `false` stops recording, forgets everything not sent yet and deletes the files. It is not remembered
    /// after the app is closed: call it again at the next start.
    public static func setEnabled(_ enabled: Bool) {
        Client.shared.change { $0.setEnabled(enabled, now: $1) }
    }
}
