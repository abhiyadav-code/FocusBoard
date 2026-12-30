//
//  CalendarDate.swift
//  FocusBoardKit
//
//  A date with no time and no time zone.
//
//  This type exists because Google Tasks stores a date-only
//  due value as an RFC 3339 timestamp at UTC midnight. Running that through
//  `ISO8601DateFormatter` and then reading it back in America/Los_Angeles moves
//  the day backwards by eight hours, which puts a task due Jan 8 on Jan 7.
//
//  The defence is to never let a date-only value become a `Date` on the way in.
//  `CalendarDate` parses the first ten characters of the string and nothing else.
//  There is no code path here that consults a `TimeZone` during parsing.
//

import Foundation

public struct CalendarDate: Hashable, Comparable, Sendable, Codable, CustomStringConvertible {

    public let year: Int
    public let month: Int
    public let day: Int

    // MARK: - Creation

    public init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    /// Parses the date portion of an ISO 8601 / RFC 3339 string.
    ///
    /// Accepts both `2027-01-08` and `2027-01-08T00:00:00.000Z`, and reads
    /// exactly the same day out of each. Anything after the tenth character is
    /// deliberately discarded rather than interpreted — see the file comment.
    public init?(iso: String) {
        let trimmed = iso.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 10 else { return nil }

        let datePart = trimmed.prefix(10)
        let fields = datePart.split(separator: "-", omittingEmptySubsequences: false)
        guard fields.count == 3,
              fields[0].count == 4, fields[1].count == 2, fields[2].count == 2,
              let y = Int(fields[0]), let m = Int(fields[1]), let d = Int(fields[2]),
              (1...12).contains(m), (1...31).contains(d)
        else { return nil }

        // Reject impossible days such as 2026-02-30 so bad producer output is
        // visible rather than silently normalised onto the wrong day.
        guard d <= CalendarDate.daysInMonth(month: m, year: y) else { return nil }

        self.init(year: y, month: m, day: d)
    }

    /// The calendar day that `date` falls on, as read in `calendar`'s time zone.
    ///
    /// Use this only for *now* — a wall-clock instant the user is actually in.
    /// Never use it to re-read a date-only value that arrived as a string.
    public init(date: Date, calendar: Calendar) {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        self.init(year: c.year ?? 1970, month: c.month ?? 1, day: c.day ?? 1)
    }

    public static func today(calendar: Calendar = .current, now: Date = Date()) -> CalendarDate {
        CalendarDate(date: now, calendar: calendar)
    }

    // MARK: - Rendering

    public var iso: String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }

    public var description: String { iso }

    // MARK: - Conversion out

    /// A `Date` anchored at noon local time.
    ///
    /// Noon, not midnight: a midnight anchor lands on the missing hour in time
    /// zones that spring forward at 00:00 and silently rolls to the previous or
    /// next day. Noon is at least eleven hours from any DST transition in use.
    public func date(in calendar: Calendar = .current) -> Date {
        var c = DateComponents()
        c.year = year
        c.month = month
        c.day = day
        c.hour = 12
        return calendar.date(from: c) ?? Date(timeIntervalSince1970: 0)
    }

    // MARK: - Arithmetic
    //
    // Day arithmetic goes through a proleptic Gregorian day number rather than
    // `Calendar`, so it is independent of time zone, DST and locale.

    /// Days since 1970-01-01, by the civil-from-days algorithm (Howard Hinnant).
    public var dayNumber: Int {
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400                                        // [0, 399]
        let mp = (month + 9) % 12                                      // Mar = 0
        let doy = (153 * mp + 2) / 5 + day - 1                         // [0, 365]
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy                // [0, 146096]
        return era * 146097 + doe - 719468
    }

    public init(dayNumber: Int) {
        let z = dayNumber + 719468
        let era = (z >= 0 ? z : z - 146096) / 146097
        let doe = z - era * 146097                                     // [0, 146096]
        let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365 // [0, 399]
        let y = yoe + era * 400
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)              // [0, 365]
        let mp = (5 * doy + 2) / 153                                   // [0, 11]
        let d = doy - (153 * mp + 2) / 5 + 1                           // [1, 31]
        let m = mp < 10 ? mp + 3 : mp - 9                              // [1, 12]
        self.init(year: m <= 2 ? y + 1 : y, month: m, day: d)
    }

    public func adding(days: Int) -> CalendarDate {
        CalendarDate(dayNumber: dayNumber + days)
    }

    /// Whole days from `self` to `other`. Negative when `other` is earlier.
    public func days(to other: CalendarDate) -> Int {
        other.dayNumber - dayNumber
    }

    // MARK: - Weekday

    /// 1 = Sunday … 7 = Saturday, matching `Calendar.component(.weekday:)`.
    public var weekday: Int {
        // 1970-01-01 was a Thursday (weekday 5).
        ((dayNumber % 7) + 7 + 4) % 7 + 1
    }

    public var firstOfMonth: CalendarDate {
        CalendarDate(year: year, month: month, day: 1)
    }

    public var lastOfMonth: CalendarDate {
        CalendarDate(year: year, month: month, day: CalendarDate.daysInMonth(month: month, year: year))
    }

    public static func daysInMonth(month: Int, year: Int) -> Int {
        switch month {
        case 1, 3, 5, 7, 8, 10, 12: return 31
        case 4, 6, 9, 11: return 30
        case 2: return isLeapYear(year) ? 29 : 28
        default: return 30
        }
    }

    public static func isLeapYear(_ y: Int) -> Bool {
        (y % 4 == 0 && y % 100 != 0) || y % 400 == 0
    }

    // MARK: - Comparable

    public static func < (lhs: CalendarDate, rhs: CalendarDate) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }

    // MARK: - Codable

    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        guard let parsed = CalendarDate(iso: raw) else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: decoder.codingPath,
                      debugDescription: "Not an ISO date-only value: \(raw)")
            )
        }
        self = parsed
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(iso)
    }
}

// MARK: - Ranges

public extension CalendarDate {
    /// Every day from `self` through `end`, inclusive. Empty if `end` precedes `self`.
    func through(_ end: CalendarDate) -> [CalendarDate] {
        guard self <= end else { return [] }
        return (0...days(to: end)).map { adding(days: $0) }
    }
}
