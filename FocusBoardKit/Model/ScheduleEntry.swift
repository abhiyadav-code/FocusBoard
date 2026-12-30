//
//  ScheduleEntry.swift
//  FocusBoardKit
//
//  One row of the day's schedule: a calendar event, or a work block planned
//  against a task.
//
//  Times are wall-clock strings ("09:00") decoded into `ClockTime`, so no time
//  zone conversion can move them.
//

import Foundation

public enum ScheduleKind: String, Codable, Sendable, CaseIterable {
    /// A real calendar event. Drawn solid and neutral — the hour is not yours.
    case meeting
    /// A work block planned against a task. Drawn in the workstream colour, so
    /// planned time does not impersonate a meeting.
    case focus
    /// A soft hold (an overdue sweep, a buffer). Same drawing as `focus`.
    case hold
    case unknown

    public init(from decoder: any Decoder) throws {
        self = try decodeLenient(decoder, fallback: .unknown)
    }
}

public struct ScheduleEntry: Codable, Hashable, Sendable, Identifiable {

    public let id: String
    public let title: String
    public let date: CalendarDate
    public let range: ClockRange
    public let kind: ScheduleKind
    /// Colours a `focus`/`hold` block. Meetings ignore it.
    public let workstreamId: String?
    /// The Google Tasks item a block is spent on, when there is one.
    public let itemId: String?
    /// Where a click lands. A meeting may carry its own link; a block usually
    /// resolves through `itemId` to the task instead.
    public let url: String?
    /// Drawn above the timeline rather than on it.
    public let isAllDay: Bool
    /// The calendar's own colour, for personal events. Work meetings have none.
    public let colorHex: String?
    public let calendarTitle: String?

    public init(id: String, title: String, date: CalendarDate, range: ClockRange,
                kind: ScheduleKind, workstreamId: String? = nil,
                itemId: String? = nil, url: String? = nil, isAllDay: Bool = false,
                colorHex: String? = nil, calendarTitle: String? = nil) {
        self.id = id
        self.title = title
        self.date = date
        self.range = range
        self.kind = kind
        self.workstreamId = workstreamId
        self.itemId = itemId
        self.url = url
        self.isAllDay = isAllDay
        self.colorHex = colorHex
        self.calendarTitle = calendarTitle
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? "(untitled)"
        date = try c.decode(CalendarDate.self, forKey: .date)
        // Fail soft on a malformed time: a zero-length range decodes rather than
        // throwing, and the presentation filters empty ranges out, so one bad
        // entry costs one row instead of the whole board.
        let start = ScheduleEntry.clockTime(try c.decodeIfPresent(String.self, forKey: .start))
        let end = ScheduleEntry.clockTime(try c.decodeIfPresent(String.self, forKey: .end))
        range = ClockRange(start: start ?? ClockTime(minutes: 0),
                           end: end ?? start ?? ClockTime(minutes: 0))
        kind = try c.decodeIfPresent(ScheduleKind.self, forKey: .kind) ?? .unknown
        workstreamId = try c.decodeIfPresent(String.self, forKey: .workstreamId)
        itemId = try c.decodeIfPresent(String.self, forKey: .itemId)
        url = try c.decodeIfPresent(String.self, forKey: .url)
        isAllDay = try c.decodeIfPresent(Bool.self, forKey: .isAllDay) ?? false
        colorHex = try c.decodeIfPresent(String.self, forKey: .colorHex)
        calendarTitle = try c.decodeIfPresent(String.self, forKey: .calendarTitle)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(title, forKey: .title)
        try c.encode(date, forKey: .date)
        try c.encode(range.start.label, forKey: .start)
        try c.encode(range.end.label, forKey: .end)
        try c.encode(kind, forKey: .kind)
        try c.encodeIfPresent(workstreamId, forKey: .workstreamId)
        try c.encodeIfPresent(itemId, forKey: .itemId)
        try c.encodeIfPresent(url, forKey: .url)
        if isAllDay { try c.encode(true, forKey: .isAllDay) }
        try c.encodeIfPresent(colorHex, forKey: .colorHex)
        try c.encodeIfPresent(calendarTitle, forKey: .calendarTitle)
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, date, start, end, kind, workstreamId, itemId, url
        case isAllDay, colorHex, calendarTitle
    }

    /// Parses "HH:MM" (also accepts "H:MM"). Anything else is nil.
    static func clockTime(_ raw: String?) -> ClockTime? {
        guard let raw else { return nil }
        let parts = raw.trimmingCharacters(in: .whitespaces).split(separator: ":")
        guard parts.count == 2,
              let h = Int(parts[0]), let m = Int(parts[1]),
              (0...24).contains(h), (0...59).contains(m)
        else { return nil }
        return ClockTime(hour: h, minute: m)
    }

    public var linkURL: URL? { url.flatMap(URL.init(string:)) }
}
