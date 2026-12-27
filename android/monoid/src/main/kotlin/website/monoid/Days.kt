package website.monoid

/** A calendar day in UTC, counted from 1970-01-01. `java.time` needs Android 8. */
@JvmInline
internal value class Day(val number: Long) {
    /** The Monday of this day's week; 1970-01-01 was a Thursday. */
    val monday: Day get() = Day(number - floorMod(number + 3, 7L))

    /** Year, month and day, after Howard Hinnant's `civil_from_days`. */
    private val civil: Triple<Long, Long, Long>
        get() {
            val shifted = number + 719_468
            val era = floorDiv(shifted, 146_097L)
            val ofEra = shifted - era * 146_097
            val yearOfEra = (ofEra - ofEra / 1_460 + ofEra / 36_524 - ofEra / 146_096) / 365
            val ofYear = ofEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
            val march = (5 * ofYear + 2) / 153
            val month = if (march < 10) march + 3 else march - 9
            return Triple(yearOfEra + era * 400 + (if (month <= 2) 1 else 0), month, ofYear - (153 * march + 2) / 5 + 1)
        }

    fun isSameMonth(other: Day): Boolean = civil.first == other.civil.first && civil.second == other.civil.second

    val iso: String
        get() = civil.let { (year, month, day) -> "$year-${if (month < 10) "0" else ""}$month-${if (day < 10) "0" else ""}$day" }

    companion object {
        fun at(time: Long): Day = Day(floorDiv(time, 86_400_000L))
    }
}

// `Math.floorDiv` needs Android 7.
private fun floorDiv(value: Long, by: Long): Long = if (value >= 0) value / by else (value - by + 1) / by
private fun floorMod(value: Long, by: Long): Long = value - by * floorDiv(value, by)
