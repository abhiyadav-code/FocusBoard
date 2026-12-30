//
//  BlockScheduler.swift
//  FocusBoardKit
//
//  The policy between the planner and the calendar.
//
//  `BlockPlanner` decides where a block should go given what it was told is
//  busy. `CalendarBridge` reads and writes. This is the part that does not
//  trust the first of those to still be true by the time the second runs.
//
//  It exists because Calendar.app's copy of an Exchange account lags. The
//  account is reliable once it has caught up and emptier than reality while it
//  has not, and nothing in EventKit says which of those is the case right now.
//  So the rule here is: never write against a read taken earlier, and keep
//  checking afterwards.
//

import Foundation

public struct BlockScheduler: Sendable {

    private let bridge: any CalendarBridge
    private let calendar: Calendar
    private let hours: WorkingHours

    public init(bridge: any CalendarBridge,
                hours: WorkingHours = .default,
                calendar: Calendar = .current) {
        self.bridge = bridge
        self.hours = hours
        self.calendar = calendar
    }

    // MARK: Proposing

    /// Proposes a block for a task on a day, against a freshly pulled calendar.
    ///
    /// A proposal is not written anywhere. It is what gets shown so the slot can
    /// be agreed to, which matters more here than it would against a calendar
    /// that was always current: the right answer to an uncertain read is to show
    /// the work rather than to act on it.
    public func propose(itemId: String,
                        spanId: String?,
                        on day: CalendarDate,
                        durationMinutes: Int,
                        alreadyBlocked: [BusyInterval] = []) async throws -> TimeBlock? {
        await bridge.refresh()
        let busy = try await bridge.busy(on: day) + alreadyBlocked
        guard let range = BlockPlanner.propose(durationMinutes: durationMinutes,
                                               on: day,
                                               busy: busy,
                                               hours: hours)
        else { return nil }
        return TimeBlock(itemId: itemId, spanId: spanId, day: day, range: range, state: .proposed)
    }

    /// Proposes on the first of `days` with room, pulling once per day examined.
    ///
    /// Used when a task is marked missed: the days offered are the ones already
    /// themed for its own deliverable, so the work moves to the next day that is
    /// about the same thing rather than to the next free hour.
    public func proposeOnFirstAvailable(itemId: String,
                                        spanId: String?,
                                        days: [CalendarDate],
                                        durationMinutes: Int,
                                        alreadyBlocked: (CalendarDate) -> [BusyInterval] = { _ in [] })
        async throws -> TimeBlock? {
        await bridge.refresh()
        for day in days {
            let busy = try await bridge.busy(on: day) + alreadyBlocked(day)
            if let range = BlockPlanner.propose(durationMinutes: durationMinutes,
                                                on: day,
                                                busy: busy,
                                                hours: hours) {
                return TimeBlock(itemId: itemId, spanId: spanId, day: day,
                                 range: range, state: .proposed)
            }
        }
        return nil
    }

    // MARK: Committing

    /// Writes a proposed block, re-checking the slot against a fresh read first.
    ///
    /// The re-check is the point of this method. Between a proposal being shown
    /// and it being accepted, a meeting that was already on the server can
    /// finish syncing and land in the slot. Writing anyway produces exactly the
    /// failure a focus block is meant to prevent, so a taken slot throws
    /// `slotNoLongerFree` and the caller re-proposes rather than double-books.
    public func commit(_ block: TimeBlock,
                       title: String,
                       notes: String? = nil,
                       alreadyBlocked: [BusyInterval] = []) async throws -> TimeBlock {
        await bridge.refresh()
        let busy = try await bridge.busy(on: block.day) + alreadyBlocked
        guard Self.isFree(block.range, against: busy) else {
            throw CalendarBridgeError.slotNoLongerFree(block.range)
        }

        let externalId = try await bridge.create(block: block, title: title, notes: notes)
        var committed = block
        committed.state = .committed
        committed.externalId = externalId
        return committed
    }

    /// Removes a block from the calendar. A block the calendar has already lost
    /// is treated as removed rather than as an error, because the end state is
    /// the one that was asked for.
    public func withdraw(_ block: TimeBlock) async throws {
        guard let externalId = block.externalId else { return }
        do {
            try await bridge.remove(externalId: externalId)
        } catch CalendarBridgeError.eventNotFound {
            return
        }
    }

    // MARK: Checking afterwards

    /// Committed blocks that a later sync has put a meeting on top of.
    ///
    /// Run on every refresh, not only at write time. A meeting booked over a
    /// focus block after it was written is the common case rather than the
    /// strange one, and the block is worth nothing if the clash is invisible.
    public func clashes(among blocks: [TimeBlock]) async throws -> [BlockClash] {
        await bridge.refresh()
        var found: [BlockClash] = []
        for day in Set(blocks.filter(\.isLive).map(\.day)).sorted() {
            let busy = try await bridge.busy(on: day)
            for block in blocks where block.day == day && block.isLive {
                let overlapping = busy.filter { !$0.isAllDay && $0.range.overlaps(block.range) }
                if !overlapping.isEmpty {
                    found.append(BlockClash(block: block, overlapping: overlapping))
                }
            }
        }
        return found
    }

    /// Whether a range is clear of everything that occupies the desk.
    ///
    /// All-day events are not a clash for the same reason the planner ignores
    /// them: an out-of-office marker or a holiday notice says nothing lands that
    /// day, not that the desk is taken.
    public static func isFree(_ range: ClockRange, against busy: [BusyInterval]) -> Bool {
        !busy.contains { !$0.isAllDay && $0.range.overlaps(range) }
    }
}

/// A committed block with something booked over it.
public struct BlockClash: Hashable, Sendable, Identifiable {

    public let block: TimeBlock
    public let overlapping: [BusyInterval]

    public var id: String { block.id }

    public init(block: TimeBlock, overlapping: [BusyInterval]) {
        self.block = block
        self.overlapping = overlapping
    }

    /// How much of the block survives the clash, in minutes.
    ///
    /// A block with an hour left is worth keeping and shortening; one with ten
    /// minutes left is worth moving. The caller decides, and this is the number
    /// it decides on.
    public var remainingMinutes: Int {
        let occupied = overlapping
            .filter { !$0.isAllDay }
            .map { ClockRange(start: max($0.range.start, block.range.start),
                              end: min($0.range.end, block.range.end)) }
            .filter { !$0.isEmpty }
            .sorted { $0.start < $1.start }

        var merged: [ClockRange] = []
        for range in occupied {
            if let last = merged.last, range.start <= last.end {
                merged[merged.count - 1] = ClockRange(start: last.start,
                                                      end: max(last.end, range.end))
            } else {
                merged.append(range)
            }
        }
        return block.range.durationMinutes - merged.reduce(0) { $0 + $1.durationMinutes }
    }
}
