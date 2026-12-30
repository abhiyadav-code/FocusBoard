//
//  FocusTests.swift
//  FocusBoardKitTests
//
//  The one-theme-per-day rule from `DayFocus`.
//

import XCTest
@testable import FocusBoardKit

final class FocusTests: XCTestCase {

    // MARK: Helpers

    private func date(_ y: Int, _ m: Int, _ d: Int) -> CalendarDate {
        CalendarDate(year: y, month: m, day: d)
    }

    private func item(_ id: String, _ workstream: String, due: CalendarDate?,
                      status: ItemStatus = .open) -> Item {
        Item(id: id, title: id, workstreamId: workstream, due: due, status: status)
    }

    private func span(_ id: String, _ workstream: String,
                      _ start: CalendarDate, _ end: CalendarDate,
                      milestone: String?, steps: [String] = []) -> Span {
        Span(id: id, label: id, workstreamId: workstream, start: start, end: end,
             milestoneItemId: milestone, stepItemIds: steps)
    }

    private func board(items: [Item], spans: [Span], blackouts: [Blackout] = []) -> Board {
        Board(schemaVersion: 1,
              workstreams: Array(Set(items.map(\.workstreamId) + spans.map(\.workstreamId)))
                .sorted()
                .map { Workstream(id: $0, label: $0.uppercased(), color: "#2F6FEB") },
              items: items,
              spans: spans,
              blackouts: blackouts)
    }

    // MARK: The rule

    func testNearestFutureMilestoneClaimsTheDay() {
        let near = item("near", "a", due: date(2026, 12, 31))
        let far = item("far", "b", due: date(2027, 1, 20))
        let b = board(
            items: [near, far],
            spans: [span("s:near", "a", date(2026, 12, 20), date(2026, 12, 31), milestone: "near"),
                    span("s:far", "b", date(2026, 12, 20), date(2027, 1, 20), milestone: "far")]
        )
        let plan = FocusPlan.derive(index: BoardIndex(board: b),
                                    range: date(2026, 12, 20)...date(2027, 1, 20))

        let onThe28th = plan.focus(on: date(2026, 12, 28))
        XCTAssertEqual(onThe28th?.spanId, "s:near")
        XCTAssertEqual(onThe28th?.workstreamId, "a")
        XCTAssertEqual(onThe28th?.reason, .nearestDeadline)
        XCTAssertEqual(onThe28th?.daysToMilestone, 3)

        // Once the near milestone has passed its span no longer covers the day,
        // so the far one takes over rather than the day going blank.
        XCTAssertEqual(plan.focus(on: date(2027, 1, 5))?.spanId, "s:far")
    }

    func testMilestoneDayItselfIsReportedAsSuch() {
        let m = item("m", "a", due: date(2026, 12, 31))
        let b = board(items: [m],
                      spans: [span("s", "a", date(2026, 12, 28), date(2026, 12, 31), milestone: "m")])
        let plan = FocusPlan.derive(index: BoardIndex(board: b),
                                    range: date(2026, 12, 28)...date(2026, 12, 31))
        let focus = plan.focus(on: date(2026, 12, 31))
        XCTAssertEqual(focus?.reason, .milestoneToday)
        XCTAssertEqual(focus?.daysToMilestone, 0)
    }

    /// A blackout means reviewers are away, not that the day is free.
    func testBlackoutDaysStillCarryATheme() {
        let m = item("m", "a", due: date(2026, 12, 31))
        let b = board(items: [m],
                      spans: [span("s", "a", date(2026, 12, 28), date(2026, 12, 31), milestone: "m")],
                      blackouts: [Blackout(start: date(2026, 12, 24),
                                           end: date(2027, 1, 1),
                                           label: "Holidays")])
        let plan = FocusPlan.derive(index: BoardIndex(board: b),
                                    range: date(2026, 12, 28)...date(2026, 12, 31))
        XCTAssertNotNil(plan.focus(on: date(2026, 12, 28)),
                        "a holiday range must not blank out the day's theme")
    }

    func testDeliverableWithNoOpenWorkDoesNotClaimADay() {
        let done = item("done", "a", due: date(2026, 12, 31), status: .done)
        let open = item("open", "b", due: date(2027, 1, 10))
        let b = board(
            items: [done, open],
            spans: [span("s:done", "a", date(2026, 12, 20), date(2026, 12, 31), milestone: "done"),
                    span("s:open", "b", date(2026, 12, 20), date(2027, 1, 10), milestone: "open")]
        )
        let plan = FocusPlan.derive(index: BoardIndex(board: b),
                                    range: date(2026, 12, 20)...date(2027, 1, 10))
        // s:done has the nearer milestone but nothing left to do on it.
        XCTAssertEqual(plan.focus(on: date(2026, 12, 28))?.spanId, "s:open")
    }

    func testLateDeliverableKeepsTheDayWhenNothingAheadCoversIt() {
        let late = item("late", "a", due: date(2026, 12, 20))
        let b = board(items: [late],
                      spans: [span("s", "a", date(2026, 12, 10), date(2026, 12, 31), milestone: "late")])
        let plan = FocusPlan.derive(index: BoardIndex(board: b),
                                    range: date(2026, 12, 10)...date(2026, 12, 31))
        let focus = plan.focus(on: date(2026, 12, 28))
        XCTAssertEqual(focus?.reason, .overdue)
        XCTAssertEqual(focus?.daysToMilestone, -8)
    }

    func testDaysOutsideEverySpanHaveNoTheme() {
        let m = item("m", "a", due: date(2026, 12, 31))
        let b = board(items: [m],
                      spans: [span("s", "a", date(2026, 12, 28), date(2026, 12, 31), milestone: "m")])
        let plan = FocusPlan.derive(index: BoardIndex(board: b),
                                    range: date(2026, 12, 20)...date(2026, 12, 31))
        XCTAssertNil(plan.focus(on: date(2026, 12, 21)))
    }

    func testTiesBreakOnOpenWorkThenId() {
        let a1 = item("a1", "a", due: date(2026, 12, 31))
        let a2 = item("a2", "a", due: date(2026, 12, 30))
        let b1 = item("b1", "b", due: date(2026, 12, 31))
        let b = board(
            items: [a1, a2, b1],
            spans: [span("s:a", "a", date(2026, 12, 28), date(2026, 12, 31),
                         milestone: "a1", steps: ["a2"]),
                    span("s:b", "b", date(2026, 12, 28), date(2026, 12, 31),
                         milestone: "b1")]
        )
        let plan = FocusPlan.derive(index: BoardIndex(board: b),
                                    range: date(2026, 12, 28)...date(2026, 12, 31))
        // Same milestone date; s:a has two open items to s:b's one.
        XCTAssertEqual(plan.focus(on: date(2026, 12, 28))?.spanId, "s:a")
    }

    /// What a missed task needs in order to be rescheduled: the next day already
    /// themed for the same workstream.
    func testNextDayForWorkstreamFindsTheFollowingThemedDay() {
        let m = item("m", "a", due: date(2026, 12, 31))
        let b = board(items: [m],
                      spans: [span("s", "a", date(2026, 12, 28), date(2026, 12, 31), milestone: "m")])
        let plan = FocusPlan.derive(index: BoardIndex(board: b),
                                    range: date(2026, 12, 28)...date(2026, 12, 31))
        XCTAssertEqual(plan.nextDay(forWorkstream: "a", onOrAfter: date(2026, 12, 29)),
                       date(2026, 12, 29))
        XCTAssertNil(plan.nextDay(forWorkstream: "a", onOrAfter: date(2027, 1, 2)))
        XCTAssertEqual(plan.days(forWorkstream: "a").count, 4)
    }

    func testDerivationIsStableAcrossRuns() {
        let m = item("m", "a", due: date(2026, 12, 31))
        let n = item("n", "b", due: date(2026, 12, 31))
        let b = board(items: [m, n],
                      spans: [span("s:1", "a", date(2026, 12, 28), date(2026, 12, 31), milestone: "m"),
                              span("s:2", "b", date(2026, 12, 28), date(2026, 12, 31), milestone: "n")])
        let index = BoardIndex(board: b)
        let range = date(2026, 12, 28)...date(2026, 12, 31)
        let first = FocusPlan.derive(index: index, range: range)
        for _ in 0..<20 {
            let again = FocusPlan.derive(index: index, range: range)
            XCTAssertEqual(first.focus(on: date(2026, 12, 29))?.spanId,
                           again.focus(on: date(2026, 12, 29))?.spanId)
        }
    }
}
