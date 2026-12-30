//
//  CalendarDateTests.swift
//  FocusBoardKitTests
//
//  A task due Jan 8 appears on Jan 8, not Jan 7, in every time zone.
//

import XCTest
@testable import FocusBoardKit

final class CalendarDateTests: XCTestCase {

    // MARK: - The bug this type exists to prevent

    /// Google Tasks hands back a date-only due value as UTC midnight. Read as an
    /// instant and converted to America/Los_Angeles it becomes 16:00 the day
    /// before. The parser must never do that.
    func testRFC3339UTCMidnightKeepsItsDay() {
        let raw = "2027-01-08T00:00:00.000Z"
        XCTAssertEqual(CalendarDate(iso: raw), CalendarDate(year: 2027, month: 1, day: 8))

        // What the wrong implementation would have produced, for contrast.
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let instant = formatter.date(from: raw)!
        var pacific = Calendar(identifier: .gregorian)
        pacific.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        XCTAssertEqual(pacific.component(.day, from: instant), 7,
                       "precondition: the naive conversion really does land on the 7th")

        // And what this type produces instead.
        XCTAssertEqual(CalendarDate(iso: raw)?.day, 8)
    }

    /// Across every time zone someone might plausibly be in, plus the
    /// extremes on either side of the date line.
    func testDueDateIsStableAcrossTimeZones() {
        let zones = [
            "America/Los_Angeles", "America/New_York", "UTC", "Europe/London",
            "Europe/Berlin", "Asia/Kolkata", "Asia/Tokyo",
            "Pacific/Kiritimati",   // UTC+14, the furthest ahead
            "Pacific/Midway",       // UTC-11, the furthest behind
        ]
        let expected = CalendarDate(year: 2027, month: 1, day: 8)

        for id in zones {
            guard let tz = TimeZone(identifier: id) else {
                XCTFail("unknown zone \(id)")
                continue
            }
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = tz
            calendar.firstWeekday = 2

            for raw in ["2027-01-08", "2027-01-08T00:00:00Z", "2027-01-08T00:00:00.000Z"] {
                XCTAssertEqual(CalendarDate(iso: raw), expected, "\(raw) in \(id)")
            }

            // And it still lands on the Jan 8 cell of the grid.
            let p = FocusPresentation(board: Board(), today: CalendarDate(year: 2027, month: 1, day: 5),
                                      clock: ClockTime(hour: 9), calendar: calendar)
            XCTAssertEqual(p.cells.filter { $0.date == expected }.count, 1, id)

            // Round-tripping through `Date` must not move it either.
            let roundTripped = CalendarDate(date: expected.date(in: calendar), calendar: calendar)
            XCTAssertEqual(roundTripped, expected, "Date round trip in \(id)")
        }
    }

    /// The noon anchor exists so a spring-forward midnight cannot roll the day.
    func testNoonAnchorSurvivesDSTTransitions() {
        var calendar = Calendar(identifier: .gregorian)
        // Lord Howe and Santiago both have transitions at or near midnight.
        for id in ["America/Santiago", "Australia/Lord_Howe", "America/Los_Angeles", "Europe/London"] {
            calendar.timeZone = TimeZone(identifier: id)!
            // Walk a whole year of days through Date and back.
            var date = CalendarDate(year: 2026, month: 1, day: 1)
            let end = CalendarDate(year: 2026, month: 12, day: 31)
            while date <= end {
                let back = CalendarDate(date: date.date(in: calendar), calendar: calendar)
                XCTAssertEqual(back, date, "\(date) in \(id)")
                date = date.adding(days: 1)
            }
        }
    }

    // MARK: - Parsing

    func testParsingRejectsNonsense() {
        XCTAssertNil(CalendarDate(iso: ""))
        XCTAssertNil(CalendarDate(iso: "2027-1-8"))        // not zero padded
        XCTAssertNil(CalendarDate(iso: "not-a-date"))
        XCTAssertNil(CalendarDate(iso: "2027-13-01"))      // month 13
        XCTAssertNil(CalendarDate(iso: "2027-02-30"))      // no such day
        XCTAssertNil(CalendarDate(iso: "2026-02-29"))      // 2026 is not a leap year
        XCTAssertEqual(CalendarDate(iso: "2028-02-29"),    // 2028 is
                       CalendarDate(year: 2028, month: 2, day: 29))
    }

    func testParsingIgnoresEverythingAfterTheDate() {
        let variants = [
            "2026-12-31",
            "2026-12-31T00:00:00Z",
            "2026-12-31T23:59:59.999-08:00",
            "2026-12-31T08:00:00+05:30",
        ]
        for raw in variants {
            XCTAssertEqual(CalendarDate(iso: raw), CalendarDate(year: 2026, month: 12, day: 31), raw)
        }
    }

    func testISORoundTrip() {
        let date = CalendarDate(year: 2027, month: 1, day: 8)
        XCTAssertEqual(date.iso, "2027-01-08")
        XCTAssertEqual(CalendarDate(iso: date.iso), date)
    }

    func testCodable() throws {
        struct Wrapper: Codable, Equatable { let due: CalendarDate? }
        let json = #"{"due":"2026-12-28"}"#.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(Wrapper.self, from: json)
        XCTAssertEqual(decoded.due, CalendarDate(year: 2026, month: 12, day: 28))
        let encoded = try JSONEncoder().encode(decoded)
        XCTAssertEqual(String(data: encoded, encoding: .utf8), #"{"due":"2026-12-28"}"#)
    }

    // MARK: - Arithmetic

    func testDayNumberRoundTripsOverCenturies() {
        for year in [1899, 1900, 1970, 1999, 2000, 2026, 2027, 2100, 2400] {
            for month in 1...12 {
                let days = CalendarDate.daysInMonth(month: month, year: year)
                for day in [1, 15, days] {
                    let date = CalendarDate(year: year, month: month, day: day)
                    XCTAssertEqual(CalendarDate(dayNumber: date.dayNumber), date, "\(date)")
                }
            }
        }
    }

    func testDayNumberMatchesTheGregorianCalendar() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        XCTAssertEqual(CalendarDate(year: 1970, month: 1, day: 1).dayNumber, 0)
        XCTAssertEqual(CalendarDate(year: 1969, month: 12, day: 31).dayNumber, -1)
        XCTAssertEqual(CalendarDate(year: 2026, month: 12, day: 28)
            .days(to: CalendarDate(year: 2027, month: 1, day: 14)), 17)
    }

    func testAddingDaysCrossesMonthAndYearBoundaries() {
        XCTAssertEqual(CalendarDate(year: 2026, month: 12, day: 31).adding(days: 1),
                       CalendarDate(year: 2027, month: 1, day: 1))
        XCTAssertEqual(CalendarDate(year: 2027, month: 1, day: 1).adding(days: -1),
                       CalendarDate(year: 2026, month: 12, day: 31))
        XCTAssertEqual(CalendarDate(year: 2028, month: 3, day: 1).adding(days: -1),
                       CalendarDate(year: 2028, month: 2, day: 29))
    }

    func testWeekdayMatchesFoundation() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        var date = CalendarDate(year: 2026, month: 11, day: 1)
        let end = CalendarDate(year: 2027, month: 3, day: 1)
        while date <= end {
            var components = DateComponents()
            components.year = date.year
            components.month = date.month
            components.day = date.day
            components.hour = 12
            let foundation = calendar.component(.weekday, from: calendar.date(from: components)!)
            XCTAssertEqual(date.weekday, foundation, "\(date)")
            date = date.adding(days: 1)
        }
    }

    func testThroughIsInclusiveAndOrdered() {
        let start = CalendarDate(year: 2026, month: 12, day: 28)
        let end = CalendarDate(year: 2027, month: 1, day: 2)
        let days = start.through(end)
        XCTAssertEqual(days.count, 6)
        XCTAssertEqual(days.first, start)
        XCTAssertEqual(days.last, end)
        XCTAssertEqual(end.through(start), [], "inverted ranges are empty, not crashes")
    }

    func testComparableOrdersByCalendarNotByString() {
        XCTAssertTrue(CalendarDate(year: 2026, month: 9, day: 1) < CalendarDate(year: 2026, month: 10, day: 1))
        XCTAssertTrue(CalendarDate(year: 2026, month: 12, day: 31) < CalendarDate(year: 2027, month: 1, day: 1))
    }
}
