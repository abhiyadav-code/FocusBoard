//
//  TimeBlock.swift
//  FocusBoardKit
//
//  An hour of the day owed to a task.
//
//  Kept deliberately free of any calendar backend. A block is a claim on a
//  stretch of a named day; whether it reaches Calendar or nothing
//  at all is `CalendarBridge`'s problem, and `externalId` is the only trace of
//  that having happened.
//

import Foundation

/// Minutes since midnight, on no particular day.
///
/// A wall-clock time with no date and no zone, for the same reason
/// `CalendarDate` exists: "block 10:00 to 13:00" is a statement about the clock
/// on the wall, and resolving it against a zone before it has a day attached is
/// how a block lands on the wrong day.
public struct ClockTime: Hashable, Comparable, Sendable, Codable {

    public let minutes: Int

    public init(minutes: Int) {
        self.minutes = max(0, min(24 * 60, minutes))
    }

    public init(hour: Int, minute: Int = 0) {
        self.init(minutes: hour * 60 + minute)
    }

    public var hour: Int { minutes / 60 }
    public var minute: Int { minutes % 60 }

    public static func < (a: ClockTime, b: ClockTime) -> Bool { a.minutes < b.minutes }

    public func adding(minutes delta: Int) -> ClockTime {
        ClockTime(minutes: minutes + delta)
    }

    /// "10:00", "13:30". Zero-padded so a column of them lines up.
    public var label: String {
        String(format: "%02d:%02d", hour, minute)
    }

    /// Resolves to a real instant on a real day, in a real zone — the one place
    /// a clock time and a calendar date are allowed to meet.
    public func date(on day: CalendarDate, calendar: Calendar) -> Date? {
        var components = DateComponents()
        components.year = day.year
        components.month = day.month
        components.day = day.day
        components.hour = hour
        components.minute = minute
        return calendar.date(from: components)
    }
}

/// A half-open stretch of clock time, `start..<end`.
public struct ClockRange: Hashable, Sendable, Codable {

    public let start: ClockTime
    public let end: ClockTime

    public init(start: ClockTime, end: ClockTime) {
        self.start = min(start, end)
        self.end = max(start, end)
    }

    public var durationMinutes: Int { end.minutes - start.minutes }
    public var isEmpty: Bool { durationMinutes == 0 }

    public func overlaps(_ other: ClockRange) -> Bool {
        start < other.end && other.start < end
    }

    /// "10:00–13:00", with an en dash because it is a range and not a subtraction.
    public var label: String { "\(start.label)–\(end.label)" }
}

/// When work is allowed to be scheduled.
public struct WorkingHours: Hashable, Sendable, Codable {

    public let weekday: ClockRange
    /// Weekends are off by default. A deadline three days out is exactly when
    /// this gets overridden, so it is a value rather than a constant.
    public let weekend: ClockRange?

    public init(weekday: ClockRange, weekend: ClockRange? = nil) {
        self.weekday = weekday
        self.weekend = weekend
    }

    public static let `default` = WorkingHours(
        weekday: ClockRange(start: ClockTime(hour: 9), end: ClockTime(hour: 18))
    )

    /// The window available on a given day, or nil when the day is not a working
    /// one.
    public func window(on day: CalendarDate) -> ClockRange? {
        // CalendarDate.weekday is 1 = Sunday through 7 = Saturday.
        let isWeekend = day.weekday == 1 || day.weekday == 7
        return isWeekend ? weekend : weekday
    }
}

/// A stretch of a day that is already spoken for.
///
/// Comes from whatever calendar is attached, and carries no subject: the
/// planner needs to know that 10:00 is taken, not by what. Keeping the subject
/// out means a calendar read never puts meeting titles into this process.
public struct BusyInterval: Hashable, Sendable {

    public let range: ClockRange
    /// All-day events block the day for milestones but not for desk work, so
    /// the planner is told which it is rather than guessing from the duration.
    public let isAllDay: Bool

    public init(range: ClockRange, isAllDay: Bool = false) {
        self.range = range
        self.isAllDay = isAllDay
    }
}

/// Time set aside for one task.
public struct TimeBlock: Hashable, Sendable, Codable, Identifiable {

    public enum State: String, Sendable, Codable {
        /// Proposed by the planner, not yet in any calendar.
        case proposed
        /// Written to the calendar. `externalId` is set.
        case committed
        /// The day passed and the work did not happen.
        case missed
        /// Superseded by a later block, which `replacedBy` names.
        case rescheduled
    }

    public let id: String
    /// The Google Tasks id. The foreign key everything else hangs off.
    public let itemId: String
    /// The deliverable the block is spent on, when there is one.
    public let spanId: String?
    public let day: CalendarDate
    public let range: ClockRange
    public var state: State
    /// The calendar's own identifier for the event, once written. What makes a
    /// block movable and removable rather than write-only.
    public var externalId: String?
    /// For a rescheduled block, the id of the block that took its place.
    public var replacedBy: String?

    public init(id: String = UUID().uuidString,
                itemId: String,
                spanId: String? = nil,
                day: CalendarDate,
                range: ClockRange,
                state: State = .proposed,
                externalId: String? = nil,
                replacedBy: String? = nil) {
        self.id = id
        self.itemId = itemId
        self.spanId = spanId
        self.day = day
        self.range = range
        self.state = state
        self.externalId = externalId
        self.replacedBy = replacedBy
    }

    public var isLive: Bool { state == .proposed || state == .committed }

    /// "Tue 29 Dec · 10:00–13:00".
    public func label(calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = .current
        formatter.timeZone = calendar.timeZone
        formatter.setLocalizedDateFormatFromTemplate("EEE d MMM")
        return "\(formatter.string(from: day.date(in: calendar))) · \(range.label)"
    }
}
