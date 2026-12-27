package website.monoid

import android.app.Activity
import android.app.Application
import android.content.Context
import android.content.ContextWrapper
import android.content.res.Configuration
import android.os.Build
import android.os.Bundle
import android.os.SystemClock
import android.util.Log
import java.io.File

internal class AndroidPlatform(caller: Context) : Platform {
    private val context = caller.applicationContext ?: caller
    private val isActivity = generateSequence(caller) { (it as? ContextWrapper)?.baseContext }.any { it is Activity }

    override fun uptime(): Long = SystemClock.elapsedRealtime()

    override fun storage(): Storage = Storage(File(context.noBackupFilesDir, "website.monoid"))

    override fun transport(endpoint: String, key: String): Transport = HttpTransport(endpoint, key)

    override fun log(message: String) {
        Log.i("Monoid", message)
    }

    override fun observe(client: Client) {
        (context as? Application)?.registerActivityLifecycleCallbacks(Lifecycle(client))
        // An activity that calls `start` may already be on screen, and then no callback would tell.
        if (isActivity) client.foreground()
    }

    override fun describe(): AppInfo {
        val app = runCatching { context.packageManager.getPackageInfo(context.packageName, 0) }.getOrNull()
        @Suppress("DEPRECATION")
        val build = app?.let { if (Build.VERSION.SDK_INT >= 28) it.longVersionCode else it.versionCode.toLong() }
        return AppInfo(
            device = device(),
            os = Build.VERSION.RELEASE.takeWhile { it in '0'..'9' },
            version = app?.versionName,
            build = build?.toString(),
            // The language the app is shown in, without the region.
            lang = locale().toLanguageTag().substringBefore('-'),
        )
    }

    private fun locale() = context.resources.configuration.let {
        @Suppress("DEPRECATION")
        if (Build.VERSION.SDK_INT >= 24) it.locales[0] else it.locale
    }

    private fun device(): String {
        val configuration = context.resources.configuration
        return when (configuration.uiMode and Configuration.UI_MODE_TYPE_MASK) {
            Configuration.UI_MODE_TYPE_TELEVISION -> "tv"
            Configuration.UI_MODE_TYPE_WATCH -> "watch"
            else -> if (configuration.smallestScreenWidthDp >= 600) "tablet" else "phone"
        }
    }
}

/** The app is on screen while one of its activities is started. */
internal class Lifecycle(private val client: Client) : Application.ActivityLifecycleCallbacks {
    private val started = mutableSetOf<Int>()

    override fun onActivityStarted(activity: Activity) {
        started += System.identityHashCode(activity)
        client.foreground()
    }

    override fun onActivityStopped(activity: Activity) {
        started -= System.identityHashCode(activity)
        // A rotation stops the activity and starts it again.
        if (started.isEmpty() && !activity.isChangingConfigurations) client.background()
    }

    override fun onActivityCreated(activity: Activity, state: Bundle?) = Unit
    override fun onActivityResumed(activity: Activity) = Unit
    override fun onActivityPaused(activity: Activity) = Unit
    override fun onActivitySaveInstanceState(activity: Activity, state: Bundle) = Unit
    override fun onActivityDestroyed(activity: Activity) = Unit
}
