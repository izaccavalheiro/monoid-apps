package website.monoid

import org.json.JSONObject
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL

internal class HttpTransport(endpoint: String, private val key: String) : Transport {
    private val url = URL(endpoint.trimEnd('/') + "/app/v1/batch")

    override fun send(body: String): Answer {
        val connection = url.openConnection() as HttpURLConnection
        return try {
            val bytes = body.toByteArray()
            connection.requestMethod = "POST"
            connection.connectTimeout = 15_000
            connection.readTimeout = 15_000
            connection.useCaches = false
            // The key must not follow a redirect to another host.
            connection.instanceFollowRedirects = false
            connection.doOutput = true
            connection.setFixedLengthStreamingMode(bytes.size)
            connection.setRequestProperty("Authorization", "Bearer $key")
            connection.setRequestProperty("Content-Type", "application/json")
            // The system would send the phone's model and the exact Android version.
            connection.setRequestProperty("User-Agent", "monoid-kotlin/$SDK_VERSION")
            connection.outputStream.use { it.write(bytes) }

            val status = connection.responseCode
            val content = (if (status < 400) connection.inputStream else connection.errorStream)
                ?.use { it.readBytes().decodeToString() }.orEmpty()
            val pause = runCatching { JSONObject(content).getLong("pause_s") }.getOrNull()
            Answer(status, connection.getHeaderField("Retry-After")?.toLongOrNull(), pause)
        } catch (_: IOException) {
            Answer()
        } finally {
            connection.disconnect()
        }
    }
}
