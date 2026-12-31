import Foundation

// CSV dates are German calendar dates, not lexicographically sortable strings.
// Use a fixed calendar and zone to order the displayed local date/time regardless
// of the Mac's region settings. Invalid values sort after all valid calls.
struct CallTimestampParser {
    private let formatter: DateFormatter

    init() {
        formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "dd.MM.yyyy HH:mm:ss"
        formatter.isLenient = false
    }

    func parse(date: String, time: String) -> Date? {
        formatter.date(from: date + " " + time)
    }
}
