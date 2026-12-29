package website.monoid

import org.json.JSONArray
import org.json.JSONObject

/**
 * Decides what is recorded, when it is sent and what happens to each answer. It has no clock, network, files or
 * threads: [Client] gives it the time and does what it says. That is what lets every SDK pass the same scenarios
 * (`spec/scenarios.json`).
 *
 * Times are milliseconds since 1970 from a clock that never jumps (see [Clock]).
 */
internal class Engine(
    private val app: AppInfo,
    val options: Options,
    waiting: Waiting?,
    usage: Usage?,
    now: Long,
    private val makeId: () -> String,
) {
    data class Options(
        val consentRequired: Boolean = false,
        val persistQueue: Boolean = false,
        val activityCounts: Boolean = false,
        val lifecycleEvents: Boolean = false,
    )

    /** What `persistQueue` keeps on disk. */
    data class Waiting(val batches: List<Batch> = emptyList(), val events: List<Event> = emptyList()) {
        val isEmpty: Boolean get() = batches.isEmpty() && events.isEmpty()

        fun toJson(): JSONObject = JSONObject()
            .put("batches", JSONArray(batches.map { it.toJson() }))
            .put("events", JSONArray(events.map { it.toJson() }))

        companion object {
            fun from(json: JSONObject) =
                Waiting(json.getJSONArray("batches").map { Batch.from(it) }, json.getJSONArray("events").map { Event.from(it) })
        }
    }

    /** What `activityCounts` keeps on disk: two dates, and the version, to notice an update. */
    data class Usage(val lastDay: Long, val firstWeek: Long, val version: String?) {
        fun toJson(): JSONObject = JSONObject().put("lastDay", lastDay).put("firstWeek", firstWeek).putOpt("version", version)

        companion object {
            fun from(json: JSONObject) = Usage(json.getLong("lastDay"), json.getLong("firstWeek"), json.text("version"))
        }
    }

    var waiting: Waiting = Waiting()
        private set
    var usage: Usage? = null
        private set

    private var enabled = true
    private var consent: Boolean? = null
    private var isOver = false // refused until the next app start (401, 451)
    private var pausedUntil = Long.MIN_VALUE

    private var session: String? = null
    private var sessionReported = false
    /** The screen that is open. Kept while nothing may be recorded, but only this one name and never on disk. */
    private var screenName: String? = null
    private var foregroundSince: Long? = null
    private var backgroundSince: Long? = null

    private var isSending = false
    private var flush = false
    private var waitingSince = now
    private var failures = 0
    private var retryAt = Long.MIN_VALUE

    init {
        if (options.persistQueue && waiting != null) this.waiting = waiting
        if (options.activityCounts) this.usage = usage
    }

    // What the app does

    /** Whether the person or the app has said no. Nothing recorded may then stay in memory or on disk. */
    private val isRefused: Boolean get() = !enabled || consent == false
    private val isAllowed: Boolean get() = !isRefused && !(options.consentRequired && consent == null)
    private fun isRecording(now: Long) = isAllowed && !isOver && now >= pausedUntil

    fun setEnabled(value: Boolean, now: Long): Unit = changePermission(now) { enabled = value }
    fun setConsent(value: Boolean, now: Long): Unit = changePermission(now) { consent = value }

    private fun changePermission(now: Long, change: () -> Unit) {
        val before = isAllowed
        change()
        if (isRefused) {
            forgetEverything()
            usage = null
        } else if (isAllowed && !before && foregroundSince != null) {
            // The time before the permission is nobody's business. A yes counts from now on, for the screen that is open too.
            foregroundSince = null
            foreground(now)
            val open = screenName
            if (open != null && isRecording(now)) add(now) { Event("screen", it, now, name = open) }
        }
    }

    fun foreground(now: Long) {
        if (foregroundSince != null) return
        backgroundSince?.let {
            if (now - it >= NEW_SESSION_AFTER) {
                endSession()
                screenName = null
            }
        }
        foregroundSince = now
        backgroundSince = null
        if (!isRecording(now)) return
        openSession(now)
        if (options.lifecycleEvents) add(now) { Event("event", it, now, name = "app_open") }
    }

    fun background(now: Long) {
        val since = foregroundSince ?: return
        foregroundSince = null
        backgroundSince = now
        if (!isRecording(now)) return
        if (options.lifecycleEvents) add(now) { Event("event", it, now, name = "app_background") }
        // A session nobody was told about has no time either.
        if (sessionReported && now > since) {
            add(now) { Event("session_time", it, now, durationMs = minOf(now - since, LONGEST_STRETCH)) }
        }
        flush = true
    }

    /** False when the name is refused. */
    fun screen(name: String, now: Long): Boolean {
        val sent = Names.screen(name) ?: return false
        screenName = sent
        if (!isRecording(now)) return true
        add(now) { Event("screen", it, now, name = sent) }
        return true
    }

    /** False when the name or the value is refused. */
    fun event(name: String, value: Double?, now: Long): Boolean {
        val sent = Names.event(name)
        if (sent == null || (value != null && value !in 0.0..LARGEST_VALUE)) return false
        if (isRecording(now)) add(now) { Event("event", it, now, name = sent, value = value, screen = screenName) }
        return true
    }

    // Sessions

    /**
     * Reports the session once the app is on screen. What a push or a background task records before that carries the
     * session's ID, but does not count as somebody opening the app.
     */
    private fun openSession(now: Long) {
        if (foregroundSince == null || sessionReported) return
        sessionReported = true
        val before = usage
        val active = if (options.activityCounts) countActivity(now) else null
        append(Event("session_start", sessionId(), now, active = active), now)
        if (!options.activityCounts) return
        if (before == null) append(Event("event", sessionId(), now, name = "app_install"), now)
        if (before?.version != null && app.version != null && before.version != app.version) {
            append(Event("event", sessionId(), now, name = "app_update"), now)
        }
    }

    /**
     * The phone works out whether this is its first session of the day, week and month, so the server never has to
     * recognise it.
     */
    private fun countActivity(now: Long): Activity {
        val today = Day.at(now)
        val last = usage?.let { Day(it.lastDay) }
        val firstWeek = usage?.firstWeek ?: today.monday.number
        usage = Usage(today.number, firstWeek, app.version ?: usage?.version)
        val isNewWeek = last?.monday != today.monday
        val age = (today.monday.number - firstWeek) / 7
        return Activity(
            day = last != today,
            week = isNewWeek,
            month = last == null || !last.isSameMonth(today),
            cohort = if (isNewWeek && age in 0..COHORT_WEEKS) Day(firstWeek).iso else null,
        )
    }

    private fun sessionId(): String = session ?: makeId().also { session = it }

    private fun endSession() {
        session = null
        sessionReported = false
    }

    // The queue

    private fun add(now: Long, make: (session: String) -> Event) {
        openSession(now)
        append(make(sessionId()), now)
    }

    private fun append(event: Event, now: Long) {
        if (waiting.events.isEmpty()) waitingSince = now
        waiting = waiting.copy(events = waiting.events + event)
        // The oldest go first, but never out of a batch that is on its way.
        val held = if (isSending) 1 else 0
        while (waiting.events.size + waiting.batches.sumOf { it.events.size } > LONGEST_QUEUE) {
            val oldest = waiting.batches.getOrNull(held)
            waiting = if (oldest == null) {
                waiting.copy(events = waiting.events.drop(1))
            } else {
                val rest = listOf(oldest.copy(events = oldest.events.drop(1))).filter { it.events.isNotEmpty() }
                waiting.copy(batches = waiting.batches.take(held) + rest + waiting.batches.drop(held + 1))
            }
        }
    }

    private fun forgetEverything() {
        endSession()
        waiting = Waiting()
        isSending = false
        flush = false
        failures = 0
        retryAt = Long.MIN_VALUE
    }

    private fun dropExpired(now: Long) {
        val isFresh = { event: Event -> event.at >= now - EVENT_LIFE }
        waiting = Waiting(
            waiting.batches.map { it.copy(events = it.events.filter(isFresh)) }.filter { it.events.isNotEmpty() },
            waiting.events.filter(isFresh),
        )
    }

    // Sending

    /** The batch to send now, if any. Call it after every change and at [nextWake]. */
    fun poll(now: Long): Payload? {
        if (!isRecording(now) || isSending) return null
        dropExpired(now)
        if (now < retryAt) return null
        if (waiting.batches.isEmpty()) {
            if (waiting.events.isEmpty()) {
                flush = false
                return null
            }
            if (!flush && waiting.events.size < SEND_AT && now < waitingSince + SEND_AFTER) return null
            waiting = Waiting(listOf(Batch(makeId(), waiting.events.take(LARGEST_BATCH))), waiting.events.drop(LARGEST_BATCH))
            waitingSince = now
        }
        isSending = true
        val batch = waiting.batches[0]
        return Payload(batch.id, now, app, batch.events)
    }

    /** When [poll] should be called again if nothing else happens. */
    fun nextWake(now: Long): Long? {
        if (!isRecording(now) || isSending || waiting.isEmpty) return null
        val due = if (waiting.batches.isEmpty() && !flush) waitingSince + SEND_AFTER else now
        return maxOf(retryAt, due)
    }

    /** [random] is between 0 and 1. It spreads the retries of many phones. */
    fun finish(id: String, answer: Answer, now: Long, random: Double) {
        val batch = waiting.batches.firstOrNull()
        // An answer to a batch that was forgotten in the meantime says nothing about the present.
        if (!isSending || batch?.id != id) return
        isSending = false
        val status = answer.status
        when {
            status == 401 || status == 451 -> {
                forgetEverything()
                isOver = true
            }
            status == 413 && batch.events.size > 1 -> {
                val halves = batch.events.chunked((batch.events.size + 1) / 2).map { Batch(makeId(), it) }
                waiting = waiting.copy(batches = halves + waiting.batches.drop(1))
            }
            status == null || status == 408 || status == 429 || status >= 500 -> {
                failures += 1
                retryAt = now + (answer.retryAfter?.let { maxOf(FIRST_RETRY, minOf(it, 86_400) * 1_000) } ?: backoff(failures, random))
            }
            else -> {
                waiting = waiting.copy(batches = waiting.batches.drop(1))
                failures = 0
                retryAt = Long.MIN_VALUE
                if (answer.pause != null && answer.pause > 0) {
                    forgetEverything()
                    pausedUntil = now + minOf(answer.pause, 86_400) * 1_000
                }
            }
        }
    }

    companion object {
        // At most 450 bytes each, so the queue stays under 256 KB and a batch far under the server's 64 KB.
        private const val LONGEST_QUEUE = 500
        private const val LARGEST_BATCH = 50
        private const val SEND_AT = 20
        private const val SEND_AFTER = 30_000L
        private const val EVENT_LIFE = 24 * 60 * 60_000L
        private const val NEW_SESSION_AFTER = 30 * 60_000L
        private const val LONGEST_STRETCH = 30 * 60_000L
        private const val FIRST_RETRY = 5_000L
        private const val LAST_RETRY = 15 * 60_000L
        private const val COHORT_WEEKS = 12L
        private const val LARGEST_VALUE = 9_999_999.99

        /** 5 seconds, doubling to 15 minutes, spread by a fifth either way. */
        fun backoff(failures: Int, random: Double): Long {
            val base = minOf(FIRST_RETRY shl minOf(failures - 1, 10), LAST_RETRY)
            return (base * (0.8 + 0.4 * random)).toLong()
        }
    }
}
