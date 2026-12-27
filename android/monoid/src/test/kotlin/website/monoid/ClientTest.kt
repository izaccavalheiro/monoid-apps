package website.monoid

import com.sun.net.httpserver.HttpServer
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.net.InetSocketAddress
import java.time.DayOfWeek
import java.time.LocalDate
import java.time.temporal.TemporalAdjusters
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit

private val key = "mnd_app_" + "a".repeat(32)

class ClientTest {
    @get:Rule val folder = TemporaryFolder()

    private val bodies = LinkedBlockingQueue<JSONObject>()
    @Volatile private var answer: () -> Answer = { Answer(202) }
    private val logs = LinkedBlockingQueue<String>()
    private val files get() = File(folder.root, "monoid").list().orEmpty().sorted()

    private inner class FakePlatform : Platform {
        override fun uptime() = System.nanoTime() / 1_000_000
        override fun describe() = AppInfo("phone", "14", "1.0.0", "1", "en")
        override fun storage() = Storage(File(folder.root, "monoid"))
        override fun observe(client: Client) = Unit
        override fun log(message: String) { logs += message }
        override fun transport(endpoint: String, key: String) = Transport {
            bodies += JSONObject(it)
            answer()
        }
    }

    private fun client(key: String = website.monoid.key, options: Monoid.Options = Monoid.Options(), before: Client.() -> Unit = {}) =
        Client().apply(before).apply { start(FakePlatform(), key, options) }

    private fun next(seconds: Long = 5) = bodies.poll(seconds, TimeUnit.SECONDS)
    private fun JSONObject.types() = getJSONArray("events").map { it.getString("type") }
    private fun eventually(what: String, isTrue: () -> Boolean) {
        val end = System.nanoTime() + 5_000_000_000
        while (!isTrue()) {
            assertTrue(what, System.nanoTime() < end)
            Thread.sleep(10)
        }
    }

    @Test fun sendsOnTheWayToTheBackgroundAndWritesNothing() {
        client().apply {
            foreground()
            screen("Pricing")
            event("purchase", 9.9)
            background()
        }
        assertEquals(listOf("session_start", "screen", "event"), next()!!.types().take(3))
        assertEquals(emptyList<String>(), files)
    }

    @Test fun doesNothingWithoutAStartOrWithAWrongKeyOrEndpoint() {
        val clients = listOf(
            Client(), client(key = "mnd_live_x"), client(options = Monoid.Options().apply { endpoint = "http://example.com" }),
            client(options = Monoid.Options().apply { endpoint = "not a url" }),
        )
        clients.forEach {
            it.foreground()
            it.screen("Pricing")
            it.background()
        }
        assertNull(next(1))
    }

    @Test fun anOptOutBeforeStartHoldsAndDeletesTheFiles() {
        val options = Monoid.Options().apply {
            persistQueue = true
            activityCounts = true
        }
        answer = { Answer() }
        client(options = options).apply {
            foreground()
            background()
        }
        next()
        eventually("both files") { files == listOf("queue.json", "usage.json") }

        client(options = options) { change { setEnabled(false, it) } }.apply {
            foreground()
            background()
        }
        eventually("no files") { files.isEmpty() }
        assertNull(next(1))
    }

    @Test fun anOptionSwitchedOffDeletesItsFile() {
        client(options = Monoid.Options().apply { activityCounts = true }).foreground()
        eventually("the dates") { files == listOf("usage.json") }
        client()
        eventually("no files") { files.isEmpty() }
    }

    @Test fun aKeptQueueIsSentAfterARestart() {
        val options = Monoid.Options().apply { persistQueue = true }
        answer = { Answer() }
        client(options = options).apply {
            foreground()
            background()
        }
        val first = next()!!
        eventually("the queue") { files == listOf("queue.json") }
        answer = { Answer(202) }
        client(options = options)
        assertEquals(first.getString("batch_id"), next()!!.getString("batch_id"))
        eventually("no files") { files.isEmpty() }
    }

    @Test fun retriesByItselfAlsoWhenTheTransportThrows() {
        answer = { throw IllegalStateException() }
        client().apply {
            foreground()
            background()
        }
        assertEquals(next()!!.getString("batch_id"), next(10)!!.getString("batch_id"))
    }

    @Test fun manyThreadsAtOnce() {
        val client = client().apply { foreground() }
        (1..8).map { thread -> Thread { repeat(50) { client.event("tap_${thread}_$it", null) } }.apply { start() } }.forEach(Thread::join)
        client.background()
        var events = 0
        while (events < 400) events += next()!!.types().count { it == "event" }
        assertEquals(400, events)
    }

    @Test fun explainsARefusedNameWithoutRepeatingIt() {
        client(options = Monoid.Options().apply { debug = true }).screen("ana@example.com")
        assertFalse(logs.poll(5, TimeUnit.SECONDS)!!.contains("ana"))
    }
}

class HttpTransportTest {
    private val server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0).apply { start() }
    private val requests = LinkedBlockingQueue<Pair<String, Map<String, List<String>>>>()

    @After fun stop() = server.stop(0)

    private fun send(status: Int, headers: Map<String, String> = emptyMap(), body: String = "{}"): Answer {
        runCatching { server.removeContext("/") }
        server.createContext("/") { exchange ->
            requests += "${exchange.requestMethod} ${exchange.requestURI} ${exchange.requestBody.readBytes().decodeToString()}" to exchange.requestHeaders.toMap()
            headers.forEach(exchange.responseHeaders::add)
            exchange.sendResponseHeaders(status, body.length.toLong())
            exchange.responseBody.use { it.write(body.toByteArray()) }
        }
        return HttpTransport("http://127.0.0.1:${server.address.port}", key).send("""{"a":1}""")
    }

    @Test fun readsTheAnswer() {
        assertEquals(listOf<Any?>(202, null, 21_600L), send(202, body = """{"accepted":0,"pause_s":21600}""").run { listOf(status, retryAfter, pause) })
        assertEquals(listOf<Any?>(429, 60L, null), send(429, mapOf("Retry-After" to "60")).run { listOf(status, retryAfter, pause) })
        assertEquals(listOf<Any?>(401, null, null), send(401).run { listOf(status, retryAfter, pause) })
        assertEquals(listOf<Any?>(502, null, null), send(502, mapOf("Retry-After" to "Wed, 21 Oct 2026 07:28:00 GMT"), "<html>").run { listOf(status, retryAfter, pause) })
        server.stop(0)
        assertNull(HttpTransport("http://127.0.0.1:${server.address.port}", key).send("{}").status)
    }

    @Test fun saysNothingAboutThePhone() {
        send(202)
        val (line, headers) = requests.single()
        assertEquals("""POST /app/v1/batch {"a":1}""", line)
        assertEquals(listOf("Bearer $key"), headers["Authorization"])
        assertEquals(listOf("monoid-kotlin/$SDK_VERSION"), headers["User-agent"])
        assertNull(headers["Accept-language"])
        assertNull(headers["Cookie"])
    }

    @Test fun doesNotFollowARedirect() {
        assertEquals(302, send(302, mapOf("Location" to "/elsewhere")).status)
        assertEquals(1, requests.size)
    }
}

class CoreTest {
    @Test fun daysAgreeWithTheCalendar() {
        for (number in -36_500L..36_500 step 13) {
            val date = LocalDate.ofEpochDay(number)
            val day = Day.at(number * 86_400_000 + 1)
            assertEquals(number, day.number)
            assertEquals(date.toString(), day.iso)
            assertEquals(date.with(TemporalAdjusters.previousOrSame(DayOfWeek.MONDAY)).toEpochDay(), day.monday.number)
        }
    }

    @Test fun anEventStaysUnder450Bytes() {
        val name = "a".repeat(128)
        val event = Event("event", "0".repeat(32), Long.MAX_VALUE, name.take(64), 9_999_999.99, name)
        assertTrue(event.toJson().toString().length < 450)
    }

    /** The SDK must not even mention an API that identifies a device. */
    @Test fun noForbiddenApi() {
        val forbidden = listOf(
            "ANDROID_ID", "AdvertisingId", "play-services", "Settings.Secure", "TelephonyManager", "Build.MODEL", "Build.SERIAL",
            "Build.FINGERPRINT", "Build.DEVICE", "MediaDrm", "AccountManager", "LocationManager", "displayMetrics", "TimeZone",
            "SharedPreferences", "InstallReferrer", "WifiManager", "getInstalledPackages",
        )
        val sources = File(root, "android/monoid/src/main").walk().filter(File::isFile).toList() + File(root, "android/monoid/build.gradle.kts")
        assertTrue(sources.size > 8)
        for (file in sources) for (word in forbidden) assertFalse("${file.name} mentions $word", file.readText().contains(word))
    }

    @Test fun theOnlyPermissionIsInternet() {
        val manifest = File(root, "android/monoid/src/main/AndroidManifest.xml").readText()
        assertEquals(listOf("android.permission.INTERNET"), Regex("uses-permission[^>]*name=\"([^\"]+)\"").findAll(manifest).map { it.groupValues[1] }.toList())
    }
}
