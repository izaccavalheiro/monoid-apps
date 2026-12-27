/// Calendar days in UTC, counted from 1970-01-01.
struct Day: Equatable {
    var number: Int64

    init(number: Int64) { self.number = number }
    init(at time: Int64) { number = Day.floorDiv(time, 86_400_000) }

    /// The Monday of this day's week; 1970-01-01 was a Thursday.
    var monday: Day { Day(number: number - (number + 3 - 7 * Day.floorDiv(number + 3, 7))) }

    /// Year, month and day, after Howard Hinnant's `civil_from_days`.
    var civil: (year: Int64, month: Int64, day: Int64) {
        let shifted = number + 719_468
        let era = Day.floorDiv(shifted, 146_097)
        let ofEra = shifted - era * 146_097
        let yearOfEra = (ofEra - ofEra / 1_460 + ofEra / 36_524 - ofEra / 146_096) / 365
        let ofYear = ofEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
        let march = (5 * ofYear + 2) / 153
        let month = march < 10 ? march + 3 : march - 9
        return (yearOfEra + era * 400 + (month <= 2 ? 1 : 0), month, ofYear - (153 * march + 2) / 5 + 1)
    }

    func isSameMonth(as other: Day) -> Bool { civil.year == other.civil.year && civil.month == other.civil.month }

    var iso: String {
        let (year, month, day) = civil
        return "\(year)-\(month < 10 ? "0" : "")\(month)-\(day < 10 ? "0" : "")\(day)"
    }

    private static func floorDiv(_ value: Int64, _ by: Int64) -> Int64 {
        value >= 0 ? value / by : (value - by + 1) / by
    }
}
