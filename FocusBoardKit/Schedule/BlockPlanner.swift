//
//  BlockPlanner.swift
//  FocusBoardKit
//
//  Where the hours go.
//
//  Pure arithmetic over clock times: it takes the busy intervals a calendar
//  reported and returns the gaps worth having. No EventKit and no
//  I/O, so the rule that decides when you work can be tested without a calendar
//  being attached to anything.
//

import Foundation

public enum BlockPlanner {

    /// How long a gap has to be before it is worth blocking.
    ///
    /// Sixty minutes. Nobody writing a paper gets
    /// anywhere in the 25 minutes between two meetings, and a planner that
    /// offers it is making the calendar look busy rather than making the day
    /// work. Shorter gaps are left alone.
    public static let minimumUsefulMinutes = 60

    /// The free stretches of a day, longest-usable first in time order.
    ///
    /// All-day events are ignored. They are out-of-office markers, holidays and
    /// "most reviewers out" notices — they say nothing lands that day, not that
    /// the desk is occupied.
    public static func freeRanges(on day: CalendarDate,
                                  busy: [BusyInterval],
                                  hours: WorkingHours = .default,
                                  minimumMinutes: Int = minimumUsefulMinutes) -> [ClockRange] {

        guard let window = hours.window(on: day) else { return [] }

        let occupied = busy
            .filter { !$0.isAllDay }
            .map(\.range)
            .filter { $0.overlaps(window) }
            .map { ClockRange(start: max($0.start, window.start), end: min($0.end, window.end)) }
            .filter { !$0.isEmpty }
            .sorted { $0.start < $1.start }

        // Merge the overlaps before inverting, or two meetings that overlap by a
        // minute produce a one-minute "free" gap between them.
        var merged: [ClockRange] = []
        for range in occupied {
            if let last = merged.last, range.start <= last.end {
                merged[merged.count - 1] = ClockRange(start: last.start,
                                                      end: max(last.end, range.end))
            } else {
                merged.append(range)
            }
        }

        var free: [ClockRange] = []
        var cursor = window.start
        for range in merged {
            if cursor < range.start {
                free.append(ClockRange(start: cursor, end: range.start))
            }
            cursor = max(cursor, range.end)
        }
        if cursor < window.end {
            free.append(ClockRange(start: cursor, end: window.end))
        }

        return free.filter { $0.durationMinutes >= minimumMinutes }
    }

    /// Proposes one block of `durationMinutes` on a day.
    ///
    /// Earliest-fit, not best-fit. The block exists because a deadline is
    /// coming, so the morning is worth more than a tidier gap in the afternoon,
    /// and a day whose plan keeps sliding later is one that quietly does not
    /// happen. A gap longer than needed is taken from its start rather than its
    /// middle, which leaves the remainder contiguous and still usable.
    public static func propose(durationMinutes: Int,
                               on day: CalendarDate,
                               busy: [BusyInterval],
                               hours: WorkingHours = .default) -> ClockRange? {
        let wanted = max(1, durationMinutes)
        let candidates = freeRanges(on: day, busy: busy, hours: hours,
                                    minimumMinutes: min(wanted, minimumUsefulMinutes))
        guard let slot = candidates.first(where: { $0.durationMinutes >= wanted }) else {
            return nil
        }
        return ClockRange(start: slot.start, end: slot.start.adding(minutes: wanted))
    }

    /// Proposes a block on the first of `days` that has room for one.
    ///
    /// Used for rescheduling: a missed task is offered the next day already
    /// themed for its own deliverable, then the one after that. Returns the day
    /// along with the range, because the caller needs to know which day it got.
    public static func proposeOnFirstAvailable(durationMinutes: Int,
                                               days: [CalendarDate],
                                               busy: (CalendarDate) -> [BusyInterval],
                                               hours: WorkingHours = .default)
        -> (day: CalendarDate, range: ClockRange)? {
        for day in days {
            if let range = propose(durationMinutes: durationMinutes,
                                   on: day,
                                   busy: busy(day),
                                   hours: hours) {
                return (day, range)
            }
        }
        return nil
    }

    /// How long to set aside for a task.
    ///
    /// The data contract carries no estimate, so this is a default rather than
    /// a calculation: two hours for a milestone, ninety minutes for a step. It
    /// is the first thing worth replacing once the plan carries an estimate
    /// per task, and it is deliberately one function so there is one place to
    /// replace.
    public static func defaultDurationMinutes(isMilestone: Bool) -> Int {
        isMilestone ? 120 : 90
    }
}
