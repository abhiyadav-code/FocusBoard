//
//  PlannerTests.swift
//  FocusBoardKitTests
//
//  The slot arithmetic.
//

import XCTest
@testable import FocusBoardKit

final class PlannerTests: XCTestCase {

    /// A Tuesday.
    private let day = CalendarDate(year: 2026, month: 12, day: 29)
    /// A Saturday.
    private let weekend = CalendarDate(year: 2027, month: 1, day: 2)

    private func busy(_ fromHour: Int, _ fromMinute: Int,
                      _ toHour: Int, _ toMinute: Int,
                      allDay: Bool = false) -> BusyInterval {
        BusyInterval(range: ClockRange(start: ClockTime(hour: fromHour, minute: fromMinute),
                                       end: ClockTime(hour: toHour, minute: toMinute)),
                     isAllDay: allDay)
    }

    func testAnEmptyDayIsOneLongRange() {
        let free = BlockPlanner.freeRanges(on: day, busy: [])
        XCTAssertEqual(free.count, 1)
        XCTAssertEqual(free.first?.label, "09:00–18:00")
    }

    func testMeetingsCarveTheDayUp() {
        let free = BlockPlanner.freeRanges(on: day, busy: [busy(10, 0, 11, 0), busy(14, 0, 15, 30)])
        // 09:00–10:00 is exactly 60 minutes, which is the floor, so it stays.
        XCTAssertEqual(free.map(\.label), ["09:00–10:00", "11:00–14:00", "15:30–18:00"])
        // 09:00–10:00 is exactly the 60-minute floor and is kept.
        XCTAssertEqual(BlockPlanner.freeRanges(on: day, busy: [busy(10, 0, 18, 0)]).map(\.label),
                       ["09:00–10:00"])
    }

    func testGapsShorterThanAnHourAreNotOffered() {
        // 25 minutes between two meetings gets nobody anywhere.
        let free = BlockPlanner.freeRanges(on: day, busy: [busy(9, 0, 11, 0), busy(11, 25, 18, 0)])
        XCTAssertTrue(free.isEmpty)
    }

    func testOverlappingMeetingsDoNotManufactureAGap() {
        // Two meetings overlapping by a minute must not leave a "free" minute.
        let free = BlockPlanner.freeRanges(on: day, busy: [busy(9, 0, 12, 1), busy(12, 0, 18, 0)])
        XCTAssertTrue(free.isEmpty, "merging must happen before inverting")
    }

    func testBackToBackMeetingsLeaveNothingBetween() {
        let free = BlockPlanner.freeRanges(on: day, busy: [busy(9, 0, 13, 0), busy(13, 0, 18, 0)])
        XCTAssertTrue(free.isEmpty)
    }

    /// An out-of-office marker must not take the desk away.
    func testAllDayEventsDoNotOccupyTheDesk() {
        let free = BlockPlanner.freeRanges(on: day, busy: [busy(0, 0, 24, 0, allDay: true)])
        XCTAssertEqual(free.map(\.label), ["09:00–18:00"])
    }

    func testMeetingsOutsideWorkingHoursAreIgnored() {
        let free = BlockPlanner.freeRanges(on: day, busy: [busy(7, 0, 8, 0), busy(19, 0, 20, 0)])
        XCTAssertEqual(free.map(\.label), ["09:00–18:00"])
    }

    func testAMeetingStraddlingTheStartIsClipped() {
        let free = BlockPlanner.freeRanges(on: day, busy: [busy(8, 0, 10, 0)])
        XCTAssertEqual(free.map(\.label), ["10:00–18:00"])
    }

    func testWeekendsAreOffUnlessTheyAreTurnedOn() {
        XCTAssertTrue(BlockPlanner.freeRanges(on: weekend, busy: []).isEmpty)

        let crunch = WorkingHours(
            weekday: ClockRange(start: ClockTime(hour: 9), end: ClockTime(hour: 18)),
            weekend: ClockRange(start: ClockTime(hour: 10), end: ClockTime(hour: 14))
        )
        XCTAssertEqual(BlockPlanner.freeRanges(on: weekend, busy: [], hours: crunch).map(\.label),
                       ["10:00–14:00"])
    }

    // MARK: Proposing

    func testProposalTakesTheEarliestSlotThatFits() {
        let range = BlockPlanner.propose(durationMinutes: 180, on: day,
                                         busy: [busy(9, 0, 10, 0)])
        XCTAssertEqual(range?.label, "10:00–13:00")
    }

    func testProposalSkipsASlotTooShortForTheWork() {
        // 09:00–11:00 is free but two hours are needed after it.
        let range = BlockPlanner.propose(durationMinutes: 150, on: day,
                                         busy: [busy(11, 0, 12, 0)])
        XCTAssertEqual(range?.label, "12:00–14:30")
    }

    func testProposalTakesTheHeadOfALongSlot() {
        let range = BlockPlanner.propose(durationMinutes: 60, on: day, busy: [])
        XCTAssertEqual(range?.label, "09:00–10:00",
                       "the remainder has to stay contiguous")
    }

    func testAFullDayYieldsNoProposal() {
        XCTAssertNil(BlockPlanner.propose(durationMinutes: 60, on: day,
                                          busy: [busy(9, 0, 18, 0)]))
    }

    func testRescheduleWalksForwardToTheFirstDayWithRoom() {
        let days = (0...3).map { day.adding(days: $0) }
        let result = BlockPlanner.proposeOnFirstAvailable(
            durationMinutes: 120,
            days: days,
            busy: { d in d == self.day ? [self.busy(9, 0, 18, 0)] : [] }
        )
        XCTAssertEqual(result?.day, day.adding(days: 1))
        XCTAssertEqual(result?.range.label, "09:00–11:00")
    }

    func testRescheduleReturnsNothingWhenEveryDayIsFull() {
        let days = (0...3).map { day.adding(days: $0) }
        XCTAssertNil(BlockPlanner.proposeOnFirstAvailable(
            durationMinutes: 120,
            days: days,
            busy: { _ in [self.busy(9, 0, 18, 0)] }
        ))
    }

    // MARK: Clock arithmetic

    func testClockTimeFormatsZeroPadded() {
        XCTAssertEqual(ClockTime(hour: 9, minute: 5).label, "09:05")
        XCTAssertEqual(ClockTime(hour: 13).label, "13:00")
    }

    func testClockTimeIsClampedToTheDay() {
        XCTAssertEqual(ClockTime(minutes: -30).minutes, 0)
        XCTAssertEqual(ClockTime(minutes: 5_000).minutes, 24 * 60)
    }

    func testAnInvertedRangeIsNormalisedRatherThanNegative() {
        let range = ClockRange(start: ClockTime(hour: 15), end: ClockTime(hour: 10))
        XCTAssertEqual(range.label, "10:00–15:00")
        XCTAssertEqual(range.durationMinutes, 300)
    }
}
