package website.monoid

import org.json.JSONArray
import org.json.JSONObject

// What travels to POST /app/v1/batch, version 1. The same JSON is written to disk for `persistQueue`.

/** Coarse on purpose, so that the values together do not single out a device. */
internal class AppInfo(val device: String, os: String?, version: String?, build: String?, lang: String?) {
    // The server leaves out what does not match, so it need not leave the phone.
    val os = os?.takeIf { OS.matches(it) }
    val version = version?.takeIf { VERSION.matches(it) }
    val build = build?.takeIf { BUILD.matches(it) }
    val lang = lang?.lowercase(java.util.Locale.ROOT)?.takeIf { LANG.matches(it) }

    fun toJson(): JSONObject = JSONObject()
        .put("platform", "android").put("device", device)
        .putOpt("os", os).putOpt("version", version).putOpt("build", build).putOpt("lang", lang)
        .put("sdk", "kotlin/$SDK_VERSION")

    private companion object {
        val OS = Regex("[0-9]{1,3}")
        val VERSION = Regex("[0-9]{1,5}(\\.[0-9]{1,5}){0,3}(-[a-z]{1,10}(\\.?[0-9]{1,3})?)?")
        val BUILD = Regex("[0-9]{1,10}(\\.[0-9]{1,5}){0,3}")
        val LANG = Regex("[a-z]{2,3}")
    }
}

internal data class Activity(val day: Boolean, val week: Boolean, val month: Boolean, val cohort: String? = null) {
    fun toJson(): JSONObject = JSONObject().put("day", day).put("week", week).put("month", month).putOpt("cohort", cohort)

    companion object {
        fun from(json: JSONObject) =
            Activity(json.getBoolean("day"), json.getBoolean("week"), json.getBoolean("month"), json.text("cohort"))
    }
}

internal data class Event(
    val type: String,
    val session: String,
    val at: Long,
    val name: String? = null,
    val value: Double? = null,
    val screen: String? = null,
    val durationMs: Long? = null,
    val active: Activity? = null,
) {
    fun toJson(): JSONObject = JSONObject()
        .put("type", type).put("session", session).put("at", at)
        .putOpt("name", name).putOpt("value", value).putOpt("screen", screen)
        .putOpt("duration_ms", durationMs).putOpt("active", active?.toJson())

    companion object {
        fun from(json: JSONObject) = Event(
            json.getString("type"), json.getString("session"), json.getLong("at"), json.text("name"),
            if (json.has("value")) json.getDouble("value") else null, json.text("screen"),
            if (json.has("duration_ms")) json.getLong("duration_ms") else null,
            json.optJSONObject("active")?.let { Activity.from(it) },
        )
    }
}

/** Events sent together. A retry keeps the ID, which is how the server stores a batch only once. */
internal data class Batch(val id: String, val events: List<Event>) {
    fun toJson(): JSONObject = JSONObject().put("id", id).put("events", events.toJson())

    companion object {
        fun from(json: JSONObject) = Batch(json.getString("id"), json.getJSONArray("events").map { Event.from(it) })
    }
}

internal class Payload(val batchId: String, val sentAt: Long, val app: AppInfo, val events: List<Event>) {
    fun toJson(): JSONObject =
        JSONObject().put("batch_id", batchId).put("sent_at", sentAt).put("app", app.toJson()).put("events", events.toJson())
}

/** The server's answer. [status] is null when there was none. */
internal class Answer(val status: Int? = null, val retryAfter: Long? = null, val pause: Long? = null)

internal fun JSONObject.text(name: String): String? = if (has(name)) getString(name) else null
internal fun <T> JSONArray.map(read: (JSONObject) -> T): List<T> = List(length()) { read(getJSONObject(it)) }
private fun List<Event>.toJson() = JSONArray(map { it.toJson() })
