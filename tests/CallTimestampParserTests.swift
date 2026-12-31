import Foundation

@main
struct CallTimestampParserTests {
    static func main() {
        let parser = CallTimestampParser()
        let input = [
            ("31.12.2024", "23:59:59"),
            ("31.01.2025", "23:59:59"),
            ("01.02.2025", "00:00:00"),
            ("01.01.2025", "00:00:00"),
            ("01.02.2025", "12:30:01"),
            ("01.02.2025", "12:30:00"),
            ("29.02.2024", "10:00:00")
        ]
        let actual = input.sorted {
            parser.parse(date: $0.0, time: $0.1)! > parser.parse(date: $1.0, time: $1.1)!
        }.map { $0.0 + " " + $0.1 }
        let expected = [
            "01.02.2025 12:30:01", "01.02.2025 12:30:00", "01.02.2025 00:00:00",
            "31.01.2025 23:59:59", "01.01.2025 00:00:00", "31.12.2024 23:59:59",
            "29.02.2024 10:00:00"
        ]
        precondition(actual == expected, "Calls must sort newest first across months, years and times")
        precondition(parser.parse(date: "31.02.2025", time: "12:00:00") == nil)
        precondition(parser.parse(date: "", time: "") == nil)
        precondition(parser.parse(date: "invalid", time: "12:00:00") == nil)
        print("✓ Call chronology regression checks passed")
    }
}
