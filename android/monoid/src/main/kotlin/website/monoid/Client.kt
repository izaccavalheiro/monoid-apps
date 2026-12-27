package website.monoid

import java.net.URI
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit

/** What the client needs from the system. Tests bring their own. */
internal interface Platform {
    /** Milliseconds that never jump and run on while the phone sleeps. */
    fun uptime(): Long
    fun describe(): AppInfo
    fun storage(): Storage
    fun transport(endpoint: String, key: String): Transport
    fun observe(client: Client)
    fun log(message: String)
}

internal fun interface Transport {
    /** Waits for the answer. */
    fun send(body: String): Answer
}

/** Connects the engine to the system. All state lives on one thread, so no call waits for another. */
internal class Client {
    private val state = Executors.newSingleThreadScheduledExecutor { daemon(it, "monoid") }
    private val network = Executors.newSingleThreadExecutor { daemon(it, "monoid-network") }

    // Set once by `start`, before anything reads the clock on another thread.
    @Volatile private var platform: Platform? = null
    @Volatile private var clockOffset = 0L

    // Only touched on `state`.
    private var engine: Engine? = null
    private var storage: Storage? = null
    private var transport: Transport? = null
    private val beforeStart = mutableListOf<Engine.(Long) -> Unit>()
    private var timer: ScheduledFuture<*>? = null
    private var savedWaiting: Engine.Waiting? = null
    private var savedUsage: Engine.Usage? = null
    private var isDebug = false

    private fun now(): Long = platform?.let { clockOffset + it.uptime() } ?: 0

    fun start(platform: Platform, key: String, options: Monoid.Options) {
        synchronized(this) {
            if (this.platform != null) return
            // The phone's clock is read once, so somebody changing the time does not move events or timers.
            clockOffset = System.currentTimeMillis() - platform.uptime()
            this.platform = platform
        }
        val now = now()
        val settings = Engine.Options(
            consentRequired = options.consent == Monoid.Consent.REQUIRED,
            persistQueue = options.persistQueue,
            activityCounts = options.activityCounts,
            lifecycleEvents = options.lifecycleEvents,
        )
        val endpoint = options.endpoint
        val debug = options.debug
        onState {
            isDebug = debug
            if (!Names.isKey(key)) return@onState explain("Not started: the key must look like mnd_app_…, as shown in the dashboard.")
            if (!isAllowed(endpoint)) return@onState explain("Not started: the endpoint must use https.")

            // What an option no longer keeps is deleted, also when an earlier version of the app kept it.
            val storage = platform.storage().also { storage = it }
            if (settings.persistQueue) savedWaiting = storage.read(Storage.WAITING, { Engine.Waiting.from(it) }) else storage.delete(Storage.WAITING)
            if (settings.activityCounts) savedUsage = storage.read(Storage.USAGE, { Engine.Usage.from(it) }) else storage.delete(Storage.USAGE)

            val engine = Engine(platform.describe(), settings, savedWaiting, savedUsage, now) { randomId() }
            // An opt-out given before `start` holds from the first moment.
            beforeStart.forEach { engine.it(now) }
            beforeStart.clear()
            this.engine = engine
            transport = platform.transport(endpoint, key)
            settle()
        }
        platform.observe(this)
    }

    fun change(change: Engine.(Long) -> Unit): Unit = change(true, change)

    /** Without [keepsUntilStart], a change made before `start` is dropped. */
    private fun change(keepsUntilStart: Boolean, change: Engine.(Long) -> Unit) {
        val now = now()
        onState {
            val engine = engine
            if (engine == null) {
                if (keepsUntilStart) beforeStart += change
            } else {
                engine.change(now)
                settle()
            }
        }
    }

    fun screen(name: String): Unit = change(false) { now ->
        // The name itself stays out of the log: it was refused because it may hold personal data.
        if (!screen(name, now)) explain("A screen name was refused: use letters without accents, digits, spaces and _ . / * -")
    }

    fun event(name: String, value: Double?): Unit = change(false) { now ->
        if (!event(name, value, now)) {
            explain("An event was refused: names take a-z, 0-9, _ and -, without IDs, and values go from 0 to 9,999,999.99.")
        }
    }

    fun foreground(): Unit = change(false) { foreground(it) }
    fun background(): Unit = change(false) { background(it) }

    // On the state thread

    /** Sends what is due, writes what must be kept and sets the next alarm. */
    private fun settle() {
        val engine = engine ?: return
        val now = now()
        engine.poll(now)?.let { send(it) }
        store(engine)
        timer?.cancel(false)
        timer = engine.nextWake(now)?.let { state.schedule(guarded { settle() }, maxOf(0, it - now), TimeUnit.MILLISECONDS) }
    }

    private fun send(payload: Payload) {
        val transport = transport ?: return
        explain("Sending ${payload.events.size} events.")
        network.execute {
            // Whatever goes wrong here counts as no answer; without one, nothing would ever be sent again.
            val answer = runCatching { transport.send(payload.toJson().toString()) }.getOrDefault(Answer())
            val now = now()
            onState {
                explain(answer)
                engine?.finish(payload.batchId, answer, now, Math.random())
                settle()
            }
        }
    }

    private fun store(engine: Engine) {
        val storage = storage ?: return
        if (engine.options.persistQueue && engine.waiting != (savedWaiting ?: Engine.Waiting())) {
            savedWaiting = engine.waiting
            if (engine.waiting.isEmpty) storage.delete(Storage.WAITING) else storage.write(Storage.WAITING, engine.waiting.toJson())
        }
        if (engine.options.activityCounts && engine.usage != savedUsage) {
            val usage = engine.usage.also { savedUsage = it }
            if (usage == null) storage.delete(Storage.USAGE) else storage.write(Storage.USAGE, usage.toJson())
        }
    }

    private fun onState(task: () -> Unit): Unit = state.execute(guarded(task))

    /** Analytics must never be the reason that an app crashes. */
    private fun guarded(task: () -> Unit) = Runnable {
        try {
            task()
        } catch (error: Exception) {
            explain("Something failed inside the SDK: ${error.javaClass.simpleName}")
        }
    }

    private fun explain(answer: Answer): Unit = explain(
        when {
            answer.status == 202 && answer.pause != null -> "Collection is paused for this app. Look at its dashboard for the reason."
            answer.status == 401 -> "Stopped until the next start: the key is unknown or was revoked."
            answer.status == 451 -> "Stopped until the next start: this app or country may not be recorded yet."
            answer.status != null -> "The server answered ${answer.status}."
            else -> "No answer. It will be tried again."
        },
    )

    private fun explain(message: String) {
        if (isDebug) platform?.log(message)
    }

    private companion object {
        fun daemon(task: Runnable, name: String) = Thread(task, name).apply { isDaemon = true }

        fun isAllowed(endpoint: String): Boolean {
            val uri = runCatching { URI(endpoint) }.getOrNull() ?: return false
            return uri.scheme == "https" || (uri.scheme == "http" && uri.host in setOf("localhost", "127.0.0.1", "10.0.2.2"))
        }

        /** 122 random bits as 32 hexadecimal digits, from a secure generator. */
        fun randomId(): String = UUID.randomUUID().toString().replace("-", "")
    }
}
