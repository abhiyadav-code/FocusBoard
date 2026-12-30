//
//  EventKitCalendar.swift
//  FocusBoardApp
//
//  `CalendarBridge` over EventKit: every account that Calendar shows.
//

import AppKit
import EventKit
import Foundation
import FocusBoardKit

public final class EventKitCalendar: CalendarBridge, @unchecked Sendable {

    private let store = EKEventStore()
    private let calendar: Calendar

    /// Title of the calendar to write into. Nil writes to the account default.
    private let preferredCalendarTitle: String?

    public init(calendar: Calendar = .current, preferredCalendarTitle: String? = nil) {
        self.calendar = calendar
        self.preferredCalendarTitle = preferredCalendarTitle
    }

    // MARK: Access

    public var access: CalendarAccess {
        get async {
            switch EKEventStore.authorizationStatus(for: .event) {
            case .fullAccess: return .granted
            case .notDetermined: return .notDetermined
            case .denied, .restricted: return .denied
            case .writeOnly:
                // Write-only is worse than useless here: blocks would land on
                // top of meetings, because the busy read would come back empty
                // and look like a free day.
                return .unavailable(reason: "Calendar access is write-only — full access is needed to find free time")
            @unknown default: return .denied
            }
        }
    }

    @discardableResult
    public func requestAccess() async -> CalendarAccess {
        if case .granted = await access { return .granted }
        do {
            let granted = try await store.requestFullAccessToEvents()
            return granted ? .granted : .denied
        } catch {
            return .unavailable(reason: error.localizedDescription)
        }
    }

    // MARK: Reading

    /// Asks EventKit to pull the account.
    ///
    /// `refreshSourcesIfNecessary` returns immediately and the pull lands
    /// asynchronously, so this waits briefly afterwards rather than pretending
    /// the store is current on return. The wait is short on purpose: a write
    /// that hangs for seconds is worse than one checked against a read half a
    /// second stale, and `BlockScheduler.clashes` catches whatever arrives
    /// later anyway.
    public func refresh() async {
        store.refreshSourcesIfNecessary()
        try? await Task.sleep(nanoseconds: 600_000_000)
    }

    public func busy(on day: CalendarDate) async throws -> [BusyInterval] {
        guard case .granted = await access else { throw CalendarBridgeError.accessDenied }

        // Anchored at noon and widened to the whole day, rather than built from
        // midnight: a DST transition at 00:00 moves midnight and the day's first
        // meeting falls outside the window.
        let noon = day.date(in: calendar)
        guard let dayStart = calendar.dateInterval(of: .day, for: noon)?.start,
              let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart)
        else { return [] }

        let predicate = store.predicateForEvents(withStart: dayStart, end: dayEnd, calendars: nil)
        return store.events(matching: predicate).compactMap { event in
            // Declined invitations are not busy time. Attending something is a
            // choice already made; a declined one is a gap.
            if event.status == .canceled { return nil }
            if declined(event) { return nil }
            // Free-marked events — "Commute", focus holds from elsewhere — are
            // on the calendar without occupying the desk.
            if event.availability == .free { return nil }

            if event.isAllDay {
                return BusyInterval(
                    range: ClockRange(start: ClockTime(hour: 0), end: ClockTime(hour: 24)),
                    isAllDay: true
                )
            }

            guard let start = event.startDate, let end = event.endDate else { return nil }
            return BusyInterval(range: ClockRange(start: clockTime(from: start, dayStart: dayStart),
                                                  end: clockTime(from: end, dayStart: dayStart)))
        }
    }

    /// Clamps an instant into the day's own clock, so a meeting that began
    /// yesterday evening or runs into tomorrow contributes only its part of
    /// today rather than a nonsensical negative or 30-hour range.
    private func clockTime(from date: Date, dayStart: Date) -> ClockTime {
        let minutes = Int(date.timeIntervalSince(dayStart) / 60).clamped(to: 0...(24 * 60))
        return ClockTime(minutes: minutes)
    }

    private func declined(_ event: EKEvent) -> Bool {
        guard let attendees = event.attendees else { return false }
        return attendees.contains { $0.isCurrentUser && $0.participantStatus == .declined }
    }

    /// Every calendar on this Mac. An Exchange account counts as
    /// work; see `SchedulePolicy`.
    public func choices() -> [CalendarChoice] {
        store.calendars(for: .event).map(choice)
    }

    private func choice(_ calendar: EKCalendar) -> CalendarChoice {
        let isExchange = calendar.source.sourceType == .exchange
        return CalendarChoice(id: calendar.calendarIdentifier, title: calendar.title,
                              account: isExchange ? "Work (\(calendar.source.title))" : calendar.source.title,
                              colorHex: hex(calendar.color),
                              isWork: isExchange && calendar.type != .birthday)
    }

    private func hex(_ color: NSColor?) -> String {
        guard let c = color?.usingColorSpace(.sRGB) else { return Palette.fallbackHex }
        func byte(_ v: CGFloat) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(c.redComponent), byte(c.greenComponent), byte(c.blueComponent))
    }

    /// Today on the chosen calendars. `SchedulePolicy` decides what is drawn.
    public func schedule(on day: CalendarDate, calendarIds: Set<String>) -> [ScheduleEntry] {
        // An empty list would mean "every calendar" to EventKit.
        let chosen = store.calendars(for: .event).filter { calendarIds.contains($0.calendarIdentifier) }
        guard !chosen.isEmpty,
              let dayStart = calendar.dateInterval(of: .day, for: day.date(in: calendar))?.start,
              let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart)
        else { return [] }

        let predicate = store.predicateForEvents(withStart: dayStart, end: dayEnd, calendars: chosen)
        let events: [CalendarEvent] = store.events(matching: predicate).compactMap { event in
            guard event.status != .canceled, let start = event.startDate, let end = event.endDate,
                  let source = event.calendar
            else { return nil }
            let range = ClockRange(start: clockTime(from: start, dayStart: dayStart),
                                   end: clockTime(from: end, dayStart: dayStart))
            return CalendarEvent(
                id: "\(event.calendarItemIdentifier)@\(range.start.minutes)",
                title: event.title ?? "Busy", range: range,
                // Out-of-office notices also arrive as timed events a day long.
                coversWholeDay: event.isAllDay || range.durationMinutes >= 20 * 60,
                isFree: event.availability == .free,
                isDeclined: declined(event),
                isPlannedBlock: event.notes?.contains("[FocusBoard]") ?? false,
                url: calendarLink(to: event, start: start),
                calendar: choice(source))
        }
        return SchedulePolicy.entries(from: events, on: day)
    }

    /// Opens Calendar at this event.
    private func calendarLink(to event: EKEvent, start: Date) -> String {
        let id = event.calendarItemIdentifier.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        var occurrence = ""
        if event.hasRecurrenceRules {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.timeZone = TimeZone(identifier: "UTC")
            f.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
            occurrence = f.string(from: start) + "/"
        }
        return "ical://ekevent/\(occurrence)\(id)?method=show&options=more"
    }

    // MARK: Writing

    public func create(block: TimeBlock, title: String, notes: String?) async throws -> String {
        guard case .granted = await access else { throw CalendarBridgeError.accessDenied }
        guard let target = writableCalendar() else { throw CalendarBridgeError.noWritableCalendar }
        guard let start = block.range.start.date(on: block.day, calendar: calendar),
              let end = block.range.end.date(on: block.day, calendar: calendar)
        else { throw CalendarBridgeError.backendFailure("Could not resolve \(block.range.label) on \(block.day.iso)") }

        let event = EKEvent(eventStore: store)
        event.calendar = target
        event.title = title
        event.startDate = start
        event.endDate = end
        event.notes = notes
        // Focus time is busy time — the point is that nobody books over it.
        // `supportedEventAvailabilities` is a set the calendar's own source
        // declares; a local calendar supports none of them, hence the fallback.
        event.availability = target.supportedEventAvailabilities.contains(.busy) ? .busy : .notSupported

        do {
            try store.save(event, span: .thisEvent, commit: true)
        } catch {
            throw CalendarBridgeError.backendFailure(error.localizedDescription)
        }
        guard let id = event.eventIdentifier else {
            throw CalendarBridgeError.backendFailure("The calendar saved the event without giving it an identifier")
        }
        return id
    }

    public func remove(externalId: String) async throws {
        guard case .granted = await access else { throw CalendarBridgeError.accessDenied }
        guard let event = store.event(withIdentifier: externalId) else {
            throw CalendarBridgeError.eventNotFound(externalId)
        }
        do {
            try store.remove(event, span: .thisEvent, commit: true)
        } catch {
            throw CalendarBridgeError.backendFailure(error.localizedDescription)
        }
    }

    /// The calendar a block goes into.
    ///
    /// Preference by title when one was named, else the account default, else
    /// the first calendar that takes new events. Subscribed and birthday
    /// calendars are not writable and are skipped rather than failed on.
    private func writableCalendar() -> EKCalendar? {
        let writable = store.calendars(for: .event).filter(\.allowsContentModifications)
        if let preferredCalendarTitle,
           let match = writable.first(where: { $0.title == preferredCalendarTitle }) {
            return match
        }
        if let fallback = store.defaultCalendarForNewEvents, fallback.allowsContentModifications {
            return fallback
        }
        return writable.first
    }

    /// Calendar titles and whether each takes new events. For the app's own
    /// diagnostics; no event data crosses this call.
    public func calendarSummary() -> [(title: String, source: String, writable: Bool)] {
        store.calendars(for: .event).map {
            ($0.title, $0.source.title, $0.allowsContentModifications)
        }
    }
}

private extension Int {
    func clamped(to range: ClosedRange<Int>) -> Int {
        Swift.min(range.upperBound, Swift.max(range.lowerBound, self))
    }
}
