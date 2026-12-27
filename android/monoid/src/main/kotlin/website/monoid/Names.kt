package website.monoid

import java.util.Locale

/** The rules for names, the same as the server's. `spec/names.json` holds the cases both must pass. */
internal object Names {
    // Matches count as somebody's ID and become "*". The order matters: a UUID is also a long token.
    private val ids = listOf(
        Regex("(?i)[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}"),
        Regex("(?=[A-Za-z0-9_-]*[0-9])[A-Za-z0-9_-]{20,}"),
        Regex("(?i)(?=[a-f]*[0-9])[0-9a-f]{8,}"),
        Regex("[0-9](?:[ ._/-]*[0-9]){4,}"),
    )
    private val screen = Regex("(?=[ _.-]*[A-Za-z0-9/*])[A-Za-z0-9 _./*-]{1,128}")
    private val event = Regex("[a-z0-9_][a-z0-9_-]{0,63}")
    private val refusedInEvent =
        Regex("^js_(error|rejection|warning)_|[0-9]{5}|(?=[a-f]*[0-9])[0-9a-f]{8}|(?=[a-z]*[0-9])[a-z0-9]{20}")
    private val key = Regex("mnd_app_[A-Za-z0-9_-]{32}")

    /** The screen name to send, or null when the server would refuse it. */
    fun screen(name: String): String? {
        val trimmed = name.trim()
        // Checked first, so that no pattern below runs on a text of unlimited length.
        if (!screen.matches(trimmed)) return null
        return ids.fold(trimmed) { text, id -> id.replace(text, "*") }
    }

    /** The event name to send, or null when the server would refuse it. */
    fun event(name: String): String? =
        name.lowercase(Locale.ROOT).takeIf { event.matches(it) && !refusedInEvent.containsMatchIn(it) }

    fun isKey(text: String): Boolean = key.matches(text)
}
