package website.monoid

import android.content.Context

/**
 * Privacy-first analytics for apps: https://monoid.website
 *
 * No advertising ID, Android ID or fingerprint is read, and by default nothing is written to the device. Every call
 * returns at once and none of them throws. Before [start], nothing is recorded.
 */
public object Monoid {
    public enum class Consent {
        /** Sessions are recorded from [start]. */
        NOT_REQUIRED,

        /**
         * Nothing is recorded or sent until `setConsent(true)`. The answer is not stored: ask your own settings at
         * every start, and pass it on.
         */
        REQUIRED,
    }

    public class Options {
        /** Where events go. HTTPS only, except for `localhost` and the emulator's `10.0.2.2`. */
        public var endpoint: String = "https://api.monoid.website"
        public var consent: Consent = Consent.NOT_REQUIRED

        /** Keeps unsent events in a file, for at most 24 hours. Off: they are lost when the app is closed. */
        public var persistQueue: Boolean = false

        /**
         * Counts active users and retention. Stores the last day of use, the week of first use and the app's version
         * in a file. Off: the dashboard shows sessions only.
         */
        public var activityCounts: Boolean = false

        /** Records `app_open` and `app_background` as events. */
        public var lifecycleEvents: Boolean = false

        /** Explains in logcat what is sent, and why something is not. */
        public var debug: Boolean = false
    }

    private val client = Client()

    /**
     * Starts recording. Call it once, in `Application.onCreate`. Later calls change nothing.
     *
     * @param key the app's key from the dashboard, `mnd_app_…`. It is public and can only send data.
     */
    @JvmStatic
    @JvmOverloads
    public fun start(context: Context, key: String, options: Options = Options()) {
        client.start(AndroidPlatform(context), key, options)
    }

    /**
     * Records that a screen was shown. The name is yours: letters without accents, digits, spaces and `_ . / * -`, up
     * to 128 characters. Never put anything about a person in it.
     */
    @JvmStatic
    public fun screen(name: String): Unit = client.screen(name)

    /**
     * Records an event, with a number if you like. The name takes lowercase letters, digits, `_` and `-`, up to 64
     * characters; the value goes from 0 to 9,999,999.99.
     */
    @JvmStatic
    @JvmOverloads
    public fun event(name: String, value: Double? = null): Unit = client.event(name, value)

    /**
     * Passes on the person's answer. `true` records the open screen, from then on. `false` also forgets everything not
     * sent yet and deletes the files.
     */
    @JvmStatic
    public fun setConsent(given: Boolean): Unit = client.change { setConsent(given, it) }

    /**
     * `false` stops recording, forgets everything not sent yet and deletes the files. It is not remembered after the
     * app is closed: call it again at the next start.
     */
    @JvmStatic
    public fun setEnabled(enabled: Boolean): Unit = client.change { setEnabled(enabled, it) }
}
