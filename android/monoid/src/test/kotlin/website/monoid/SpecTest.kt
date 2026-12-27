package website.monoid

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.util.UUID

internal val root = File(System.getProperty("monoid.root")!!)
private fun spec(name: String) = File(root, "spec/$name.json").readText()
private fun app(version: String? = "1.0.0") = AppInfo("phone", "14", version, "1", "en")
private fun makeId() = UUID.randomUUID().toString().replace("-", "")

/** For comparing: 30 and 30.0 are the same number. */
private fun JSONObject.toMap(): Map<String, Any?> = keys().asSequence().associateWith { name ->
    when (val value = get(name)) {
        is JSONObject -> value.toMap()
        is Number -> value.toDouble()
        else -> value
    }
}

/** `spec/README.md` explains the format of these files. */
class SpecTest {
    private val names = JSONObject(spec("names"))
    private fun rows(name: String) = names.getJSONArray(name).map { it }
    private fun JSONObject.orNull(name: String) = if (isNull(name)) null else getString(name)

    @Test fun screens() = rows("screens").forEach { assertEquals(it.getString("name"), it.orNull("sent"), Names.screen(it.getString("name"))) }

    @Test fun events() = rows("events").forEach { assertEquals(it.getString("name"), it.orNull("sent"), Names.event(it.getString("name"))) }

    @Test fun values() = rows("values").forEach {
        val engine = Engine(app(), Engine.Options(), null, null, 0, ::makeId)
        assertEquals("$it", it.getBoolean("sent"), engine.event("total", it.getDouble("value"), 0))
    }

    @Test fun appDetails() = rows("app").forEach { row ->
        fun value(field: String) = row.getString("value").takeIf { row.getString("field") == field }
        val app = AppInfo("phone", value("os"), value("version"), value("build"), value("lang"))
        assertEquals("$row", row.orNull("sent"), app.toJson().text(row.getString("field")))
    }

    @Test fun backoff() = JSONArray(spec("backoff")).map { it }.forEach {
        assertEquals("$it", it.getLong("ms"), Engine.backoff(it.getInt("failures"), it.getDouble("random")))
    }

    @Test fun scenarios() {
        val scenarios = JSONArray(spec("scenarios")).map { it }
        assertTrue(scenarios.size > 30)
        scenarios.forEach { Player(it).play() }
    }
}

/** Plays a scenario against the engine, asking after every step whether something is to be sent. */
private class Player(private val scenario: JSONObject) {
    private var now = 1_797_984_000_000 // Wednesday 2026-12-23, 00:00 UTC
    private var engine = engine("1.0.0", null, null)
    private var sent: Payload? = null
    private var onItsWay: String? = null
    private val sessions = mutableMapOf<String, String>()
    private val batches = mutableMapOf<String, String>()

    private fun engine(version: String, waiting: Engine.Waiting?, usage: Engine.Usage?): Engine {
        val options = scenario.optJSONObject("options") ?: JSONObject()
        val settings = Engine.Options(
            options.optString("consent") == "required", options.optBoolean("persist_queue"),
            options.optBoolean("activity_counts"), options.optBoolean("lifecycle_events"),
        )
        return Engine(app(version), settings, waiting, usage, now, ::makeId)
    }

    fun play() {
        scenario.getJSONArray("steps").map { it }.forEachIndexed { index, step ->
            val place = "${scenario.getString("name")}, step ${index + 1}"
            if (step.has("do")) {
                assertNull("$place: a batch was sent that the scenario does not mention", sent)
                repeat(step.optInt("times", 1)) {
                    perform(step, place)
                    engine.poll(now)?.let {
                        assertNull("$place: two batches at once", sent)
                        sent = it
                        onItsWay = it.batchId
                    }
                }
            } else {
                check(step, place)
            }
        }
        assertNull("${scenario.getString("name")}: a batch was sent after the last step", sent)
    }

    private fun perform(step: JSONObject, place: String) {
        fun long(name: String) = if (step.isNull(name)) null else step.getLong(name)
        when (val action = step.getString("do")) {
            "foreground" -> engine.foreground(now)
            "background" -> engine.background(now)
            "screen" -> engine.screen(step.getString("name"), now)
            "event" -> engine.event(step.getString("name"), if (step.has("value")) step.getDouble("value") else null, now)
            "consent" -> engine.setConsent(step.getBoolean("value"), now)
            "enabled" -> engine.setEnabled(step.getBoolean("value"), now)
            "wait" -> now += step.getLong("s") * 1_000
            "answer" -> {
                val id = onItsWay ?: throw AssertionError("$place: nothing is on its way")
                onItsWay = null
                engine.finish(id, Answer(long("status")?.toInt(), long("retry_after"), long("pause_s")), now, 0.5)
            }
            "restart" -> {
                // Through JSON, as on disk.
                val waiting = Engine.Waiting.from(JSONObject(engine.waiting.toJson().toString()))
                val usage = engine.usage?.let { Engine.Usage.from(JSONObject(it.toJson().toString())) }
                engine = engine(step.optString("version", "1.0.0"), waiting, usage)
            }
            else -> throw AssertionError("$place: unknown step $action")
        }
    }

    private fun check(step: JSONObject, place: String) {
        when (val kind = step.getString("expect")) {
            "nothing" -> assertNull(place, sent)
            "wake" -> assertEquals(place, if (step.isNull("in_s")) null else step.getLong("in_s") * 1_000, engine.nextWake(now)?.let { it - now })
            "send" -> {
                assertNotNull("$place: nothing was sent", sent)
                val payload = sent!!
                sent = null
                assertEquals(place, now, payload.sentAt)
                if (step.has("count")) assertEquals(place, step.getInt("count"), payload.events.size)
                if (step.has("batch")) same(batches, step.getString("batch"), payload.batchId, place)
                if (step.has("all_named")) assertTrue(place, payload.events.all { it.name == step.getString("all_named") })
                val expected = step.optJSONArray("events")?.map { it } ?: return
                assertEquals(place, expected.map { it.getString("type") }, payload.events.map { it.type })
                payload.events.zip(expected).forEach { (event, wanted) ->
                    same(sessions, wanted.getString("session"), event.session, place)
                    val at = now - wanted.getLong("ago_s") * 1_000
                    val same = JSONObject(wanted.toString()).put("session", event.session).put("at", at).apply { remove("ago_s") }
                    assertEquals(place, same.toMap(), event.toJson().toMap())
                }
            }
            else -> throw AssertionError("$place: unknown expectation $kind")
        }
    }

    /** The same label must always mean the same ID, and another label another one. */
    private fun same(known: MutableMap<String, String>, label: String, id: String, place: String) {
        val before = known[label]
        if (before == null) {
            assertTrue("$place: $label should be new", id !in known.values)
            known[label] = id
        } else {
            assertEquals("$place: $label changed", before, id)
        }
    }
}
