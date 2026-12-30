//
//  FocusBoardTests.swift
//  FocusBoardKitTests
//
//  The window's presentation against the sample board: the rolling grid, the
//  focus of the day, the top-3 rule and the schedule contract.
//

import XCTest
@testable import FocusBoardKit

final class FocusBoardTests: XCTestCase {

    private var board: Board!

    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.firstWeekday = 2   // Monday, pinned for every machine
        c.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return c
    }

    override func setUpWithError() throws {
        board = BoardStore.sample()
    }

    private func presentation(today: CalendarDate,
                              clock: ClockTime = ClockTime(hour: 9, minute: 41)) -> FocusPresentation {
        FocusPresentation(board: board, today: today, clock: clock, calendar: calendar)
    }

    // MARK: Schedule contract

    func testSampleCarriesASchedule() {
        XCTAssertEqual(board.schedule.count, 18)
        XCTAssertTrue(board.schedule.allSatisfy { !$0.range.isEmpty })
    }

    func testClockTimeParsing() {
        XCTAssertEqual(ScheduleEntry.clockTime("09:30")?.minutes, 9 * 60 + 30)
        XCTAssertEqual(ScheduleEntry.clockTime("9:05")?.minutes, 9 * 60 + 5)
        XCTAssertNil(ScheduleEntry.clockTime("9am"))
        XCTAssertNil(ScheduleEntry.clockTime("25:00"))
        XCTAssertNil(ScheduleEntry.clockTime(nil))
    }

    func testBoardWithoutScheduleDecodesToEmpty() throws {
        let board = try BoardStore.decode(Data(#"{"schemaVersion": 1}"#.utf8))
        XCTAssertTrue(board.schedule.isEmpty)
    }

    func testMalformedTimeFailsSoftToEmptyRange() throws {
        let json = #"{"schemaVersion":1,"schedule":[{"id":"x","date":"2026-12-29","start":"soonish","end":"later","title":"t","kind":"focus"}]}"#
        let board = try BoardStore.decode(Data(json.utf8))
        XCTAssertEqual(board.schedule.count, 1)
        XCTAssertTrue(board.schedule[0].range.isEmpty)
        // …and the presentation drops it rather than drawing a zero block.
        let p = FocusPresentation(board: board,
                                  today: CalendarDate(year: 2026, month: 12, day: 29),
                                  clock: ClockTime(hour: 9), calendar: calendar)
        XCTAssertTrue(p.todaySchedule.isEmpty)
    }

    // MARK: Rolling grid

    func testGridStartsOnTheWeekStartAndHoldsFiveWeeks() {
        // 31 Dec 2026 is a Thursday; the Monday of its week is the 28th.
        let p = presentation(today: CalendarDate(year: 2026, month: 12, day: 31))
        XCTAssertEqual(p.firstDay, CalendarDate(year: 2026, month: 12, day: 28))
        XCTAssertEqual(p.cells.count, 35)
        XCTAssertTrue(p.cells[3].isToday)
        XCTAssertTrue(p.cells[0].isPast)
        XCTAssertEqual(p.weekdaySymbols.first, "M")
    }

    func testMonthLabelAppearsOnTheFirst() {
        let p = presentation(today: CalendarDate(year: 2026, month: 12, day: 29))
        let jan1 = p.cells.first { $0.date == CalendarDate(year: 2027, month: 1, day: 1) }
        XCTAssertEqual(jan1?.monthLabel, "JAN")
        XCTAssertNil(p.cells.first { $0.date.day == 2 }?.monthLabel)
    }

    func testWeekendsCarryNoTheme() {
        let p = presentation(today: CalendarDate(year: 2026, month: 12, day: 29))
        for cell in p.cells where cell.isWeekend {
            XCTAssertNil(cell.focusHex, "\(cell.date.iso) is a weekend and should be unthemed")
        }
    }

    // MARK: Focus

    func testNearestMilestoneSetsTheFocus() {
        let p = presentation(today: CalendarDate(year: 2026, month: 12, day: 29))
        XCTAssertEqual(p.todayFocus?.workstreamId, "website")
        // The pricing concept is due 31 Dec, the launch readout 14 Jan.
        XCTAssertEqual(p.todayFocus?.spanId, "span:pricing")
        XCTAssertEqual(p.focusWorkstream?.label, "Website relaunch")
    }

    func testNextMilestoneIsTheNearestOne() {
        let p = presentation(today: CalendarDate(year: 2026, month: 12, day: 29))
        XCTAssertEqual(p.nextMilestone?.span.id, "span:pricing")
        XCTAssertEqual(p.nextMilestone?.date, CalendarDate(year: 2026, month: 12, day: 31))
        XCTAssertEqual(p.nextMilestone?.daysLeft, 2)
    }

    // MARK: Top 3

    func testTop3OnDec29() {
        let p = presentation(today: CalendarDate(year: 2026, month: 12, day: 29))
        // The focus workstream's imminent work, then what slipped most recently.
        XCTAssertEqual(p.top3.map(\.id), [
            "gt:c2FtcGxlNGE0MTc2YjcxYg",   // due 31 Dec
            "gt:c2FtcGxlNjk4YmZiNmUyNw",   // due 31 Dec
            "gt:c2FtcGxlYjQxZDVhNWM1MQ",   // 4 days late
        ])
    }

    func testTop3NeverExceedsThree() {
        let p = presentation(today: CalendarDate(year: 2027, month: 1, day: 8))
        XCTAssertEqual(p.top3.count, 3)
    }

    // MARK: Header and schedule

    func testHeaderSummaryOnDec29() {
        let p = presentation(today: CalendarDate(year: 2026, month: 12, day: 29))
        XCTAssertTrue(p.headerSummary.contains("overdue"), p.headerSummary)
        XCTAssertTrue(p.headerSummary.contains("due Thu"), p.headerSummary)
        XCTAssertTrue(p.headerSummary.contains("reviewers out"), p.headerSummary)
    }

    func testTodayScheduleIsSortedAndFiltered() {
        let p = presentation(today: CalendarDate(year: 2026, month: 12, day: 29))
        XCTAssertEqual(p.todaySchedule.count, 5)
        XCTAssertEqual(p.todaySchedule.first?.range.start, ClockTime(hour: 9))
        let starts = p.todaySchedule.map(\.range.start.minutes)
        XCTAssertEqual(starts, starts.sorted())
    }
}
