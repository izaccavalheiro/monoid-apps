package website.monoid

import org.json.JSONObject
import java.io.File

/**
 * The two files of the opt-ins, in a folder that Android leaves out of backups, so that a restored phone does not count
 * as the old one. Every failure is ignored: the app must never notice this.
 */
internal class Storage(private val folder: File) {
    fun <T> read(name: String, from: (JSONObject) -> T): T? =
        runCatching { from(JSONObject(File(folder, name).readText())) }.getOrNull()

    fun write(name: String, value: JSONObject) {
        runCatching {
            folder.mkdirs()
            // Written beside the old one and swapped, so that a crash leaves one whole file.
            val next = File(folder, "$name.new")
            next.writeText(value.toString())
            next.renameTo(File(folder, name))
        }
    }

    fun delete(name: String) {
        runCatching {
            File(folder, name).delete()
            File(folder, "$name.new").delete()
            // Works only when the folder is empty.
            folder.delete()
        }
    }

    companion object {
        const val WAITING = "queue.json"
        const val USAGE = "usage.json"
    }
}
