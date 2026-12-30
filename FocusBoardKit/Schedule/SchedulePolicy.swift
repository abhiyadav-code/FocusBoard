//
//  SchedulePolicy.swift
//  FocusBoardKit
//
//  Which calendar events reach today's schedule, and how.
//
//  Work and personal calendars need opposite rules. On the work account an
//  all-day or free event is nearly always someone else's out-of-office notice;
//  on a family calendar it is a birthday or a school day, and is the point.
//

import Foundation

/// One calendar on this Mac, as Settings lists it.
public struct CalendarChoice: Hashable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public let account: String
    public let colorHex: String
    public let isWork: Bool
    public var isShown: Bool

    public init(id: String, title: String, account: String, colorHex: String,
                isWork: Bool, isShown: Bool = false) {
        self.id = id
        self.title = title
        self.account = account
        self.colorHex = colorHex
        self.isWork = isWork
        self.isShown = isShown
    }

    /// Marks what is shown. Until a choice has been saved, that is work only,
    /// so a personal calendar appears because it was asked for.
    public static func applying(saved: [String]?, to all: [CalendarChoice]) -> [CalendarChoice] {
        all.map { choice in
            var choice = choice
            choice.isShown = saved?.contains(choice.id) ?? choice.isWork
            return choice
        }
    }

    /// By account for Settings: work first, then alphabetical.
    public static func grouped(_ all: [CalendarChoice]) -> [(account: String, calendars: [CalendarChoice])] {
        Dictionary(grouping: all, by: \.account)
            .map { (account: $0.key, calendars: $0.value.sorted { ($0.title, $0.id) < ($1.title, $1.id) }) }
            .sorted { a, b in
                let (aWork, bWork) = (a.calendars.contains(where: \.isWork), b.calendars.contains(where: \.isWork))
                return aWork != bWork ? aWork : a.account < b.account
            }
    }
}

/// An event as EventKit describes it, reduced to what the rules need.
public struct CalendarEvent: Hashable, Sendable {
    public var id: String
    public var title: String
    /// Clamped to the day.
    public var range: ClockRange
    public var coversWholeDay: Bool
    public var isFree: Bool
    public var isDeclined: Bool
    public var isPlannedBlock: Bool
    public var url: String?
    public var calendar: CalendarChoice

    public init(id: String, title: String, range: ClockRange, coversWholeDay: Bool = false,
                isFree: Bool = false, isDeclined: Bool = false, isPlannedBlock: Bool = false,
                url: String? = nil, calendar: CalendarChoice) {
        self.id = id
        self.title = title
        self.range = range
        self.coversWholeDay = coversWholeDay
        self.isFree = isFree
        self.isDeclined = isDeclined
        self.isPlannedBlock = isPlannedBlock
        self.url = url
        self.calendar = calendar
    }
}

public enum SchedulePolicy {

    public static func entries(from events: [CalendarEvent], on day: CalendarDate) -> [ScheduleEntry] {
        // Work first, so an invitation that sits on two calendars keeps its
        // work copy.
        let ordered = events.filter(\.calendar.isWork) + events.filter { !$0.calendar.isWork }
        var seen = Set<[String]>()
        return ordered.compactMap { event in
            // Exchange renames declined and cancelled events, it does not remove them.
            guard !event.isDeclined,
                  !["Declined:", "Canceled:", "Cancelled:"].contains(where: event.title.hasPrefix)
            else { return nil }
            if event.calendar.isWork && (event.coversWholeDay || event.isFree) { return nil }
            guard event.coversWholeDay || !event.range.isEmpty else { return nil }

            let when = event.coversWholeDay ? "all-day" : event.range.label
            guard seen.insert([event.title, when]).inserted else { return nil }

            return ScheduleEntry(id: event.id, title: event.title, date: day,
                                 range: event.coversWholeDay
                                    ? ClockRange(start: ClockTime(hour: 0), end: ClockTime(hour: 24))
                                    : event.range,
                                 kind: event.isPlannedBlock ? .focus : .meeting,
                                 url: event.url,
                                 isAllDay: event.coversWholeDay,
                                 colorHex: event.calendar.isWork ? nil : event.calendar.colorHex,
                                 calendarTitle: event.calendar.title)
        }
    }
}
